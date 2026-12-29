/// UI 与 sing-box 核心之间的真实接口层（v0.2.3）。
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

import 'system_proxy.dart';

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
  /// 连接后真实状态（系统代理 + 经代理自检结果），界面必须展示，
  /// 不能只报「已连接」。未连接为 null。
  String? get connectionStatus;

  /// 自检是否通过（经本地代理真请求外网）。未连接/未测为 null。
  bool? get selfTestOk;

  /// 启动时恢复上次崩溃遗留的系统代理（指向已死端口时）。
  Future<void> restoreStaleSystemProxy();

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
  String? _connectionStatus;
  bool? _selfTestOk;
  WindowsSystemProxy? _systemProxy;

  @override
  String? get connectionStatus => _connectionStatus;

  @override
  bool? get selfTestOk => _selfTestOk;

  WindowsSystemProxy get _proxy => _systemProxy ??= WindowsSystemProxy(
    backupFile: File(
      '${_configDir().path}${Platform.pathSeparator}system-proxy-backup.json',
    ),
    port: _mixedPort,
  );

  @override
  Future<void> restoreStaleSystemProxy() async {
    if (Platform.isWindows) await _proxy.restoreStale();
  }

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
    try {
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
    } on ArgumentError catch (e) {
      throw CoreException('${e.message}');
    }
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
      _selfTestOk = null;
      _connectionStatus = '安卓 VPN（TUN）已启动，全部流量走节点。';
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
        await _afterConnected(node);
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

  /// 核心起来后：接管系统代理（Windows 非 TUN）+ 经本地代理自检。
  /// v0.2.2 教训：只起 2080 不设系统代理，浏览器不走代理，
  /// 界面却报「已连接」，流量 0 网页超时。
  Future<void> _afterConnected(NodeItem node) async {
    final parts = <String>[];
    var proxyError = '';
    if (Platform.isWindows && !_tun) {
      try {
        await _proxy.enable();
        parts.add('系统代理已接管 127.0.0.1:$_mixedPort，浏览器直接可用');
      } catch (e) {
        proxyError = '$e';
        parts.add(
          '⚠ 系统代理设置失败（$e），浏览器不会走代理，'
          '请手动设代理 127.0.0.1:$_mixedPort 或开 TUN',
        );
      }
    } else if (_tun) {
      parts.add('TUN 模式，全部流量走节点');
    } else {
      parts.add(
        '本地代理 127.0.0.1:$_mixedPort'
        '（本系统未自动接管系统代理，请在浏览器/系统里手动指向它）',
      );
    }
    final (ok, detail) = await _selfTest();
    _selfTestOk = ok;
    if (ok) {
      parts.add('自检通过：经代理访问外网正常（$detail）');
    } else if (proxyError.isNotEmpty) {
      parts.add('⚠ 自检未通过（$detail）且系统代理未生效，网页打不开');
    } else {
      parts.add(
        '⚠ 自检未通过（$detail）：节点可能不通或被墙，'
        '换个节点或检查节点信息；延迟能测通不代表能代理',
      );
    }
    _connectionStatus = parts.join('；');
  }

  /// 经本地 mixed 代理真请求外网（generate_204），不经代理的
  /// 直连结果不算数。两个目标任一通即通过。
  Future<(bool, String)> _selfTest() async {
    const targets = [
      'https://www.gstatic.com/generate_204',
      'https://cp.cloudflare.com/generate_204',
    ];
    Object? lastError;
    for (final target in targets) {
      final sw = Stopwatch()..start();
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..findProxy = (_) => 'PROXY 127.0.0.1:$_mixedPort';
      try {
        final req = await client
            .getUrl(Uri.parse(target))
            .timeout(const Duration(seconds: 8));
        final resp = await req.close().timeout(const Duration(seconds: 8));
        await resp.drain<void>();
        sw.stop();
        if (resp.statusCode >= 200 && resp.statusCode < 400) {
          return (true, '${sw.elapsedMilliseconds}ms');
        }
        lastError = 'HTTP ${resp.statusCode}';
      } catch (e) {
        lastError = e;
      } finally {
        client.close(force: true);
      }
    }
    // 区分本地端口没起来 vs 节点不通，报错才对症。
    try {
      final socket = await Socket.connect(
        '127.0.0.1',
        _mixedPort,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return (false, '本地代理端口正常但外网请求失败：$lastError');
    } catch (_) {
      return (false, '本地代理端口 $_mixedPort 未监听，核心可能已退出');
    }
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
    _connectionStatus = null;
    _selfTestOk = null;
    // 先恢复系统代理再停核心，浏览器不撞死端口。
    if (Platform.isWindows) {
      try {
        await _proxy.restore();
      } catch (_) {
        // 恢复失败时备份文件还在，下次启动 restoreStale 兜底。
      }
    }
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
          ..userAgent = 'cnm13/0.2.3';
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
