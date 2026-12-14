/// Tests for the spatial routing globe UI, circular vector flags,
/// responsive desktop/mobile sheet framing, and initial-import client UA.
library;

import 'package:ferry/data/importer.dart';
import 'package:ferry/data/storage.dart';
import 'package:ferry/l10n/app_localizations.dart';
import 'package:ferry/main.dart';
import 'package:ferry/models/app_settings.dart';
import 'package:ferry/models/proxy_state.dart';
import 'package:ferry/state/app_state.dart';
import 'package:ferry/ui/import_sheet.dart';
import 'package:ferry/ui/spatial_globe.dart';
import 'package:ferry/ui/theme.dart';
import 'package:ferry/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeProxyController, buildState, node;

class _RecordingImporter extends Importer {
  final recordedUserAgents = <String?>[];

  @override
  Future<ImportResult> importText(
    String text, {
    String? subscriptionId,
    bool viaLocalProxy = false,
    int? localProxyPort,
    String? localProxySecret,
    String? userAgent,
  }) async {
    recordedUserAgents.add(userAgent);
    return ImportResult(
      nodes: [node('jp-1', 'Tokyo 01')],
      subscriptionName: 'Demo Sub',
    );
  }
}

void main() {
  group('import client User-Agent', () {
    test('importFromText forwards userAgent and persists it on Subscription',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await Storage.open();
      final importer = _RecordingImporter();
      final state = AppState(
        storage: storage,
        controller: FakeProxyController(),
        importer: importer,
      );
      addTearDown(state.dispose);

      await state.importFromText(
        'https://sub.example.com/profile',
        userAgent: 'clash.meta',
      );

      expect(importer.recordedUserAgents, ['clash.meta']);
      expect(state.subscriptions, hasLength(1));
      expect(state.subscriptions.single.userAgent, 'clash.meta');
    });

    testWidgets('ImportSheet lets users pick a client preset before importing',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = await Storage.open();
      final importer = _RecordingImporter();
      final state = AppState(
        storage: storage,
        controller: FakeProxyController(),
        importer: importer,
      );
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showImportSheet(context, state),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Preset chips should be visible during initial import.
      expect(find.text('FlClash'), findsOneWidget);
      expect(find.text('clash.meta'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).first,
        'https://sub.example.com/link',
      );
      await tester.tap(find.text('FlClash'));
      await tester.pumpAndSettle();

      final importButton = find.widgetWithText(FilledButton, '导入');
      await tester.ensureVisible(importButton);
      await tester.pumpAndSettle();
      await tester.tap(importButton);
      await tester.pumpAndSettle();

      expect(importer.recordedUserAgents, ['FlClash']);
      expect(state.subscriptions.single.userAgent, 'FlClash');
    });
  });

  group('CircularFlagBadge & RegionFlag', () {
    testWidgets('renders vector flag badge for known ISO codes without emoji',
        (tester) async {
      const style = TextStyle(fontSize: 12);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const Scaffold(
            body: Row(
              children: [
                RegionFlag(code: 'JP', size: 24, fallbackStyle: style),
                RegionFlag(code: 'uk', size: 24, fallbackStyle: style),
                RegionFlag(code: 'ZZ', size: 24, fallbackStyle: style),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(CircularFlagBadge), findsNWidgets(2));
      expect(normalizeRegionCode('uk'), 'GB');
      expect(find.text('ZZ'), findsOneWidget);
      expect(find.text('🇯🇵'), findsNothing);
    });
  });

  group('SpatialGlobe & responsive sheet chrome', () {
    testWidgets('globe settles with chain proxy and reduced motion',
        (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final nodes = [
        node('hk', 'HK Relay 01').copyWith(latencyMs: 28),
        node('jp', 'JP Tokyo 01').copyWith(latencyMs: 42, detourNodeId: 'hk'),
        node('us', 'US Silicon Valley').copyWith(latencyMs: 148),
      ];
      final harness = await buildState(nodes: nodes);
      addTearDown(harness.state.dispose);
      await harness.state.selectNode(nodes[1]);
      harness.controller.emit(const ProxyState(stage: ProxyStage.connected));

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: SingBoxApp(state: harness.state),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SpatialGlobe), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);

      // Dragging the globe should rotate cleanly without throwing.
      await tester.drag(find.byType(SpatialGlobe), const Offset(120, -30));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop shows ESC hint and closes sheet on Escape key',
        (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final harness = await buildState(nodes: [node('jp', 'JP Tokyo 01')]);
      addTearDown(harness.state.dispose);
      await harness.state
          .applySettings(const AppSettings(language: AppLanguage.chinese));

      await tester.pumpWidget(SingBoxApp(state: harness.state));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.hub_outlined).first);
      await tester.pumpAndSettle();

      expect(find.text('ESC'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('ESC'), findsNothing);
    });

    testWidgets('mobile omits ESC hint and renders 390px header cleanly',
        (tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final harness = await buildState(nodes: [node('jp', 'JP Tokyo 01')]);
      addTearDown(harness.state.dispose);
      await harness.state
          .applySettings(const AppSettings(language: AppLanguage.chinese));

      await tester.pumpWidget(SingBoxApp(state: harness.state));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.hub_outlined));
      await tester.pumpAndSettle();

      expect(find.text('ESC'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Android TUN stack default and migration', () {
    test('defaults to gVisor and migrates legacy mixed once on Android',
        () async {
      expect(const AppSettings().tunStack, TunStack.gvisor);

      SharedPreferences.setMockInitialValues({
        'settings.v1': '{"tun_stack":"mixed"}',
      });
      final migrated = await Storage.open(android: true);
      expect(migrated.readSettings().tunStack, TunStack.gvisor);

      // An explicit user choice afterwards must be preserved across restarts.
      await migrated.writeSettings(
        migrated.readSettings().copyWith(tunStack: TunStack.mixed),
      );
      final reopened = await Storage.open(android: true);
      expect(reopened.readSettings().tunStack, TunStack.mixed);
    });
  });
}
