/// Full-bleed spatial navigation shell: persistent 3D geodesic routing globe,
/// floating rounded sheets, and floating capsule navigation dock.
library;

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/app_settings.dart';
import '../models/node.dart';
import '../models/proxy_state.dart';
import '../state/app_state.dart';
import 'components.dart';
import 'home_page.dart';
import 'logs_page.dart';
import 'nodes_page.dart';
import 'notice_text.dart';
import 'rules_page.dart';
import 'settings_page.dart';
import 'spatial_globe.dart';
import 'theme.dart';

/// Navigation destinations, shared by both layouts.
enum AppTab {
  home(Icons.waves_rounded, Icons.waves_rounded),
  nodes(Icons.hub_outlined, Icons.hub_rounded),
  rules(Icons.alt_route_outlined, Icons.alt_route_rounded),
  logs(Icons.receipt_long_outlined, Icons.receipt_long_rounded),
  settings(Icons.settings_outlined, Icons.settings_rounded);

  const AppTab(this.icon, this.selectedIcon);

  final IconData icon;
  final IconData selectedIcon;

  String label(L10n l10n) => switch (this) {
        AppTab.home => l10n.navHome,
        AppTab.nodes => l10n.navNodes,
        AppTab.rules => l10n.navRules,
        AppTab.logs => l10n.navLogs,
        AppTab.settings => l10n.navSettings,
      };

