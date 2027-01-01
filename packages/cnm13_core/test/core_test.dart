import 'dart:convert';
import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

String b64(String s) => base64.encode(utf8.encode(s));

void main() {
  group('share link parsing', () {
    test('vmess', () {
      final link = 'vmess://${b64(jsonEncode({
            'v': '2',
            'ps': 'JP-01',
            'add': 'jp.example.com',
            'port': '443',
            'id': '11111111-2222-3333-4444-555555555555',
            'aid': '0',
            'net': 'ws',
            'host': 'cdn.example.com',
            'path': '/ws',
            'tls': 'tls',
            'sni': 'jp.example.com'
          }))}';
      final n = parseShareLink(link)!;
      expect(n.protocol, Protocol.vmess);
      expect(n.name, 'JP-01');
      expect(n.server, 'jp.example.com');
      expect(n.port, 443);
      expect(n.network, 'ws');
      expect(n.tls, isTrue);
    });
    test('vless reality', () {
      final n = parseShareLink(
          'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=reality&pbk=PUBKEY&sid=abcd&flow=xtls-rprx-vision&sni=www.microsoft.com&type=tcp#DE-Reality')!;
      expect(n.protocol, Protocol.vless);
      expect(n.flow, 'xtls-rprx-vision');
      expect(n.publicKey, 'PUBKEY');
      expect(n.tls, isTrue);
      expect(n.name, 'DE-Reality');
    });
    test('trojan', () {
      final n = parseShareLink(
          'trojan://secret@hk.example.com:443?sni=hk.example.com#HK-01')!;
      expect(n.protocol, Protocol.trojan);
      expect(n.password, 'secret');
      expect(n.tls, isTrue);
    });
    test('ss SIP002', () {
      final n = parseShareLink(
          'ss://${b64('aes-256-gcm:mypass')}@sg.example.com:8388#SG-01')!;
      expect(n.protocol, Protocol.shadowsocks);
      expect(n.method, 'aes-256-gcm');
      expect(n.password, 'mypass');
      expect(n.port, 8388);
    });
    test('ss legacy', () {
      final n = parseShareLink(
          'ss://${b64('chacha20-ietf-poly1305:pw@us.example.com:443')}#US-01')!;
      expect(n.method, 'chacha20-ietf-poly1305');
      expect(n.server, 'us.example.com');
    });
    test('hysteria2 obfs', () {
      final n = parseShareLink(
          'hysteria2://pw@kr.example.com:443?obfs=salamander&obfs-password=obpw&sni=kr.example.com#KR-HY2')!;
      expect(n.protocol, Protocol.hysteria2);
      expect(n.obfs, 'salamander');
      expect(n.obfsPassword, 'obpw');
    });
    test('tuic', () {
      final n = parseShareLink(
          'tuic://11111111-2222-3333-4444-555555555555:pw@tw.example.com:443?congestion_control=bbr#TW-TUIC')!;
      expect(n.protocol, Protocol.tuic);
      expect(n.password, 'pw');
      expect(n.congestion, 'bbr');
    });
    test('socks', () {
      final n = parseShareLink('socks://user:pass@127.0.0.1:1080#local')!;
      expect(n.protocol, Protocol.socks);
      expect(n.port, 1080);
    });
    test('invalid returns null', () {
      expect(parseShareLink('not-a-link'), isNull);
      expect(parseShareLink('vmess://!!!'), isNull);
    });
  });

  group('subscription parsing', () {
    test('base64 list', () {
      final sub = b64(
          'trojan://pw@a.example.com:443#A\nss://${b64('aes-128-gcm:pw')}@b.example.com:8388#B');
      final nodes = parseSubscription(sub);
      expect(nodes.length, 2);
    });
    test('clash yaml', () {
      const yaml = '''
proxies:
  - name: JP-Clash
    type: vless
    server: jp.example.com
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: jp.example.com
    network: ws
    ws-opts:
      path: /ws
      headers:
        Host: cdn.example.com
  - name: WG-01
    type: wireguard
    server: wg.example.com
    port: 51820
    ip: 172.16.0.2/32
    private-key: PRIVKEY
    public-key: PUBKEY
''';
      final nodes = parseSubscription(yaml);
      expect(nodes.length, 2);
      expect(nodes[0].network, 'ws');
      expect(nodes[0].host, 'cdn.example.com');
      expect(nodes[1].protocol, Protocol.wireguard);
      expect(nodes[1].privateKey, 'PRIVKEY');
    });
    test('sing-box json', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'trojan',
            'tag': 'HK-SB',
            'server': 'hk.example.com',
            'server_port': 443,
            'password': 'pw',
            'tls': {'enabled': true, 'server_name': 'hk.example.com'}
          },
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['HK-SB']
          },
        ]
      });
      final nodes = parseSubscription(content);
      expect(nodes.length, 1);
      expect(nodes.first.name, 'HK-SB');
    });
  });

  group('smart import (v0.2.2)', () {
    final vmessJson = jsonEncode({
      'v': '2',
      'ps': 'JP-bare',
      'add': 'jp.example.com',
      'port': '443',
      'id': '11111111-2222-3333-4444-555555555555',
      'aid': '0',
      'net': 'tcp',
      'tls': 'tls',
    });

    test('裸 base64 vmess（无 vmess:// 前缀）', () {
      final bare = b64(vmessJson);
      final n = parseShareLink(bare)!;
      expect(n.protocol, Protocol.vmess);
      expect(n.name, 'JP-bare');
      expect(n.server, 'jp.example.com');
      expect(n.port, 443);
      expect(parseSubscription(bare).length, 1);
      expect(classifyImportInput(bare), ImportKind.nodes);
      // 裸 JSON 同样识别。
      expect(parseShareLink(vmessJson)!.protocol, Protocol.vmess);
      expect(classifyImportInput(vmessJson), ImportKind.nodes);
    });

    test('多行链接批量添加（含裸 base64 一行）', () {
      final input = [
        'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=tls#DE',
        'trojan://pw@hk.example.com:443?sni=hk.example.com#HK',
        b64(vmessJson),
        'ss://${b64('aes-128-gcm:pw')}@b.example.com:8388#B',
      ].join('\n');
      final nodes = parseSubscription(input);
      expect(nodes.length, 4);
      expect(nodes.map((n) => n.protocol), [
        Protocol.vless,
        Protocol.trojan,
        Protocol.vmess,
        Protocol.shadowsocks,
      ]);
      expect(classifyImportInput(input), ImportKind.nodes);
    });

    test('订阅 URL 识别为订阅拉取', () {
      expect(classifyImportInput('https://sub.example.com/link?token=abc'),
          ImportKind.subscriptionUrl);
      expect(classifyImportInput('http://sub.example.com/sub'),
          ImportKind.subscriptionUrl);
      // 带 userinfo 的 http 是代理节点，不是订阅。
      expect(classifyImportInput('http://user:pass@127.0.0.1:8080#local'),
          ImportKind.nodes);
    });

    test('单个节点链接与识别不了的输入', () {
      expect(
          classifyImportInput('vmess://${b64(vmessJson)}'), ImportKind.nodes);
      expect(
          classifyImportInput(
              'hysteria2://pw@hy.example.com:443?sni=hy.example.com#HY'),
          ImportKind.nodes);
      expect(classifyImportInput(''), ImportKind.unknown);
      expect(classifyImportInput('随便一段文字'), ImportKind.unknown);
      expect(classifyImportInput(b64('hello world, not a node')),
          ImportKind.unknown);
      expect(supportedImportFormats, contains('vmess://'));
    });
  });

  group('config generation', () {
    final nodes = [
      parseShareLink(
          'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=reality&pbk=PUB&sid=ab&flow=xtls-rprx-vision&sni=www.microsoft.com#DE')!,
      parseShareLink('trojan://pw@hk.example.com:443?sni=hk.example.com#HK')!,
    ];
    test('global mode final=proxy, selector default', () {
      final c = generateSingBoxConfig(nodes, nodes[1].id, ProxyMode.global);
      expect((c['route'] as Map)['final'], 'proxy');
      final sel = (c['outbounds'] as List).first as Map;
      expect(sel['default'], nodes[1].tag);
      expect((c['outbounds'] as List).length, 5);
    });
    test('bypassCn has cn rule direct', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.bypassCn);
      final rules = (c['route'] as Map)['rules'] as List;
      expect(
          rules.any((r) =>
              (r as Map)['outbound'] == 'direct' && r['rule_set'] != null),
          isTrue);
    });
    test('direct mode final=direct', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.direct);
      expect((c['route'] as Map)['final'], 'direct');
    });
    test('rule mode blocks ads', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.rule);
      final rules = (c['route'] as Map)['rules'] as List;
      expect(rules.any((r) => (r as Map)['outbound'] == 'block'), isTrue);
    });
    test('reality outbound fields', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global);
      final ob = (c['outbounds'] as List)
          .firstWhere((o) => (o as Map)['type'] == 'vless') as Map;
      expect(((ob['tls'] as Map)['reality'] as Map)['public_key'], 'PUB');
      expect(ob['flow'], 'xtls-rprx-vision');
      // Reality 无 fp 也必须带 uTLS（默认 chrome），否则核心拒绝启动。
      expect(((ob['tls'] as Map)['utls'] as Map)['fingerprint'], 'chrome');
    });
    test('tun inbound optional', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          options: const ConfigOptions(tun: true));
      expect((c['inbounds'] as List).any((i) => (i as Map)['type'] == 'tun'),
          isTrue);
    });
    test('config is json encodable', () {
      expect(
          () => jsonEncode(generateSingBoxConfig(nodes, null, ProxyMode.rule)),
          returnsNormally);
    });
  });

  group('node store & latency', () {
    test('crud + fastest', () {
      final store = NodeStore();
      final a = parseShareLink('trojan://pw@a.example.com:443#A')!
        ..latencyMs = 300;
      final b = parseShareLink('trojan://pw@b.example.com:443#B')!
        ..latencyMs = 80;
      store.addAll([a, b]);
      expect(store.fastest()!.name, 'B');
      expect(store.update(b.copy()..name = 'B2'), isTrue);
      expect(store.byId(b.id)!.name, 'B2');
      expect(store.remove(a.id), isTrue);
      expect(store.nodes.length, 1);
    });
    test('latency levels', () {
      expect(latencyLevel(100), LatencyLevel.good);
      expect(latencyLevel(200), LatencyLevel.medium);
      expect(latencyLevel(500), LatencyLevel.bad);
      expect(latencyLevel(null), LatencyLevel.unknown);
    });
    test('json roundtrip', () {
      final n = parseShareLink(
          'hysteria2://pw@kr.example.com:443?obfs=salamander&obfs-password=x#KR')!;
      final m = ProxyNode.fromJson(n.toJson());
      expect(m.name, 'KR');
      expect(m.obfsPassword, 'x');
    });
  });

  group('sing-box 1.14 compat (v0.2.0 本机实测回归)', () {
    test('global/direct 不带远程规则集，bypass/rule 才带', () {
      final nodes = [parseShareLink('trojan://pw@a.example.com:443#A')!];
      for (final mode in [ProxyMode.global, ProxyMode.direct]) {
        final c = generateSingBoxConfig(nodes, null, mode);
        expect((c['route'] as Map).containsKey('rule_set'), isFalse);
        expect(c.containsKey('http_clients'), isFalse);
      }
      final c = generateSingBoxConfig(nodes, null, ProxyMode.bypassCn);
      expect(((c['route'] as Map)['rule_set'] as List).length, 2);
      expect((c['route'] as Map)['default_http_client'], 'rule-set-client');
    });
    test('v1.1.1 本地规则集：local 类型零网络，缺失降级全局', () {
      final nodes = [parseShareLink('trojan://pw@a.example.com:443#A')!];
      final c = generateSingBoxConfig(nodes, null, ProxyMode.bypassCn,
          options: const ConfigOptions(ruleSetDir: '/data/rules'));
      final sets = ((c['route'] as Map)['rule_set'] as List).cast<Map>();
      expect(sets.length, 2);
      expect(sets.every((e) => e['type'] == 'local'), isTrue);
      expect(sets.first['path'], '/data/rules/geosite-cn.srs');
      expect(c.containsKey('http_clients'), isFalse);
      expect((c['route'] as Map).containsKey('default_http_client'), isFalse);
      // 规则集缺失/损坏：降级全局，不带 rule_set 引用照常启动
      final d = generateSingBoxConfig(nodes, null, ProxyMode.rule,
          options: const ConfigOptions(ruleSetsEnabled: false));
      expect((d['route'] as Map).containsKey('rule_set'), isFalse);
      expect((d['route'] as Map)['final'], 'proxy');
      expect((d['dns'] as Map).containsKey('rules'), isFalse);
    });
    test('default_domain_resolver 与 clash_api', () {
      // 空节点 fail-closed 明确报错（空 selector 核心起不来），
      // 不再生成带病配置；本测试给一个节点验 resolver/clash_api。
      expect(() => generateSingBoxConfig(const [], null, ProxyMode.direct),
          throwsArgumentError);
      final nodes = [parseShareLink('trojan://pw@a.example.com:443#A')!];
      final c = generateSingBoxConfig(nodes, null, ProxyMode.direct);
      expect((c['route'] as Map)['default_domain_resolver'],
          {'server': 'dns-local', 'strategy': 'prefer_ipv4'});
      final api = ((c['experimental'] as Map)['clash_api'] as Map);
      expect(api['external_controller'], '127.0.0.1:9090');
    });
    test('wireguard 走 endpoints 不进 outbounds', () {
      final wg = ProxyNode(
          id: 'wg1',
          name: 'WG',
          protocol: Protocol.wireguard,
          server: 'wg.example.com',
          port: 51820,
          privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
          peerPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
          localAddress: '172.16.0.2/32');
      final c = generateSingBoxConfig([wg], wg.id, ProxyMode.global);
      expect((c['endpoints'] as List).length, 1);
      expect(
          (c['outbounds'] as List)
              .any((o) => (o as Map)['type'] == 'wireguard'),
          isFalse);
    });
    test('同批节点 tag 不碰撞', () {
      final nodes = parseSubscription(
          'trojan://pw@a.example.com:443#A\ntrojan://pw@b.example.com:443#B\ntrojan://pw@c.example.com:443#C');
      final tags = nodes.map((n) => n.tag).toSet();
      expect(tags.length, nodes.length);
    });
  });

  group('vmess fields (v0.2.3)', () {
    test('scy/type/aid 解析并透传到配置', () {
      final n = parseShareLink(
          'vmess://eyJ2IjogIjIiLCAicHMiOiAiVk0iLCAiYWRkIjogInZtLmV4YW1wbGUuY29tIiwgInBvcnQiOiAiNDQzIiwgImlkIjogIjExMTExMTExLTIyMjItMzMzMy00NDQ0LTU1NTU1NTU1NTU1NSIsICJhaWQiOiAiMiIsICJzY3kiOiAiYWVzLTEyOC1nY20iLCAibmV0IjogIndzIiwgInR5cGUiOiAibm9uZSIsICJob3N0IjogImNkbi5leGFtcGxlLmNvbSIsICJwYXRoIjogIi93cyIsICJ0bHMiOiAidGxzIiwgInNuaSI6ICJzLmV4YW1wbGUuY29tIn0=')!;
      expect(n.security, 'aes-128-gcm');
      expect(n.headerType, 'none');
      expect(n.alterId, 2);
      final c = generateSingBoxConfig([n], n.id, ProxyMode.global);
      final o = (c['outbounds'] as List)
          .firstWhere((e) => (e as Map)['type'] == 'vmess') as Map;
      expect(o['security'], 'aes-128-gcm');
      expect(o['alter_id'], 2);
      expect((o['transport'] as Map)['type'], 'ws');
      expect(((o['transport'] as Map)['headers'] as Map)['Host'],
          'cdn.example.com');
      // json 往返不丢字段
      final m = ProxyNode.fromJson(n.toJson());
      expect(m.security, 'aes-128-gcm');
      expect(m.headerType, 'none');
    });
    test('未知 scy 回退 auto，空 host/path 不生成空头', () {
      final n = ProxyNode(
          id: 'v1',
          name: 'V',
          protocol: Protocol.vmess,
          server: 'a.example.com',
          port: 443,
          uuid: 'u',
          security: 'bogus',
          network: 'ws',
          host: '',
          path: '');
      final c = generateSingBoxConfig([n], n.id, ProxyMode.global);
      final o = (c['outbounds'] as List)
          .firstWhere((e) => (e as Map)['type'] == 'vmess') as Map;
      expect(o['security'], 'auto');
      expect((o['transport'] as Map).containsKey('headers'), isFalse);
      expect((o['transport'] as Map).containsKey('path'), isFalse);
    });
    test('h2 映射 http transport，kcp 明确报错', () {
      final h2 = ProxyNode(
          id: 'v2',
          name: 'H2',
          protocol: Protocol.vmess,
          server: 'a.example.com',
          port: 443,
          uuid: 'u',
          network: 'h2',
          host: 'h.example.com',
          path: '/h2',
          tls: true);
      final c = generateSingBoxConfig([h2], h2.id, ProxyMode.global);
      final o = (c['outbounds'] as List)
          .firstWhere((e) => (e as Map)['type'] == 'vmess') as Map;
      expect((o['transport'] as Map)['type'], 'http');
      final kcp = ProxyNode(
          id: 'v3',
          name: 'K',
          protocol: Protocol.vmess,
          server: 'a.example.com',
          port: 443,
          uuid: 'u',
          network: 'kcp');
      expect(() => generateSingBoxConfig([kcp], kcp.id, ProxyMode.global),
          throwsArgumentError);
    });
  });
}
