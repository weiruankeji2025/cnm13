import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'desktop.dart';
import 'node.dart';
import 'policy.dart';

/// 应用状态持久化（v0.3.0）：节点/订阅/主题/模式/TUN/策略组/链式/自定义规则
/// 序列化为本地 JSON 文件，不用第三方包。
///
/// 文件路径由 UI 层决定（Windows %APPDATA%、Android filesDir 等），
/// 核心层只负责序列化/反序列化与文件读写，便于单测。

/// 主题选择（核心层不依赖 Flutter，用自己的枚举，UI 层映射 ThemeMode）。
/// v1.0.0 起由 [AppThemeStyle] 四主题取代，仅保留作旧版兼容字段：
/// 旧客户端读 themeMode 仍能得到等价亮/深/跟随，新版以 themeStyle 为准。
enum AppThemeMode { light, dark, system }

/// 四主题风格（v1.0.0，用户批准全部纳入可切换）：
/// minimal=A 现代极简（亮）、proDark=B 深色专业仪表盘、
/// glass=C 玻璃拟态蓝紫（深）、playful=D 圆润活泼（亮）、
/// system=跟随系统（亮时 A、深时 B）。
enum AppThemeStyle { minimal, proDark, glass, playful, system }

extension AppThemeStyleX on AppThemeStyle {
  /// 该主题是否为深色（system 由系统决定，此处按亮计）。
  bool get isDark => this == AppThemeStyle.proDark || this == AppThemeStyle.glass;

  /// 写回旧版兼容字段 themeMode 的等价值。
  AppThemeMode get legacyMode => switch (this) {
        AppThemeStyle.minimal || AppThemeStyle.playful => AppThemeMode.light,
        AppThemeStyle.proDark || AppThemeStyle.glass => AppThemeMode.dark,
        AppThemeStyle.system => AppThemeMode.system,
      };

  /// 旧设置迁移：亮→A、深→B、跟随→跟随。
  static AppThemeStyle fromLegacy(AppThemeMode mode) => switch (mode) {
        AppThemeMode.light => AppThemeStyle.minimal,
        AppThemeMode.dark => AppThemeStyle.proDark,
        AppThemeMode.system => AppThemeStyle.system,
      };

  /// 容错解析：未知/缺失时按旧 themeMode 迁移，不丢用户原选择。
  static AppThemeStyle parse(Object? raw, {AppThemeMode? legacy}) =>
      AppThemeStyle.values.asNameMap()[raw] ??
      fromLegacy(legacy ?? AppThemeMode.light);
}

/// 订阅元数据（v0.4.0，对照 v2rayN 订阅管理）：备注/分组/自动更新间隔/
/// 上次更新时间。节点本身仍存 AppState.nodes，靠 ProxyNode.group==url 关联。
class SubscriptionInfo {
  String url;
  String remark;
  String group;

  /// 自动更新间隔小时数，0=不自动更新。
  int autoUpdateHours;
  int? lastUpdatedMs;

  SubscriptionInfo({
    required this.url,
    this.remark = '',
    this.group = '',
    this.autoUpdateHours = 0,
    this.lastUpdatedMs,
  });

  String get displayName => remark.trim().isNotEmpty ? remark.trim() : url;

  bool get dueForUpdate {
    if (autoUpdateHours <= 0) return false;
    final last = lastUpdatedMs;
    if (last == null) return true;
    return DateTime.now().millisecondsSinceEpoch - last >=
        autoUpdateHours * 3600 * 1000;
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'remark': remark,
        'group': group,
        'autoUpdateHours': autoUpdateHours,
        'lastUpdatedMs': lastUpdatedMs,
      }..removeWhere((k, v) => v == null);

  factory SubscriptionInfo.fromJson(Map<String, dynamic> j) => SubscriptionInfo(
        url: j['url'] as String,
        remark: j['remark'] as String? ?? '',
        group: j['group'] as String? ?? '',
        autoUpdateHours: (j['autoUpdateHours'] as num?)?.toInt() ?? 0,
        lastUpdatedMs: (j['lastUpdatedMs'] as num?)?.toInt(),
      );
}

/// 系统代理模式（Windows）：自动设置 / PAC / 不接管。
enum SystemProxyMode { auto, pac, off }

/// 节点列表排序方式。
enum NodeSortMode { defaultOrder, latency, name, protocol }

