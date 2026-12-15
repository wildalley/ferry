/// Tray icon and window behaviour for the desktop builds.
///
/// A proxy is something you leave running, so the window should not be the thing
/// that holds it up. This puts an icon on the panel that says at a glance whether
/// the tunnel is up, and turns the window's close button into "hide" rather than
/// "quit".
///
/// Everything here is desktop-only. `tray_manager` and `window_manager` are
/// backed by `nativeapi`, whose build hook skips Android and iOS, so every entry
/// point checks [isSupported] first.
///
/// The tray menu lives outside the widget tree, so it cannot read [L10n] from a
/// BuildContext. It resolves its own strings from the same setting the app does;
/// see [_strings].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart' as wm;

import '../l10n/app_localizations.dart';
import '../models/app_settings.dart';
import '../state/app_state.dart';
import 'single_instance.dart';

/// Whether this platform has a tray and a window to manage.
bool get isSupported =>
    !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

/// Whether the tray reports left-click pointer events to the application.
///
/// False on Linux, where the tray is a StatusNotifierItem over D-Bus: the panel
/// owns the icon and opens the exported menu itself, so the application is never
/// told about a click.
///
/// The consequence worth spelling out: on Linux the context menu is the *only*
/// way in, which is why "show window" is its first item rather than something a
/// left click would have handled.
bool get _hasPointerEvents => !Platform.isLinux;

/// Platform bridge used by [DesktopShell] for window and tray operations.
///
/// The default implementation talks directly to the `nativeapi` bindings
/// re-exported by `tray_manager` and `window_manager`. Tests can supply a fake
/// to exercise close-to-tray, activation, and menu transitions without a live
/// desktop session.
@visibleForTesting
abstract class DesktopHost {
  void attachWindow({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimize,
    required VoidCallback onRestore,
    required VoidCallback onFocus,
    required VoidCallback onBlur,
  });

  void detachWindow();

  Future<void> showAndFocusWindow();

  Future<void> hideWindow();

  Future<void> destroyWindow();

  Future<void> paintTray({
    required ProxyStatusForTray status,
    required L10n strings,
    required VoidCallback onMenuReady,
    required VoidCallback onTrayClick,
    required VoidCallback onToggleWindow,
    required VoidCallback onToggleConnection,
    required ValueChanged<ProxyMode> onSelectMode,
    required VoidCallback onQuit,
  });

  Future<void> disposeTray();
}

/// Owns the tray icon, the window's close behaviour, and the quit path.
///
/// Created once from `main`, before `runApp`. It listens to [AppState] for the
/// connection status the icon reflects, so nothing in the UI layer needs to know
/// a tray exists.
class DesktopShell {
  DesktopShell(this.state, {@visibleForTesting DesktopHost? host})
      : _host = host ?? _NativeDesktopHost();

  final AppState state;
  final DesktopHost _host;

  /// True once the window has been hidden, so the icon's menu can offer the
  /// right verb. Tracked rather than queried so the tray state model stays
  /// synchronous and deterministic across platforms.
  var _hidden = false;

  /// Set while [quit] runs, so a second close event during the async teardown
  /// does not start another one.
  var _quitting = false;

  /// True once the icon and its menu have actually gone on without throwing.
  ///
  /// Hiding the window is only safe if there is a way back. This session's bug
  /// is the argument for tracking it: if the menu never attached, hiding the
  /// only window leaves the app behind an unreachable icon and the user's only
  /// move is to launch a second copy.
  var _trayPainted = false;

  /// Whether the tray can be relied on as a way back to the window.
  ///
  /// [isSupported] says the platform has a tray; this says one is really there.
  bool get _reachableFromTray => isSupported && _trayPainted;

  ProxyStatusForTray? _lastPainted;

  /// Prepares the window before the first frame.
  ///
  /// Must run after `ensureInitialized` and before `runApp`: the close hook has
  /// to be in place before a user can reach the button, and setting it later
  /// leaves a window that quits without restoring system proxy settings.
  static Future<void> ensureWindowReady() async {
    if (!isSupported) return;
    _NativeDesktopHost.installPreStartCloseGuard();
  }

