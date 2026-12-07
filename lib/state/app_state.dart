/// Central app state: nodes, subscriptions, settings, and the proxy runtime.
///
/// Everything the UI reads goes through this [ChangeNotifier]. It owns
/// persistence and the [ProxyController] lifecycle so screens stay stateless.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/config_builder.dart';
import '../data/importer.dart';
import '../data/ip_lookup.dart';
import '../data/latency_tester.dart';
import '../data/port_allocator.dart';
import '../data/rule_set_updater.dart';
import '../data/rule_sets.dart';
import '../data/storage.dart';
import '../data/update_checker.dart';
import '../models/app_settings.dart';
import '../models/custom_rule.dart';
import '../models/log_buffer.dart';
import '../models/node.dart';
import '../models/node_sort.dart';
import '../models/policy_group.dart';
import '../models/proxy_state.dart';
import '../models/subscription.dart';
import '../platform/config_facts.dart';
import '../platform/proxy_controller.dart';
import '../version.dart';

part 'app_state_notice.dart';
part 'app_state_connection.dart';
part 'app_state_import.dart';
part 'app_state_latency.dart';
part 'app_state_config.dart';
part 'app_state_rules.dart';
part 'app_state_runtime.dart';
part 'app_state_update.dart';

/// What a notification from [AppState] was about.
///
/// Most listeners ignore this and rebuild on any change. The ones that redraw
/// a whole page read [AppState.lastChange] to skip the two high-frequency kinds
/// that only a few widgets care about: a traffic sample every second while
/// connected, and log bursts.
enum StateChange { general, traffic, logs }

class AppState extends ChangeNotifier {
  AppState({
    required Storage storage,
    required ProxyController controller,
    Importer? importer,
    LatencyTester? latencyTester,
    RuleSetUpdater? ruleSetUpdater,
    IpLookup? ipLookup,
    UpdateChecker? updateChecker,
    PortAllocator? portAllocator,
    String? ruleSetDir,
    Duration? urlTestTimeout,
  })  : _urlTestTimeout = urlTestTimeout ?? _defaultUrlTestTimeout,
        _storage = storage,
        _controller = controller,
        _importer = importer ?? Importer(),
        _ipLookup = ipLookup ?? IpLookup(),
        _latencyTester = latencyTester ?? const LatencyTester(),
        _ruleSetUpdater = ruleSetUpdater ?? RuleSetUpdater(),
        _updateChecker = updateChecker ?? UpdateChecker(),
        _portAllocator = portAllocator ?? freeLoopbackPorts,
        _ruleSetDir = ruleSetDir {
    // Keep aliases and repeated subscription rows in the UI. The config
    // builder collapses duplicate endpoint ids at the engine boundary, where
    // they would otherwise become duplicate outbound tags.
    _nodes = _storage.readNodes();
    _subscriptions = _storage.readSubscriptions();
    _settings = _storage.readSettings();
    _selectedNodeId = _storage.readSelectedNodeId();
    _collapsedSources = {..._storage.readCollapsedSources()};
    _nodeSort = _storage.readNodeSort();
    _customRules = _storage.readCustomRules();
    _policyGroups = _storage.readPolicyGroups();
    _dismissedUpdate = _storage.readDismissedUpdate();
    _proxyState = _controller.currentState;

    // Storage.open verifies persisted credentials before the first config.
    _clashSecret = _storage.readClashSecret();

    _stateSub = _controller.states.listen(_onProxyState);
    _trafficSub = _controller.traffic.listen((value) {
      _traffic = value;
      _pushHistory(value);
      if (isPresentationVisible) {
        _trafficChanges.notify();
        _notifyAs(StateChange.traffic);
      } else {
        _deferredTrafficNotify = true;
      }
    });
    _logSub = _controller.logs.listen((entry) {
      // The buffer drops its own oldest entry at capacity, so there is no
      // trimming step here.
      _logs.add(entry);
      if (isPresentationVisible) {
        _scheduleLogNotify();
      } else {
        _deferredLogNotify = true;
      }
    });

    // Shown in Settings; failure just leaves the row as unknown.
    _controller.coreVersion().then((value) {
      _coreVersion = value;
      // Guarded: on the desktop this shells out to `sing-box version`, so a
      // window closed while it runs disposes the state before it answers.
      _notifyUnlessDisposed();
    }, onError: (_) {});

    _ruleSetInstallRead = _readRuleSetInstall();
  }

