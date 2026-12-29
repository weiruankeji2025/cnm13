import 'dart:async';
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
