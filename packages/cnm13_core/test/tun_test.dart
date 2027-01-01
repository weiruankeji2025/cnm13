import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

ProxyNode _node() => ProxyNode(
      id: 'n1',
      name: 'test',
      protocol: Protocol.vless,
      server: 'example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
    );

void main() {
  group('TUN 配置生成', () {
    test('tun inbound 含 auto_route/strict_route/固定网卡名/mtu', () {
      final c = generateSingBoxConfig([_node()], 'n1', ProxyMode.global,
          options: const ConfigOptions(tun: true));
      final tun = (c['inbounds'] as List)
          .cast<Map>()
          .firstWhere((i) => i['type'] == 'tun');
      expect(tun['auto_route'], isTrue);
      expect(tun['strict_route'], isTrue);
      expect(tun['interface_name'], 'cnm13-tun');
      expect(tun['mtu'], 9000);
      expect(tun['address'], ['172.19.0.1/30', 'fdfe:dcba:9876::1/126']);
      expect(tun['dns_mode'], 'hijack');
      expect(tun['dns_address'], ['172.19.0.2', 'fdfe:dcba:9876::2']);
      expect(tun['route_address'], ['0.0.0.0/0', '::/0']);
      // mixed 入站保留（本地代理/自检仍可用）
      expect(
          (c['inbounds'] as List).any((i) => (i as Map)['type'] == 'mixed'),
          isTrue);
      // 防回环：auto_detect_interface 必须开
      expect((c['route'] as Map)['auto_detect_interface'], isTrue);
    });

    test('tun 开时劫持 53 端口 DNS，关时无此规则', () {
      final on = generateSingBoxConfig([_node()], 'n1', ProxyMode.rule,
          options: const ConfigOptions(tun: true));
      final rules = ((on['route'] as Map)['rules'] as List).cast<Map>();
      expect(
          rules.any((r) => r['port'] == 53 && r['action'] == 'hijack-dns'),
          isTrue);
      final off = generateSingBoxConfig([_node()], 'n1', ProxyMode.rule);
      final offRules = ((off['route'] as Map)['rules'] as List).cast<Map>();
      expect(offRules.any((r) => r['action'] == 'hijack-dns'), isFalse);
      expect(
          (off['inbounds'] as List).any((i) => (i as Map)['type'] == 'tun'),
          isFalse);
    });
  });

  group('TUN 与系统代理互斥/提权决策', () {
    TunPlan plan({
      bool tun = true,
      SystemProxyMode proxy = SystemProxyMode.auto,
      bool windows = true,
      bool mobile = false,
      bool elevated = true,
      bool xray = false,
    }) =>
        resolveTunPlan(
          tunEnabled: tun,
          systemProxyMode: proxy,
          isWindows: windows,
          isMobile: mobile,
          isElevated: elevated,
          coreIsXray: xray,
        );

    test('TUN 开强制系统代理 off（auto/pac 都压掉）', () {
      expect(plan().effectiveSystemProxyMode, SystemProxyMode.off);
      expect(plan(proxy: SystemProxyMode.pac).effectiveSystemProxyMode,
          SystemProxyMode.off);
    });

    test('TUN 关恢复用户原系统代理模式', () {
      expect(plan(tun: false).effectiveSystemProxyMode,
          SystemProxyMode.auto);
      expect(
          plan(tun: false, proxy: SystemProxyMode.pac)
              .effectiveSystemProxyMode,
          SystemProxyMode.pac);
    });

    test('Windows 非管理员开 TUN 需提权，管理员不需要', () {
      expect(plan(elevated: false).needsElevation, isTrue);
      expect(plan(elevated: true).needsElevation, isFalse);
      expect(plan(tun: false, elevated: false).needsElevation, isFalse);
    });

    test('非 Windows 桌面开 TUN 不走 Windows 提权', () {
      expect(plan(windows: false, elevated: false).needsElevation, isFalse);
    });

    test('移动端 TUN 恒开且不需管理员、系统代理互斥', () {
      final p = plan(tun: false, mobile: true, windows: false,
          elevated: false);
      expect(p.tunEnabled, isTrue);
      expect(p.needsElevation, isFalse);
      expect(p.effectiveSystemProxyMode, SystemProxyMode.off);
    });

    test('Xray + TUN 明确拦截报错', () {
      final p = plan(xray: true);
      expect(p.blockingError, contains('Xray'));
      expect(plan(tun: false, xray: true).blockingError, isNull);
    });
  });
}
