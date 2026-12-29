/// UI 与 sing-box 核心之间的真实接口层（v0.2.2）。
///
/// - Windows/Linux/macOS：内置 sing-box 二进制子进程
///   （cnm13_core 的 SingBoxProcess），配置校验不过不启动；
/// - Android：MethodChannel -> Kotlin VpnService + libbox；
/// - iOS/鸿蒙：未接入，连接时明确报错，不静默假装成功。
///
/// 核心为 sing-box（GPL-3.0，https://github.com/SagerNet/sing-box）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/services.dart';

enum ProxyMode {
  global('全局'),
  bypassMainland('绕过大陆'),
  rule('规则'),
  direct('直连');

  const ProxyMode(this.label);
  final String label;

  core.ProxyMode get coreMode => switch (this) {
    ProxyMode.global => core.ProxyMode.global,
    ProxyMode.bypassMainland => core.ProxyMode.bypassCn,
    ProxyMode.rule => core.ProxyMode.rule,
    ProxyMode.direct => core.ProxyMode.direct,
  };
}

class NodeItem {
  const NodeItem({
    required this.name,
    required this.protocol,
    required this.address,
    this.latencyMs,
    this.coreNode,
  });

  final String name;
  final String protocol;
  final String address;
  final int? latencyMs;

  /// 真实节点（订阅/链接解析而来）。
  final core.ProxyNode? coreNode;

  NodeItem withLatency(int? ms) => NodeItem(
    name: name,
    protocol: protocol,
    address: address,
    latencyMs: ms,
    coreNode: coreNode,
  );

  factory NodeItem.fromCore(core.ProxyNode n) => NodeItem(
    name: n.name,
    protocol: n.protocol.name,
    address: '${n.server}:${n.port}',
    latencyMs: n.latencyMs,
    coreNode: n,
  );
}

class TrafficStats {
  const TrafficStats({required this.upTotal, required this.downTotal});
  final int upTotal;
  final int downTotal;
}

class CoreException implements Exception {
  CoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class CoreBridge {
  Future<void> connect(NodeItem node);
  Future<void> disconnect();
  Future<void> setProxyMode(ProxyMode mode);
  Future<void> setTunEnabled(bool enabled);
  Future<List<NodeItem>> testAllLatency(List<NodeItem> nodes);

  /// 智能导入：订阅 URL 拉取解析；节点链接/裸 base64/多行直接解析。
  /// 返回真实节点列表；失败抛 [CoreException]。
  Future<List<NodeItem>> importSubscription(String url);

  /// 真实累计流量（Clash API /connections）；未连接返回 null。
  Future<TrafficStats?> traffic();
}

class RealCoreBridge implements CoreBridge {
  RealCoreBridge();

  static const _channel = MethodChannel('org.weiruan.cnm13/core');
  static const _mixedPort = 2080;
  static const _clashPort = 9090;

  ProxyMode _mode = ProxyMode.bypassMainland;
  bool _tun = false;
  NodeItem? _current;
  core.SingBoxProcess? _process;
  final List<String> _recentLogs = [];

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  String _locateBinary() {
    final exeName = Platform.isWindows ? 'sing-box.exe' : 'sing-box';
    final candidates = <String>[
      if (Platform.environment['CNM13_SINGBOX'] != null)
        Platform.environment['CNM13_SINGBOX']!,
      '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}$exeName',
      '${Directory.current.path}${Platform.pathSeparator}$exeName',
      exeName, // PATH
    ];
    for (final c in candidates) {
      if (c == exeName || File(c).existsSync()) return c;
    }
    return exeName;
  }

  Directory _configDir() {
    final base =
        Platform.environment['APPDATA'] ??
        Platform.environment['HOME'] ??
        Directory.systemTemp.path;
    final dir = Directory(
      '$base${Platform.pathSeparator}.cnm13${Platform.pathSeparator}core',
    );
    dir.createSync(recursive: true);
    return dir;
  }

  Map<String, dynamic> _configFor(NodeItem node, {required bool tun}) {
    final n = node.coreNode!;
    return core.generateSingBoxConfig(
      [n],
      n.id,
      _mode.coreMode,
      options: core.ConfigOptions(
        mixedPort: _mixedPort,
        tun: tun,
        clashApiPort: _clashPort,
      ),
    );
  }

