import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// sing-box 子进程调用接口（Windows/Linux/macOS 桌面端先行）。
///
/// 核心为 sing-box（GPL-3.0，https://github.com/SagerNet/sing-box），
/// 本类只负责定位二进制、校验配置、启停进程，不内置核心二进制；
/// Android/iOS/鸿蒙需走各自 VPN 框架 + libbox，不在此实现。
/// 未真机测通前，不得据此宣称连接可用。
class SingBoxProcess {
  SingBoxProcess({this.binaryPath = 'sing-box'});

  /// sing-box 可执行文件路径或 PATH 中的命令名。
  final String binaryPath;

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

  /// 构造校验命令参数（纯函数，便于单测）。
  static List<String> checkArgs(String configPath) =>
      ['check', '-c', configPath];

  /// 构造运行命令参数（纯函数，便于单测）。
  static List<String> runArgs(String configPath) => ['run', '-c', configPath];

  /// 核心版本；二进制不存在时返回 null。
  Future<String?> version() async {
    try {
      final r = await Process.run(binaryPath, ['version']);
      if (r.exitCode != 0) return null;
      return (r.stdout as String).trim().split('\n').first;
    } on ProcessException {
      return null;
    }
  }

  /// 写配置到 [configPath] 并用 `sing-box check` 校验。
  /// 返回 (是否通过, 校验输出)。二进制缺失时通过=false 并说明。
  Future<(bool, String)> writeAndCheck(
      String configPath, Map<String, dynamic> config) async {
    final file = File(configPath);
    await file.parent.create(recursive: true);
    await file
        .writeAsString(const JsonEncoder.withIndent('  ').convert(config));
    try {
      final r = await Process.run(binaryPath, checkArgs(configPath));
      final out = '${r.stdout}${r.stderr}'.trim();
      return (r.exitCode == 0, out);
    } on ProcessException catch (e) {
      return (false, 'sing-box 二进制不可用: ${e.message}');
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
        final check = await Process.run(binaryPath, checkArgs(configPath));
        if (check.exitCode != 0) {
          _logController.add('配置校验失败: ${check.stderr}');
          return false;
        }
      }
      final p = await Process.start(binaryPath, runArgs(configPath));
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
        _logController.add('sing-box 退出 code=$code');
        if (identical(_process, p)) _process = null;
      }));
      return true;
    } on ProcessException catch (e) {
      _logController.add('sing-box 启动失败: ${e.message}');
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
