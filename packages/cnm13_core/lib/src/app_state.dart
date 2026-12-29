import 'dart:convert';
import 'dart:io';

import 'node.dart';
import 'policy.dart';

/// 应用状态持久化（v0.3.0）：节点/订阅/主题/模式/TUN/策略组/链式/自定义规则
/// 序列化为本地 JSON 文件，不用第三方包。
///
/// 文件路径由 UI 层决定（Windows %APPDATA%、Android filesDir 等），
/// 核心层只负责序列化/反序列化与文件读写，便于单测。

/// 主题选择（核心层不依赖 Flutter，用自己的枚举，UI 层映射 ThemeMode）。
enum AppThemeMode { light, dark, system }

class AppState {
  /// 持久化格式版本，结构变更时递增并在 fromJson 做兼容。
  static const int schemaVersion = 1;

  List<ProxyNode> nodes;
  List<String> subscriptionUrls;
  String? selectedNodeId;
  AppThemeMode themeMode;
  ProxyMode mode;
  bool tunEnabled;
  List<StrategyGroup> groups;

  /// 当前生效的策略组 id；链式开启时链式优先于策略组。
  String? activeGroupId;
  ChainConfig chain;
  List<CustomRule> customRules;

  AppState({
    List<ProxyNode>? nodes,
    List<String>? subscriptionUrls,
    this.selectedNodeId,
    this.themeMode = AppThemeMode.light,
    this.mode = ProxyMode.bypassCn,
    this.tunEnabled = false,
    List<StrategyGroup>? groups,
    this.activeGroupId,
    ChainConfig? chain,
    List<CustomRule>? customRules,
  })  : nodes = nodes ?? [],
        subscriptionUrls = subscriptionUrls ?? [],
        groups = groups ?? defaultStrategyGroups(),
        chain = chain ?? ChainConfig(),
        customRules = customRules ?? [] {
    activeGroupId ??= this.groups.isEmpty ? null : this.groups.last.id; // 默认手动组
  }

  /// 当前生效策略组；activeGroupId 失效时回退手动组/第一组。
  StrategyGroup? get activeGroup {
    for (final g in groups) {
      if (g.id == activeGroupId) return g;
    }
    for (final g in groups) {
      if (g.kind == StrategyKind.manual) return g;
    }
    return groups.isEmpty ? null : groups.first;
  }

  StrategyGroup? groupByKind(StrategyKind kind) {
    for (final g in groups) {
      if (g.kind == kind) return g;
    }
    return null;
  }

  ProxyNode? nodeById(String? id) {
    if (id == null) return null;
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'version': schemaVersion,
        'nodes': [for (final n in nodes) n.toJson()],
        'subscriptionUrls': subscriptionUrls,
        'selectedNodeId': selectedNodeId,
        'themeMode': themeMode.name,
        'mode': mode.name,
        'tunEnabled': tunEnabled,
        'groups': [for (final g in groups) g.toJson()],
        'activeGroupId': activeGroupId,
        'chain': chain.toJson(),
        'customRules': [for (final r in customRules) r.toJson()],
      }..removeWhere((k, v) => v == null);

  String encode() => jsonEncode(toJson());

  /// 容错反序列化：缺字段用默认值，未知枚举回退默认，
  /// 单个损坏的节点/组/规则跳过，不让整份状态报废。
  factory AppState.fromJson(Map<String, dynamic> j) {
    List<T> parseList<T>(Object? raw, T Function(Map<String, dynamic>) parse) {
      final result = <T>[];
      if (raw is List) {
        for (final e in raw) {
          if (e is Map) {
            try {
              result.add(parse(e.cast<String, dynamic>()));
            } catch (_) {
              // 损坏条目跳过，其余状态照常恢复。
            }
          }
        }
      }
      return result;
    }

    final groups = parseList(j['groups'], StrategyGroup.fromJson);
    return AppState(
      nodes: parseList(j['nodes'], ProxyNode.fromJson),
      subscriptionUrls: [
        for (final e in (j['subscriptionUrls'] as List? ?? const []))
          e.toString(),
      ],
      selectedNodeId: j['selectedNodeId'] as String?,
      themeMode:
          AppThemeMode.values.asNameMap()[j['themeMode']] ?? AppThemeMode.light,
      mode: ProxyMode.values.asNameMap()[j['mode']] ?? ProxyMode.bypassCn,
      tunEnabled: j['tunEnabled'] as bool? ?? false,
      groups: groups.isEmpty ? defaultStrategyGroups() : groups,
      activeGroupId: j['activeGroupId'] as String?,
      chain: j['chain'] is Map
          ? ChainConfig.fromJson((j['chain'] as Map).cast<String, dynamic>())
          : ChainConfig(),
      customRules: parseList(j['customRules'], CustomRule.fromJson),
    );
  }

  factory AppState.decode(String text) =>
      AppState.fromJson(jsonDecode(text) as Map<String, dynamic>);
}

/// 状态文件读写：保存走临时文件+重命名，避免写一半断电损坏；
/// 加载时文件不存在返回 null，内容损坏则改名备份后返回 null（不静默覆盖）。
class AppStateStore {
  AppStateStore(this.filePath);

  final String filePath;

  Future<AppState?> load() async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    try {
      final text = await file.readAsString();
      if (text.trim().isEmpty) return null;
      return AppState.decode(text);
    } catch (_) {
      // 损坏文件改名保留，方便排查/手动恢复，不直接覆盖丢数据。
      try {
        final bak =
            '$filePath.corrupt-${DateTime.now().millisecondsSinceEpoch}';
        await file.rename(bak);
      } catch (_) {}
      return null;
    }
  }

  Future<void> save(AppState state) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    final tmp = File('$filePath.tmp');
    await tmp.writeAsString(state.encode(), flush: true);
    await tmp.rename(filePath);
  }
}
