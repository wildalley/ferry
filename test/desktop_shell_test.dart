/// The tray's repaint guard, and the strings its menu needs.
///
/// The guard is not an optimisation. [DesktopShell] listens to [AppState], which
/// notifies once a second while traffic flows, and rebuilding an AppIndicator
/// menu closes it under the cursor of whoever has it open. So the tray has to be
/// able to tell a change it draws from one it does not.
///
/// The rest of the tray needs a running panel and cannot be asserted here — what
/// this file can do is make sure the menu has something to say in both languages,
/// since a missing key there is an exception thrown outside the widget tree,
/// where nothing is watching for it.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ferry/l10n/app_localizations.dart';
import 'package:ferry/models/app_settings.dart';
import 'package:ferry/models/proxy_state.dart';
import 'package:ferry/platform/desktop_shell.dart';

import 'widget_test.dart' show buildState, node;

class _RecordingDesktopHost implements DesktopHost {
  _RecordingDesktopHost({this.failTrayPaint = false});

  final bool failTrayPaint;
  final windowCalls = <String>[];
  final paintedStatuses = <ProxyStatusForTray>[];
  VoidCallback? onCloseRequested;
  VoidCallback? onTrayClick;
  VoidCallback? onToggleWindow;
  VoidCallback? onToggleConnection;
  ValueChanged<ProxyMode>? onSelectMode;
  VoidCallback? onQuit;
  var trayDisposed = false;
  var windowDetached = false;

  @override
  void attachWindow({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimize,
    required VoidCallback onRestore,
    required VoidCallback onFocus,
    required VoidCallback onBlur,
  }) {
    this.onCloseRequested = onCloseRequested;
  }

  @override
  void detachWindow() {
    windowDetached = true;
  }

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
    if (failTrayPaint) {
      throw StateError('tray unavailable');
    }
    paintedStatuses.add(status);
    this.onTrayClick = onTrayClick;
    this.onToggleWindow = onToggleWindow;
    this.onToggleConnection = onToggleConnection;
    this.onSelectMode = onSelectMode;
    this.onQuit = onQuit;
    onMenuReady();
  }

  @override
  Future<void> disposeTray() async {
    trayDisposed = true;
  }
}

/// A status with every field defaulted, so a test can vary just one.
ProxyStatusForTray status({
  bool connected = false,
  bool busy = false,
  bool hidden = false,
  AppLanguage language = AppLanguage.system,
  ProxyMode mode = ProxyMode.systemProxy,
}) =>
    ProxyStatusForTray(
      connected: connected,
      busy: busy,
      hidden: hidden,
      language: language,
      mode: mode,
    );

