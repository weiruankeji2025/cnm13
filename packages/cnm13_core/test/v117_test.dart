import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.7 国内流量干扰修复', () {
    final nodes = parseSubscription(
        'vless://00000000-0000-4000-8000-000000000001@example.com:443'
        '?security=tls&sni=example.com#n1');

    List<Map> rulesFor(ProxyMode mode) {
      final config = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        mode,
        options: const ConfigOptions(tun: true),
      );
      return ((config['route'] as Map)['rules'] as List).cast<Map>();
    }

    int cnDirectIndex(List<Map> rules) => rules.indexWhere((r) =>
        r['outbound'] == 'direct' &&
        (r['rule_set'] as List? ?? const []).contains('geosite-cn'));
    int rejectIndex(List<Map> rules) =>
        rules.indexWhere((r) => r['action'] == 'reject');

    test('绕过大陆：国内直连排在 QUIC/STUN/DoT reject 之前', () {
      final rules = rulesFor(ProxyMode.bypassCn);
      expect(cnDirectIndex(rules), greaterThanOrEqualTo(0));
      expect(rejectIndex(rules), greaterThan(cnDirectIndex(rules)),
          reason: 'reject 在前会杀国内 QUIC（微信图片反复拉取）');
    });

    test('规则模式：国内直连排在 reject 之前，广告拦截仍在直连之前', () {
      final rules = rulesFor(ProxyMode.rule);
      final adsIndex = rules.indexWhere((r) =>
          (r['rule_set'] as List? ?? const [])
              .contains('geosite-category-ads-all'));
      expect(adsIndex, greaterThanOrEqualTo(0));
      expect(adsIndex, lessThan(cnDirectIndex(rules)));
      expect(rejectIndex(rules), greaterThan(cnDirectIndex(rules)));
    });

    test('全局模式：仍有 reject 且无国内直连；直连模式：无 reject', () {
      final global = rulesFor(ProxyMode.global);
      expect(rejectIndex(global), greaterThanOrEqualTo(0));
      expect(cnDirectIndex(global), -1);
      expect(rejectIndex(rulesFor(ProxyMode.direct)), -1);
    });

    test('reject 仍覆盖 853/udp443/stun（只拦未命中直连的境外流量）', () {
      final rules = rulesFor(ProxyMode.bypassCn);
      final reject = rules[rejectIndex(rules)];
      final sub = (reject['rules'] as List).cast<Map>();
      expect(sub.any((r) => r['port'] == 853), isTrue);
      expect(
          sub.any((r) => r['network'] == 'udp' && r['port'] == 443), isTrue);
      expect(sub.any((r) => r['protocol'] == 'stun'), isTrue);
    });

    test('DNS：geosite-cn 走本地 DNS，其余 final 远程', () {
      final config = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        ProxyMode.bypassCn,
        options: const ConfigOptions(tun: true),
      );
      final dns = config['dns'] as Map;
      final dnsRules = (dns['rules'] as List).cast<Map>();
      expect(
          dnsRules.any((r) =>
              (r['rule_set'] as List? ?? const []).contains('geosite-cn') &&
              r['server'] == 'dns-local'),
          isTrue);
      expect(dns['final'], 'dns-remote');
    });
  });
}