  String railLabel(L10n l10n) =>
      this == AppTab.home ? l10n.railOverview : label(l10n);
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.state});

  final AppState state;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  var _tab = AppTab.home;
  String? _previewNodeId;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted || _tab == AppTab.home) return false;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    _goToTab(AppTab.home);
    return true;
  }

  /// Surfaces one-shot notices from [AppState] as localized snackbars.
  void _onStateChanged() {
    final notice = widget.state.takeNotice();
    if (notice == null || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final palette = context.palette;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            noticeText(L10n.of(context), notice),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          backgroundColor: notice.isError
              ? Color.alphaBlend(
                  palette.danger.withValues(alpha: .18),
                  palette.surface3,
                )
              : null,
        ),
      );
  }

  void _goToTab(AppTab tab) {
    if (_tab == tab && _previewNodeId == null) return;
    setState(() {
      _tab = tab;
      _previewNodeId = null;
    });
  }

  void _setPreviewNode(String? nodeId) {
    if (_previewNodeId == nodeId || !mounted) return;
    setState(() => _previewNodeId = nodeId);
  }

  void _toggleTheme() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    widget.state.applySettings(
      widget.state.settings.copyWith(
        themeMode: dark ? AppThemeMode.light : AppThemeMode.dark,
      ),
    );
  }

  Widget _buildSheetPage(BuildContext context) {
    return switch (_tab) {
      AppTab.home => const SizedBox.shrink(),
      AppTab.nodes => NodesPage(
          state: widget.state,
          onClose: () => _goToTab(AppTab.home),
          onHoverNode: _setPreviewNode,
        ),
      AppTab.rules => RulesPage(
          state: widget.state,
          onClose: () => _goToTab(AppTab.home),
          onHoverNode: _setPreviewNode,
        ),
      AppTab.logs => LogsPage(
          state: widget.state,
          onClose: () => _goToTab(AppTab.home),
        ),
      AppTab.settings => SettingsPage(
          state: widget.state,
          onOpenLogs: () => _goToTab(AppTab.logs),
          onClose: () => _goToTab(AppTab.home),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        if (_tab != AppTab.home)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _goToTab(AppTab.home),
      },
      child: Focus(
        autofocus: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final desktop = constraints.maxWidth >= 840;
            final sheetOpen = _tab != AppTab.home;
            final sheetWidth = (constraints.maxWidth * 0.55).clamp(420.0, 660.0);

            final globeLayer = Positioned.fill(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  widget.state,
                  widget.state.trafficChanges,
                ]),
                builder: (context, child) => ConsoleBackground(
                  // The SpatialGlobe child already animates live traffic beats;
                  // keeping the backdrop static avoids a second full-screen
                  // 60 FPS gradient repaint underneath frosted surfaces.
                  animate: false,
                  showSignals: widget.state.isConnected,
                  downlink: widget.state.downlinkHistory,
                  uplink: widget.state.uplinkHistory,
                  accent: palette.violetSoft,
                  child: child!,
                ),
                child: SpatialGlobe(
                  state: widget.state,
                  sheetOpen: sheetOpen,
                  isMobile: !desktop,
                  previewNodeId: _previewNodeId,
                  onSelectNode: (node) => widget.state.selectNode(node),
                ),
              ),
            );

            // On desktop, the Home HUD remains visible on the left when a
            // floating right sheet opens so the globe and active exit stay
            // linked in one unbroken spatial frame.
            final showHomeHud = !sheetOpen || desktop;

            final homeLayer = Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: HomePage(
                  state: widget.state,
                  onOpenNodes: () => _goToTab(AppTab.nodes),
                  compactLeft: desktop && sheetOpen,
                  previewNodeId: _previewNodeId,
                ),
              ),
            );

            final sheetBody = _TabTransition(
              tab: _tab,
              child: _buildSheetPage(context),
            );

            final Widget? floatingSheet;
            if (!sheetOpen) {
              floatingSheet = null;
            } else if (desktop) {
              floatingSheet = Positioned(
                top: 12,
                right: 12,
                bottom: 12,
                width: sheetWidth,
                child: _FloatingSheetFrame(
                  radius: BorderRadius.circular(20),
                  dark: dark,
                  child: sheetBody,
                ),
              );
            } else {
              final topPad = MediaQuery.paddingOf(context).top;
              final topInset =
                  topPad + (constraints.maxHeight * 0.07).clamp(44.0, 74.0);
              floatingSheet = Positioned(
                top: topInset,
                left: 0,
                right: 0,
                bottom: 0,
                child: _FloatingSheetFrame(
                  radius: const BorderRadius.vertical(top: Radius.circular(24)),
                  dark: dark,
                  showHandle: true,
                  child: sheetBody,
                ),
              );
            }

            if (desktop) {
              return Scaffold(
                backgroundColor: palette.bg,
                body: Stack(
                  children: [
                    globeLayer,
                    if (showHomeHud) homeLayer,
                    if (sheetOpen && _previewNodeId != null)
                      Positioned(
                        left: 28,
                        bottom: 72,
                        child: _PreviewRouteTag(
                          state: widget.state,
                          nodeId: _previewNodeId!,
                        ),
                      ),
                    ?floatingSheet,
                    Positioned(
                      left: 24,
                      right: sheetOpen ? sheetWidth + 24 : 24,
                      bottom: 18,
                      child: _DesktopBottomDock(
                        state: widget.state,
                        selected: _tab,
                        sheetOpen: sheetOpen,
                        onSelected: _goToTab,
                        onToggleTheme: _toggleTheme,
                      ),
                    ),
                  ],
                ),
              );
            }

            return Scaffold(
              backgroundColor: palette.bg,
              body: Stack(
                children: [
                  globeLayer,
                  if (showHomeHud) homeLayer,
                  if (sheetOpen)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: SafeArea(
                        bottom: false,
                        child: _MobileCompactTopStatus(state: widget.state),
                      ),
                    ),
                  ?floatingSheet,
                ],
              ),
              bottomNavigationBar: _MobileNavBar(
                key: const Key('mobile-nav'),
                selected: _tab,
                onSelected: _goToTab,
                labelOf: (tab) => tab.label(l10n),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Frosted floating rounded sheet surface hosting secondary pages.
class _FloatingSheetFrame extends StatelessWidget {
  const _FloatingSheetFrame({
    required this.radius,
    required this.dark,
    required this.child,
    this.showHandle = false,
  });

  final BorderRadius radius;
  final bool dark;
  final Widget child;
  final bool showHandle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .48 : .13),
            blurRadius: dark ? 44 : 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface.withValues(alpha: dark ? .90 : .93),
              borderRadius: radius,
              border: Border.all(color: palette.borderStrong),
            ),
            child: Column(
              children: [
                if (showHandle)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 2),
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.borderStrong,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact top status bar shown above the 3D globe on mobile when a sheet is up.
class _MobileCompactTopStatus extends StatelessWidget {
  const _MobileCompactTopStatus({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = L10n.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final connected = state.isConnected;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final accent = connected ? palette.violetSoft : palette.faint;
        final selectedNode = state.selectedNode;
        final geo = selectedNode != null ? geoForNode(selectedNode) : null;
        final badge = state.isAutoSelected
            ? 'AUTO'
            : (geo?.iata ?? selectedNode?.protocol.label ?? 'FERRY');
        final latency = selectedNode?.latencyMs;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: palette.surface.withValues(alpha: dark ? .82 : .88),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: palette.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    connected ? l10n.stageConnected : l10n.stageDisconnected,
                    style: monoStyle(
                      size: 11,
                      weight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      latency != null && latency >= 0
                          ? '$badge · ${latency}ms'
                          : badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(
                        size: 11,
                        weight: FontWeight.w600,
                        color: palette.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Live preview route badge above the desktop nav dock while hovering a node.
class _PreviewRouteTag extends StatelessWidget {
  const _PreviewRouteTag({required this.state, required this.nodeId});

  final AppState state;
  final String nodeId;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    ProxyNode? target;
    for (final n in state.nodes) {
      if (n.id == nodeId) {
        target = n;
        break;
      }
    }
    if (target == null) return const SizedBox.shrink();
    final geo = geoForNode(target);
    final lat = target.latencyMs;
    final latStr = lat != null && lat >= 0 ? ' · ${lat}MS' : '';
    final label = 'PREVIEW · ${geo?.iata ?? target.name}$latStr';
    return IgnorePointer(
      child: Text(
        label,
        style: monoStyle(
          size: 10,
          weight: FontWeight.w600,
          color: palette.violetSoft,
        ),
      ),
    );
  }
}

/// Desktop bottom floating capsule navigation dock + compact utility pill.
class _DesktopBottomDock extends StatelessWidget {
  const _DesktopBottomDock({
    required this.state,
    required this.selected,
    required this.sheetOpen,
    required this.onSelected,
    required this.onToggleTheme,
  });

  final AppState state;
  final AppTab selected;
  final bool sheetOpen;
  final ValueChanged<AppTab> onSelected;
  final VoidCallback onToggleTheme;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = L10n.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    final navPill = ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: palette.surface.withValues(alpha: dark ? .86 : .90),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.borderStrong),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? .36 : .10),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final tab in AppTab.values)
                _DockTabButton(
                  tab: tab,
                  active: tab == selected,
                  compact: sheetOpen,
                  label: tab.railLabel(l10n),
                  onTap: () => onSelected(tab),
                ),
            ],
          ),
        ),
      ),
    );

    final utilityPill = ListenableBuilder(
      listenable: state,
      builder: (context, _) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: palette.surface.withValues(alpha: dark ? .84 : .88),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _DockIconAction(
                  tooltip: l10n.actionTestLatency,
                  onTap: state.nodes.isEmpty || state.isTestingLatency
                      ? null
                      : state.testLatency,
                  child: state.isTestingLatency
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: palette.violetSoft,
                          ),
                        )
                      : Icon(Icons.speed_outlined,
                          size: 16, color: palette.muted),
                ),
                _DockIconAction(
                  tooltip: l10n.settingsTheme,
                  onTap: onToggleTheme,
                  child: Icon(
                    dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                    size: 16,
                    color: palette.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (sheetOpen) {
      return Wrap(
        spacing: Gap.sm,
        runSpacing: Gap.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: navPill,
          ),
          utilityPill,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: _LiveStreamFooter(state: state),
          ),
        ),
        navPill,
        Expanded(
          child: Align(
            alignment: Alignment.bottomRight,
            child: utilityPill,
          ),
        ),
      ],
    );
  }
}

