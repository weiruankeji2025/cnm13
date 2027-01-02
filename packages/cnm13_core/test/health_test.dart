import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

ProxyNode _node() => ProxyNode(
      id: 'n1',
      name: '香港 01',
      protocol: Protocol.vless,
      server: 'hk.example.com',
      port: 443,
      uuid: '00000000-0000-0000-0000-000000000001',
      tls: true,
      sni: 'hk.example.com',
    );

void main() {
  group('健康探活判定', () {
    test('成功真连通，失败两次不稳定，三次假连接触发一次重连', () {
      final h = HealthTracker();
      expect(h.state, HealthState.unknown);
      expect(h.record(true, ms: 603), isFalse);
      expect(h.state, HealthState.ok);
      expect(h.label, contains('603'));
      expect(h.record(false), isFalse);
      expect(h.record(false), isFalse);
      expect(h.state, HealthState.degraded);
      expect(h.record(false), isTrue); // 第 3 次触发自动重连
      expect(h.state, HealthState.down);
      expect(h.record(false), isFalse); // 同轮不重复触发
      expect(h.record(true, ms: 120), isFalse);
      expect(h.state, HealthState.ok);
      expect(h.consecutiveFailures, 0);
    });

    test('藏托盘期间探活失败不触发重连，恢复后清零复探', () {
      final h = HealthTracker();
      expect(h.record(true, ms: 167), isFalse);
      // 隐藏期连续失败（定时器节流误判）绝不拆连接
      for (var i = 0; i < 5; i++) {
        expect(h.record(false, allowReconnect: false), isFalse);
      }
      h.reset(); // 窗口恢复
      expect(h.state, HealthState.unknown);
      expect(h.record(true, ms: 150), isFalse);
      expect(h.state, HealthState.ok);
      // 可见状态下真故障仍触发
      expect(h.record(false), isFalse);
      expect(h.record(false), isFalse);
      expect(h.record(false), isTrue);
    });
  });

  group('稳定性配置', () {
    test('sing-box 全局阻断 QUIC(UDP/443)，绕过大陆/直连不拦（v1.1.8）', () {
      final cfg = generateSingBoxConfig([_node()], 'n1', ProxyMode.global);
      final rules = (cfg['route'] as Map)['rules'] as List;
      expect(rules.any((r) => r['action'] == 'reject'), isTrue);
      final bypass =
          generateSingBoxConfig([_node()], 'n1', ProxyMode.bypassCn);
      final bRules = (bypass['route'] as Map)['rules'] as List;
      expect(bRules.any((r) => r['action'] == 'reject'), isFalse);
      final direct = generateSingBoxConfig([_node()], 'n1', ProxyMode.direct);
      final dRules = (direct['route'] as Map)['rules'] as List;
      expect(dRules.any((r) => r['port'] == 443), isFalse);
    });

    test('Xray 全局阻断 QUIC，绕过大陆不拦（v1.1.8）', () {
      final cfg = generateXrayConfig([_node()], 'n1', ProxyMode.global);
      final rules = (cfg['routing'] as Map)['rules'] as List;
      expect(
          rules.any((r) =>
              r['network'] == 'udp' &&
              r['port'] == '443' &&
              r['outboundTag'] == 'block'),
          isTrue);
    });

    test('TCP Fast Open 默认关（防中间盒丢 SYN 假连接）', () {
      expect(AppSettings().tcpFastOpen, isFalse);
      expect(const ConfigOptions().tcpFastOpen, isFalse);
      final cfg = generateSingBoxConfig([_node()], 'n1', ProxyMode.global);
      final outbounds = cfg['outbounds'] as List;
      expect(outbounds.any((o) => o['tcp_fast_open'] == true), isFalse);
    });
  });

  test('真延迟与 TCP 延迟分别持久化', () {
    final n = _node()
      ..latencyMs = 80
      ..realLatencyMs = 603;
    final back = ProxyNode.fromJson(n.toJson());
    expect(back.latencyMs, 80);
    expect(back.realLatencyMs, 603);
    expect(realLatencyTargets.first, contains('generate_204'));
  });
}
