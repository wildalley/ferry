/// Spatial home overlay: open typographic telemetry, tactile connect pill,
/// inline routing mode switcher, and onboarding floating over the 3D globe.
library;

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../models/app_settings.dart';
import '../models/proxy_state.dart';
import '../state/app_state.dart';
import 'brand.dart';
import 'clock.dart';
import 'import_sheet.dart';
import 'notice_text.dart';
import 'qr_import.dart';
import 'theme.dart';
import 'update_prompt.dart';
import 'widgets.dart';

/// Below this the page switches to the compact mobile spatial layout, matching
/// [AppShell]'s desktop breakpoint.
const _phoneWidth = 840.0;

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.state,
    required this.onOpenNodes,
    this.compactLeft = false,
    this.previewNodeId,
  });

  final AppState state;
  final VoidCallback onOpenNodes;

  /// True on desktop when a floating right sheet is open, shrinking the
  /// top-left lockup so it stays clear of the panned-left 3D globe.
  final bool compactLeft;
  final String? previewNodeId;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Timer? _ticker;
  final _clock = _Ticker();

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticker?.cancel();
    _ticker = null;
    if (TickerMode.valuesOf(context).enabled) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && widget.state.isConnected) _clock.notify();
      });
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _ticker?.cancel();
    _clock.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted || widget.state.lastChange != StateChange.general) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < _phoneWidth;
        if (state.nodes.isEmpty) {
          return Align(
            alignment: Alignment.center,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                isMobile ? 18 : 28,
                isMobile ? 18 : 28,
                isMobile ? 18 : 28,
                isMobile ? 24 : 96,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UpdateBanner(state: state),
                    _Onboarding(state: state),
                  ],
                ),
              ),
            ),
          );
        }

        return _SpatialHomeHud(
          state: state,
          clock: _clock,
          isMobile: isMobile,
          compactLeft: widget.compactLeft,
          onOpenNodes: widget.onOpenNodes,
        );
      },
    );
  }
}

/// Open-canvas spatial HUD overlaid directly over the full-bleed 3D globe.
///
/// The center stays pointer-transparent so dragging and tapping the 3D globe
/// works effortlessly on both desktop and mobile.
class _SpatialHomeHud extends StatelessWidget {
  const _SpatialHomeHud({
    required this.state,
    required this.clock,
    required this.isMobile,
    required this.compactLeft,
    required this.onOpenNodes,
  });

  final AppState state;
  final Listenable clock;
  final bool isMobile;
  final bool compactLeft;
  final VoidCallback onOpenNodes;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final proxy = state.proxyState;
    final connected = proxy.isConnected;
    final accent = _stageAccent(palette, proxy.stage);
    final node = state.selectedNode;
    final region = node?.regionCode;

    final statusLine = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: connected ? palette.violetSoft : accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _stageLabel(l10n, proxy.stage),
              style: monoStyle(
                size: 11,
                weight: FontWeight.w600,
                color: connected ? palette.violetSoft : accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        ListenableBuilder(
          listenable: clock,
          builder: (context, _) => Text(
            _stageDetail(l10n, state),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );

    final exitLockup = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpenNodes,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _exitName(l10n, state),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .headlineLarge
                          ?.copyWith(
                            fontFamily: AppFonts.body,
                            fontFamilyFallback: AppFonts.cjkFallback,
                            fontSize: compactLeft
                                ? 24
                                : (isMobile ? 28 : 40),
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1.0,
                            height: 1.05,
                          ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.arrow_outward_rounded,
                    size: compactLeft ? 18 : 22,
                    color: palette.faint,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (region != null)
                    RegionFlag(
                      code: region,
                      size: 16,
                      fallbackStyle: monoStyle(
                        size: 11,
                        color: palette.muted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  if (state.isAutoSelected)
                    Text(
                      'URL-TEST',
                      style: monoStyle(
                        size: 11,
                        weight: FontWeight.w600,
                        color: palette.violetSoft,
                      ),
                    )
                  else if (node != null) ...[
                    Text(
                      node.protocol.label,
                      style: monoStyle(size: 11, color: palette.muted),
                    ),
                    Text('·', style: monoStyle(size: 11, color: palette.faint)),
                    Text(
                      _latencyText(l10n, node.latencyMs),
                      style: monoStyle(
                        size: 11,
                        weight: FontWeight.w600,
                        color: latencyColor(palette, node.latencyMs),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final controlsRow = Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _SpatialConnectPill(
          state: state,
          onOpenNodes: onOpenNodes,
          compact: compactLeft,
        ),
        _InlineRoutingPills(
          selected: state.settings.routingMode,
          onChanged: (mode) => state.applySettings(
            state.settings.copyWith(routingMode: mode),
          ),
        ),
      ],
    );

    final topLeft = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compactLeft ? 340 : 440),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          statusLine,
          SizedBox(height: compactLeft ? 8 : 12),
          exitLockup,
          SizedBox(height: compactLeft ? 10 : 14),
          controlsRow,
          if (!compactLeft && state.showUpdatePrompt) ...[
            const SizedBox(height: 12),
            UpdateBanner(state: state),
          ],
        ],
      ),
    );

    final topRight = !isMobile && !compactLeft
        ? _DesktopLiveReadout(state: state)
        : (isMobile
            ? IconButton(
                onPressed: state.nodes.isEmpty || state.isTestingLatency
                    ? null
                    : state.testLatency,
                tooltip: l10n.actionTestLatency,
                icon: state.isTestingLatency
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.violetSoft,
                        ),
                      )
                    : Icon(Icons.speed_outlined,
                        size: 20, color: palette.muted),
              )
            : null);