  /// Stored in the selected-node key to mean "let the engine choose".
  ///
  /// A sentinel rather than a second stored flag, because the two are the same
  /// decision: one exit is in effect at a time, so one key holds it and there is
  /// no state where both are set. No node id can collide with it — ids are
  /// base-36 timestamps or subscription-derived, never bracketed.
  static const autoSelection = '[auto]';

  static const _maxLogs = 500;

  /// 60 samples at roughly one per second — the rolling window the design plan
  /// asks for before any figure is compared against an earlier period.
  static const _historyLength = 60;

  final Storage _storage;
  final ProxyController _controller;
  final Importer _importer;
  final IpLookup _ipLookup;
  final LatencyTester _latencyTester;
  final RuleSetUpdater _ruleSetUpdater;

  /// How a start picks its loopback ports — see [PortAllocator].
  final PortAllocator _portAllocator;

  /// Where the bundled `.srs` rule-sets were unpacked, or null if they are not
  /// on disk — see [ConfigBuilder.build].
  final String? _ruleSetDir;

  /// How long to wait for the engine's URL-test results.
  static const _defaultUrlTestTimeout = Duration(seconds: 10);
  final Duration _urlTestTimeout;

  /// How old a downloaded list may get before a connect refreshes it. Country
  /// and ad-domain lists move slowly; this is about not shipping a year-old copy,
  /// not about being current to the day.
  static const _ruleSetMaxAge = Duration(days: 7);

  /// How old a subscription may get before a connect re-fetches it. Panels
  /// rotate nodes and hand out new ones on a timescale of days, so half a day is
  /// about catching up after a break rather than polling.
  static const _subscriptionMaxAge = Duration(hours: 12);

  late List<ProxyNode> _nodes;
  late List<Subscription> _subscriptions;
  late AppSettings _settings;
  String? _selectedNodeId;

  /// Bearer token for the config's Clash API listener. Never surfaced in the UI,
  /// a notice, or a log line.
  late String _clashSecret;

  bool get proxyAuthenticationEnabled =>
      Platform.isAndroid || _settings.localProxyAuth;

  String? get _localProxySecret =>
      proxyAuthenticationEnabled ? _storage.readProxySecret() : null;

  /// Only revealed by an explicit action in Settings; never in diagnostics.
  String get localProxyPassword => _storage.readProxySecret();
  int get localProxyPort => _localProxyPort;

  /// The loopback ports the running config listens on.
  ///
  /// Chosen once per start rather than fixed, so a machine where another proxy
  /// client already holds the preferred pair still connects — see
  /// `port_allocator.dart`. They hold across a session because a reload has to
  /// render the same numbers the live core bound: moving the Clash API port
  /// mid-session would cut the control channel the desktop runtimes poll.
  ///
  /// The preferred pair until a start picks otherwise, which is also what the
  /// config preview shows while disconnected.
  var _clashApiPort = ConfigBuilder.defaultClashApiPort;
  var _localProxyPort = ConfigBuilder.defaultLocalProxyPort;

  var _proxyState = ProxyState.disconnected;
  var _traffic = ProxyTraffic.zero;

  // Desktop hide/minimize does not reliably produce a Flutter lifecycle event,
  // while mobile backgrounding only reports AppLifecycleState. Combine both so
  // presentation visibility stays independent of the tunnel's running state on
  // every platform.
  var _windowVisible = true;
  var _lifecycleVisible = true;
  var _windowFocused = true;
  var _deferredTrafficNotify = false;
  var _deferredLogNotify = false;

