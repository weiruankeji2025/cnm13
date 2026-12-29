import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

ProxyNode fakeNode({
  String id = 'n1',
  String name = '香港01',
  String server = 'hk1.example.com',
  int port = 443,
  String? group,
  int? latencyMs,
}) =>
    ProxyNode(
      id: id,
      name: name,
      protocol: Protocol.vless,
      server: server,
      port: port,
      uuid: '00000000-0000-4000-8000-000000000001',
      tls: true,
      sni: server,
      group: group,
      latencyMs: latencyMs,
    );

void main() {
  group('节点改名（v0.4.0）', () {
    test('手动节点改名→保存→模拟重启加载→新名字还在', () async {
      final dir = await Directory.systemTemp.createTemp('cnm13-rename');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/state.json';
      final node = fakeNode();
      final state = AppState(nodes: [node]);
      expect(state.renameNode(node, '我的香港'), isTrue);
      expect(state.displayName(node), '我的香港');
      await AppStateStore(path).save(state);

      final loaded = await AppStateStore(path).load();
      expect(loaded, isNotNull);
      expect(loaded!.displayName(loaded.nodes.single), '我的香港');
      // 原名保留，可恢复。
      expect(loaded.nodes.single.name, '香港01');
      loaded.clearCustomName(loaded.nodes.single);
      expect(loaded.displayName(loaded.nodes.single), '香港01');
    });

    test('订阅刷新整批换 id，自定义名不被覆盖', () {
      const url = 'https://example.com/sub';
      final before = fakeNode(id: 'old-id', group: url);
      final state = AppState(
        nodes: [before],
        subscriptions: [SubscriptionInfo(url: url)],
      );
      state.renameNode(before, '订阅改的名');
      // 模拟刷新：同连接参数、新 id、甚至上游改了原名。
      final refreshed = fakeNode(id: 'new-id', name: 'HK-01-新', group: url);
      expect(refreshed.stableKey, before.stableKey);
      state.nodes = [refreshed];
      expect(state.displayName(refreshed), '订阅改的名');
    });

    test('空名拒绝；改回原名清除覆盖；重名允许', () {
      final a = fakeNode(id: 'a');
      final b = fakeNode(id: 'b', server: 'hk2.example.com', name: '香港02');
      final state = AppState(nodes: [a, b]);
      expect(state.renameNode(a, '   '), isFalse);
      expect(state.displayName(a), '香港01');
      expect(state.renameNode(a, '同名'), isTrue);
      expect(state.renameNode(b, '同名'), isTrue);
      expect(state.displayName(a), state.displayName(b));
      expect(state.renameNode(a, '香港01'), isTrue);
      expect(state.hasCustomName(a), isFalse);
    });

    test('stableKey：连接参数变则 key 变，延迟/名称变 key 不变', () {
      final a = fakeNode();
      expect(fakeNode(name: '别的名', latencyMs: 88).stableKey, a.stableKey);
      expect(fakeNode(port: 8443).stableKey, isNot(a.stableKey));
      expect(
          fakeNode(server: 'other.example.com').stableKey, isNot(a.stableKey));
    });

    test('删除节点清理自定义名，同 key 还有节点时保留', () {
      final a = fakeNode(id: 'a');
      final dup = fakeNode(id: 'dup');
      final state = AppState(nodes: [a, dup]);
      state.renameNode(a, '改名');
      state.pruneCustomNameFor(a);
      expect(state.hasCustomName(dup), isTrue);
      state.nodes = [a];
      state.pruneCustomNameFor(a);
      expect(state.customNodeNames, isEmpty);
    });
  });

  group('节点操作', () {
    test('搜索过滤按展示名/协议/地址', () {
      final state = AppState(nodes: [
        fakeNode(id: '1'),
        fakeNode(id: '2', name: '东京01', server: 'jp.example.com'),
      ]);
      state.renameNode(state.nodes[1], '小日子');
      final byCustom =
          filterNodes(state.nodes, '小日', displayName: state.displayName);
      expect(byCustom.single.id, '2');
      expect(
          filterNodes(state.nodes, 'vless', displayName: state.displayName)
              .length,
          2);
      expect(
          filterNodes(state.nodes, 'jp.example', displayName: state.displayName)
              .single
              .id,
          '2');
    });

    test('排序：延迟升序未测最后；名称排序', () {
      final nodes = [
        fakeNode(id: 'slow', name: 'B', latencyMs: 300),
        fakeNode(id: 'none', name: 'A'),
        fakeNode(id: 'fast', name: 'C', latencyMs: 50),
      ];
      final byLatency =
          sortNodes(nodes, NodeSortMode.latency, displayName: (n) => n.name);
      expect(byLatency.map((n) => n.id), ['fast', 'slow', 'none']);
      final byName =
          sortNodes(nodes, NodeSortMode.name, displayName: (n) => n.name);
      expect(byName.map((n) => n.name), ['A', 'B', 'C']);
    });

    test('去重保留第一个并计数', () {
      final nodes = [
        fakeNode(id: '1'),
        fakeNode(id: '2'), // 连接参数全同
        fakeNode(id: '3', server: 'jp.example.com'),
      ];
      final (kept, removed) = dedupeNodes(nodes);
      expect(kept.map((n) => n.id), ['1', '3']);
      expect(removed, 1);
    });

    test('分享链接往返：vless/trojan/ss/vmess/hysteria2/tuic/socks', () {
      final samples = <ProxyNode>[
        fakeNode(),
        ProxyNode(
            id: 't',
            name: 'trojan节点',
            protocol: Protocol.trojan,
            server: 't.example.com',
            port: 443,
            password: 'p@ss word',
            tls: true,
            sni: 't.example.com'),
        ProxyNode(
            id: 's',
            name: 'ss节点',
            protocol: Protocol.shadowsocks,
            server: 's.example.com',
            port: 8388,
            method: 'aes-256-gcm',
            password: 'secret'),
        ProxyNode(
            id: 'v',
            name: 'vmess节点',
            protocol: Protocol.vmess,
            server: 'v.example.com',
            port: 8443,
            uuid: '00000000-0000-4000-8000-000000000002',
            network: 'ws',
            path: '/ws',
            host: 'cdn.example.com',
            tls: true),
        ProxyNode(
            id: 'h',
            name: 'hy2节点',
            protocol: Protocol.hysteria2,
            server: 'h.example.com',
            port: 443,
            password: 'hy2pass',
            tls: true,
            sni: 'h.example.com'),
        ProxyNode(
            id: 'u',
            name: 'tuic节点',
            protocol: Protocol.tuic,
            server: 'u.example.com',
            port: 443,
            uuid: '00000000-0000-4000-8000-000000000003',
            password: 'tuicpass',
            tls: true),
        ProxyNode(
            id: 'k',
            name: 'socks节点',
            protocol: Protocol.socks,
            server: 'k.example.com',
            port: 1080,
            uuid: 'user1',
            password: 'pass1'),
      ];
      for (final n in samples) {
        final link = n.toShareLink(displayName: '改名-${n.name}');
        expect(link, isNotNull, reason: n.protocol.name);
        final back = parseShareLink(link!);
        expect(back, isNotNull, reason: '${n.protocol.name}: $link');
        expect(back!.protocol, n.protocol);
        expect(back.server, n.server);
        expect(back.port, n.port);
        expect(back.name, '改名-${n.name}');
        if (n.password != null) expect(back.password, n.password);
        if (n.uuid != null) expect(back.uuid, n.uuid);
      }
      // WireGuard 无分享链接格式。
      final wg = ProxyNode(
          id: 'w',
          name: 'wg',
          protocol: Protocol.wireguard,
          server: 'w.example.com',
          port: 51820);
      expect(wg.toShareLink(), isNull);
      final (text, skipped) =
          exportShareLinks([...samples, wg], displayName: (n) => n.name);
      expect(text.split('\n').length, samples.length);
      expect(skipped, 1);
    });
  });

  group('订阅元数据/设置/备份/流量', () {
    test('旧状态 subscriptionUrls 迁移为 subscriptions', () {
      final state = AppState.decode(
          '{"version":1,"nodes":[],"subscriptionUrls":["https://a.example/sub"]}');
      expect(state.subscriptions.single.url, 'https://a.example/sub');
      expect(state.subscriptionUrls, ['https://a.example/sub']);
    });

    test('订阅备注/自动更新到期判断并持久化往返', () {
      final sub = SubscriptionInfo(
        url: 'https://a.example/sub',
        remark: '机场A',
        group: '主力',
        autoUpdateHours: 12,
        lastUpdatedMs: DateTime.now().millisecondsSinceEpoch - 13 * 3600 * 1000,
      );
      expect(sub.displayName, '机场A');
      expect(sub.dueForUpdate, isTrue);
      sub.lastUpdatedMs = DateTime.now().millisecondsSinceEpoch;
      expect(sub.dueForUpdate, isFalse);
      final state = AppState(subscriptions: [sub]);
      final back = AppState.decode(state.encode());
      expect(back.subscriptions.single.remark, '机场A');
      expect(back.subscriptions.single.autoUpdateHours, 12);
    });

    test('设置校验与往返', () {
      final settings = AppSettings(mixedPort: 7890, allowLan: true);
      expect(settings.validate(), isNull);
      expect(AppSettings(mixedPort: 70000).validate(), isNotNull);
      expect(AppSettings(remoteDnsServer: ' ').validate(), isNotNull);
      final state = AppState(settings: settings);
      final back = AppState.decode(state.encode());
      expect(back.settings.mixedPort, 7890);
      expect(back.settings.allowLan, isTrue);
    });

    test('备份导出→恢复全字段；坏备份抛错', () {
      final node = fakeNode();
      final state = AppState(
        nodes: [node],
        subscriptions: [SubscriptionInfo(url: 'https://a.example/sub')],
        settings: AppSettings(mixedPort: 7890),
      );
      state.renameNode(node, '备份里的名字');
      final restored = AppState.importBackup(state.exportBackup());
      expect(restored.displayName(restored.nodes.single), '备份里的名字');
      expect(restored.settings.mixedPort, 7890);
      expect(() => AppState.importBackup('{"foo":1}'), throwsFormatException);
      expect(() => AppState.importBackup('not json'), throwsFormatException);
    });

    test('流量累计与单节点记账', () {
      final node = fakeNode();
      final state = AppState(nodes: [node]);
      state.addTraffic(100, 900, node: node);
      state.addTraffic(50, 50, node: node);
      expect(state.totalUpBytes, 150);
      expect(state.totalDownBytes, 950);
      expect(state.nodeTrafficBytes[node.stableKey], [150, 950]);
      final back = AppState.decode(state.encode());
      expect(back.totalDownBytes, 950);
      expect(formatBytes(1536), '1.5 KB');
    });

    test('PAC 脚本含代理端口与直连规则', () {
      final pac = generatePacScript(mixedPort: 7890);
      expect(pac, contains('PROXY 127.0.0.1:7890'));
      expect(pac, contains('FindProxyForURL'));
      expect(pac, contains('192.168.0.0'));
    });
  });

  group('配置生成新选项', () {
    test('allowLan/sniff关/UDP关/DNS自定义/fragment 进配置', () {
      final node = fakeNode();
      final cfg = generateSingBoxConfig([node], node.id, ProxyMode.global,
          options: const ConfigOptions(
            mixedPort: 7890,
            allowLan: true,
            sniff: false,
            udpEnabled: false,
            remoteDnsServer: '8.8.8.8',
            localDnsServer: '114.114.114.114',
            dnsStrategy: 'ipv4_only',
            tlsFragment: true,
          ));
      final inbound = (cfg['inbounds'] as List).first as Map;
      expect(inbound['listen'], '0.0.0.0');
      expect(inbound['listen_port'], 7890);
      final rules = (cfg['route'] as Map)['rules'] as List;
      expect(rules.any((r) => (r as Map)['action'] == 'sniff'), isFalse);
      expect(
          rules.any((r) =>
              (r as Map)['network'] == 'udp' && r['outbound'] == 'block'),
          isTrue);
      final dns = cfg['dns'] as Map;
      expect(dns['strategy'], 'ipv4_only');
      final servers = dns['servers'] as List;
      expect((servers[0] as Map)['server'], '8.8.8.8');
      expect((servers[1] as Map)['server'], '114.114.114.114');
      final outbounds = cfg['outbounds'] as List;
      final nodeOut =
          outbounds.firstWhere((o) => (o as Map)['tag'] == node.tag) as Map;
      expect((nodeOut['tls'] as Map)['fragment'], isTrue);
    });

    test('xhttp 明确报错不支持', () {
      final node = fakeNode()..network = 'xhttp';
      expect(() => generateSingBoxConfig([node], node.id, ProxyMode.global),
          throwsArgumentError);
    });
  });

  group('协议补齐', () {
    test('AnyTLS 解析/分享链接/配置生成', () {
      final n = parseShareLink(
          'anytls://pass123@a.example.com:443?sni=a.example.com#AnyTLS节点');
      expect(n, isNotNull);
      expect(n!.protocol, Protocol.anytls);
      expect(n.password, 'pass123');
      final cfg = generateSingBoxConfig([n], n.id, ProxyMode.global);
      final out = (cfg['outbounds'] as List)
          .firstWhere((o) => (o as Map)['tag'] == n.tag) as Map;
      expect(out['type'], 'anytls');
      expect(parseShareLink(n.toShareLink()!)!.protocol, Protocol.anytls);
    });

    test('HTTPUpgrade 传输映射', () {
      final n = parseShareLink(
          'vless://00000000-0000-4000-8000-000000000001@a.example.com:443'
          '?security=tls&type=httpupgrade&host=cdn.example.com&path=/up#HU');
      expect(n, isNotNull);
      final cfg = generateSingBoxConfig([n!], n.id, ProxyMode.global);
      final out = (cfg['outbounds'] as List)
          .firstWhere((o) => (o as Map)['tag'] == n.tag) as Map;
      expect((out['transport'] as Map)['type'], 'httpupgrade');
    });

    test('SIP008 SS JSON 订阅解析', () {
      final nodes = parseSubscription(
          '{"version":1,"servers":[{"server":"s.example.com","server_port":8388,'
          '"password":"pw","method":"aes-256-gcm","remarks":"SS节点"}]}');
      expect(nodes.single.name, 'SS节点');
      expect(nodes.single.protocol, Protocol.shadowsocks);
    });
  });
}