    final mobileFooter = isMobile
        ? Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surface.withValues(alpha: dark ? .82 : .88),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: palette.border),
                  ),
                  child: _OnTraffic(
                    state: state,
                    builder: (_) => Row(
                      children: [
                        Expanded(
                          child: _CompactRateReadout(
                            key: const Key('home-download-rate'),
                            icon: Icons.south_rounded,
                            color: palette.violetSoft,
                            rate: state.traffic.downlink,
                            connected: connected,
                          ),
                        ),
                        Expanded(
                          child: _CompactRateReadout(
                            icon: Icons.north_rounded,
                            color: palette.muted,
                            rate: state.traffic.uplink,
                            connected: connected,
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              connected
                                  ? formatBytes(state.traffic.downlinkTotal)
                                  : '—',
                              style: monoStyle(
                                size: 10.5,
                                weight: FontWeight.w600,
                                color: palette.muted,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${state.traffic.connections} ${l10n.homeConnections}',
                              style: monoStyle(
                                size: 10.5,
                                color: palette.faint,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        : null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isMobile ? 16 : 28,
        isMobile ? 12 : 24,
        isMobile ? 16 : 28,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Align(alignment: Alignment.topLeft, child: topLeft)),
              if (topRight != null) ...[
                const SizedBox(width: Gap.lg),
                topRight,
              ],
            ],
          ),
          // Transparent flexible spacer so drags & taps hit the 3D globe below.
          const Expanded(child: SizedBox.shrink()),
          ?mobileFooter,
        ],
      ),
    );
  }
}

/// Primary tactile connect/disconnect pill button.
///
/// Uses a flat [FilledButton] (`elevation: 0, shadowColor: Colors.transparent`)
/// so hover highlights remain crisp in both light and dark modes.
class _SpatialConnectPill extends StatelessWidget {
  const _SpatialConnectPill({
    required this.state,
    required this.onOpenNodes,
    required this.compact,
  });

  final AppState state;
  final VoidCallback onOpenNodes;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final connected = state.isConnected;
    final empty = state.nodes.isEmpty;
    final busy = state.isBusy;

    final label = switch (true) {
      _ when empty => l10n.homeAddNodes,
      _ when connected => l10n.actionDisconnect,
      _ => l10n.actionConnect,
    };

    return Semantics(
      toggled: connected,
      child: FilledButton(
        onPressed:
            busy ? null : (empty ? onOpenNodes : state.toggleConnection),
        style: FilledButton.styleFrom(
          backgroundColor: connected ? palette.violet : palette.text,
          disabledBackgroundColor: connected ? palette.violet : palette.text,
          foregroundColor: connected ? Colors.white : palette.bg,
          disabledForegroundColor: connected ? Colors.white : palette.bg,
          elevation: 0,
          shadowColor: Colors.transparent,
          minimumSize: Size(0, compact ? 38 : 44),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 16 : 20,
            vertical: compact ? 8 : 10,
          ),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontFamily: AppFonts.body,
            fontFamilyFallback: AppFonts.cjkFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: connected ? Colors.white : palette.bg,
                ),
              )
            else
              Icon(
                empty ? Icons.add_rounded : Icons.power_settings_new_rounded,
                size: 16,
              ),
            const SizedBox(width: 8),
            Text(label, maxLines: 1, softWrap: false),
          ],
        ),
      ),
    );
  }
}