void main() {
  group('ProxyStatusForTray', () {
    test('a traffic sample is not a change', () {
      // The case the guard exists for: bytes moved, so AppState notified, but
      // nothing the tray draws is different. Redrawing here is what shuts an
      // open menu.
      expect(status(connected: true), status(connected: true));
      expect(status(connected: true).hashCode,
          status(connected: true).hashCode);
    });

    test('connecting is a change, because the icon carries it', () {
      expect(status(connected: true), isNot(status()));
    });

    test('going busy is a change, because the menu item disables', () {
      expect(status(busy: true), isNot(status()));
    });

    test('hiding the window is a change, because the verb flips', () {
      // "Hide window" has to become "Show window", or the only entry point on
      // Linux is mislabelled.
      expect(status(hidden: true), isNot(status()));
    });

    test('switching language is a change, because every label is rebuilt', () {
      expect(
        status(language: AppLanguage.chinese),
        isNot(status(language: AppLanguage.english)),
      );
    });

    test('switching proxy mode is a change, because the tick moves', () {
      expect(
        status(mode: ProxyMode.tun),
        isNot(status(mode: ProxyMode.systemProxy)),
      );
    });

    test('every proxy mode has a menu label', () {
      // The submenu builds one item per enum value with an exhaustive switch, so
      // a new mode is a compile error there — but only if it is also given a
      // string, which is what this checks.
      for (final locale in L10n.supportedLocales) {
        final strings = lookupL10n(locale);
        expect(strings.settingsProxyModeTun, isNotEmpty);
        expect(strings.settingsProxyModeSystemProxy, isNotEmpty);
        expect(strings.settingsProxyMode, isNotEmpty);
      }
    });
  });

  group('menu strings', () {
    for (final locale in L10n.supportedLocales) {
      test('${locale.languageCode} has every label the menu asks for', () {
        final strings = lookupL10n(locale);

        // Each of these is read from outside the widget tree, where a thrown
        // lookup would go unnoticed until a user right-clicked the icon.
        for (final (name, value) in [
          ('trayShowWindow', strings.trayShowWindow),
          ('trayHideWindow', strings.trayHideWindow),
          ('trayQuit', strings.trayQuit),
          ('trayTooltipConnected', strings.trayTooltipConnected),
          ('trayTooltipDisconnected', strings.trayTooltipDisconnected),
          ('actionConnect', strings.actionConnect),
          ('actionDisconnect', strings.actionDisconnect),
          ('settingsCloseToTray', strings.settingsCloseToTray),
          ('settingsCloseToTrayBody', strings.settingsCloseToTrayBody),
        ]) {
          expect(value, isNotEmpty, reason: '$name in ${locale.languageCode}');
        }
      });
    }

    test('show and hide are different words', () {
      // They label the same item in its two states; identical text would make
      // the menu look broken rather than toggling.
      for (final locale in L10n.supportedLocales) {
        final strings = lookupL10n(locale);
        expect(
          strings.trayShowWindow,
          isNot(strings.trayHideWindow),
          reason: locale.languageCode,
        );
      }
    });
  });

  group('DesktopShell host interactions', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    test('close falls back to quit when the tray never became reachable',
        () async {
      final harness = await buildState();
      addTearDown(harness.state.dispose);
      final host = _RecordingDesktopHost(failTrayPaint: true);
      final shell = DesktopShell(harness.state, host: host);
      await shell.start();

      host.onCloseRequested?.call();
      await Future<void>.delayed(Duration.zero);

      expect(harness.controller.didShutdown, isTrue);
      expect(host.windowCalls, contains('destroy'));
      expect(host.trayDisposed, isTrue);
      expect(host.windowDetached, isTrue);
    });

    test('tray menu toggles window visibility, proxy mode, and repaints once',
        () async {
      final harness = await buildState(nodes: [node('a', 'Tokyo')]);
      addTearDown(harness.state.dispose);
      final host = _RecordingDesktopHost();
      final shell = DesktopShell(harness.state, host: host);
      addTearDown(shell.dispose);
      await shell.start();

      expect(host.paintedStatuses, hasLength(1));
      expect(host.paintedStatuses.last.hidden, isFalse);

      // Selecting the already-active mode must not trigger a settings write or
      // extra repaint.
      final initialMode = harness.state.settings.proxyMode;
      host.onSelectMode?.call(initialMode);
      await Future<void>.delayed(Duration.zero);
      expect(host.paintedStatuses, hasLength(1));

      // Switching to the other mode updates settings and repaints the menu.
      final otherMode = initialMode == ProxyMode.systemProxy
          ? ProxyMode.tun
          : ProxyMode.systemProxy;
      host.onSelectMode?.call(otherMode);
      await Future<void>.delayed(Duration.zero);
      expect(harness.state.settings.proxyMode, otherMode);
      expect(host.paintedStatuses.last.mode, otherMode);

      // Toggling window flips hidden state and repaints.
      host.onToggleWindow?.call();
      await Future<void>.delayed(Duration.zero);
      expect(host.windowCalls, ['hide']);
      expect(host.paintedStatuses.last.hidden, isTrue);

      host.onToggleWindow?.call();
      await Future<void>.delayed(Duration.zero);
      expect(host.windowCalls, ['hide', 'show', 'focus']);
      expect(host.paintedStatuses.last.hidden, isFalse);

      // Traffic samples must not trigger redundant tray repaints.
      final countBeforeTraffic = host.paintedStatuses.length;
      harness.controller.emit(const ProxyState(stage: ProxyStage.connected));
      await Future<void>.delayed(Duration.zero);
      final countAfterConnect = host.paintedStatuses.length;
      expect(countAfterConnect, greaterThan(countBeforeTraffic));

      harness.controller.emitTraffic(const ProxyTraffic(downlink: 2048));
      await Future<void>.delayed(Duration.zero);
      expect(host.paintedStatuses.length, countAfterConnect);
    });
  });
}