  @override
  Future<void> connect(NodeItem node) async {
    if (node.coreNode == null) {
      throw CoreException('没有可连接的节点，请先导入订阅或添加节点。');
    }
    if (Platform.isAndroid) {
      final config = _configFor(node, tun: true);
      try {
        await _channel.invokeMethod('start', {
          'config': jsonEncode(config),
          'nodeName': node.name,
        });
      } on PlatformException catch (e) {
        throw CoreException('安卓核心启动失败：${e.message ?? e.code}');
      } on MissingPluginException {
        throw CoreException('安卓核心未接入（libbox/VpnService 缺失），无法连接。');
      }
      _current = node;
      return;
    }
    if (!_isDesktop) {
      throw CoreException(
        '${Platform.operatingSystem} 核心尚未接入（待开发者账号/权限审核），无法连接。',
      );
    }
    final binary = _locateBinary();
    final process = core.SingBoxProcess(binaryPath: binary);
    final version = await process.version();
    if (version == null) {
      throw CoreException(
        '找不到 sing-box 核心（$binary）。请确认安装包完整，或把 sing-box 放到程序目录。',
      );
    }
    final configPath =
        '${_configDir().path}${Platform.pathSeparator}config.json';
    final config = _configFor(node, tun: _tun);
    final (ok, out) = await process.writeAndCheck(configPath, config);
    if (!ok) {
      throw CoreException('核心配置校验失败：$out');
    }
    _recentLogs.clear();
    process.logs.listen((line) {
      _recentLogs.add(line);
      if (_recentLogs.length > 30) _recentLogs.removeAt(0);
    });
    await _process?.stop();
    final started = await process.start(configPath);
    if (!started) {
      throw CoreException(
        'sing-box 启动失败。最近日志：\n${_recentLogs.take(5).join('\n')}',
      );
    }
    _process = process;
    // 等 Clash API 就绪，确认核心真起来了再报已连接。
    for (var i = 0; i < 25; i++) {
      if (!process.isRunning) {
        throw CoreException(
          'sing-box 启动后退出。最近日志：\n${_recentLogs.take(5).join('\n')}',
        );
      }
      if (await _clashVersion() != null) {
        _current = node;
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await process.stop();
    _process = null;
    throw CoreException(
      'sing-box 启动超时（Clash API 未就绪）。最近日志：\n${_recentLogs.take(5).join('\n')}',
    );
  }

  Future<String?> _clashVersion() async {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 1);
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:$_clashPort/version'),
      );
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      client.close(force: true);
      if (resp.statusCode != 200) return null;
      return (jsonDecode(body) as Map)['version'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> disconnect() async {
    _current = null;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('stop');
      } on PlatformException catch (e) {
        throw CoreException('安卓核心停止失败：${e.message ?? e.code}');
      } on MissingPluginException {
        // 未接入时无事可停。
      }
      return;
    }
    await _process?.stop();
    _process = null;
  }

  Future<void> _restartIfConnected() async {
    final node = _current;
    if (node == null) return;
    await disconnect();
    await connect(node);
  }

  @override
  Future<void> setProxyMode(ProxyMode mode) async {
    _mode = mode;
    await _restartIfConnected();
  }

  @override
  Future<void> setTunEnabled(bool enabled) async {
    _tun = enabled;
    await _restartIfConnected();
  }

  @override
  Future<List<NodeItem>> testAllLatency(List<NodeItem> nodes) async {
    return Future.wait(
      nodes.map((node) async {
        final n = node.coreNode;
        if (n == null) return node.withLatency(null);
        final sw = Stopwatch()..start();
        try {
          final socket = await Socket.connect(
            n.server,
            n.port,
            timeout: const Duration(seconds: 3),
          );
          sw.stop();
          socket.destroy();
          return node.withLatency(sw.elapsedMilliseconds);
        } catch (_) {
          return node.withLatency(null);
        }
      }),
    );
  }

  @override
  Future<List<NodeItem>> importSubscription(String url) async {
    String body;
    final uri = Uri.tryParse(url.trim());
    if (core.classifyImportInput(url) == core.ImportKind.subscriptionUrl &&
        uri != null) {
      try {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15)
          ..userAgent = 'cnm13/0.2.2';
        final req = await client.getUrl(uri);
        final resp = await req.close();
        body = await resp.transform(utf8.decoder).join();
        client.close(force: true);
        if (resp.statusCode != 200) {
          throw CoreException('订阅拉取失败：HTTP ${resp.statusCode}');
        }
      } on CoreException {
        rethrow;
      } catch (e) {
        throw CoreException('订阅拉取失败：$e');
      }
    } else {
      body = url; // 直接粘贴的节点链接/裸 base64/多行/订阅文本
    }
    final nodes = core.parseSubscription(body);
    if (nodes.isEmpty) {
      throw CoreException('没解析到节点，请确认内容有效。${core.supportedImportFormats}');
    }
    return nodes.map(NodeItem.fromCore).toList();
  }

  @override
  Future<TrafficStats?> traffic() async {
    if (_current == null) return null;
    // Android 与桌面统一走核心 Clash API（127.0.0.1:9090）。
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 1);
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:$_clashPort/connections'),
      );
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      client.close(force: true);
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(body) as Map;
      return TrafficStats(
        upTotal: (j['uploadTotal'] as num?)?.toInt() ?? 0,
        downTotal: (j['downloadTotal'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}
