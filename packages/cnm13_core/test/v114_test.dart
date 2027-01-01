import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.4 解析/配置修复', () {
    test('Clash reality-opts 无 tls:true 也生成 tls+reality', () {
      final nodes = parseClashYaml('''
proxies:
  - name: r1
    type: vless
    server: example.com
    port: 443
    uuid: 00000000-0000-4000-8000-000000000001
    network: tcp
    servername: www.example.com
    reality-opts:
      public-key: PUBKEY
      short-id: ab12
''');
      expect(nodes, hasLength(1));
      expect(nodes.single.tls, isTrue);
      final c = generateSingBoxConfig(nodes, nodes.single.id, ProxyMode.global);
      final out = (c['outbounds'] as List).cast<Map>().last;
      expect((out['tls'] as Map)['enabled'], isTrue);
      expect(((out['tls'] as Map)['reality'] as Map)['public_key'], 'PUBKEY');
    });

    test('Clash VMess cipher 进 security 不进 method', () {
      final nodes = parseClashYaml('''
proxies:
  - name: v1
    type: vmess
    server: example.com
    port: 443
    uuid: 00000000-0000-4000-8000-000000000002
    alterId: 0
    cipher: chacha20-poly1305
    network: tcp
''');
      expect(nodes.single.security, 'chacha20-poly1305');
      expect(nodes.single.method, isNull);
    });

    test('SS plugin 链接解析并生成 outbound plugin', () {
      final n = parseShareLink(
          'ss://YWVzLTI1Ni1nY206cGFzcw@example.com:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dcdn.example.com#ss1');
      expect(n, isNotNull);
      expect(n!.plugin, 'obfs-local');
      expect(n.pluginOpts, contains('obfs=http'));
      final c = generateSingBoxConfig([n], n.id, ProxyMode.global);
      final out = (c['outbounds'] as List).cast<Map>().last;
      expect(out['plugin'], 'obfs-local');
      expect(out['plugin_opts'], contains('obfs-host='));
    });

    test('trojan 无 tls 标志也强制 tls；DoH 带 SNI', () {
      final n = ProxyNode(
          id: 't1',
          name: 't1',
          protocol: Protocol.trojan,
          server: 'example.com',
          port: 443,
          password: 'pw');
      final c = generateSingBoxConfig([n], 't1', ProxyMode.bypassCn);
      final out = (c['outbounds'] as List).cast<Map>().last;
      expect((out['tls'] as Map)['enabled'], isTrue);
      final dns = ((c['dns'] as Map)['servers'] as List).cast<Map>().first;
      expect(((dns['tls'] as Map)['server_name']), 'cloudflare-dns.com');
    });
  });
}