  /// Installs the tray icon and starts following [state].
  Future<void> start() async {
    if (!isSupported) return;
    _host.attachWindow(
      onCloseRequested: onWindowClose,
      onMinimize: onWindowMinimize,
      onRestore: onWindowRestore,
      onFocus: onWindowFocus,
      onBlur: onWindowBlur,
    );
    state.addListener(_onStateChanged);
    await _tryPaint(force: true);
  }

  Future<void> dispose() async {
    if (!isSupported) return;
    state.removeListener(_onStateChanged);
    _host.detachWindow();
    try {
      await _host.disposeTray();
    } on Object catch (error) {
      debugPrint('tray destroy: $error');
    }
  }

  void _onStateChanged() {
    // Fire-and-forget: this runs on every notifyListeners, which includes a
    // traffic sample every second, and _paint returns early unless the status
    // it draws has actually changed.
    _tryPaint();
  }

  /// Runs [_paint], and swallows a failure after arranging for a retry.
  ///
  /// Two reasons this cannot simply throw. It is called unawaited, so the error
  /// would surface as an unhandled async exception with no one to act on it; and
  /// the tray is genuinely allowed to fail at startup — on GNOME the panel's
  /// AppIndicator support is an extension, and it is not guaranteed to be
  /// listening the instant the app is. Clearing the cached status is what turns
  /// the next state change into another attempt instead of a no-op.
  Future<void> _tryPaint({bool force = false}) async {
    try {
      await _paint(force: force);
    } on Object catch (error) {
      _lastPainted = null;
      debugPrint('tray: $error');
    }
  }

  /// Redraws the icon, tooltip and menu, but only when something they show moved.
  ///
  /// The guard matters more than it looks: without it every traffic sample would
  /// rebuild the menu, and on Linux rebuilding an exported tray menu while it is
  /// open closes it under the user's cursor.
  Future<void> _paint({bool force = false}) async {
    final status = ProxyStatusForTray(
      connected: state.isConnected,
      busy: state.isBusy,
      hidden: _hidden,
      language: state.settings.language,
      mode: state.settings.proxyMode,
    );
    if (!force && status == _lastPainted) return;
    _lastPainted = status;

    final strings = _strings(status.language);

    await _host.paintTray(
      status: status,
      strings: strings,
      // The menu is on, which is the whole of what "reachable" means: it is the
      // one thing that can bring the window back. Recorded before icon/tooltip
      // updates because neither of those affects whether the user can get in.
      onMenuReady: () => _trayPainted = true,
      onTrayClick: () {
        if (_hasPointerEvents) _showWindow();
      },
      onToggleWindow: () => _hidden ? _showWindow() : _hideWindow(),
      onToggleConnection: () => state.toggleConnection(),
      onSelectMode: (mode) {
        // Ignored when it is already the current mode: applySettings reloads a
        // running tunnel, and dropping every live connection to arrive where
        // you already were is not what a click on a checked item asks for.
        if (mode != state.settings.proxyMode) {
          state.applySettings(state.settings.copyWith(proxyMode: mode));
        }
      },
      onQuit: () => quit(),
    );
  }

  // --- window events --------------------------------------------------------

  void onWindowClose() {
    if (_quitting) return;
    // Two conditions, and the second is not a formality. The setting says the
    // user wants the tunnel to outlive the window; [_reachableFromTray] says
    // there is an icon that can bring the window back. Without a tray, hiding
    // would leave a process the user can neither see nor reach — so the close
    // button falls back to meaning what it says.
    //
    // Quitting always goes through [quit] rather than straight to exit, so the
    // tunnel stops and the desktop's proxy settings are put back.
    if (state.settings.closeToTray && _reachableFromTray) {
      _hideWindow();
    } else {
      quit();
    }
  }

  /// Raises the window because a second launch asked for it.
  ///
  /// Wired to [SingleInstance.claim]. A user who cannot reach the tray will try
  /// to start the app again; that attempt arrives here instead of becoming a
  /// second process.
  void activate() => _showWindow();

  // The window can be shown and hidden by more than the tray: the taskbar, a
  // minimize button, a compositor shortcut, a second launch. Each of these
  // records what the window actually did and repaints the menu so its
  // show/hide item always offers the truthful verb.

  void onWindowMinimize() => _markHidden();

  void onWindowRestore() => _markVisible();

