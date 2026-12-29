import 'dart:convert';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

ProxyNode node({
  String id = 'n1',
  Protocol protocol = Protocol.vless,
  String? network = 'tcp',
  String? flow,
  bool tls = false,
  String? sni,
  String? publicKey,
  String? shortId,
  String? fingerprint,
  String? path,
  String? host,
  String? extra,
  String? transportMode,
  String? seed,
  String? headerType,
  String? password,
  String? method,
  String? obfs,
  String? obfsPassword,
}) =>
    ProxyNode(
      id: id,
      name: '节点$id',
      protocol: protocol,
      server: 'example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      password: password ?? 'pw',
      method: method,
      flow: flow,
      network: network,
      path: path,
      host: host,
      tls: tls,
      sni: sni,
      fingerprint: fingerprint,
      publicKey: publicKey,
      shortId: shortId,
      obfs: obfs,
      obfsPassword: obfsPassword,
      extra: extra,
      transportMode: transportMode,
      seed: seed,
      headerType: headerType,
    );

Map<String, dynamic> outboundOf(Map<String, dynamic> config, String tag) =>
    (config['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((o) => o['tag'] == tag);

void main() {
  group('Xray 配置生成（v0.8.0，flat settings）', () {
    test('VLESS XHTTP+REALITY：flat settings、无 vnext、extra 解析', () {
      final n = node(
        network: 'xhttp',
        flow: 'xtls-rprx-vision',
        tls: true,
        sni: 'www.microsoft.com',
        publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        shortId: 'abcd',
        path: '/xh',
        host: 'example.com',
        transportMode: 'auto',
        extra: '{"xPaddingBytes":"100-1000"}',
      );
      final config = generateXrayConfig([n], n.id, ProxyMode.global);
      final proxy = outboundOf(config, 'proxy');
      expect(proxy['protocol'], 'vless');
      final settings = proxy['settings'] as Map;
      expect(settings['address'], 'example.com');
      expect(settings['id'], n.uuid);
      expect(settings.containsKey('vnext'), isFalse);
      final stream = proxy['streamSettings'] as Map;
      expect(stream['network'], 'xhttp');
      expect(stream['security'], 'reality');
      expect((stream['realitySettings'] as Map)['publicKey'], n.publicKey);
      final xhttp = stream['xhttpSettings'] as Map;
      expect(xhttp['mode'], 'auto');
      expect((xhttp['extra'] as Map)['xPaddingBytes'], '100-1000');
      // 整份配置 JSON 可序列化且不含旧嵌套键。
      final text = jsonEncode(config);
      expect(text.contains('"vnext"'), isFalse);
      for (final o in config['outbounds'] as List) {
        expect(((o as Map)['settings'] as Map?)?.containsKey('servers') ?? false, isFalse);
      }
    });

    test('VMess mKCP：seed/header 映射，sing-box 明确报错提示切 Xray', () {
      final n = node(
        protocol: Protocol.vmess,
        network: 'kcp',
        seed: 'seed123',
        headerType: 'srtp',
      );
      final config = generateXrayConfig([n], n.id, ProxyMode.global);
      final stream = outboundOf(config, 'proxy')['streamSettings'] as Map;
      expect(stream['network'], 'kcp');
      expect((stream['kcpSettings'] as Map)['seed'], 'seed123');
      expect(((stream['kcpSettings'] as Map)['header'] as Map)['type'],
          'srtp');
      expect(coreSupportError(n, CoreKind.singBox), contains('切换到 Xray'));
      expect(
          () => generateSingBoxConfig([n], n.id, ProxyMode.global),
          throwsArgumentError);
    });

    test('XHTTP 节点 sing-box 报错提示切 Xray，nodeRequiresXray 判定', () {
      final n = node(network: 'xhttp');
      expect(nodeRequiresXray(n), isTrue);
      expect(coreSupportError(n, CoreKind.singBox), contains('Xray'));
      expect(coreSupportError(n, CoreKind.xray), isNull);
    });

    test('TUIC/AnyTLS 在 Xray 下明确报错；列表中不可用节点不拖垮配置', () {
      final tuic = node(id: 't', protocol: Protocol.tuic);
      final anytls = node(id: 'a', protocol: Protocol.anytls);
      final good = node(id: 'g');
      expect(coreSupportError(tuic, CoreKind.xray), contains('sing-box'));
      expect(coreSupportError(anytls, CoreKind.xray), contains('sing-box'));
      expect(() => generateXrayConfig([tuic], tuic.id, ProxyMode.global),
          throwsArgumentError);
      final config =
          generateXrayConfig([good, tuic, anytls], good.id, ProxyMode.global);
      final tags = [
        for (final o in config['outbounds'] as List) (o as Map)['tag'],
      ];
      expect(tags, contains(good.tag));
      expect(tags, isNot(contains(tuic.tag)));
    });

    test('Hysteria2：hysteria 协议+传输+salamander finalmask', () {
      final n = node(
        protocol: Protocol.hysteria2,
        network: null,
        tls: true,
        sni: 'example.com',
        obfs: 'salamander',
        obfsPassword: 'obfspw',
      );
      final config = generateXrayConfig([n], n.id, ProxyMode.global);
      final proxy = outboundOf(config, 'proxy');
      expect(proxy['protocol'], 'hysteria');
      final stream = proxy['streamSettings'] as Map;
      expect(stream['network'], 'hysteria');
      expect((stream['hysteriaSettings'] as Map)['auth'], 'pw');
      final udp = ((stream['finalmask'] as Map)['udp'] as List).first as Map;
      expect(udp['type'], 'salamander');
    });

    test('入站 mixed+Stats API，绕过大陆路由 geosite/geoip cn 直连', () {
      final n = node();
      final config = generateXrayConfig([n], n.id, ProxyMode.bypassCn);
      final inbounds = (config['inbounds'] as List).cast<Map>();
      expect(inbounds.first['protocol'], 'mixed');
      expect(inbounds.first['port'], 2080);
      expect(inbounds.last['port'], kXrayApiPort);
      expect((config['api'] as Map)['services'], ['StatsService']);
      final rules =
          ((config['routing'] as Map)['rules'] as List).cast<Map>();
      expect(rules.first['inboundTag'], ['api']);
      expect(
          rules.any((r) =>
              (r['domain'] as List?)?.contains('geosite:cn') ?? false),
          isTrue);
      expect(rules.last['outboundTag'], 'proxy');
    });

    test('直连模式兜底 direct；自定义规则映射 domain/keyword/ip', () {
      final n = node();
      final config = generateXrayConfig([n], n.id, ProxyMode.direct,
          customRules: [
            CustomRule(
                id: 'r1',
                matchType: RuleMatchType.domainSuffix,
                value: 'Example.com',
                action: RuleAction.proxy),
            CustomRule(
                id: 'r2',
                matchType: RuleMatchType.ipCidr,
                value: '203.0.113.0/24',
                action: RuleAction.block),
          ]);
      final rules =
          ((config['routing'] as Map)['rules'] as List).cast<Map>();
      expect(
          rules.any((r) =>
              (r['domain'] as List?)?.contains('domain:example.com') ??
              false),
          isTrue);
      expect(rules.any((r) => (r['ip'] as List?)?.contains('203.0.113.0/24') ?? false),
          isTrue);
      expect(rules.last['outboundTag'], 'direct');
    });

    test('自动策略组：balancer leastPing + observatory', () {
      final a = node(id: 'a');
      final b = node(id: 'b');
      final groups = defaultStrategyGroups();
      final config = generateXrayConfig([a, b], a.id, ProxyMode.global,
          groups: groups, activeGroupId: 'auto');
      final routing = config['routing'] as Map;
      final balancer = (routing['balancers'] as List).first as Map;
      expect(balancer['selector'], containsAll([a.tag, b.tag]));
      expect((balancer['strategy'] as Map)['type'], 'leastPing');
      final rules = (routing['rules'] as List).cast<Map>();
      expect(rules.last['balancerTag'], 'auto-balancer');
      expect(config.containsKey('observatory'), isTrue);
    });

    test('链式代理：proxy outbound 带 sockopt.dialerProxy 指向入口', () {
      final entry = node(id: 'entry');
      final exit = node(id: 'exit', network: 'xhttp', path: '/xh');
      final config = generateXrayConfig([entry, exit], exit.id,
          ProxyMode.global,
          chain: ChainConfig(
              enabled: true, entryNodeId: entry.id, exitNodeId: exit.id));
      final proxy = outboundOf(config, 'proxy');
      expect(((proxy['streamSettings'] as Map)['sockopt'] as Map)['dialerProxy'], entry.tag);
      expect((proxy['streamSettings'] as Map)['network'], 'xhttp');
    });

    test('extra 非法 JSON 明确报错', () {
      final n = node(network: 'xhttp', extra: 'not-json');
      expect(() => generateXrayConfig([n], n.id, ProxyMode.global),
          throwsArgumentError);
    });
  });

  group('Xray 进程与解析', () {
    test('命令参数：run -test 校验 / run 运行', () {
      expect(XrayProcess.checkArgs('c.json'), ['run', '-test', '-c', 'c.json']);
      expect(XrayProcess.runArgs('c.json'), ['run', '-c', 'c.json']);
    });

    test('statsquery 输出解析（含零值省略 value）', () {
      const out = '{"stat":[{"name":"outbound>>>proxy>>>traffic>>>downlink",'
          '"value":3643},{"name":"outbound>>>proxy>>>traffic>>>uplink",'
          '"value":94}]}';
      expect(XrayProcess.parseStatsQuery(out), (94, 3643));
      const zero = '{"stat":[{"name":"outbound>>>proxy>>>traffic>>>downlink"},'
          '{"name":"outbound>>>proxy>>>traffic>>>uplink"}]}';
      expect(XrayProcess.parseStatsQuery(zero), (0, 0));
      expect(XrayProcess.parseStatsQuery('垃圾'), isNull);
    });

    test('分享链接解析 extra/mode/seed 并可往返', () {
      const link = 'vless://11111111-2222-3333-4444-555555555555@example.com:443'
          '?encryption=none&security=tls&type=xhttp&path=%2Fxh&host=example.com'
          '&mode=stream-one&extra=%7B%22xPaddingBytes%22%3A%22100-1000%22%7D#xh';
      final nodes = parseSubscription(link);
      expect(nodes, hasLength(1));
      expect(nodes.first.network, 'xhttp');
      expect(nodes.first.transportMode, 'stream-one');
      expect(nodes.first.extra, contains('xPaddingBytes'));
      final share = nodes.first.toShareLink()!;
      expect(share, contains('mode=stream-one'));
      expect(parseSubscription(share).first.extra, nodes.first.extra);
    });

    test('AppSettings coreKind 默认 sing-box、往返、旧存档兼容', () {
      expect(AppSettings().coreKind, CoreKind.singBox);
      final s = AppSettings(coreKind: CoreKind.xray);
      expect(AppSettings.fromJson(s.toJson()).coreKind, CoreKind.xray);
      expect(AppSettings.fromJson(const {}).coreKind, CoreKind.singBox);
      // 核心选择设备专属，不进同步包。
      expect(syncableSettings(s).containsKey('coreKind'), isFalse);
    });
  });
}