/// 应用设置（v0.4.0，对照 v2rayN 设置页）：入站/DNS/系统代理/
/// 自启/托盘/更新检查/高级参数。全部持久化，重启恢复。
class AppSettings {
  int mixedPort;
  bool allowLan;
  bool sniff;
  bool udpEnabled;
  String remoteDnsServer;
  String localDnsServer;
  String dnsStrategy; // prefer_ipv4 / prefer_ipv6 / ipv4_only / ipv6_only
  SystemProxyMode systemProxyMode;
  bool autoStart;
  bool checkUpdateOnStart;
  bool multiplex;
  bool tcpFastOpen;
  bool tlsFragment;
  NodeSortMode nodeSort;
  String logLevel; // warn / info / debug

  /// 代理核心（v0.8.0 双核心）：sing-box 默认 / Xray（Windows 先行）。
  /// 设备专属、不同步：安卓只有 sing-box，同步过去会连不上。
  CoreKind coreKind;

  /// 关闭窗口最小化到托盘（Windows，v0.6.0）；托盘不可用时自动失效走退出。
  bool closeToTray;

  /// 全局热键开关与规格（Windows，v0.6.0），如 Ctrl+Shift+P 开关代理。
  bool hotkeyEnabled;
  String hotkeySpec;

  AppSettings({
    this.mixedPort = 2080,
    this.allowLan = false,
    this.sniff = true,
    this.udpEnabled = true,
    this.remoteDnsServer = '1.1.1.1',
    this.localDnsServer = '223.5.5.5',
    this.dnsStrategy = 'prefer_ipv4',
    this.systemProxyMode = SystemProxyMode.auto,
    this.autoStart = false,
    this.checkUpdateOnStart = true,
    this.multiplex = false,
    this.tcpFastOpen = false,
    this.tlsFragment = false,
    this.nodeSort = NodeSortMode.defaultOrder,
    this.logLevel = 'warn',
    this.coreKind = CoreKind.singBox,
    this.closeToTray = true,
    this.hotkeyEnabled = true,
    this.hotkeySpec = 'Ctrl+Shift+P',
  });