  void onWindowFocus() => _markVisible();

  void onWindowBlur() {
    if (_quitting) return;
    state.setWindowFocused(false);
  }

  void _markVisible() {
    if (_quitting) return;
    _hidden = false;
    state.setWindowVisible(true);
    state.setWindowFocused(true);
    _tryPaint();
  }

  void _markHidden() {
    if (_quitting) return;
    _hidden = true;
    state.setWindowFocused(false);
    state.setWindowVisible(false);
    _tryPaint();
  }

  /// Shows and focuses the window, leaving [_hidden] truthful either way.
  ///
  /// The flag is set after the call, not before: it decides whether the menu
  /// offers "show" or "hide", and a failed show that had already cleared it
  /// would leave the one item that can rescue the window labelled as if the
  /// window were already up.
  Future<void> _showWindow() async {
    try {
      await _host.showAndFocusWindow();
      _hidden = false;
      state.setWindowVisible(true);
      state.setWindowFocused(true);
    } on Object catch (error) {
      debugPrint('window show: $error');
    }
    await _tryPaint();
  }

  /// Hides the window, and only claims to have done so if it worked.
  ///
  /// Same reasoning as [_showWindow] in reverse. A hide that throws while
  /// [_hidden] had already been set would leave a visible window whose tray menu
  /// says "Show window".
  Future<void> _hideWindow() async {
    try {
      await _host.hideWindow();
      _hidden = true;
      state.setWindowFocused(false);
      state.setWindowVisible(false);
    } on Object catch (error) {
      debugPrint('window hide: $error');
    }
    await _tryPaint();
  }

  /// Stops the tunnel, puts the desktop back, then exits.
  ///
  /// [AppState.shutdown] is awaited rather than fired: on the desktop it is what
  /// restores the proxy settings, and a process that exits first leaves the
  /// machine pointing at a port with nothing behind it.
  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await dispose();
      await state.shutdown();
    } finally {
      // Release the guard last. A replacement process must not enter while this
      // one is still stopping its core or restoring the desktop proxy.
      await SingleInstance.release();
      // Best effort, and deliberately last. Everything that matters has already
      // happened by this point — the engine is stopped and the desktop's proxy
      // settings are back — so a window that will not close is untidy rather
      // than harmful, and is not worth throwing out of the quit path over.
      try {
        await _host.destroyWindow();
      } on Object catch (error) {
        debugPrint('window destroy: $error');
      }
    }
  }
}

/// Native [DesktopHost] backed by `tray_manager` and `window_manager`
/// (`nativeapi` C++ core).
class _NativeDesktopHost implements DesktopHost {
  static wm.Window? _preStartWindow;
  static wm.ListenerId? _preStartCloseListenerId;

  wm.Window? _window;
  wm.ListenerId? _windowListenerId;
  wm.ListenerId? _discoveryListenerId;
  bool _windowAttached = false;
  bool _allowClose = false;

  VoidCallback? _onCloseRequested;
  VoidCallback? _onMinimize;
  VoidCallback? _onRestore;
  VoidCallback? _onFocus;
  VoidCallback? _onBlur;

  tray.TrayIcon? _trayIcon;
  wm.ListenerId? _trayListenerId;
  tray.Image? _trayImage;
  _OwnedMenu? _trayMenu;
  VoidCallback? _onTrayClick;

  static void installPreStartCloseGuard() {
    if (_preStartCloseListenerId != null) return;
    try {
      final window = wm.WindowManager.instance.getCurrent();
      if (window == null) return;
      _preStartWindow = window;
      _preStartCloseListenerId = window.addListener((event) {
        if (event is wm.WindowCloseRequestedEvent) {
          event.request.cancel();
        }
      });
    } on Object catch (error) {
      debugPrint('window ready: $error');
    }
  }

  static void _removePreStartCloseGuard() {
    final listenerId = _preStartCloseListenerId;
    final window = _preStartWindow;
    _preStartCloseListenerId = null;
    _preStartWindow = null;
    if (listenerId != null && window != null) {
      try {
        window.removeListener(listenerId);
      } on Object catch (_) {}
    }
  }

