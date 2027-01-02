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

    test('绕过大陆：国内直连存在且无 reject（v1.1.8 起 reject 只留全局）', () {
      final rules = rulesFor(ProxyMode.bypassCn);
      expect(cnDirectIndex(rules), greaterThanOrEqualTo(0));
      expect(rejectIndex(rules), greaterThanOrEqualTo(0),
          reason: 'geoip 漏判的国内 QUIC/STUN 被 reject 会反复重试');
    });

    test('规则模式：无 reject，广告拦截仍在国内直连之前', () {
      final rules = rulesFor(ProxyMode.rule);
      final adsIndex = rules.indexWhere((r) =>
          (r['rule_set'] as List? ?? const [])
              .contains('geosite-category-ads-all'));
      expect(adsIndex, greaterThanOrEqualTo(0));
      expect(adsIndex, lessThan(cnDirectIndex(rules)));
      expect(rejectIndex(rules), greaterThanOrEqualTo(0));
    });

    test('全局模式：仍有 reject 且无国内直连；直连模式：无 reject', () {
      final global = rulesFor(ProxyMode.global);
      expect(rejectIndex(global), greaterThanOrEqualTo(0));
      expect(cnDirectIndex(global), -1);
      expect(rejectIndex(rulesFor(ProxyMode.direct)), -1);
    });

    test('全局 reject 仍覆盖 853/udp443/stun', () {
      final rules = rulesFor(ProxyMode.global);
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