  bool get isWindowVisible => _windowVisible;
  bool get isLifecycleVisible => _lifecycleVisible;
  bool get isPresentationVisible => _windowVisible && _lifecycleVisible;
  bool get isWindowFocused => _windowFocused;

  void setWindowVisible(bool visible) =>
      _updatePresentationVisibility(windowVisible: visible);

  /// Updates visibility from Flutter's [AppLifecycleState] (used on Android
  /// when the activity goes to background as well as on desktop).
  void setLifecycleVisible(bool visible) =>
      _updatePresentationVisibility(lifecycleVisible: visible);

  void _updatePresentationVisibility({
    bool? windowVisible,
    bool? lifecycleVisible,
  }) {
    if (_disposed) return;
    final nextWindow = windowVisible ?? _windowVisible;
    final nextLifecycle = lifecycleVisible ?? _lifecycleVisible;
    if (nextWindow == _windowVisible && nextLifecycle == _lifecycleVisible) {
      return;
    }
    final wasPresentationVisible = isPresentationVisible;
    _windowVisible = nextWindow;
    _lifecycleVisible = nextLifecycle;
    final nowPresentationVisible = isPresentationVisible;

    if (wasPresentationVisible != nowPresentationVisible) {
      if (!nowPresentationVisible && _logNotify != null) {
        _logNotify!.cancel();
        _logNotify = null;
        _deferredLogNotify = true;
      }
      final controller = _controller;
      if (controller is TrafficPresentation) {
        (controller as TrafficPresentation)
            .setTrafficVisible(nowPresentationVisible);
      }
    }
    notifyListeners();
    if (!wasPresentationVisible && nowPresentationVisible) {
      if (_deferredTrafficNotify) {
        _deferredTrafficNotify = false;
        _trafficChanges.notify();
      }
      if (_deferredLogNotify) {
        _deferredLogNotify = false;
        _scheduleLogNotify();
      }
    }
  }

  /// Tracks desktop window focus independently of tray visibility.
  ///
  /// On Wayland, minimizing or covering a window does not report an iconified
  /// state, so focus loss is the reliable signal to pause continuous 60 FPS
  /// animations while keeping the window's live text readouts visible.
  void setWindowFocused(bool focused) {
    if (_disposed || _windowFocused == focused) return;
    _windowFocused = focused;
    notifyListeners();
  }

  /// The address the outside world last reported back, or null when it has not
  /// been looked up or the lookup failed.
  ExitAddress? _exitAddress;

  /// A lookup is in flight. Also the concurrency guard: switching nodes twice in
  /// a second must not put two requests on the wire. A refresh requested while
  /// one is running is coalesced and retried after the current request, so the
  /// last node selected still gets a fresh reading.
  var _checkingExitAddress = false;
  var _exitLookupPending = false;
  var _exitLookupGeneration = 0;

  /// Fixed-capacity, so a burst costs one slot each rather than shifting the
  /// whole list per line. See [RingBuffer].
  final _logs = RingBuffer<ProxyLogEntry>(_maxLogs);

  /// The pending coalesced log notification, if one is queued.
  ///
  /// The engine emits in bursts — one line per connection at debug level — and
  /// each line used to notify on its own, so 300 lines rebuilt the app 300 times
  /// within a frame nobody ever saw. Held rather than fire-and-forget so [dispose]
  /// can cancel it: a timer that outlives the state notifies a disposed
  /// ChangeNotifier, and the test framework rightly fails a pending one.
  Timer? _logNotify;

  /// Rolling per-sample history for the charts, oldest first. Lives here rather
  /// than in the home page's State so switching tabs doesn't blank the charts.
  final _downlinkHistory = <int>[];
  final _uplinkHistory = <int>[];
  final _connectionHistory = <int>[];
  final _memoryHistory = <int>[];

  StreamSubscription<ProxyState>? _stateSub;
  StreamSubscription<ProxyTraffic>? _trafficSub;
  StreamSubscription<ProxyLogEntry>? _logSub;