  @override
  void attachWindow({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimize,
    required VoidCallback onRestore,
    required VoidCallback onFocus,
    required VoidCallback onBlur,
  }) {
    _windowAttached = true;
    _allowClose = false;
    _onCloseRequested = onCloseRequested;
    _onMinimize = onMinimize;
    _onRestore = onRestore;
    _onFocus = onFocus;
    _onBlur = onBlur;

    if (!_bindCurrentWindow()) {
      _watchForWindow();
    }
  }

  bool _bindCurrentWindow([wm.Window? candidate]) {
    if (_windowListenerId != null) return true;
    try {
      final window =
          candidate ?? _preStartWindow ?? wm.WindowManager.instance.getCurrent();
      if (window == null) return false;
      _window = window;
      _windowListenerId = window.addListener(_onWindowEvent);
      // Install our real listener first so there is no gap where a close event
      // can slip through unhandled.
      _removePreStartCloseGuard();
      _stopWatchingForWindow();
      return true;
    } on Object catch (error) {
      debugPrint('window attach: $error');
      return false;
    }
  }

  void _watchForWindow() {
    if (_discoveryListenerId != null) return;
    try {
      _discoveryListenerId = wm.WindowManager.instance.addListener((event) {
        if (event is wm.WindowCreatedEvent || event is wm.WindowFocusedEvent) {
          final window = wm.WindowManager.instance.get(event.windowId) ??
              wm.WindowManager.instance.getCurrent();
          _bindCurrentWindow(window);
        }
      });
    } on Object catch (error) {
      debugPrint('window discovery: $error');
    }
  }

  void _stopWatchingForWindow() {
    final listenerId = _discoveryListenerId;
    _discoveryListenerId = null;
    if (listenerId != null) {
      try {
        wm.WindowManager.instance.removeListener(listenerId);
      } on Object catch (_) {}
    }
  }

  void _onWindowEvent(wm.WindowEvent event) {
    switch (event) {
      case wm.WindowCloseRequestedEvent(:final request):
        if (_allowClose) return;
        request.cancel();
        _onCloseRequested?.call();
      case wm.WindowMinimizedEvent():
        _onMinimize?.call();
      case wm.WindowRestoredEvent():
      case wm.WindowMaximizedEvent():
        // On Windows a minimized window that is maximized arrives directly via
        // WindowMaximizedEvent without a separate restore event.
        _onRestore?.call();
      case wm.WindowFocusedEvent():
        _onFocus?.call();
      case wm.WindowBlurredEvent():
        _onBlur?.call();
      default:
        break;
    }
  }

  @override
  void detachWindow() {
    _stopWatchingForWindow();
    final listenerId = _windowListenerId;
    _windowListenerId = null;
    if (listenerId != null) {
      try {
        _window?.removeListener(listenerId);
      } on Object catch (_) {}
    }
    _onCloseRequested = null;
    _onMinimize = null;
    _onRestore = null;
    _onFocus = null;
    _onBlur = null;
  }

  wm.Window? _resolveWindow() {
    if (_window != null) return _window;
    if (_bindCurrentWindow()) return _window;
    return null;
  }

  @override
  Future<void> showAndFocusWindow() async {
    final window = _resolveWindow();
    if (window == null) {
      throw StateError('No application window is available');
    }
    // A minimized window is "hidden" to the tray too, and show() alone does not
    // bring it back from the taskbar.
    if (window.isMinimized) window.restore();
    window.show();
    window.focus();
  }

  @override
  Future<void> hideWindow() async {
    final window = _resolveWindow();
    if (window == null) {
      throw StateError('No application window is available');
    }
    window.hide();
  }

  @override
  Future<void> destroyWindow() async {
    _allowClose = true;
    final window = _window ?? _preStartWindow;
    _removePreStartCloseGuard();
    detachWindow();
    final target = window ??
        (_windowAttached ? wm.WindowManager.instance.getCurrent() : null);
    target?.close();
    _window = null;
  }

  tray.TrayIcon _ensureTrayIcon() {
    var icon = _trayIcon;
    if (icon == null) {
      icon = tray.TrayIcon.create();
      if (icon == null) {
        throw StateError('Unable to create the tray icon');
      }
      _trayIcon = icon;
      _trayListenerId = icon.addListener((event) {
        if (event is tray.TrayIconClickedEvent) {
          _onTrayClick?.call();
        }
      });
    }
    return icon;
  }

