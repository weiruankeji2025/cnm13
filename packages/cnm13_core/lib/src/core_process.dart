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

  bool get isRunning => _process != null;

  /// 核心 stdout/stderr 日志行。
  Stream<String> get logs => _logController.stream;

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
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(config));
    try {
      final r = await Process.run(binaryPath, checkArgs(configPath));
      final out = '${r.stdout}${r.stderr}'.trim();
      return (r.exitCode == 0, out);
    } on ProcessException catch (e) {
      return (false, 'sing-box 二进制不可用: ${e.message}');
    }
  }

  /// 启动核心（先校验，校验不过不启动）。已在运行时先停旧进程。
  Future<bool> start(String configPath) async {
    await stop();
    try {
      final check = await Process.run(binaryPath, checkArgs(configPath));
      if (check.exitCode != 0) {
        _logController.add('配置校验失败: ${check.stderr}');
        return false;
      }
      final p = await Process.start(binaryPath, runArgs(configPath));
      _process = p;
      p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_logController.add);
      p.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_logController.add);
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
      await p.exitCode.timeout(const Duration(seconds: 3),
          onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        return -9;
      });
    }
  }
}