  /// Set by [dispose]. Anything that resumes after an await checks it: an
  /// unawaited task started from the connect hook — a rule-set update, an
  /// address lookup — can still be in flight when the state goes away, and
  /// notifying a disposed ChangeNotifier throws.
  var _disposed = false;
  var _closing = false;
  var _didDispose = false;

  /// All state-changing async work runs through this tail. Keeping the tail
  /// fulfilled even when an operation fails means a failed import or reload
  /// cannot permanently jam later user actions.
  Future<void> _operationTail = Future<void>.value();
  var _busyOperations = 0;
  Future<void>? _shutdownFuture;

  /// The running engine's outbound tags and their node DNS overrides.
  ///
  /// Not derivable from [_nodes]: a tag is the node's *name* plus its id, so
  /// renaming a node renames its outbound, and a subscription refresh that
  /// renames or adds nodes leaves the live engine knowing a set of tags the app
  /// no longer renders. Selecting one of those absent tags fails, which read as
  /// a node tap doing nothing at all. Recorded at start and reload so
  /// [_syncLiveOutbounds] can tell the two apart.
  Map<String, String?>? _liveNodeResolvers;

  /// The policy-group selector tags in the config the engine is running, for
  /// the same reason as [_liveNodeResolvers]: a group made after the engine
  /// started is not in it, and switching its node needs a reload, not a select.
  Set<String>? _liveGroupTags;

  /// Invalidates a pending connect/reload as soon as the newer runtime intent is
  /// issued, rather than waiting for the older controller call to return.
  var _runtimeOperationId = 0;
  int? _latestProxySession;
  bool? _desiredConnection;

  var _busy = false;
  var _testingLatency = false;
  final _refreshing = <String>{};
  AppNotice? _notice;

  /// Sources the user folded away on the nodes page, by source id.
  late Set<String> _collapsedSources;

  /// How the nodes page orders rows within a source.
  ///
  /// Here rather than in [AppSettings] because it is a view preference, not a
  /// tunnel one: `applySettings` reloads a running config, and reordering a list
  /// must never drop the connection.
  late NodeSort _nodeSort;

  /// The user's own routing rules, in match order.
  late List<CustomRule> _customRules;

  /// The user's policy groups, in the order they were made.
  late List<PolicyGroup> _policyGroups;

  final UpdateChecker _updateChecker;

  /// Group rule-set entries with a download in flight.
  final _downloadingRuleSets = <String>{};

  /// A newer release than the running app, once a check has found one.
  AppRelease? _availableUpdate;
  var _checkingUpdate = false;

  /// The tag of the release whose prompt the user closed.
  String? _dismissedUpdate;

  /// What the rule-sets on disk are, or null on a platform that has none.
  RuleSetInstall? _ruleSetInstall;
  var _updatingRuleSets = false;

  /// One automatic attempt per app run: a silent retry on every connect would
  /// hammer an upstream that is simply unreachable from here.
  var _autoUpdateTried = false;

  /// The same rule for the subscriptions, tracked separately so one upstream
  /// being down does not stop the other from ever being tried.
  var _autoRefreshTried = false;

  /// sing-box core version reported by the platform, null until it answers.
  String? _coreVersion;

  // ------------------------------------------------------------------ reads

  List<ProxyNode> get nodes => List.unmodifiable(_nodes);
  List<Subscription> get subscriptions => List.unmodifiable(_subscriptions);
  String? get coreVersion => _coreVersion;
  AppSettings get settings => _settings;
  ProxyState get proxyState => _proxyState;
  ProxyTraffic get traffic => _traffic;

  /// What the notification being delivered right now is about. Only
  /// meaningful inside a listener callback; [StateChange.general] otherwise.
  StateChange get lastChange => _lastChange;
  var _lastChange = StateChange.general;

  /// Fires on each traffic sample, and only then: for the widgets that draw
  /// rates, totals and connections, so the page around them need not rebuild
  /// every second to keep them current.
  Listenable get trafficChanges => _trafficChanges;
  final _trafficChanges = _Ticker();