  @override
  Future<void> paintTray({
    required ProxyStatusForTray status,
    required L10n strings,
    required VoidCallback onMenuReady,
    required VoidCallback onTrayClick,
    required VoidCallback onToggleWindow,
    required VoidCallback onToggleConnection,
    required ValueChanged<ProxyMode> onSelectMode,
    required VoidCallback onQuit,
  }) async {
    _onTrayClick = onTrayClick;
    final trayIcon = _ensureTrayIcon();

    final ownedMenu = _OwnedMenu.build(
      status: status,
      strings: strings,
      onToggleWindow: onToggleWindow,
      onToggleConnection: onToggleConnection,
      onSelectMode: onSelectMode,
      onQuit: onQuit,
    );

    // The menu goes on first, and nothing optional is allowed to run before it.
    // On Linux it is the only way to reach the application at all; setting the
    // context-menu trigger is also what exports the menu over StatusNotifierItem
    // on Linux and binds right-click on Windows/macOS.
    trayIcon.setContextMenu(ownedMenu.root);
    trayIcon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
    trayIcon.setVisible(true);

    // Defer disposal of the previous menu: a menu click handler can trigger a
    // repaint while still inside the clicked native item's callback.
    _disposeMenuLater(_trayMenu);
    _trayMenu = ownedMenu;

    onMenuReady();

    final assetPath = status.connected
        ? 'assets/tray/tray_connected.png'
        : 'assets/tray/tray_disconnected.png';
    final image = tray.ImageAsset.fromAsset(assetPath);
    if (image == null) {
      throw ArgumentError.value(assetPath, 'assetPath', 'Unable to load icon');
    }
    trayIcon.icon = image;
    _trayImage?.dispose();
    _trayImage = image;

    // Best effort, and deliberately last. The status is already carried by the
    // icon's colour, so a tooltip failure must never trigger repeated rebuilds.
    try {
      trayIcon.setTooltip(
        status.connected
            ? strings.trayTooltipConnected
            : strings.trayTooltipDisconnected,
      );
    } on Object catch (error) {
      debugPrint('tray tooltip: $error');
    }
  }

  @override
  Future<void> disposeTray() async {
    _onTrayClick = null;
    final listenerId = _trayListenerId;
    _trayListenerId = null;
    if (listenerId != null) {
      _trayIcon?.removeListener(listenerId);
    }
    _disposeMenuLater(_trayMenu);
    _trayMenu = null;
    _trayImage?.dispose();
    _trayImage = null;
    _trayIcon?.dispose();
    _trayIcon = null;
  }

  void _disposeMenuLater(_OwnedMenu? menu) {
    if (menu != null) {
      Timer.run(menu.dispose);
    }
  }
}

/// Retains every native [tray.Menu] and [tray.MenuItem] handle attached to the
/// tray icon so GC cannot collect them prematurely, and disposes them cleanly
/// once replaced.
class _OwnedMenu {
  _OwnedMenu._(this.root, this._menus, this._items);

  final tray.Menu root;
  final List<tray.Menu> _menus;
  final List<(tray.MenuItem, wm.ListenerId?)> _items;

