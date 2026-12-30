import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

/// 性能优化配置回归（Windows 实测速度上不来/系统卡）：
/// log warn、DNS 分流+乐观缓存、sniff action、dial fields、
/// 规则集 7d、urltest idle_timeout。字段均经 sing-box 1.14.12
/// `check` 实测通过（入站 legacy sniff 已移除，只能用 route action）。
void main() {
  final trojan =
      parseShareLink('trojan://pw@hk.example.com:443?sni=hk.example.com#HK')!;
  final hy2 = parseShareLink(
      'hysteria2://pw@kr.example.com:443?sni=kr.example.com#HY')!;
  final nodes = [trojan, hy2];

  Map outboundByTag(Map<String, dynamic> c, String tag) =>
      (c['outbounds'] as List).cast<Map>().firstWhere((o) => o['tag'] == tag);

  group('log 与 cache_file', () {
    test('默认 log warn，上层可覆盖', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global);
      expect((c['log'] as Map)['level'], 'warn');
      final debug = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(logLevel: 'debug'));
      expect((debug['log'] as Map)['level'], 'debug');
    });

    test('cache_file 始终开 + store_dns，clash 关了也保留', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(clashApiPort: 0));
      final exp = c['experimental'] as Map;
      expect(exp.containsKey('clash_api'), isFalse);
      final cache = exp['cache_file'] as Map;
      expect(cache['enabled'], isTrue);
      expect(cache['store_dns'], isTrue);
      expect(cache.containsKey('path'), isFalse);
    });

    test('cacheFilePath 透传', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(cacheFilePath: r'C:\cnm13\cache.db'));
      final cache = (c['experimental'] as Map)['cache_file'] as Map;
      expect(cache['path'], r'C:\cnm13\cache.db');
    });
  });

  group('DNS 分流与缓存', () {
    test('bypass/rule：geosite-cn 走本地，其余远程 DoH', () {
      for (final mode in [ProxyMode.bypassCn, ProxyMode.rule]) {
        final c = generateSingBoxConfig(nodes, null, mode);
        final dns = c['dns'] as Map;
        expect(dns['final'], 'dns-remote');
        final rules = (dns['rules'] as List).cast<Map>();
        expect(rules.length, 1);
        expect(rules.single['rule_set'], ['geosite-cn']);
        expect(rules.single['server'], 'dns-local');
      }
    });

    test('global 不带 dns rules（无规则集），direct 全本地', () {
      final global = generateSingBoxConfig(nodes, null, ProxyMode.global);
      expect((global['dns'] as Map).containsKey('rules'), isFalse);
      expect((global['dns'] as Map)['final'], 'dns-remote');
      final direct = generateSingBoxConfig(nodes, null, ProxyMode.direct);
      expect((direct['dns'] as Map).containsKey('rules'), isFalse);
      expect((direct['dns'] as Map)['final'], 'dns-local');
    });

    test('prefer_ipv4 + 乐观缓存 + 容量 + 超时', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.bypassCn);
      final dns = c['dns'] as Map;
      expect(dns['strategy'], 'prefer_ipv4');
      expect(dns['optimistic'], isTrue);
      expect(dns['cache_capacity'], 8192);
      expect(dns['timeout'], '5s');
    });
  });

  group('sniff 与 dial fields', () {
    test('route 第一条是 sniff action，入站不带 legacy sniff 字段', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.rule,
          options: const ConfigOptions(tun: true));
      final rules = ((c['route'] as Map)['rules'] as List).cast<Map>();
      expect(rules.first['action'], 'sniff');
      expect(rules.first['sniffer'], ['tls', 'http', 'quic']);
      for (final inbound in (c['inbounds'] as List).cast<Map>()) {
        expect(inbound.containsKey('sniff'), isFalse);
        expect(inbound.containsKey('sniff_override_destination'), isFalse);
      }
    });

    test('direct 带 domain_resolver + tcp_fast_open（显式开时）', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(tcpFastOpen: true));
      final direct = outboundByTag(c, 'direct');
      expect(direct['domain_resolver'],
          {'server': 'dns-local', 'strategy': 'prefer_ipv4'});
      expect(direct['tcp_fast_open'], isTrue);
    });

    test('TCP 节点开 TFO，QUIC 节点不开；都带本地 domain_resolver', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(tcpFastOpen: true));
      expect(outboundByTag(c, trojan.tag)['tcp_fast_open'], isTrue);
      expect(outboundByTag(c, hy2.tag).containsKey('tcp_fast_open'), isFalse);
      for (final n in nodes) {
        expect(outboundByTag(c, n.tag)['domain_resolver'],
            {'server': 'dns-local', 'strategy': 'prefer_ipv4'});
        // udp_fragment 保持核心默认，不显式写。
        expect(outboundByTag(c, n.tag).containsKey('udp_fragment'), isFalse);
      }
    });

    test('tcpFastOpen 可关', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(tcpFastOpen: false));
      expect(
          outboundByTag(c, trojan.tag).containsKey('tcp_fast_open'), isFalse);
      expect(outboundByTag(c, 'direct').containsKey('tcp_fast_open'), isFalse);
    });
  });

  group('multiplex（默认关）', () {
    final vlessPlain = parseShareLink(
        'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=tls&sni=de.example.com#DE')!;
    final vlessVision = parseShareLink(
        'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=reality&pbk=PUB&sid=ab&flow=xtls-rprx-vision&sni=www.microsoft.com#DE2')!;
    final vmessWs = ProxyNode(
        id: 'vw',
        name: 'VW',
        protocol: Protocol.vmess,
        server: 'a.example.com',
        port: 443,
        uuid: '11111111-2222-3333-4444-555555555555',
        network: 'ws',
        path: '/ws');

    test('默认所有节点都不带 multiplex', () {
      final c =
          generateSingBoxConfig([trojan, vlessPlain], null, ProxyMode.global);
      for (final o in (c['outbounds'] as List).cast<Map>()) {
        expect(o.containsKey('multiplex'), isFalse);
      }
    });

    test('开启时只给裸 TCP 且无 vision 的节点', () {
      final all = [trojan, vlessPlain, vlessVision, vmessWs, hy2];
      final c = generateSingBoxConfig(all, null, ProxyMode.global,
          options: const ConfigOptions(multiplex: true));
      final mux = outboundByTag(c, trojan.tag)['multiplex'] as Map;
      expect(mux['enabled'], isTrue);
      expect(mux['protocol'], 'h2mux');
      expect(outboundByTag(c, vlessPlain.tag).containsKey('multiplex'), isTrue);
      expect(
          outboundByTag(c, vlessVision.tag).containsKey('multiplex'), isFalse);
      expect(outboundByTag(c, vmessWs.tag).containsKey('multiplex'), isFalse);
      expect(outboundByTag(c, hy2.tag).containsKey('multiplex'), isFalse);
    });
  });

  group('规则集与 urltest', () {
    test('update_interval 拉长到 7d', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.rule);
      final sets = ((c['route'] as Map)['rule_set'] as List).cast<Map>();
      expect(sets.length, 3);
      for (final s in sets) {
        expect(s['update_interval'], '7d');
      }
    });

    test('urltest 带 idle_timeout 30m', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          groups: defaultStrategyGroups(), activeGroupId: 'auto');
      expect(outboundByTag(c, 'group-auto')['idle_timeout'], '30m');
    });

    test('链式出口去掉被 detour 忽略的 dial fields', () {
      final chain = ChainConfig(
          enabled: true, entryNodeId: trojan.id, exitNodeId: hy2.id);
      final c =
          generateSingBoxConfig(nodes, null, ProxyMode.global, chain: chain);
      final chainOut = outboundByTag(c, 'chain');
      expect(chainOut['detour'], trojan.tag);
      expect(chainOut.containsKey('domain_resolver'), isFalse);
      expect(chainOut.containsKey('tcp_fast_open'), isFalse);
    });
  });
}