  void _notifyAs(StateChange kind) {
    _lastChange = kind;
    try {
      notifyListeners();
    } finally {
      _lastChange = StateChange.general;
    }
  }

  ExitAddress? get exitAddress => _exitAddress;
  bool get isCheckingExitAddress => _checkingExitAddress;

  /// The log, oldest first.
  ///
  /// Handed out directly rather than copied. [RingBuffer] refuses every mutating
  /// [List] setter, so this is already read-only — and copying it was the second
  /// O(n) per line, paid on every build while lines were arriving fastest.
  List<ProxyLogEntry> get logs => _logs;

  /// Chart series, oldest sample first. Copies: the painters diff the old and
  /// new lists, and handing out the same instance would always look unchanged.
  List<int> get downlinkHistory => List.of(_downlinkHistory);
  List<int> get uplinkHistory => List.of(_uplinkHistory);
  List<int> get connectionHistory => List.of(_connectionHistory);
  List<int> get memoryHistory => List.of(_memoryHistory);

  bool get isConnected => _proxyState.isConnected;
  bool get isBusy => _busy || _proxyState.stage.isBusy;
  bool get isTestingLatency => _testingLatency;

  /// The rule-sets on disk: when they were written and whether a download has
  /// replaced the shipped copies. Null where they were never unpacked, which is
  /// also where [updateRuleSets] has nothing to write to.
  RuleSetInstall? get ruleSetInstall => _ruleSetInstall;

  @visibleForTesting
  Future<void>? get ruleSetInstallRead => _ruleSetInstallRead;

  bool get hasLocalRuleSets => _ruleSetDir != null;
  bool get isUpdatingRuleSets => _updatingRuleSets;

  bool isRefreshing(String subscriptionId) =>
      _refreshing.contains(subscriptionId);

  /// Whether the nodes page should render [sourceId]'s rows folded away.
  bool isSourceCollapsed(String sourceId) =>
      _collapsedSources.contains(sourceId);

  NodeSort get nodeSort => _nodeSort;

  /// The user's own rules, in the order they are matched.
  List<CustomRule> get customRules => List.unmodifiable(_customRules);

  /// A newer release than this build, or null when none is known.
  AppRelease? get availableUpdate => _availableUpdate;
  bool get isCheckingUpdate => _checkingUpdate;

  /// Whether the dashboard should offer the update: one is known and the user
  /// has not closed the prompt for that release.
  bool get showUpdatePrompt =>
      _availableUpdate != null && _availableUpdate!.tag != _dismissedUpdate;

  /// Named exits that rules can send traffic to, each with its own node.
  List<PolicyGroup> get policyGroups => List.unmodifiable(_policyGroups);

  /// The group with [id], or null when it has been deleted.
  PolicyGroup? policyGroup(String? id) {
    for (final group in _policyGroups) {
      if (group.id == id) return group;
    }
    return null;
  }

  String? get selectedNodeId => _selectedNodeId;

  /// Whether the engine picks the exit itself.
  ///
  /// False with no nodes: there is nothing for `urltest` to choose between, and
  /// the config's selector falls back to direct anyway.
  bool get isAutoSelected =>
      _selectedNodeId == autoSelection && _nodes.isNotEmpty;

  /// The node the user pinned, or null when the engine chooses.
  ///
  /// Null under [isAutoSelected] is what makes the rest of the app work without
  /// a second code path: [_buildConfig] passes no `selectedNodeId`, so the
  /// selector defaults to [ConfigTags.auto], and every screen that reads this
  /// already handles null.
  ProxyNode? get selectedNode {
    if (_nodes.isEmpty || isAutoSelected) return null;
    for (final node in _nodes) {
      if (node.id == _selectedNodeId) return node;
    }
    return _nodes.first;
  }

  /// Pending notice, consumed by the UI so it shows exactly once.
  AppNotice? takeNotice() {
    final value = _notice;
    _notice = null;
    return value;
  }