  static _OwnedMenu build({
    required ProxyStatusForTray status,
    required L10n strings,
    required VoidCallback onToggleWindow,
    required VoidCallback onToggleConnection,
    required ValueChanged<ProxyMode> onSelectMode,
    required VoidCallback onQuit,
  }) {
    final root = tray.Menu.create();
    if (root == null) {
      throw StateError('Unable to create the tray context menu');
    }
    final menus = <tray.Menu>[root];
    final items = <(tray.MenuItem, wm.ListenerId?)>[];

    tray.MenuItem createItem(
      String label,
      tray.MenuItemType type, {
      bool enabled = true,
      tray.MenuItemState? itemState,
      tray.Menu? submenu,
      VoidCallback? onClick,
    }) {
      final item = tray.MenuItem.createWithLabelAndType(label, type);
      if (item == null) {
        throw StateError('Unable to create tray menu item: $label');
      }
      item.isEnabled = enabled;
      if (itemState != null) {
        item.state = itemState;
      }
      if (submenu != null) {
        item.submenu = submenu;
      }
      wm.ListenerId? listenerId;
      if (onClick != null) {
        listenerId = item.addListener((event) {
          if (event is! tray.MenuItemClickedEvent) return;
          onClick();
          // Some desktop backends toggle a check item locally on click; keep
          // the native check state aligned with the painted status until the
          // next repaint (e.g. clicking the already-selected proxy mode).
          if (itemState != null) {
            item.state = itemState;
          }
        });
      }
      items.add((item, listenerId));
      return item;
    }

    // First, and deliberately: on Linux there is no click event to open the
    // window with, so this item is the whole entry point.
    root.addItem(
      createItem(
        status.hidden ? strings.trayShowWindow : strings.trayHideWindow,
        tray.MenuItemType.normal,
        onClick: onToggleWindow,
      ),
    );
    root.addSeparator();
    root.addItem(
      createItem(
        status.connected ? strings.actionDisconnect : strings.actionConnect,
        tray.MenuItemType.normal,
        // A start or stop already in flight; offering it again would queue a
        // second one against the same engine.
        enabled: !status.busy,
        onClick: onToggleConnection,
      ),
    );
    root.addSeparator();

    // Proxy mode as a checked submenu. Switching reloads the tunnel, which is
    // why the submenu and its entries are disabled mid-start or mid-stop.
    final modeSubmenu = tray.Menu.create();
    if (modeSubmenu == null) {
      for (final (item, listenerId) in items) {
        if (listenerId != null) item.removeListener(listenerId);
        item.dispose();
      }
      root.dispose();
      throw StateError('Unable to create the proxy mode submenu');
    }
    menus.add(modeSubmenu);
    for (final mode in ProxyMode.values) {
      modeSubmenu.addItem(
        createItem(
          switch (mode) {
            ProxyMode.tun => strings.settingsProxyModeTun,
            ProxyMode.systemProxy => strings.settingsProxyModeSystemProxy,
          },
          tray.MenuItemType.checkbox,
          enabled: !status.busy,
          itemState: status.mode == mode
              ? tray.MenuItemState.checked
              : tray.MenuItemState.unchecked,
          onClick: () => onSelectMode(mode),
        ),
      );
    }
    root.addItem(
      createItem(
        strings.settingsProxyMode,
        tray.MenuItemType.submenu,
        enabled: !status.busy,
        submenu: modeSubmenu,
      ),
    );
    root.addSeparator();
    root.addItem(
      createItem(
        strings.trayQuit,
        tray.MenuItemType.normal,
        onClick: onQuit,
      ),
    );

    return _OwnedMenu._(root, menus, items);
  }

  void dispose() {
    for (final (item, listenerId) in _items) {
      if (listenerId != null) {
        item.removeListener(listenerId);
      }
      item.dispose();
    }
    _items.clear();
    for (final menu in _menus) {
      menu.dispose();
    }
    _menus.clear();
  }
}

/// The slice of app state the tray actually draws.
///
/// Exists so [DesktopShell] can tell a change that matters from the once-a-second
/// traffic notification that does not.
@immutable
class ProxyStatusForTray {
  const ProxyStatusForTray({
    required this.connected,
    required this.busy,
    required this.hidden,
    required this.language,
    this.mode = ProxyMode.systemProxy,
  });

  final bool connected;
  final bool busy;
  final bool hidden;
  final AppLanguage language;

  /// Which proxy mode is checked in the menu.
  final ProxyMode mode;

  @override
  bool operator ==(Object other) =>
      other is ProxyStatusForTray &&
      other.connected == connected &&
      other.busy == busy &&
      other.hidden == hidden &&
      other.language == language &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(connected, busy, hidden, language, mode);
}

/// Localised strings for the menu, resolved without a BuildContext.
///
/// [AppLanguage.system] follows the platform, matching what MaterialApp does
/// with a null locale — so the menu and the window agree on the language.
L10n _strings(AppLanguage language) {
  final tag = language.code ?? Platform.localeName.split(RegExp('[_.]')).first;
  return lookupL10n(
    L10n.supportedLocales.any((locale) => locale.languageCode == tag)
        ? Locale(tag)
        : const Locale('en'),
  );
}
