import 'dart:io';

import 'node.dart';

/// 策略组 / 链式代理 / 自定义分流规则模型（v0.3.0 高级功能）。
///
/// 配置生成见 config_gen.dart：策略组映射 sing-box urltest/selector
/// outbound，链式代理用 outbound 的 detour 字段实现两跳，
/// 自定义规则生成 route rules 并排在内置规则之前。

enum StrategyKind {
  /// 自动选择：sing-box urltest，核心按 testUrl 周期测延迟选优。
  auto,

  /// 手动选择：sing-box selector，default 为用户选中的节点。
  manual,
}

class StrategyGroup {
  String id;
  String name;
  StrategyKind kind;

  /// 成员节点 id；为空表示全部节点（新导入节点自动进组）。
  List<String> nodeIds;

  /// 手动组的选中节点 id；自动组忽略。
  String? selectedNodeId;

  /// urltest 测速地址（自动组）。
  String testUrl;

  /// urltest 测速间隔秒数（自动组）。
  int intervalSeconds;

  /// urltest 容差毫秒：延迟差小于此值不切换，避免抖动（自动组）。
  int toleranceMs;

  StrategyGroup({
    required this.id,
    required this.name,
    required this.kind,
    List<String>? nodeIds,
    this.selectedNodeId,
    this.testUrl = 'https://www.gstatic.com/generate_204',
    this.intervalSeconds = 180,
    this.toleranceMs = 50,
  }) : nodeIds = nodeIds ?? [];

  /// sing-box outbound tag（与节点 tag 同样做字符清洗防撞）。
  String get tag => 'group-${id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}';

  /// 在 [all] 中解析出本组成员（nodeIds 为空 = 全部；不存在的 id 跳过）。
  List<ProxyNode> members(List<ProxyNode> all) {
    if (nodeIds.isEmpty) return List.of(all);
    final byId = {for (final n in all) n.id: n};
    return [
      for (final id in nodeIds)
        if (byId[id] != null) byId[id]!,
    ];
  }

  /// 按已测延迟挑最快成员（自动选择触发时用真实测速结果选优）。
  /// 全部未测/测失败返回 null，不拿假数据凑。
  ProxyNode? pickFastest(List<ProxyNode> all) {
    ProxyNode? best;
    for (final n in members(all)) {
      final ms = n.latencyMs;
      if (ms == null) continue;
      if (best == null || ms < best.latencyMs!) best = n;
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'nodeIds': nodeIds,
        'selectedNodeId': selectedNodeId,
        'testUrl': testUrl,
        'intervalSeconds': intervalSeconds,
        'toleranceMs': toleranceMs,
      }..removeWhere((k, v) => v == null);

  factory StrategyGroup.fromJson(Map<String, dynamic> j) => StrategyGroup(
        id: j['id'] as String,
        name: j['name'] as String? ?? '策略组',
        kind: StrategyKind.values.asNameMap()[j['kind']] ?? StrategyKind.manual,
        nodeIds: [
          for (final e in (j['nodeIds'] as List? ?? const [])) e.toString(),
        ],
        selectedNodeId: j['selectedNodeId'] as String?,
        testUrl:
            j['testUrl'] as String? ?? 'https://www.gstatic.com/generate_204',
        intervalSeconds: (j['intervalSeconds'] as num?)?.toInt() ?? 180,
        toleranceMs: (j['toleranceMs'] as num?)?.toInt() ?? 50,
      );
}

/// 内置两组：自动选择（urltest）+ 手动选择（selector），成员均为全部节点。
List<StrategyGroup> defaultStrategyGroups() => [
      StrategyGroup(id: 'auto', name: '自动选择', kind: StrategyKind.auto),
      StrategyGroup(id: 'manual', name: '手动选择', kind: StrategyKind.manual),
    ];

/// 两跳链式代理：流量先经入口节点，再经出口节点出网。
///
/// sing-box 实现：出口 outbound 克隆一份为 tag=chain，
/// 其 detour 指向入口节点 tag；顶层 proxy selector 默认指向 chain，
/// 因此开启链式时优先于策略组。
///
/// WireGuard 在 sing-box 1.11+ 是 endpoint 而非 outbound，
/// detour 指向/来自 endpoint 的兼容性未在本机验证，
/// 故入口或出口为 WireGuard 时明确校验报错，不生成可能起不来的配置。
class ChainConfig {
  bool enabled;
  String? entryNodeId;
  String? exitNodeId;

  ChainConfig({this.enabled = false, this.entryNodeId, this.exitNodeId});

