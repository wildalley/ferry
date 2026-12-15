import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ferry/l10n/app_localizations.dart';
import 'package:ferry/main.dart';
import 'package:ferry/models/app_settings.dart';
import 'package:ferry/models/proxy_state.dart';
import 'package:ferry/platform/desktop_shell.dart';
import 'package:ferry/ui/home_page.dart';
import 'package:ferry/ui/logs_page.dart';

import 'widget_test.dart' show buildState, node;

class _FakeDesktopHost implements DesktopHost {
  final windowCalls = <String>[];
  var paintCount = 0;

  @override
  void attachWindow({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimize,
    required VoidCallback onRestore,
    required VoidCallback onFocus,
    required VoidCallback onBlur,
  }) {}

  @override
  void detachWindow() {}

  @override
  Future<void> showAndFocusWindow() async {
    windowCalls.addAll(['show', 'focus']);
  }

  @override
  Future<void> hideWindow() async {
    windowCalls.add('hide');
  }

  @override
  Future<void> destroyWindow() async {
    windowCalls.add('destroy');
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
    paintCount++;
    onMenuReady();
  }

  @override
  Future<void> disposeTray() async {}
}

class _CountingBinding extends AutomatedTestWidgetsFlutterBinding {
  var postFrameCallbacks = 0;

  @override
  void addPostFrameCallback(FrameCallback callback,
      {String debugLabel = 'callback'}) {
    postFrameCallbacks++;
    super.addPostFrameCallback(callback, debugLabel: debugLabel);
  }
}

void main() {
  final binding = _CountingBinding();

  testWidgets(
      'closing to the tray parks presentation and activation restores it',
      (tester) async {
    final host = _FakeDesktopHost();
    final harness = await buildState();
    addTearDown(harness.state.dispose);
    final shell = DesktopShell(harness.state, host: host);
    await shell.start();
    addTearDown(shell.dispose);
    await tester.pumpWidget(SingBoxApp(state: harness.state));
    await tester.pumpAndSettle();

    shell.onWindowClose();
    await tester.pumpAndSettle();
    expect(host.windowCalls, contains('hide'));
    expect(find.byType(HomePage), findsNothing);
    expect(harness.controller.didShutdown, isFalse);

    shell.activate();
    await tester.pumpAndSettle();
    expect(host.windowCalls, containsAllInOrder(['hide', 'show', 'focus']));
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('minimized dashboard stops ticking while counters keep updating',
      (tester) async {
    final harness = await buildState(nodes: [node('a', 'Tokyo')]);
    addTearDown(harness.state.dispose);
    final shell = DesktopShell(harness.state, host: _FakeDesktopHost());
    harness.controller.emit(const ProxyState(stage: ProxyStage.connected));
    await tester.pumpWidget(SingBoxApp(state: harness.state));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(HomePage));

    harness.controller.emitTraffic(const ProxyTraffic(downlink: 4096));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);

    shell.onWindowMinimize();
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);

    for (var i = 0; i < 1000; i++) {
      harness.controller.emitTraffic(ProxyTraffic(downlink: i));
      harness.controller.emitLog('background $i');
    }
    await tester.pump(Duration.zero);
    await tester.pumpAndSettle();
    expect(harness.state.traffic.downlink, 999);
    expect(harness.state.downlinkHistory, hasLength(60));
    expect(harness.state.logs, hasLength(500));
    expect(harness.controller.stopCount, 0);
    expect(tester.hasRunningAnimations, isFalse);

    // With no incoming data, even the uptime timer should stop requesting frames.
    await tester.pump(const Duration(seconds: 2));
    await tester.idle();
    expect(binding.hasScheduledFrame, isFalse);

    shell.onWindowRestore();
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(HomePage)), same(home));
    expect(harness.state.isConnected, isTrue);
  });

  testWidgets('lifecycle hiding also parks and restores presentation',
      (tester) async {
    final harness = await buildState();
    addTearDown(harness.state.dispose);
    await tester.pumpWidget(SingBoxApp(state: harness.state));
    await tester.pumpAndSettle();

    var trafficNotifies = 0;
    harness.state.trafficChanges.addListener(() => trafficNotifies++);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    // The real scheduler stops frames on hidden; force one to inspect the
    // pending presentation update without resuming the lifecycle first.
    binding.scheduleForcedFrame();
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsNothing);
    expect(harness.state.isPresentationVisible, isFalse);
    expect(harness.controller.didShutdown, isFalse);

    // Background traffic and logs still update bounded stores without waking
    // offstage UI listeners while lifecycle-hidden (e.g. Android background).
    for (var i = 0; i < 10; i++) {
      harness.controller.emitTraffic(ProxyTraffic(downlink: 100 + i));
      harness.controller.emitLog('bg $i');
    }
    await tester.idle();
    expect(trafficNotifies, 0);
    expect(harness.state.traffic.downlink, 109);
    expect(harness.state.logs, hasLength(10));

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(harness.state.isPresentationVisible, isTrue);
    expect(trafficNotifies, 1);
  });

  testWidgets('logs queue only one follow callback while frames are suspended',
      (tester) async {
    final harness = await buildState();
    addTearDown(harness.state.dispose);
    await tester.pumpWidget(SingBoxApp(state: harness.state));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.receipt_long_outlined));
    await tester.pumpAndSettle();
    final logsPage = tester.element(find.byType(LogsPage));

    harness.state.setWindowVisible(false);
    await tester.pumpAndSettle();
    final before = binding.postFrameCallbacks;

    // Deliver separate event-loop batches without drawing a frame, like a
    // window left in the tray. Hidden state defers UI notifications completely,
    // queuing zero callbacks until the window becomes visible again.
    for (var i = 0; i < 2000; i++) {
      harness.controller.emitLog('line $i');
      harness.controller.emitTraffic(ProxyTraffic(downlink: i));
      await tester.idle();
    }
    expect(binding.postFrameCallbacks - before, 0);
    expect(harness.state.logs, hasLength(500));

    harness.state.setWindowVisible(true);
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(LogsPage)), same(logsPage));
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).last).position;
    expect(position.pixels, closeTo(position.maxScrollExtent, 1));

    // A queued callback must also be harmless if its page is disposed first.
    harness.controller.emitLog('last');
    await tester.idle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'blurring a desktop window pauses animations while keeping live text visible',
      (tester) async {
    final harness = await buildState(nodes: [node('a', '🇯🇵 Tokyo')]);
    addTearDown(harness.state.dispose);
    final shell = DesktopShell(harness.state, host: _FakeDesktopHost());
    harness.controller.emit(const ProxyState(stage: ProxyStage.connected));
    await tester.pumpWidget(SingBoxApp(state: harness.state));
    await tester.pumpAndSettle();

    shell.onWindowBlur();
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    final homeEl = tester.element(find.byType(HomePage));
    expect(harness.state.isWindowFocused, isFalse);
    expect(TickerMode.valuesOf(homeEl).enabled, isFalse);

    harness.controller.emitTraffic(const ProxyTraffic(downlink: 8192));
    // First pump delivers the async stream event; second renders the single
    // static update frame without starting any 60 FPS ticker.
    await tester.pump();
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(binding.hasScheduledFrame, isFalse);
    expect(harness.state.traffic.downlink, 8192);
    expect(find.textContaining('8.0'), findsOneWidget);

    shell.onWindowFocus();
    await tester.pump();
    harness.controller.emitTraffic(const ProxyTraffic(downlink: 16384));
    await tester.pump();
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
  });
}
