/// Reconciling rendered `selector.default` choices against sing-box's cache.
///
/// With `experimental.cache_file` enabled, sing-box restores the last selected
/// member from `cache.db` ahead of `selector.default`. Switching nodes or
/// policy groups while disconnected therefore only takes effect if the runtime
/// reconciles selectors right after the control plane answers.
library;

import 'dart:async';
import 'dart:io';

import 'package:ferry/data/config_builder.dart';
import 'package:ferry/models/app_settings.dart';
import 'package:ferry/models/node.dart';
import 'package:ferry/models/policy_group.dart';
import 'package:ferry/models/proxy_state.dart';
import 'package:ferry/platform/app_paths.dart';
import 'package:ferry/platform/clash_api.dart';
import 'package:ferry/platform/linux_proxy_controller.dart';
import 'package:ferry/platform/linux_system_proxy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _CachedSelectorClient extends ClashApiClient {
  _CachedSelectorClient(this._proxies) : super(port: 1, secret: 'test');

  final Map<String, Map<String, Object?>> _proxies;
  final selectedCalls = <(String, String)>[];

  @override
  Future<String?> version({Duration? timeout}) async => '1.14.4';

  @override
  Future<Map<String, Map<String, Object?>>> proxies() async => _proxies;

  @override
  Future<void> select(String group, String member) async {
    selectedCalls.add((group, member));
    final current = _proxies[group];
    if (current != null) current['now'] = member;
  }

  @override
  Stream<ProxyTraffic> traffic({
    bool Function()? includeConnectionDetails,
    Duration coalesce = Duration.zero,
  }) =>
      const Stream.empty();
}

ProxyNode _node(String id, String name) => ProxyNode(
      id: id,
      name: name,
      protocol: NodeProtocol.vless,
      server: '$id.example.com',
      serverPort: 443,
      raw: const {'uuid': '00000000-0000-0000-0000-000000000000'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('start syncs stale cached selectors before emitting connected',
      () async {
    final dir = await Directory.systemTemp.createTemp('ferry-selector-sync-');
    final executable = File('${dir.path}/sing-box');
    await executable.writeAsString(
      '#!/bin/sh\n'
      'if [ "\$1" = version ]; then echo "sing-box version 1.14.4"; exit 0; fi\n'
      'exec sleep 60\n',
    );
    await Process.run('/usr/bin/chmod', ['700', executable.path]);

    const channel = MethodChannel(appControlChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);

    final tokyo = _node('a', 'Tokyo');
    final osaka = _node('b', 'Osaka');
    final tokyoTag = ConfigBuilder.outboundTag(tokyo);
    final osakaTag = ConfigBuilder.outboundTag(osaka);

    // Simulate cache.db having restored stale selections for `proxy` and
    // `group-ai`, while `group-keep` already matches its rendered default.
    final client = _CachedSelectorClient({
      ConfigTags.proxy: {
        'now': tokyoTag,
        'all': [ConfigTags.auto, tokyoTag, osakaTag],
      },
      ConfigTags.group('ai'): {
        'now': tokyoTag,
        'all': [ConfigTags.auto, tokyoTag, osakaTag],
      },
      ConfigTags.group('keep'): {
        'now': osakaTag,
        'all': [ConfigTags.auto, tokyoTag, osakaTag],
      },
    });

    final runtime = LinuxProxyController(
      binaryOverride: executable.path,
      groupPollInterval: const Duration(hours: 1),
      systemProxy: LinuxSystemProxy(
        stateDirectory: dir.path,
        backend: SystemProxyBackend.unsupported,
      ),
      clientFactory: ({required port, required secret}) => client,
    );
    final connected = Completer<int>();
    final sub = runtime.states.listen((state) {
      if (state.stage == ProxyStage.connected && !connected.isCompleted) {
        connected.complete(client.selectedCalls.length);
      }
    });
    addTearDown(() async {
      await sub.cancel();
      await runtime.shutdown();
      messenger.setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    });

    final config = ConfigBuilder.encode(ConfigBuilder.build(
      nodes: [tokyo, osaka],
      selectedNodeId: osaka.id,
      policyGroups: const [
        PolicyGroup(id: 'ai', name: 'AI'),
        PolicyGroup(id: 'keep', name: 'Keep', nodeId: 'b'),
      ],
      settings: const AppSettings(),
      clashSecret: 'test',
      android: false,
      tunOnly: false,
    ));

    await runtime.start(config);

    expect(client.selectedCalls, [
      (ConfigTags.proxy, osakaTag),
      (ConfigTags.group('ai'), ConfigTags.auto),
    ]);
    expect(await connected.future.timeout(const Duration(seconds: 2)), 2,
        reason: 'selectors must match the config before connected is emitted');
  }, skip: !Platform.isLinux);
}