/// Inline rounded pill track for switching Rule / Global / Direct from Home.
class _InlineRoutingPills extends StatelessWidget {
  const _InlineRoutingPills({
    required this.selected,
    required this.onChanged,
  });

  final RoutingMode selected;
  final ValueChanged<RoutingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const order = [RoutingMode.rule, RoutingMode.global, RoutingMode.direct];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: dark ? .82 : .88),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in order)
            _RoutingChip(
              label: switch (mode) {
                RoutingMode.rule => l10n.rulesModeRule,
                RoutingMode.global => l10n.rulesModeGlobal,
                RoutingMode.direct => l10n.rulesModeDirect,
              },
              active: mode == selected,
              onTap: () => onChanged(mode),
            ),
        ],
      ),
    );
  }
}

class _RoutingChip extends StatelessWidget {
  const _RoutingChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: AnimatedContainer(
          duration: motionOf(context, Motion.fast),
          curve: Motion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? palette.text.withValues(alpha: .11)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? palette.text : palette.muted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Top-right open-canvas live throughput telemetry on desktop Home.
class _DesktopLiveReadout extends StatelessWidget {
  const _DesktopLiveReadout({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;

    return _OnTraffic(
      state: state,
      builder: (_) {
        final connected = state.isConnected;
        final traffic = state.traffic;
        final exitIp = state.exitAddress?.ip;

        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 270),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _OpenRateColumn(
                    key: const Key('home-download-rate'),
                    label: l10n.homeDownload,
                    icon: Icons.south_rounded,
                    color: palette.violetSoft,
                    rate: traffic.downlink,
                    connected: connected,
                  ),
                  const SizedBox(width: 22),
                  _OpenRateColumn(
                    label: l10n.homeUpload,
                    icon: Icons.north_rounded,
                    color: palette.muted,
                    rate: traffic.uplink,
                    connected: connected,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: 220,
                child: Sparkline(
                  values: state.downlinkHistory,
                  color: connected ? palette.violetSoft : palette.faint,
                  height: 30,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 2,
                alignment: WrapAlignment.end,
                children: [
                  Text(
                    formatBytes(traffic.downlinkTotal),
                    style: monoStyle(size: 10.5, color: palette.muted),
                  ),
                  Text('·', style: monoStyle(size: 10.5, color: palette.faint)),
                  Text(
                    '${traffic.connections} ${l10n.homeConnections}',
                    style: monoStyle(size: 10.5, color: palette.muted),
                  ),
                  if (connected) ...[
                    Text('·',
                        style: monoStyle(size: 10.5, color: palette.faint)),
                    Text(
                      formatBytes(traffic.memory),
                      style: monoStyle(size: 10.5, color: palette.faint),
                    ),
                  ],
                  if (connected && exitIp != null) ...[
                    Text('·',
                        style: monoStyle(size: 10.5, color: palette.faint)),
                    Text(
                      exitIp,
                      style: monoStyle(size: 10.5, color: palette.faint),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OpenRateColumn extends StatelessWidget {
  const _OpenRateColumn({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.rate,
    required this.connected,
  });

  final String label;
  final IconData icon;
  final Color color;
  final int rate;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final parts = connected ? formatRate(rate).split(' ') : const ['—', ''];
    final unit = parts.length > 1 ? parts.last : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: connected ? color : palette.faint),
            const SizedBox(width: 4),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            AnimatedCount(
              key: ValueKey(connected ? unit : 'unavailable'),
              value: rate,
              format: (value) =>
                  connected ? formatRate(value).split(' ').first : '—',
              style: monoStyle(
                size: 30,
                weight: FontWeight.w400,
                color: connected ? palette.text : palette.faint,
              ),
            ),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 4),
              Text(
                unit,
                style: monoStyle(size: 11, color: palette.muted),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _CompactRateReadout extends StatelessWidget {
  const _CompactRateReadout({
    super.key,
    required this.icon,
    required this.color,
    required this.rate,
    required this.connected,
  });

  final IconData icon;
  final Color color;
  final int rate;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 12, color: connected ? color : palette.faint),
        const SizedBox(width: 4),
        Flexible(
          child: AnimatedCount(
            key: ValueKey(connected ? 'live' : 'unavailable'),
            value: rate,
            format: (value) => connected ? formatRate(value) : '—',
            style: monoStyle(
              size: 14,
              weight: FontWeight.w600,
              color: connected ? palette.text : palette.faint,
            ),
          ),
        ),
      ],
    );
  }
}

/// The dashboard before there is anything to connect to: one frosted card over
/// the globe with the ways to add a subscription.
class _Onboarding extends StatelessWidget {
  const _Onboarding({required this.state});

  final AppState state;

  Future<void> _fromQr(BuildContext context, Future<String?> scan) async {
    final text = await scan;
    if (text != null && context.mounted) {
      await showImportSheet(context, state, initialText: text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    return Panel(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandLogo(size: 44),
          const SizedBox(height: Gap.lg),
          Text(
            l10n.homeOnboardingTitle,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: Gap.sm),
          Text(
            l10n.homeOnboardingBody,
            style: TextStyle(color: palette.muted, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: Gap.xl),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => showImportSheet(context, state),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(l10n.homeAddNodes),
            ),
          ),
          const SizedBox(height: Gap.sm),
          Row(
            children: [
              if (cameraScanSupported) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        _fromQr(context, scanQrWithCamera(context)),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46)),
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                    label: Text(l10n.qrScan),
                  ),
                ),
                const SizedBox(width: Gap.sm),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _fromQr(context, pickQrImage(context)),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text(l10n.qrFromImage),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- shared bits

class _Ticker extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _OnTraffic extends StatelessWidget {
  const _OnTraffic({required this.state, required this.builder});

  final AppState state;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state.trafficChanges,
        builder: (context, _) => builder(context),
      );
}

Color _stageAccent(AppPalette palette, ProxyStage stage) => switch (stage) {
      ProxyStage.connected => palette.mint,
      ProxyStage.error => palette.danger,
      _ => palette.muted,
    };

String _stageLabel(L10n l10n, ProxyStage stage) => switch (stage) {
      ProxyStage.connected => l10n.stageConnected,
      ProxyStage.starting => l10n.stageConnecting,
      ProxyStage.stopping => l10n.stageDisconnecting,
      ProxyStage.requestingPermission => l10n.stageAwaitingPermission,
      ProxyStage.error => l10n.stageFailed,
      ProxyStage.disconnected => l10n.stageDisconnected,
    };

String? _coverageLabel(L10n l10n, ProxyCoverage? coverage) =>
    switch (coverage) {
      null => null,
      ProxyCoverage.tun => l10n.homeCoverageTun,
      ProxyCoverage.systemProxy => l10n.homeCoverageSystemProxy,
      ProxyCoverage.systemProxyUnavailable =>
        l10n.homeCoverageSystemProxyUnavailable,
      ProxyCoverage.localProxy => l10n.homeCoverageLocalProxy,
    };

String _stageDetail(L10n l10n, AppState state) {
  final proxy = state.proxyState;
  return switch (proxy.stage) {
    ProxyStage.connected => _connectedDetail(l10n, proxy),
    ProxyStage.error => proxy.message == null
        ? l10n.homeCheckTheLogs
        : noticeText(l10n, AppState.noticeFor(proxy.message!)),
    _ => state.nodes.isEmpty ? l10n.homeNoNodesYet : l10n.homeReadyToConnect,
  };
}

String _connectedDetail(L10n l10n, ProxyState proxy) {
  final coverage = _coverageLabel(l10n, proxy.coverage);
  if (coverage == null) {
    return proxy.since == null
        ? l10n.homeProtected
        : l10n.homeProtectedFor(
            formatUptime(clockNow().difference(proxy.since!)));
  }
  final uptime = proxy.since == null
      ? null
      : formatUptime(clockNow().difference(proxy.since!));
  return [coverage, ?uptime].join(' · ');
}

String _latencyText(L10n l10n, int? latency) => switch (latency) {
      null => l10n.nodesUntested,
      < 0 => l10n.nodesUnreachable,
      final value => '$value ms',
    };

String _exitName(L10n l10n, AppState state) => state.isAutoSelected
    ? l10n.nodesAuto
    : state.selectedNode?.name ?? l10n.homeNoNodeSelected;