class _DockTabButton extends StatelessWidget {
  const _DockTabButton({
    required this.tab,
    required this.active,
    required this.compact,
    required this.label,
    required this.onTap,
  });

  final AppTab tab;
  final bool active;
  final bool compact;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        hoverColor: palette.text.withValues(alpha: .05),
        child: AnimatedContainer(
          duration: motionOf(context, Motion.fast),
          curve: Motion.curve,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 14,
            vertical: compact ? 7 : 9,
          ),
          decoration: BoxDecoration(
            color: active
                ? palette.text.withValues(alpha: .10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active) ...[
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: palette.violetSoft,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Icon(
                active ? tab.selectedIcon : tab.icon,
                size: 15,
                color: active ? palette.text : palette.muted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? palette.text : palette.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockIconAction extends StatelessWidget {
  const _DockIconAction({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Raw monospace active-connections stream tucked at bottom-left on Home.
class _LiveStreamFooter extends StatelessWidget {
  const _LiveStreamFooter({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: state.trafficChanges,
      builder: (context, _) {
        final conns = state.traffic.connectionList;
        if (!state.isConnected || conns.isEmpty) {
          return const SizedBox.shrink();
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 290),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final c in conns.take(3))
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 42,
                        child: Text(
                          switch (c.route) {
                            ConnectionRoute.proxy => 'PRX',
                            ConnectionRoute.direct => 'DIR',
                            ConnectionRoute.reject => 'BLK',
                          },
                          style: monoStyle(
                            size: 10,
                            weight: FontWeight.w600,
                            color: switch (c.route) {
                              ConnectionRoute.proxy => palette.violetSoft,
                              ConnectionRoute.direct => palette.mint,
                              ConnectionRoute.reject => palette.danger,
                            },
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          c.host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle(size: 11, color: palette.muted),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatBytes(c.bytes),
                        style: monoStyle(size: 10, color: palette.faint),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Fade-through between sheet tabs so text never doubles up during transition.
class _TabTransition extends StatelessWidget {
  const _TabTransition({required this.tab, required this.child});

  final AppTab tab;
  final Widget child;

  static const _outEnd = .4;

  @override
  Widget build(BuildContext context) {
    final duration = motionOf(context, Motion.fast * 1.4);
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: duration,
      switchInCurve: const Interval(_outEnd, 1, curve: Curves.easeOut),
      switchOutCurve: const Interval(1 - _outEnd, 1, curve: Curves.easeIn),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: KeyedSubtree(key: ValueKey(tab), child: child),
    );
  }
}

/// Mobile bottom navigation bar with signal-orange pill active indicator.
class _MobileNavBar extends StatelessWidget {
  const _MobileNavBar({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.labelOf,
  });

  final AppTab selected;
  final ValueChanged<AppTab> onSelected;
  final String Function(AppTab tab) labelOf;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              for (final tab in AppTab.values)
                Expanded(
                  child: _MobileNavItem(
                    icon: tab == selected ? tab.selectedIcon : tab.icon,
                    label: labelOf(tab),
                    active: tab == selected,
                    onTap: () => onSelected(tab),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileNavItem extends StatelessWidget {
  const _MobileNavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = active ? palette.violetSoft : palette.muted;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        highlightColor: Colors.transparent,
        splashColor: palette.text.withValues(alpha: .06),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: motionOf(context, Motion.normal),
              curve: Motion.curve,
              width: 46,
              height: 28,
              decoration: BoxDecoration(
                color: active
                    ? palette.violetSoft.withValues(alpha: .14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 21, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                color: active ? palette.violetSoft : palette.muted,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
