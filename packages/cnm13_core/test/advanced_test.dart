import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:cnm13_core/cnm13_core.dart';

ProxyNode node(String id, String name,
        {Protocol protocol = Protocol.trojan, int? latencyMs}) =>
    ProxyNode(
      id: id,
      name: name,
      protocol: protocol,
      server: '$id.example.com',
      port: 443,
      password: 'pw',
      tls: true,
      sni: '$id.example.com',
      latencyMs: latencyMs,
      privateKey: protocol == Protocol.wireguard ? 'PRIV' : null,
      peerPublicKey: protocol == Protocol.wireguard ? 'PUB' : null,
      localAddress: protocol == Protocol.wireguard ? '172.16.0.2/32' : null,
    );

Map outboundByTag(Map<String, dynamic> config, String tag) =>
    (config['outbounds'] as List)
        .cast<Map>()
        .firstWhere((o) => o['tag'] == tag);

void main() {
  final nodes = [node('a', 'A'), node('b', 'B'), node('c', 'C')];

  group('策略组配置生成', () {
    test('自动组 urltest + 手动组 selector，proxy 默认指向生效组', () {
      final groups = defaultStrategyGroups();
      groups[1].selectedNodeId = 'b';
      final c = generateSingBoxConfig(nodes, 'b', ProxyMode.global,
          groups: groups, activeGroupId: 'auto');

      final auto = outboundByTag(c, 'group-auto');
      expect(auto['type'], 'urltest');
      expect(auto['outbounds'], nodes.map((n) => n.tag).toList());
      expect(auto['url'], contains('generate_204'));
      expect(auto['interval'], '3m');
      expect(auto['tolerance'], 50);

      final manual = outboundByTag(c, 'group-manual');
      expect(manual['type'], 'selector');
      expect(manual['default'], nodes[1].tag);

      final proxy = outboundByTag(c, 'proxy');
      expect(proxy['outbounds'], ['group-auto', 'group-manual']);
      expect(proxy['default'], 'group-auto');
      // 全部节点都带进配置。
      for (final n in nodes) {
        expect(outboundByTag(c, n.tag)['type'], 'trojan');
      }
    });

    test('activeGroupId 失效回退手动组；手动组未选回退全局选中', () {
      final c = generateSingBoxConfig(nodes, 'c', ProxyMode.global,
          groups: defaultStrategyGroups(), activeGroupId: '不存在');
      expect(outboundByTag(c, 'proxy')['default'], 'group-manual');
      expect(outboundByTag(c, 'group-manual')['default'], nodes[2].tag);
    });

    test('组成员子集只含指定节点，不存在的 id 跳过', () {
      final group = StrategyGroup(
          id: 'g1',
          name: '子集',
          kind: StrategyKind.manual,
          nodeIds: ['a', 'missing', 'c']);
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          groups: [group], activeGroupId: 'g1');
      expect(outboundByTag(c, 'group-g1')['outbounds'],
          [nodes[0].tag, nodes[2].tag]);
    });

    test('无节点时 fail-closed 报错，不静默直连泄漏', () {
      expect(
          () => generateSingBoxConfig(const [], null, ProxyMode.global,
              groups: defaultStrategyGroups(), activeGroupId: 'auto'),
          throwsArgumentError);
    });

    test('pickFastest 按真实延迟选最快，未测返回 null', () {
      final group = defaultStrategyGroups().first;
      final tested = [
        node('a', 'A', latencyMs: 300),
        node('b', 'B', latencyMs: 80),
        node('c', 'C'),
      ];
      expect(group.pickFastest(tested)!.id, 'b');
      expect(group.pickFastest(nodes), isNull);
    });

    test('策略组 JSON 往返', () {
      final g = StrategyGroup(
          id: 'g',
          name: '我的组',
          kind: StrategyKind.auto,
          nodeIds: ['a'],
          intervalSeconds: 90,
          toleranceMs: 30);
      final back = StrategyGroup.fromJson(
          jsonDecode(jsonEncode(g.toJson())) as Map<String, dynamic>);
      expect(back.name, '我的组');
      expect(back.kind, StrategyKind.auto);
      expect(back.nodeIds, ['a']);
      expect(back.intervalSeconds, 90);
    });
  });

  group('链式代理两跳', () {
    test('出口克隆为 chain 且 detour 指向入口，proxy 默认 chain', () {
      final chain =
          ChainConfig(enabled: true, entryNodeId: 'a', exitNodeId: 'b');
      final c = generateSingBoxConfig(nodes, 'a', ProxyMode.global,
          groups: defaultStrategyGroups(),
          activeGroupId: 'manual',
          chain: chain);
      final chainOut = outboundByTag(c, 'chain');
      expect(chainOut['type'], 'trojan');
      expect(chainOut['server'], 'b.example.com');
      expect(chainOut['detour'], nodes[0].tag);
      final proxy = outboundByTag(c, 'proxy');
      expect(proxy['default'], 'chain');
      expect(proxy['outbounds'], containsAll(['chain', 'group-auto']));
      // 出口节点本身的普通 outbound 不带 detour，不影响策略组使用。
      expect(outboundByTag(c, nodes[1].tag).containsKey('detour'), isFalse);
    });

    test('未开启链式不生成 chain outbound', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.global,
          chain: ChainConfig(entryNodeId: 'a', exitNodeId: 'b'));
      expect((c['outbounds'] as List).any((o) => (o as Map)['tag'] == 'chain'),
          isFalse);
    });

    test('入口=出口 / 未选全 / 节点不存在明确报错', () {
      expect(
          () => generateSingBoxConfig(nodes, null, ProxyMode.global,
              chain: ChainConfig(
                  enabled: true, entryNodeId: 'a', exitNodeId: 'a')),
          throwsArgumentError);
      expect(ChainConfig(enabled: true, entryNodeId: 'a').validate(nodes),
          contains('未选全'));
      expect(
          ChainConfig(enabled: true, entryNodeId: 'x', exitNodeId: 'b')
              .validate(nodes),
          contains('入口节点不存在'));
    });

    test('WireGuard 入口或出口明确校验报错', () {
      final wg = node('wg', 'WG', protocol: Protocol.wireguard);
      final all = [...nodes, wg];
      expect(
          ChainConfig(enabled: true, entryNodeId: 'wg', exitNodeId: 'b')
              .validate(all),
          contains('WireGuard'));
      expect(
          () => generateSingBoxConfig(all, null, ProxyMode.global,
              chain: ChainConfig(
                  enabled: true, entryNodeId: 'a', exitNodeId: 'wg')),
          throwsArgumentError);
    });
  });

  group('自定义分流规则', () {
    final rules = [
      CustomRule(
          id: 'r1',
          matchType: RuleMatchType.domainSuffix,
          value: '.Example.COM',
          action: RuleAction.direct),
      CustomRule(
          id: 'r2',
          matchType: RuleMatchType.domainKeyword,
          value: 'tracker',
          action: RuleAction.block),
      CustomRule(
          id: 'r3',
          matchType: RuleMatchType.ipCidr,
          value: '203.0.113.0/24',
          action: RuleAction.proxy),
      CustomRule(
          id: 'r4',
          matchType: RuleMatchType.domainSuffix,
          value: 'disabled.example.com',
          action: RuleAction.block,
          enabled: false),
    ];

    test('三类匹配生成 route rules 且排在内置规则之前', () {
      final c = generateSingBoxConfig(nodes, null, ProxyMode.bypassCn,
          customRules: rules);
      final routeRules = ((c['route'] as Map)['rules'] as List).cast<Map>();
      // 第一条是 sniff action（还原域名），自定义规则紧随其后、
      // 仍排在内置规则之前。
      expect(routeRules[0]['action'], 'sniff');
      expect(routeRules[1]['domain_suffix'], ['example.com']);
      expect(routeRules[1]['outbound'], 'direct');
      expect(routeRules[2]['domain_keyword'], ['tracker']);
      expect(routeRules[2]['outbound'], 'block');
      expect(routeRules[3]['ip_cidr'], ['203.0.113.0/24']);
      expect(routeRules[3]['outbound'], 'proxy');
      // 私网直连在自定义规则之后；QUIC/DoT/STUN reject 排在国内
      // 直连之后（v1.1.7，reject 在前会杀微信图片等国内 QUIC），
      // 私网与国内直连都不被误杀；禁用规则不出现。
      expect(routeRules[4]['ip_is_private'], isTrue);
      expect(routeRules[4]['outbound'], 'direct');
      final cnIndex = routeRules.indexWhere((r) =>
          r['outbound'] == 'direct' &&
          (r['rule_set'] as List? ?? const []).contains('geosite-cn'));
      final rejectIndex =
          routeRules.indexWhere((r) => r['action'] == 'reject');
      expect(cnIndex, greaterThan(4));
      expect(rejectIndex, greaterThan(cnIndex));
      expect(routeRules[rejectIndex]['type'], 'logical');
      expect(
          routeRules.any((r) =>
              (r['domain_suffix'] as List?)?.contains('disabled.example.com') ??
              false),
          isFalse);
    });

    test('规则校验：坏 CIDR / 带协议域名 / 空值报错，IPv6 CIDR 通过', () {
      CustomRule r(RuleMatchType t, String v) =>
          CustomRule(id: 'x', matchType: t, value: v, action: RuleAction.proxy);
      expect(r(RuleMatchType.ipCidr, '203.0.113.0/33').validate(), isNotNull);
      expect(r(RuleMatchType.ipCidr, 'not-an-ip/24').validate(), isNotNull);
      expect(r(RuleMatchType.ipCidr, '2001:db8::/32').validate(), isNull);
      expect(r(RuleMatchType.domainSuffix, 'https://example.com').validate(),
          isNotNull);
      expect(r(RuleMatchType.domainSuffix, 'example.com').validate(), isNull);
      expect(r(RuleMatchType.domainKeyword, '').validate(), isNotNull);
      expect(
          () => generateSingBoxConfig(nodes, null, ProxyMode.global,
              customRules: [r(RuleMatchType.ipCidr, 'bad/99')]),
          throwsArgumentError);
    });
  });

  group('AppState 持久化', () {
    AppState sample() {
      final groups = defaultStrategyGroups();
      groups[1].selectedNodeId = 'b';
      return AppState(
        nodes: nodes,
        subscriptionUrls: ['https://sub.example.com/link'],
        selectedNodeId: 'b',
        themeMode: AppThemeMode.dark,
        mode: ProxyMode.rule,
        tunEnabled: true,
        groups: groups,
        activeGroupId: 'auto',
        chain: ChainConfig(enabled: true, entryNodeId: 'a', exitNodeId: 'c'),
        customRules: [
          CustomRule(
              id: 'r1',
              matchType: RuleMatchType.domainSuffix,
              value: 'example.com',
              action: RuleAction.direct),
        ],
      );
    }

    test('序列化往返字段不丢', () {
      final back = AppState.decode(sample().encode());
      expect(back.nodes.length, 3);
      expect(back.nodes[1].name, 'B');
      expect(back.subscriptionUrls, ['https://sub.example.com/link']);
      expect(back.selectedNodeId, 'b');
      expect(back.themeMode, AppThemeMode.dark);
      expect(back.mode, ProxyMode.rule);
      expect(back.tunEnabled, isTrue);
      expect(back.groups.length, 2);
      expect(back.activeGroup!.id, 'auto');
      expect(back.groupByKind(StrategyKind.manual)!.selectedNodeId, 'b');
      expect(back.chain.enabled, isTrue);
      expect(back.chain.exitNodeId, 'c');
      expect(back.customRules.single.value, 'example.com');
      expect(back.customRules.single.action, RuleAction.direct);
    });

    test('默认状态：亮色/绕过大陆/手动组生效', () {
      final s = AppState();
      expect(s.themeMode, AppThemeMode.light);
      expect(s.mode, ProxyMode.bypassCn);
      expect(s.activeGroup!.kind, StrategyKind.manual);
      expect(s.chain.enabled, isFalse);
    });

    test('容错反序列化：缺字段/未知枚举/损坏条目不报废整份状态', () {
      final s = AppState.fromJson({
        'themeMode': '不存在的主题',
        'mode': '不存在的模式',
        'nodes': [
          nodes.first.toJson(),
          {'id': '坏节点'}, // 缺字段，跳过
          '不是对象',
        ],
      });
      expect(s.themeMode, AppThemeMode.light);
      expect(s.mode, ProxyMode.bypassCn);
      expect(s.nodes.length, 1);
      expect(s.groups.length, 2); // 缺组时补内置两组
    });

    test('文件存储往返；缺失返回 null；损坏文件改名备份不覆盖', () async {
      final dir = await Directory.systemTemp.createTemp('cnm13_state_test');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/state.json';
      final store = AppStateStore(path);

      expect(await store.load(), isNull);

      await store.save(sample());
      final loaded = await store.load();
      expect(loaded!.selectedNodeId, 'b');
      expect(loaded.nodes.length, 3);
      expect(File('$path.tmp').existsSync(), isFalse);

      await File(path).writeAsString('{这不是 JSON');
      expect(await store.load(), isNull);
      expect(File(path).existsSync(), isFalse); // 已改名备份
      final backups =
          dir.listSync().where((e) => e.path.contains('.corrupt-')).toList();
      expect(backups.length, 1);
    });
  });
}