  /// 设置校验：端口范围/DNS 非空/策略枚举，返回错误文案或 null。
  String? validate() {
    if (mixedPort < 1 || mixedPort > 65535) return '混合端口须在 1-65535 之间';
    if (remoteDnsServer.trim().isEmpty) return '远程 DNS 不能为空';
    if (localDnsServer.trim().isEmpty) return '本地 DNS 不能为空';
    const strategies = {
      'prefer_ipv4',
      'prefer_ipv6',
      'ipv4_only',
      'ipv6_only',
    };
    if (!strategies.contains(dnsStrategy)) return 'DNS 策略无效：$dnsStrategy';
    const levels = {'warn', 'info', 'debug'};
    if (!levels.contains(logLevel)) return '日志级别无效：$logLevel';
    if (hotkeyEnabled) {
      try {
        HotkeySpec.parse(hotkeySpec);
      } on FormatException catch (e) {
        return '全局热键无效：${e.message}';
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'mixedPort': mixedPort,
        'allowLan': allowLan,
        'sniff': sniff,
        'udpEnabled': udpEnabled,
        'remoteDnsServer': remoteDnsServer,
        'localDnsServer': localDnsServer,
        'dnsStrategy': dnsStrategy,
        'systemProxyMode': systemProxyMode.name,
        'autoStart': autoStart,
        'checkUpdateOnStart': checkUpdateOnStart,
        'multiplex': multiplex,
        'tcpFastOpen': tcpFastOpen,
        'tlsFragment': tlsFragment,
        'nodeSort': nodeSort.name,
        'logLevel': logLevel,
        'coreKind': coreKind.name,
        'closeToTray': closeToTray,
        'hotkeyEnabled': hotkeyEnabled,
        'hotkeySpec': hotkeySpec,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        mixedPort: (j['mixedPort'] as num?)?.toInt() ?? 2080,
        allowLan: j['allowLan'] as bool? ?? false,
        sniff: j['sniff'] as bool? ?? true,
        udpEnabled: j['udpEnabled'] as bool? ?? true,
        remoteDnsServer: j['remoteDnsServer'] as String? ?? '1.1.1.1',
        localDnsServer: j['localDnsServer'] as String? ?? '223.5.5.5',
        dnsStrategy: j['dnsStrategy'] as String? ?? 'prefer_ipv4',
        systemProxyMode:
            SystemProxyMode.values.asNameMap()[j['systemProxyMode']] ??
                SystemProxyMode.auto,
        autoStart: j['autoStart'] as bool? ?? false,
        checkUpdateOnStart: j['checkUpdateOnStart'] as bool? ?? true,
        multiplex: j['multiplex'] as bool? ?? false,
        tcpFastOpen: j['tcpFastOpen'] as bool? ?? false,
        tlsFragment: j['tlsFragment'] as bool? ?? false,
        nodeSort: NodeSortMode.values.asNameMap()[j['nodeSort']] ??
            NodeSortMode.defaultOrder,
        logLevel: j['logLevel'] as String? ?? 'warn',
        coreKind:
            CoreKind.values.asNameMap()[j['coreKind']] ?? CoreKind.singBox,
        closeToTray: j['closeToTray'] as bool? ?? true,
        hotkeyEnabled: j['hotkeyEnabled'] as bool? ?? true,
        // 旧存档无此字段或规格已损坏时回退默认，不让坏规格卡启动。
        hotkeySpec:
            HotkeySpec.tryParse(j['hotkeySpec'] as String? ?? '')?.toString() ??
                HotkeySpec.defaultSpec.toString(),
      );
}

class AppState {
  /// 持久化格式版本，结构变更时递增并在 fromJson 做兼容。
  static const int schemaVersion = 1;

  List<ProxyNode> nodes;
  List<SubscriptionInfo> subscriptions;

  /// 旧版订阅 URL 列表视图（与 subscriptions 同步，供兼容代码读）。
  List<String> get subscriptionUrls => [for (final s in subscriptions) s.url];

  /// 节点自定义名覆盖层（v0.3.3 改名，v0.4.0 并入）：
  /// key=ProxyNode.stableKey，value=用户改的名字。订阅刷新整批换节点
  /// id 也不丢；手动/订阅节点统一走这里，原名保留可恢复。
  Map<String, String> customNodeNames;

  AppSettings settings;

  /// 累计流量（字节，跨重启累计；单节点按 stableKey 记）。
  int totalUpBytes;
  int totalDownBytes;
  Map<String, List<int>> nodeTrafficBytes;
  String? selectedNodeId;
  AppThemeMode themeMode;
  AppThemeStyle themeStyle;
  ProxyMode mode;
  bool tunEnabled;
  List<StrategyGroup> groups;

  /// 当前生效的策略组 id；链式开启时链式优先于策略组。
  String? activeGroupId;
  ChainConfig chain;
  List<CustomRule> customRules;

  /// 同步删除墓碑（v0.7.0）：stableKey/订阅URL → 删除时间 ms，
  /// 防多设备合并时已删条目复活。条目重新添加时清除对应墓碑。
  Map<String, int> deletedNodeKeys;
  Map<String, int> deletedSubUrls;

  /// 本地设置最后变更/同步时间 ms（同步设置整段 LWW 比较用）。
  int syncUpdatedAtMs;

  AppState({
    List<ProxyNode>? nodes,
    List<SubscriptionInfo>? subscriptions,
    List<String>? subscriptionUrls,
    Map<String, String>? customNodeNames,
    AppSettings? settings,
    this.totalUpBytes = 0,
    this.totalDownBytes = 0,
    Map<String, List<int>>? nodeTrafficBytes,
    this.selectedNodeId,
    this.themeMode = AppThemeMode.light,
    AppThemeStyle? themeStyle,
    this.mode = ProxyMode.bypassCn,
    this.tunEnabled = false,
    List<StrategyGroup>? groups,
    this.activeGroupId,
    ChainConfig? chain,
    List<CustomRule>? customRules,
    Map<String, int>? deletedNodeKeys,
    Map<String, int>? deletedSubUrls,
    this.syncUpdatedAtMs = 0,
  })  : nodes = nodes ?? [],
        subscriptions = subscriptions ??
            [
              for (final u in subscriptionUrls ?? const <String>[])
                SubscriptionInfo(url: u),
            ],
        customNodeNames = customNodeNames ?? {},
        settings = settings ?? AppSettings(),
        nodeTrafficBytes = nodeTrafficBytes ?? {},
        groups = groups ?? defaultStrategyGroups(),
        chain = chain ?? ChainConfig(),
        customRules = customRules ?? [],
        deletedNodeKeys = deletedNodeKeys ?? {},
        deletedSubUrls = deletedSubUrls ?? {},
        themeStyle = themeStyle ?? AppThemeStyleX.fromLegacy(themeMode) {
    themeMode = this.themeStyle.legacyMode;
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

  /// 节点展示名：自定义名优先，否则原名。
  String displayName(ProxyNode node) =>
      customNodeNames[node.stableKey] ?? node.name;

  bool hasCustomName(ProxyNode node) =>
      customNodeNames.containsKey(node.stableKey);

  /// 改名：空名拒绝（返回 false）；改回原名等于清除自定义名；
  /// 重名允许（靠地址/协议区分，UI 提示）。只改覆盖层，
  /// 调用方负责立即落盘。
  bool renameNode(ProxyNode node, String newName) {
    final name = newName.trim();
    if (name.isEmpty) return false;
    if (name == node.name) {
      customNodeNames.remove(node.stableKey);
    } else {
      customNodeNames[node.stableKey] = name;
    }
    return true;
  }

  /// 恢复原名。
  void clearCustomName(ProxyNode node) =>
      customNodeNames.remove(node.stableKey);

  /// 删除节点时清理其自定义名（还有同 stableKey 节点时保留）。
  void pruneCustomNameFor(ProxyNode removed) {
    final stillThere = nodes
        .any((n) => n.id != removed.id && n.stableKey == removed.stableKey);
    if (!stillThere) customNodeNames.remove(removed.stableKey);
  }

  SubscriptionInfo? subscriptionByUrl(String url) {
    for (final s in subscriptions) {
      if (s.url == url) return s;
    }
    return null;
  }

  /// 个人中心删节点（v0.8.4）：按 id 批量删除并写同步墓碑。
  ///
  /// 墓碑按 stableKey 记删除时间；同 stableKey 还有存活节点
  /// （重复导入）时不写墓碑，否则合并会把存活的那份也删掉。
  /// 自定义名同理：无同 key 存活节点才清。选中节点被删则清空
  /// 选中（策略组/链式引用由 UI 层清理）。返回实际删除个数；
  /// ids 为空或全不存在时返回 0 且不改任何数据（不写墓碑、
  /// 不动 syncUpdatedAtMs，避免无意义同步把旧墓碑顶成新墓碑）。
  int deleteNodesByIds(Set<String> ids, {int? nowMs}) {
    if (ids.isEmpty) return 0;
    final removed = nodes.where((n) => ids.contains(n.id)).toList();
    if (removed.isEmpty) return 0;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    nodes = nodes.where((n) => !ids.contains(n.id)).toList();
    final survivingKeys = {for (final n in nodes) n.stableKey};
    for (final n in removed) {
      if (!survivingKeys.contains(n.stableKey)) {
        deletedNodeKeys[n.stableKey] = now;
        customNodeNames.remove(n.stableKey);
      }
    }
    if (selectedNodeId != null && ids.contains(selectedNodeId)) {
      selectedNodeId = null;
    }
    syncUpdatedAtMs = now;
    return removed.length;
  }

  /// 个人中心删订阅（v0.8.4）：删订阅本身 + 其来源节点，
  /// 两类墓碑都写（订阅 URL 墓碑防订阅复活、节点墓碑防
  /// 节点复活）。手动节点（group 为 null 或别的订阅）不动。
  /// 返回 (删除的订阅数, 删除的节点数)；订阅不存在返回 (0, 0)
  /// 且不改数据。
  (int, int) deleteSubscriptionByUrl(String url, {int? nowMs}) {
    if (subscriptionByUrl(url) == null) return (0, 0);
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    subscriptions = subscriptions.where((s) => s.url != url).toList();
    deletedSubUrls[url] = now;
    final nodeIds = {
      for (final n in nodes)
        if (n.group == url) n.id,
    };
    final removedNodes = deleteNodesByIds(nodeIds, nowMs: now);
    syncUpdatedAtMs = now;
    return (1, removedNodes);
  }

  /// 累加流量增量（UI 采样差值调用），单节点同步记账。
  void addTraffic(int upDelta, int downDelta, {ProxyNode? node}) {
    if (upDelta <= 0 && downDelta <= 0) return;
    totalUpBytes += upDelta < 0 ? 0 : upDelta;
    totalDownBytes += downDelta < 0 ? 0 : downDelta;
    if (node != null) {
      final cur = nodeTrafficBytes[node.stableKey] ?? [0, 0];
      nodeTrafficBytes[node.stableKey] = [
        cur[0] + (upDelta < 0 ? 0 : upDelta),
        cur[1] + (downDelta < 0 ? 0 : downDelta),
      ];
    }
  }

  /// 备份导出：带元信息的完整状态 JSON（可粘贴/存文件恢复）。
  String exportBackup() => jsonEncode({
        'app': 'cnm13',
        'backupVersion': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'state': toJson(),
      });

  /// 备份恢复：接受 exportBackup 文本或裸状态 JSON；
  /// 结构不对抛 FormatException，不静默吞。
  static AppState importBackup(String text) {
    final decoded = jsonDecode(text.trim());
    if (decoded is! Map) throw const FormatException('备份内容不是 JSON 对象');
    final map = decoded.cast<String, dynamic>();
    final stateMap = map['state'] is Map
        ? (map['state'] as Map).cast<String, dynamic>()
        : map;
    if (stateMap['nodes'] is! List) {
      throw const FormatException('备份里没有节点数据，文件可能不对');
    }
    return AppState.fromJson(stateMap);
  }

  /// 切换主题风格并同步旧兼容字段（持久化/同步/旧客户端都一致）。
  void setThemeStyle(AppThemeStyle style) {
    themeStyle = style;
    themeMode = style.legacyMode;
  }

  Map<String, dynamic> toJson() => {
        'version': schemaVersion,
        'nodes': [for (final n in nodes) n.toJson()],
        'subscriptions': [for (final s in subscriptions) s.toJson()],
        'subscriptionUrls': subscriptionUrls,
        'customNodeNames': customNodeNames,
        'settings': settings.toJson(),
        'totalUpBytes': totalUpBytes,
        'totalDownBytes': totalDownBytes,
        'nodeTrafficBytes': nodeTrafficBytes,
        'selectedNodeId': selectedNodeId,
        'themeMode': themeMode.name,
        'themeStyle': themeStyle.name,
        'mode': mode.name,
        'tunEnabled': tunEnabled,
        'groups': [for (final g in groups) g.toJson()],
        'activeGroupId': activeGroupId,
        'chain': chain.toJson(),
        'customRules': [for (final r in customRules) r.toJson()],
        'deletedNodeKeys': deletedNodeKeys,
        'deletedSubUrls': deletedSubUrls,
        'syncUpdatedAtMs': syncUpdatedAtMs,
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
    final subs = parseList(j['subscriptions'], SubscriptionInfo.fromJson);
    return AppState(
      nodes: parseList(j['nodes'], ProxyNode.fromJson),
      // 新格式 subscriptions 优先；旧状态只有 subscriptionUrls 时迁移。
      subscriptions: subs.isNotEmpty ? subs : null,
      subscriptionUrls: [
        for (final e in (j['subscriptionUrls'] as List? ?? const []))
          e.toString(),
      ],
      customNodeNames: {
        for (final e in ((j['customNodeNames'] as Map?) ?? const {}).entries)
          '${e.key}': '${e.value}',
      },
      settings: j['settings'] is Map
          ? AppSettings.fromJson((j['settings'] as Map).cast<String, dynamic>())
          : AppSettings(),
      totalUpBytes: (j['totalUpBytes'] as num?)?.toInt() ?? 0,
      totalDownBytes: (j['totalDownBytes'] as num?)?.toInt() ?? 0,
      nodeTrafficBytes: {
        for (final e in ((j['nodeTrafficBytes'] as Map?) ?? const {}).entries)
          '${e.key}': [
            for (final v in (e.value as List? ?? const [0, 0]))
              (v as num).toInt(),
          ],
      },
      selectedNodeId: j['selectedNodeId'] as String?,
      themeMode:
          AppThemeMode.values.asNameMap()[j['themeMode']] ?? AppThemeMode.light,
      themeStyle: AppThemeStyleX.parse(j['themeStyle'],
          legacy: AppThemeMode.values.asNameMap()[j['themeMode']]),
      mode: ProxyMode.values.asNameMap()[j['mode']] ?? ProxyMode.bypassCn,
      tunEnabled: j['tunEnabled'] as bool? ?? false,
      groups: groups.isEmpty ? defaultStrategyGroups() : groups,
      activeGroupId: j['activeGroupId'] as String?,
      chain: j['chain'] is Map
          ? ChainConfig.fromJson((j['chain'] as Map).cast<String, dynamic>())
          : ChainConfig(),
      customRules: parseList(j['customRules'], CustomRule.fromJson),
      deletedNodeKeys: {
        for (final e in ((j['deletedNodeKeys'] as Map?) ?? const {}).entries)
          '${e.key}': (e.value as num?)?.toInt() ?? 0,
      },
      deletedSubUrls: {
        for (final e in ((j['deletedSubUrls'] as Map?) ?? const {}).entries)
          '${e.key}': (e.value as num?)?.toInt() ?? 0,
      },
      syncUpdatedAtMs: (j['syncUpdatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  factory AppState.decode(String text) =>
      AppState.fromJson(jsonDecode(text) as Map<String, dynamic>);
}

/// 状态文件读写（v0.3.2 紧急修复持久化）。
///
/// 根因（用户 2026-12-29 Windows 实测「关掉重开节点不在了」）：
/// v0.3.0/v0.3.1 的 save() 写 `state.json.tmp` 后直接 rename 覆盖
/// `state.json`。POSIX 上 rename 可原子覆盖，但 Windows 上 Dart 的
/// File.rename 底层是 MoveFile（无 MOVEFILE_REPLACE_EXISTING），
/// 目标文件已存在时直接抛 FileSystemException。于是第一次保存
/// （state.json 还不存在）能成功，之后每一次保存全部失败，新数据
/// 只留在 state.json.tmp 里，而 load() 又从不读 .tmp —— 只要用户
/// 在添加节点前先触发过任意一次保存（切主题/模式/选节点等），
/// state.json 就已存在，添加的节点永远落不了盘，重启即丢。
/// Linux 单测上 rename 能覆盖，所以旧测试全绿也没测出这个 bug。
///
/// 本版修复：
/// 1. 保存串行排队（多次变更并发调用不互相踩同一临时文件），
///    调用瞬间同步快照编码，队列按调用顺序落盘，最终文件=最后一次状态；
/// 2. 每次保存用唯一临时文件名；
/// 3. 替换目标走 Windows 安全路径：先 rename 覆盖，失败且目标存在时
///    把旧文件改名备份 → 临时文件改名就位 → 删备份；中途失败把备份
///    改回原名，绝不把旧数据弄丢；文件被杀毒软件短暂占用时重试；
/// 4. load() 恢复遗留数据：旧版失败保存留在 `state.json.tmp` 的
///    内容若比 state.json 新（或 state.json 缺失/损坏）直接采用并
///    立即迁移写回正式文件——用户 v0.3.1 里「丢了」的节点大概率
///    还在这个 .tmp 里，升级后自动找回；
/// 5. [legacyPaths] 旧位置迁移读取（如 Android 旧版临时目录回退）；
/// 6. 保存失败照常抛错，由 UI 可见提示，绝不静默吞。
class AppStateStore {
  AppStateStore(this.filePath, {this.legacyPaths = const []});

  final String filePath;

  /// 旧版本可能写过的位置（主文件缺失/损坏时依次尝试，命中后迁移）。
  final List<String> legacyPaths;

  /// 旧版固定临时文件名；失败保存的最新数据可能遗留在此。
  String get _legacyTmpPath => '$filePath.tmp';

  Future<void> _queue = Future<void>.value();
  int _counter = 0;

  /// 本次 load 是否从遗留 .tmp / 旧位置恢复了数据（UI 可据此提示用户）。
  bool recoveredFromLegacy = false;

  Future<AppState?> load() async {
    final mainFile = File(filePath);
    final mainState = await _tryRead(mainFile);

    // 旧版遗留 .tmp：保存成功时 .tmp 必被 rename 走、不会残留；
    // 只要它存在且内容完整可解析，就说明有一次保存失败在 rename
    // 一步（Windows 覆盖已存在文件），.tmp 里是用户最新数据。
    // 不看修改时间（文件系统时间粒度/拷贝都可能误判），内容与
    // 正式文件不同即采用并迁移写回，相同则只是残留清掉。
    final tmpFile = File(_legacyTmpPath);
    final tmpState = await _tryRead(tmpFile);
    if (tmpState != null) {
      if (mainState == null || tmpState.encode() != mainState.encode()) {
        recoveredFromLegacy = true;
        await _migrate(tmpState);
        await _deleteQuietly(tmpFile);
        return tmpState;
      }
      await _deleteQuietly(tmpFile);
    }
    if (mainState != null) return mainState;

    // 主文件缺失/损坏：正式文件损坏时改名保留（不静默覆盖），
    // 再依次尝试旧位置迁移读取。
    if (await mainFile.exists()) {
      await _backupCorrupt(mainFile);
    }
    for (final path in legacyPaths) {
      if (path == filePath) continue;
      final legacyState = await _tryRead(File(path));
      if (legacyState != null) {
        recoveredFromLegacy = true;
        await _migrate(legacyState);
        return legacyState;
      }
      final legacyTmp = await _tryRead(File('$path.tmp'));
      if (legacyTmp != null) {
        recoveredFromLegacy = true;
        await _migrate(legacyTmp);
        return legacyTmp;
      }
    }
    return null;
  }

  /// 保存：调用瞬间同步快照，串行排队落盘；失败抛错不吞。
  Future<void> save(AppState state) {
    final snapshot = state.encode();
    final task = _queue.then((_) => _writeAtomically(snapshot));
    // 队列本身吞掉单次失败以免后续保存被堵死；调用方拿到的
    // task 仍会抛错，UI 必须可见提示。
    _queue = task.catchError((_) {});
    return task;
  }

  Future<void> _migrate(AppState state) async {
    try {
      await save(state);
    } catch (_) {
      // 迁移写回失败不阻塞本次启动恢复（数据已在内存），
      // 下一次任意变更保存时会再写；不假装已迁移成功之外的事。
    }
  }

  Future<void> _writeAtomically(String contents) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    final tmp = File(
        '$filePath.tmp-$pid-${DateTime.now().microsecondsSinceEpoch}-${_counter++}');
    try {
      await tmp.writeAsString(contents, flush: true);
      await _replace(tmp, file);
    } catch (_) {
      // 最终仍失败：把完整内容留在旧版固定 .tmp 位置，
      // 下次启动 load() 会自动恢复，不让这次变更彻底丢；
      // 同时照常抛错让 UI 可见提示，不假装保存成功。
      try {
        final legacy = File(_legacyTmpPath);
        await _deleteQuietly(legacy);
        if (await tmp.exists()) await tmp.rename(_legacyTmpPath);
      } catch (_) {}
      rethrow;
    } finally {
      await _deleteQuietly(tmp);
    }
  }

  /// 把已写完的 [tmp] 替换到 [target]，Windows 安全。
  Future<void> _replace(File tmp, File target) async {
    Object? lastError;
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 60 * attempt));
      }
      try {
        await tmp.rename(target.path);
        return;
      } on FileSystemException catch (e) {
        lastError = e;
        if (!await target.exists()) {
          // 目标不存在却改名失败（如临时文件被占用），重试。
          continue;
        }
        // Windows：目标已存在 rename 必失败。旧文件先改名备份，
        // 临时文件就位后删备份；就位失败把备份改回，不丢旧数据。
        final backup = File(
            '${target.path}.bak-$pid-${DateTime.now().microsecondsSinceEpoch}-${_counter++}');
        try {
          await target.rename(backup.path);
        } on FileSystemException catch (e2) {
          lastError = e2;
          continue; // 旧文件被占用（杀毒扫描等），稍后重试。
        }
        try {
          await tmp.rename(target.path);
        } catch (e3) {
          lastError = e3;
          try {
            await backup.rename(target.path);
          } catch (_) {}
          continue;
        }
        await _deleteQuietly(backup);
        return;
      }
    }
    throw FileSystemException('保存状态失败（多次重试仍无法替换状态文件）：$lastError', filePath);
  }

  Future<AppState?> _tryRead(File file) async {
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      if (text.trim().isEmpty) return null;
      return AppState.decode(text);
    } catch (_) {
      return null;
    }
  }

  Future<void> _backupCorrupt(File file) async {
    try {
      await file
          .rename('$filePath.corrupt-${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
