import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.10 国内直连全链路', () {
    final nodes = parseSubscription(
        'vless://00000000-0000-4000-8000-000000000001@example.com:443'
        '?security=tls&sni=example.com#n1');

    Map configFor(ProxyMode mode) => generateSingBoxConfig(
          nodes,
          nodes.single.id,
          mode,
          options: const ConfigOptions(tun: true),
        );

    test('绕过大陆/规则：无 reject，腾讯域名直连在规则集直连之前', () {
      for (final mode in [ProxyMode.bypassCn, ProxyMode.rule]) {
        final rules =
            ((configFor(mode)['route'] as Map)['rules'] as List).cast<Map>();
        expect(rules.any((r) => r['action'] == 'reject'), isFalse);
        final tencent = rules.indexWhere((r) =>
            r['outbound'] == 'direct' &&
            (r['domain_suffix'] as List? ?? const [])
                .contains('servicewechat.com'));
        final cn = rules.indexWhere((r) =>
            r['outbound'] == 'direct' &&
            (r['rule_set'] as List? ?? const []).contains('geosite-cn'));
        expect(tencent, greaterThanOrEqualTo(0));
        expect(cn, greaterThan(tencent));
      }
    });

    test('DNS：腾讯域名走本地 DNS 且排在 geosite-cn 之前', () {
      final dns = configFor(ProxyMode.bypassCn)['dns'] as Map;
      final rules = (dns['rules'] as List).cast<Map>();
      expect(
          (rules.first['domain_suffix'] as List).contains('weixinbridge.com'),
          isTrue);
      expect(rules.first['server'], 'dns-local');
    });

    test('direct 出站为裸 direct（无 domain_resolver）', () {
      final outbounds =
          (configFor(ProxyMode.bypassCn)['outbounds'] as List).cast<Map>();
      final direct = outbounds.firstWhere((o) => o['tag'] == 'direct');
      expect(direct.containsKey('domain_resolver'), isFalse);
    });

    test('全局仍有 reject 且无腾讯直连规则', () {
      final rules = ((configFor(ProxyMode.global)['route'] as Map)['rules']
              as List)
          .cast<Map>();
      expect(rules.any((r) => r['action'] == 'reject'), isTrue);
      expect(
          rules.any((r) =>
              (r['domain_suffix'] as List? ?? const [])
                  .contains('servicewechat.com')),
          isFalse);
    });
  });
}