  /// Nodes grouped by subscription id (`null` key = manually added).
  Map<String?, List<ProxyNode>> get nodesBySubscription {
    final grouped = <String?, List<ProxyNode>>{};
    for (final node in _nodes) {
      grouped.putIfAbsent(node.subscriptionId, () => []).add(node);
    }
    return grouped;
  }

  // ----------------------------------------------------------- public intents

  // Keep the public surface on AppState itself. The implementation is grouped
  // into domain extensions in the part files below, so callers do not need to
  // know which extension library provides a method.
  Future<void> connect() => _connectIntent();
  Future<void> disconnect() => _disconnectIntent();
  Future<void> toggleConnection() => _toggleConnectionIntent();
  Future<void> clearLogs() => _clearLogs();
  Future<void> selectNode(ProxyNode node) => _selectNodeIntent(node);
  Future<void> selectAuto() => _selectAutoIntent();
  Future<void> applySettings(AppSettings settings) =>
      _applySettingsIntent(settings);

  Future<void> importFromText(
    String text, {
    String? name,
    String? userAgent,
  }) =>
      _importFromTextIntent(text, name: name, userAgent: userAgent);
  Future<void> importFromFile(String path, {String? name}) =>
      _importFromFileIntent(path, name: name);
  Future<void> refreshSubscription(
    String subscriptionId, {
    bool silent = false,
  }) =>
      _refreshSubscriptionIntent(subscriptionId, silent: silent);
  Future<void> updateSubscription(
    String subscriptionId, {
    required String name,
    String? url,
    String? userAgent,
  }) =>
      _updateSubscriptionIntent(
        subscriptionId,
        name: name,
        url: url,
        userAgent: userAgent,
      );
  Future<void> removeSubscription(String subscriptionId) =>
      _removeSubscriptionIntent(subscriptionId);
  Future<void> removeNode(String nodeId) => _removeNodeIntent(nodeId);
  Future<void> toggleFavorite(String nodeId) => _toggleFavoriteIntent(nodeId);
  Future<void> toggleSourceCollapsed(String sourceId) =>
      _toggleSourceCollapsedIntent(sourceId);
  Future<void> setNodeSort(NodeSort sort) => _setNodeSortIntent(sort);
  Future<void> setNodeDetour(String nodeId, String? detourNodeId) =>
      _setNodeDetourIntent(nodeId, detourNodeId);

  Future<void> testLatency() => _testLatencyIntent();
  String previewConfig() => _previewConfig();
  Future<void> addCustomRule(CustomRule rule) => _addCustomRuleIntent(rule);
  Future<void> updateCustomRule(CustomRule rule) =>
      _updateCustomRuleIntent(rule);
  Future<void> removeCustomRule(String id) => _removeCustomRuleIntent(id);
  Future<void> moveCustomRule(int from, int to) =>
      _moveCustomRuleIntent(from, to);
  CustomRule newCustomRule() => _newCustomRule();
  Future<PolicyGroup?> addPolicyGroup(String name) =>
      _addPolicyGroupIntent(name);
  Future<void> renamePolicyGroup(String id, String name) =>
      _renamePolicyGroupIntent(id, name);
  Future<void> removePolicyGroup(String id) => _removePolicyGroupIntent(id);

  /// Adds a rule-set to a group and downloads it. False when [input] is not a
  /// rule-set the app understands, or the group already has it.
  Future<bool> addGroupRuleSet(String groupId, String input) =>
      _addGroupRuleSetIntent(groupId, input);
  Future<void> removeGroupRuleSet(String groupId, String entry) =>
      _removeGroupRuleSetIntent(groupId, entry);

  /// Downloads [entry] again, reporting a failure.
  Future<void> retryGroupRuleSet(String entry) => _retryGroupRuleSet(entry);

