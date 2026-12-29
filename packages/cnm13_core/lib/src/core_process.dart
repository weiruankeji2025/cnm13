import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 核心子进程调用接口（Windows/Linux/macOS 桌面端先行）。
///
/// 双核心（v0.8.0）：sing-box（GPL-3.0，https://github.com/SagerNet/sing-box）
/// 与 Xray-core（MPL-2.0，https://github.com/XTLS/Xray-core）。
/// 本文件只负责定位二进制、校验配置、启停进程，不内置核心二进制；
/// Android/iOS/鸿蒙需走各自 VPN 框架 + libbox，不在此实现。
/// 未真机测通前，不得据此宣称连接可用。
abstract class CoreProcess {
  CoreProcess({required this.binaryPath});

  /// 核心可执行文件路径或 PATH 中的命令名。
  final String binaryPath;

  /// 核心名（日志/报错用）。
  String get coreName;

  /// 校验命令参数。
  List<String> checkArgsFor(String configPath);

  /// 运行命令参数。
  List<String> runArgsFor(String configPath);

  /// 版本命令参数。
  List<String> get versionArgs => const ['version'];

  /// 子进程额外环境变量（如 Xray 的 XRAY_LOCATION_ASSET）。
  Map<String, String>? get processEnvironment => null;

  Process? _process;
  final _logController = StreamController<String>.broadcast();

  // 日志限流：info/debug 级别在连接/DNS 密集时每秒可达上千行，
  // 逐行经 broadcast stream 进 UI isolate 会把界面拖卡（Windows
  // 开软件系统卡的来源之一）。普通行每秒最多转发 [_maxNormalPerSecond]
  // 行，超出丢弃并计数，下一窗口补一行丢弃汇总；warn/error/fatal
  // 始终转发（上限更高，防错误洪流同样刷爆）。配置侧默认已降到
  // warn（见 core_bridge），这里是第二道闸。
  static const _maxNormalPerSecond = 20;
  static const _maxSeverePerSecond = 100;
  static const _maxLineLength = 500;
  static final _severeRe = RegExp(r'\b(WARN|ERROR|FATAL|PANIC)\b');
  DateTime _logWindowStart = DateTime.fromMillisecondsSinceEpoch(0);
  int _normalInWindow = 0;
  int _severeInWindow = 0;
  int _droppedInWindow = 0;

  bool get isRunning => _process != null;

  /// 核心 stdout/stderr 日志行（已限流，见上）。
  Stream<String> get logs => _logController.stream;

  void _emitLog(String rawLine) {
    final now = DateTime.now();
    if (now.difference(_logWindowStart) >= const Duration(seconds: 1)) {
      if (_droppedInWindow > 0) {
        _logController.add('[cnm13] 核心日志限流：丢弃 $_droppedInWindow 行');
      }
      _logWindowStart = now;
      _normalInWindow = 0;
      _severeInWindow = 0;
      _droppedInWindow = 0;
    }
    final severe = _severeRe.hasMatch(rawLine);
    if (severe) {
      if (++_severeInWindow > _maxSeverePerSecond) {
        _droppedInWindow++;
        return;
      }
    } else if (++_normalInWindow > _maxNormalPerSecond) {
      _droppedInWindow++;
      return;
    }
    _logController.add(
      rawLine.length > _maxLineLength
          ? '${rawLine.substring(0, _maxLineLength)}…'
          : rawLine,
    );
  }

  /// 核心版本；二进制不存在时返回 null。
  Future<String?> version() async {
    try {
      final r = await Process.run(binaryPath, versionArgs);
      if (r.exitCode != 0) return null;
      return (r.stdout as String).trim().split('\n').first;
    } on ProcessException {
      return null;
    }
  }

  /// 写配置到 [configPath] 并用核心自带校验命令校验。
  /// 返回 (是否通过, 校验输出)。二进制缺失时通过=false 并说明。
  Future<(bool, String)> writeAndCheck(
      String configPath, Map<String, dynamic> config) async {
    final file = File(configPath);
    await file.parent.create(recursive: true);
    await file
        .writeAsString(const JsonEncoder.withIndent('  ').convert(config));
    try {
      final r = await Process.run(binaryPath, checkArgsFor(configPath));
      final out = '${r.stdout}${r.stderr}'.trim();
      return (r.exitCode == 0, out);
    } on ProcessException catch (e) {
      return (false, '$coreName 二进制不可用: ${e.message}');
    }
  }

