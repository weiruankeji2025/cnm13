import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.6 对齐官方 SFA/sing-box 1.14.12', () {
    final nodes = parseSubscription(
        'vless://00000000-0000-4000-8000-000000000001@example.com:443'
        '?security=tls&sni=example.com#n1');

    Map tunConfig() => generateSingBoxConfig(
          nodes,
          nodes.single.id,
          ProxyMode.bypassCn,
          options: const ConfigOptions(tun: true),
        );

    test('tun 不写 dns_mode/dns_address，走核心默认 hijack', () {
      final tun = (tunConfig()['inbounds'] as List)
          .cast<Map>()
          .firstWhere((i) => i['type'] == 'tun');
      expect(tun.containsKey('dns_mode'), isFalse);
      expect(tun.containsKey('dns_address'), isFalse);
      expect(tun['auto_route'], isTrue);
    });

    test('sniff 不限 sniffer，protocol dns + port53 双 hijack', () {
      final rules =
          ((tunConfig()['route'] as Map)['rules'] as List).cast<Map>();
      final sniff = rules.firstWhere((r) => r['action'] == 'sniff');
      expect(sniff.containsKey('sniffer'), isFalse);
      expect(
          rules.any(
              (r) => r['protocol'] == 'dns' && r['action'] == 'hijack-dns'),
          isTrue);
      expect(
          rules.any((r) => r['port'] == 53 && r['action'] == 'hijack-dns'),
          isTrue);
    });

    test('全局模式 853/udp443/stun 用 logical reject（v1.1.8 起绕过大陆不拦）', () {
      final cfg = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        ProxyMode.global,
        options: const ConfigOptions(tun: true),
      );
      final rules = ((cfg['route'] as Map)['rules'] as List).cast<Map>();
      final reject = rules.firstWhere((r) => r['action'] == 'reject');
      expect(reject['type'], 'logical');
      final sub = (reject['rules'] as List).cast<Map>();
      expect(sub.any((r) => r['port'] == 853), isTrue);
      expect(
          sub.any((r) => r['network'] == 'udp' && r['port'] == 443), isTrue);
      expect(sub.any((r) => r['protocol'] == 'stun'), isTrue);
    });
  });
}
