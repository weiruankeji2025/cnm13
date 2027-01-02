import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.8 微信反复断网修复', () {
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

    int rejectIndex(List<Map> rules) =>
        rules.indexWhere((r) => r['action'] == 'reject');

    test('绕过大陆/规则模式无 QUIC/STUN/DoT reject，全局保留、直连无', () {
      // 微信 HTTPDNS 直连 IP、geoip 漏判港澳/海外节点时，
      // reject 会杀其 QUIC/STUN 并反复重试（v1.1.7 真机）。
      expect(rejectIndex(rulesFor(ProxyMode.bypassCn)), greaterThanOrEqualTo(0));
      expect(rejectIndex(rulesFor(ProxyMode.rule)), greaterThanOrEqualTo(0));
      expect(rejectIndex(rulesFor(ProxyMode.global)),
          greaterThanOrEqualTo(0));
      expect(rejectIndex(rulesFor(ProxyMode.direct)), -1);
    });

    test('绕过大陆：国内直连规则仍在、final 走代理', () {
      final config = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        ProxyMode.bypassCn,
        options: const ConfigOptions(tun: true),
      );
      final route = config['route'] as Map;
      expect(route['final'], 'proxy');
      final rules = (route['rules'] as List).cast<Map>();
      expect(
          rules.any((r) =>
              r['outbound'] == 'direct' &&
              (r['rule_set'] as List? ?? const [])
                  .contains('geosite-cn')),
          isTrue);
    });

    test('Xray 配置同步：绕过大陆无 QUIC block，全局保留', () {
      List<Map> xrayRules(ProxyMode mode) {
        final config = generateXrayConfig(
          nodes,
          nodes.single.id,
          mode,
          options: const ConfigOptions(tun: true),
        );
        return (((config['routing'] as Map)['rules']) as List).cast<Map>();
      }

      bool hasQuicBlock(List<Map> rules) => rules.any((r) =>
          r['network'] == 'udp' &&
          r['port'] == '443' &&
          r['outboundTag'] == 'block');
      expect(hasQuicBlock(xrayRules(ProxyMode.bypassCn)), isTrue);
      expect(hasQuicBlock(xrayRules(ProxyMode.rule)), isTrue);
      expect(hasQuicBlock(xrayRules(ProxyMode.global)), isTrue);
      expect(hasQuicBlock(xrayRules(ProxyMode.direct)), isFalse);
    });
  });
}