  /// 校验链式设置；返回 null 表示可用，否则返回中文错误说明。
  /// 未开启时不校验（返回 null）。
  String? validate(List<ProxyNode> nodes) {
    if (!enabled) return null;
    if (entryNodeId == null || exitNodeId == null) {
      return '链式代理已开启，但入口/出口节点未选全。';
    }
    if (entryNodeId == exitNodeId) {
      return '链式代理入口和出口不能是同一个节点。';
    }
    ProxyNode? entry;
    ProxyNode? exit;
    for (final n in nodes) {
      if (n.id == entryNodeId) entry = n;
      if (n.id == exitNodeId) exit = n;
    }
    if (entry == null) return '链式代理入口节点不存在（可能已被删除），请重新选择。';
    if (exit == null) return '链式代理出口节点不存在（可能已被删除），请重新选择。';
    if (entry.protocol == Protocol.wireguard ||
        exit.protocol == Protocol.wireguard) {
      return '链式代理暂不支持 WireGuard 节点（sing-box 中 WireGuard 是 '
          'endpoint，detour 兼容性未验证），请换其他协议节点。';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'entryNodeId': entryNodeId,
        'exitNodeId': exitNodeId,
      }..removeWhere((k, v) => v == null);

  factory ChainConfig.fromJson(Map<String, dynamic> j) => ChainConfig(
        enabled: j['enabled'] as bool? ?? false,
        entryNodeId: j['entryNodeId'] as String?,
        exitNodeId: j['exitNodeId'] as String?,
      );
}

enum RuleMatchType {
  /// 域名后缀，如 example.com 匹配其自身与所有子域名。
  domainSuffix,

  /// 域名关键字，域名包含该字符串即命中。
  domainKeyword,

  /// IP CIDR，如 203.0.113.0/24、2001:db8::/32。
  ipCidr,
}

enum RuleAction {
  direct('直连'),
  proxy('代理'),
  block('拦截');

  const RuleAction(this.label);
  final String label;

  /// sing-box outbound tag。
  String get outboundTag => name;
}

/// 用户自定义分流规则，生成 route rule 排在内置规则之前。
class CustomRule {
  String id;
  RuleMatchType matchType;
  String value;
  RuleAction action;
  bool enabled;

  CustomRule({
    required this.id,
    required this.matchType,
    required this.value,
    required this.action,
    this.enabled = true,
  });

  /// 规范化后的匹配值：去空白、域名类转小写、后缀去前导点。
  String get normalizedValue {
    var v = value.trim().toLowerCase();
    if (matchType == RuleMatchType.domainSuffix) {
      while (v.startsWith('.')) {
        v = v.substring(1);
      }
    }
    return v;
  }

  /// 校验规则；返回 null 表示可用，否则返回中文错误说明。
  String? validate() {
    final v = normalizedValue;
    if (v.isEmpty) return '规则内容不能为空。';
    switch (matchType) {
      case RuleMatchType.domainSuffix:
        if (v.contains('://') || v.contains('/') || v.contains(' ')) {
          return '域名后缀只填域名本身，如 example.com，不要带协议或路径。';
        }
        if (!RegExp(r'^[a-z0-9_-]+(\.[a-z0-9_-]+)+$').hasMatch(v)) {
          return '域名后缀格式不正确，如 example.com。';
        }
      case RuleMatchType.domainKeyword:
        if (v.contains(' ') || v.contains('/')) {
          return '域名关键字不能包含空格或斜杠。';
        }
      case RuleMatchType.ipCidr:
        final parts = v.split('/');
        if (parts.length != 2) {
          return 'IP CIDR 格式应为 地址/前缀长度，如 203.0.113.0/24。';
        }
        final addr = InternetAddress.tryParse(parts[0]);
        final prefix = int.tryParse(parts[1]);
        if (addr == null || prefix == null) {
          return 'IP CIDR 格式不正确，如 203.0.113.0/24 或 2001:db8::/32。';
        }
        final maxPrefix = addr.type == InternetAddressType.IPv6 ? 128 : 32;
        if (prefix < 0 || prefix > maxPrefix) {
          return 'IP CIDR 前缀长度应在 0–$maxPrefix 之间。';
        }
    }
    return null;
  }

  /// 生成 sing-box route rule。
  Map<String, dynamic> toRouteRule() {
    final key = switch (matchType) {
      RuleMatchType.domainSuffix => 'domain_suffix',
      RuleMatchType.domainKeyword => 'domain_keyword',
      RuleMatchType.ipCidr => 'ip_cidr',
    };
    return {
      key: [normalizedValue],
      'outbound': action.outboundTag,
    };
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'matchType': matchType.name,
        'value': value,
        'action': action.name,
        'enabled': enabled,
      };

  factory CustomRule.fromJson(Map<String, dynamic> j) => CustomRule(
        id: j['id'] as String,
        matchType: RuleMatchType.values.asNameMap()[j['matchType']] ??
            RuleMatchType.domainSuffix,
        value: j['value'] as String? ?? '',
        action: RuleAction.values.asNameMap()[j['action']] ?? RuleAction.proxy,
        enabled: j['enabled'] as bool? ?? true,
      );
}