  /// 启动核心（先校验，校验不过不启动）。已在运行时先停旧进程。
  /// [alreadyChecked] 为 true 时跳过重复校验（调用方刚用
  /// [writeAndCheck] 校验过同一配置时用，少 spawn 一次进程）。
  ///
  /// 不降子进程优先级：sing-box 是数据面，Windows 上降到
  /// belownormal 会在系统忙时直接伤吞吐/延迟；卡顿治理走 UI 侧
  /// （日志限流、局部刷新、流量流式化）。
  Future<bool> start(String configPath, {bool alreadyChecked = false}) async {
    await stop();
    try {
      if (!alreadyChecked) {
        final check = await Process.run(binaryPath, checkArgsFor(configPath));
        if (check.exitCode != 0) {
          _logController.add('配置校验失败: ${check.stderr}');
          return false;
        }
      }
      final p = await Process.start(binaryPath, runArgsFor(configPath),
          environment: processEnvironment);
      _process = p;
      p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_emitLog, onError: (_) {});
      p.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_emitLog, onError: (_) {});
      unawaited(p.exitCode.then((code) {
        _logController.add('$coreName 退出 code=$code');
        if (identical(_process, p)) _process = null;
      }));
      return true;
    } on ProcessException catch (e) {
      _logController.add('$coreName 启动失败: ${e.message}');
      return false;
    }
  }

  Future<void> stop() async {
    final p = _process;
    _process = null;
    if (p != null) {
      p.kill();
      await p.exitCode.timeout(const Duration(seconds: 3), onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        return -9;
      });
    }
  }
}

/// sing-box 子进程。
class SingBoxProcess extends CoreProcess {
  SingBoxProcess({super.binaryPath = 'sing-box'});

  @override
  String get coreName => 'sing-box';

  /// 构造校验命令参数（纯函数，便于单测）。
  static List<String> checkArgs(String configPath) =>
      ['check', '-c', configPath];

  /// 构造运行命令参数（纯函数，便于单测）。
  static List<String> runArgs(String configPath) => ['run', '-c', configPath];

  @override
  List<String> checkArgsFor(String configPath) => checkArgs(configPath);

  @override
  List<String> runArgsFor(String configPath) => runArgs(configPath);
}

/// Xray-core 子进程（v0.8.0，Windows 先行）。
///
/// 校验用 `xray run -test -c`，运行用 `xray run -c`；
/// 流量统计走 Stats API：`xray api statsquery` 查询
/// outbound>>>proxy>>>traffic>>>uplink/downlink 累计值
/// （官方 v26.12.22 本机实测：零值时 value 字段省略）。
class XrayProcess extends CoreProcess {
  XrayProcess({super.binaryPath = 'xray'});

  @override
  String get coreName => 'Xray';

  static List<String> checkArgs(String configPath) =>
      ['run', '-test', '-c', configPath];

  static List<String> runArgs(String configPath) => ['run', '-c', configPath];

  @override
  List<String> checkArgsFor(String configPath) => checkArgs(configPath);

  @override
  List<String> runArgsFor(String configPath) => runArgs(configPath);

  /// geosite/geoip 数据文件与 xray.exe 同目录随包分发，
  /// 用 XRAY_LOCATION_ASSET 指过去，避免工作目录不同找不到 geo 文件
  /// 导致绕过大陆/规则模式起不来。
  @override
  Map<String, String>? get processEnvironment {
    final sep = Platform.pathSeparator;
    final idx = binaryPath.lastIndexOf(sep);
    if (idx <= 0) return null;
    return {'XRAY_LOCATION_ASSET': binaryPath.substring(0, idx)};
  }

  /// 解析 statsquery 输出为 (上行累计, 下行累计)；解析失败返回 null。
  /// 纯函数，便于单测。零值条目无 value 字段，按 0 处理。
  static (int, int)? parseStatsQuery(String output) {
    try {
      final j = jsonDecode(output) as Map;
      var up = 0;
      var down = 0;
      for (final e in (j['stat'] as List? ?? const [])) {
        final m = e as Map;
        final value = (m['value'] as num?)?.toInt() ?? 0;
        if (m['name'] == 'outbound>>>proxy>>>traffic>>>uplink') up = value;
        if (m['name'] == 'outbound>>>proxy>>>traffic>>>downlink') {
          down = value;
        }
      }
      return (up, down);
    } catch (_) {
      return null;
    }
  }

  /// 查询 proxy outbound 累计流量；核心/API 不可用返回 null。
  Future<(int, int)?> queryTraffic({int apiPort = 10085}) async {
    try {
      final r = await Process.run(binaryPath, [
        'api',
        'statsquery',
        '--server=127.0.0.1:$apiPort',
        '-pattern',
        'outbound>>>proxy>>>traffic',
      ]).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      return parseStatsQuery(r.stdout as String);
    } catch (_) {
      return null;
    }
  }
}
