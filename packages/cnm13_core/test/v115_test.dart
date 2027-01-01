import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  group('v1.1.5 连上秒断修复', () {
    final nodes = parseSubscription(
        'vless://00000000-0000-4000-8000-000000000001@example.com:443'
        '?security=tls&sni=example.com#n1');

    test('selector/urltest 钉死 interrupt_exist_connections=false', () {
      final c = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        ProxyMode.global,
        groups: defaultStrategyGroups(),
        activeGroupId: 'manual',
      );
      final outbounds = (c['outbounds'] as List).cast<Map>();
      for (final o in outbounds.where(
          (o) => o['type'] == 'selector' || o['type'] == 'urltest')) {
        expect(o['interrupt_exist_connections'], isFalse,
            reason: '${o['tag']} 切换不得中断存量连接');
      }
    });

    test('urltest 间隔下限 60s，不频繁切换出口', () {
      final auto = StrategyGroup(
          id: 'auto',
          name: '自动选择',
          kind: StrategyKind.auto,
          intervalSeconds: 10);
      final c = generateSingBoxConfig(
        nodes,
        nodes.single.id,
        ProxyMode.global,
        groups: [auto],
        activeGroupId: 'auto',
      );
      final urltest = (c['outbounds'] as List)
          .cast<Map>()
          .firstWhere((o) => o['type'] == 'urltest');
      expect(urltest['interval'], '1m');
    });
  });
}