  /// Whether [entry]'s file is on disk, so its rules are in the config.
  bool isRuleSetDownloaded(String entry) =>
      _ruleSetFile(entry)?.existsSync() ?? false;
  bool isDownloadingRuleSet(String entry) =>
      _downloadingRuleSets.contains(entry);

  /// Points a group at [nodeId], or at the engine's own pick when null.
  Future<void> selectGroupNode(String groupId, String? nodeId) =>
      _selectGroupNodeIntent(groupId, nodeId);

  /// Looks for a newer release. Automatic checks run at most once a day and
  /// stay silent; a [manual] one always runs and reports its outcome.
  Future<void> checkForUpdate({bool manual = false}) =>
      _checkForUpdate(manual: manual);

  /// Stops offering [availableUpdate] on the dashboard. Settings still shows it.
  Future<void> dismissUpdate() => _dismissUpdate();
  Future<void> updateRuleSets({bool silent = false}) =>
      _updateRuleSetsIntent(silent: silent);
  Future<void> refreshExitAddress() => _refreshExitAddress();
  Future<void> shutdown() => _shutdownIntent();

  Future<void>? _ruleSetInstallRead;

  /// Turns an error message into a notice.
  ///
  /// Engine output is passed through as-is; the markers the runtime encodes for
  /// the failures it detected itself become kinds the UI can translate. Public
  /// because the home page shows the same failure as a stage detail, and one
  /// decode shared beats two that can drift apart.
  static AppNotice noticeFor(String message) =>
      switch (EngineProblem.of(message)) {
        EngineProblem.missing =>
          const AppNotice.error(NoticeKind.engineMissing),
        EngineProblem.tooOld => AppNotice.error(
            NoticeKind.engineTooOld,
            detail: EngineProblem.detailOf(message),
          ),
        EngineProblem.unprivileged => AppNotice.error(
            NoticeKind.tunUnprivileged,
            detail: EngineProblem.detailOf(message),
          ),
        EngineProblem.tunToolsMissing =>
          const AppNotice.error(NoticeKind.tunToolsMissing),
        EngineProblem.tunAuthenticationFailed =>
          const AppNotice.error(NoticeKind.tunAuthenticationFailed),
        EngineProblem.tunUnsafePath =>
          const AppNotice.error(NoticeKind.tunUnsafePath),
        EngineProblem.tunNixosSetup =>
          const AppNotice.error(NoticeKind.tunNixosSetup),
        EngineProblem.tunCapabilityCheckFailed =>
          const AppNotice.error(NoticeKind.tunCapabilityCheckFailed),
        EngineProblem.tunGrantFailed =>
          const AppNotice.error(NoticeKind.tunGrantFailed),
        EngineProblem.tunCancelled =>
          const AppNotice.error(NoticeKind.tunCancelled),
        EngineProblem.elevationFailed =>
          const AppNotice.error(NoticeKind.elevationFailed),
        EngineProblem.configRejected => AppNotice.error(
            NoticeKind.configRejected,
            detail: EngineProblem.detailOf(message),
          ),
        EngineProblem.apiTimeout =>
          const AppNotice.error(NoticeKind.engineApiTimeout),
        EngineProblem.systemProxyUnavailable =>
          const AppNotice.error(NoticeKind.systemProxyUnavailable),
        null => AppNotice.passthrough(message),
      };

  @override
  void dispose() {
    if (_didDispose) return;
    _closing = true;
    _disposed = true;
    _logNotify?.cancel();
    _stateSub?.cancel();
    _trafficSub?.cancel();
    _trafficChanges.dispose();
    _logSub?.cancel();
    _controller.dispose();
    _importer.dispose();
    _ipLookup.dispose();
    _ruleSetUpdater.dispose();
    _updateChecker.dispose();
    _didDispose = true;
    super.dispose();
  }

  void _finishDispose() {
    if (_didDispose) return;
    _didDispose = true;
    super.dispose();
  }
}

/// A [ChangeNotifier] whose only job is to say "now".
class _Ticker extends ChangeNotifier {
  void notify() => notifyListeners();
}
