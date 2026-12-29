/// UI 与 sing-box 核心之间的真实接口层（v0.3.0）。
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

  static ProxyMode fromCore(core.ProxyMode mode) => switch (mode) {
        core.ProxyMode.global => ProxyMode.global,
        core.ProxyMode.bypassCn => ProxyMode.bypassMainland,
        core.ProxyMode.rule => ProxyMode.rule,
        core.ProxyMode.direct => ProxyMode.direct,
      };
}

/// 一次连接的完整请求（v0.3.0）：全部节点 + 选中节点 + 策略组/链式/分流设置，
/// 全部带进 sing-box 配置。connect 不传 request 时退化为旧行为（单节点）。
class ConnectRequest {
  const ConnectRequest({
    required this.nodes,
    required this.selected,
    this.groups = const [],
    this.activeGroupId,
    this.chain,
    this.customRules = const [],
  });

  final List<NodeItem> nodes;
  final NodeItem selected;
  final List<core.StrategyGroup> groups;
  final String? activeGroupId;
  final core.ChainConfig? chain;
  final List<core.CustomRule> customRules;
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
  /// 连接后真实状态（系统代理 + 经代理自检），界面必须展示。
  String? get connectionStatus;
  bool? get selfTestOk;
  Future<void> restoreStaleSystemProxy();

  /// 连接。[request] 带全部节点与策略/链式/分流设置；
  /// 不传时只用 [node] 单节点生成配置（旧行为兼容）。
  /// 已连接时再次调用即按新设置重连（桌面端先校验新配置，校验不过旧连接保持）。
  Future<void> connect(NodeItem node, {ConnectRequest? request});
  Future<void> disconnect();
  Future<void> setProxyMode(ProxyMode mode);
  Future<void> setTunEnabled(bool enabled);
  Future<List<NodeItem>> testAllLatency(List<NodeItem> nodes);

  /// 智能导入：订阅 URL 拉取解析；节点链接/裸 base64/多行直接解析。
  /// 返回真实节点列表；失败抛 [CoreException]。
  Future<List<NodeItem>> importSubscription(String url);

  /// 真实累计流量（Clash API /traffic 流式增量累计，/connections 兜底）；
  /// 未连接返回 null。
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
  ConnectRequest? _currentRequest;
  core.SingBoxProcess? _process;
  final List<String> _recentLogs = [];
  String? _connectionStatus;
  bool? _selfTestOk;
  WindowsSystemProxy? _systemProxy;

  // HttpClient 全部复用：以前流量每秒新建一个 client（新连接+新 isolate
  // 资源），是 Windows 上开软件就卡的来源之一。断开时关闭 clash/proxy
  // 两个，避免留着指向已死核心端口的旧连接。
  HttpClient? _clashClientInstance;
  HttpClient? _proxyClientInstance;
  HttpClient? _httpClientInstance;

  /// Clash API 专用：强制直连，绝不能经环境代理/自家系统代理回环。
  HttpClient get _clashClient => _clashClientInstance ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 1)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 2
    ..findProxy = (_) => 'DIRECT';

  /// 经本地 mixed 代理自检专用。
  HttpClient get _proxyClient => _proxyClientInstance ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..findProxy = (_) => 'PROXY 127.0.0.1:$_mixedPort';

  /// 订阅拉取等普通请求。
  HttpClient get _httpClient => _httpClientInstance ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'cnm13/0.3.2';

  // /traffic 流式累计（见 traffic()）。
  StreamSubscription<String>? _trafficSub;
  bool _trafficStarting = false;
  int _trafficGen = 0;
  int _trafficUpTotal = 0;
  int _trafficDownTotal = 0;
  DateTime? _trafficLastLineAt;
  bool _trafficStreamUnsupported = false;
  bool _trafficBaselineSet = false;

  void _resetTraffic() {
    _trafficGen++;
    unawaited(_trafficSub?.cancel());
    _trafficSub = null;
    _trafficStarting = false;
    _trafficUpTotal = 0;
    _trafficDownTotal = 0;
    _trafficLastLineAt = null;
    _trafficStreamUnsupported = false;
    _trafficBaselineSet = false;
  }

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
    final base = Platform.environment['APPDATA'] ??
        Platform.environment['HOME'] ??
        Directory.systemTemp.path;
    final dir = Directory(
      '$base${Platform.pathSeparator}.cnm13${Platform.pathSeparator}core',
    );
    dir.createSync(recursive: true);
    return dir;
  }

  /// 同步 UI 恢复的模式/TUN 初值（启动时从持久化状态注入，不触发重连）。
  void restoreSettings({required ProxyMode mode, required bool tun}) {
    _mode = mode;
    _tun = tun;
  }

  Map<String, dynamic> _configFor(
    NodeItem node, {
    required bool tun,
    ConnectRequest? request,
  }) {
    final coreNodes = request == null
        ? [node.coreNode!]
        : [
            for (final item in request.nodes)
              if (item.coreNode != null) item.coreNode!,
          ];
    if (coreNodes.isEmpty) {
      throw CoreException('没有可连接的节点，请先导入订阅或添加节点。');
    }
    // 链式/自定义规则先校验，错误明确报给用户，不带病启动核心。
    final chainError = request?.chain?.validate(coreNodes);
    if (chainError != null) throw CoreException(chainError);
    for (final rule in request?.customRules ?? const <core.CustomRule>[]) {
      if (!rule.enabled) continue;
      final error = rule.validate();
      if (error != null) {
        throw CoreException('自定义分流规则无效（${rule.value}）：$error');
      }
    }
    try {
      return core.generateSingBoxConfig(
        coreNodes,
        node.coreNode?.id,
        _mode.coreMode,
        options: core.ConfigOptions(
          mixedPort: _mixedPort,
          tun: tun,
          clashApiPort: _clashPort,
          // info 级别每条连接/DNS 都打一行，洪流进 UI isolate 是卡顿源；
          // warn 仍保留启动失败/节点不通等关键日志。
          logLevel: 'warn',
          // cache.db 放可写配置目录：装 Program Files 时工作目录
          // 可能不可写，DNS/规则集缓存落不了盘会每次重下重解析。
          cacheFilePath:
              '${_configDir().path}${Platform.pathSeparator}cache.db',
        ),
        groups: request?.groups ?? const [],
        activeGroupId: request?.activeGroupId,
        chain: request?.chain,
        customRules: request?.customRules ?? const [],
      );
    } on ArgumentError catch (e) {
      throw CoreException('${e.message}');
    }
  }

  @override
  Future<void> connect(NodeItem node, {ConnectRequest? request}) async {
    if (node.coreNode == null) {
      throw CoreException('没有可连接的节点，请先导入订阅或添加节点。');
    }
    if (Platform.isAndroid || Platform.isIOS) {
      final config = _configFor(node, tun: true, request: request);
      try {
        await _channel.invokeMethod('start', {
          'config': jsonEncode(config),
          'nodeName': node.name,
        });
      } on PlatformException catch (e) {
        throw CoreException('移动核心启动失败：${e.message ?? e.code}');
      } on MissingPluginException {
        throw CoreException(
          '移动核心未接入（Android libbox/VpnService 或 iOS NetworkExtension 缺失），无法连接。',
        );
      }
      _current = node;
      _currentRequest = request;
      _resetTraffic();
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
    final config = _configFor(node, tun: _tun, request: request);
    final (ok, out) = await process.writeAndCheck(configPath, config);
    if (!ok) {
      throw CoreException('核心配置校验失败：$out');
    }
    _recentLogs.clear();
    process.logs.listen((line) {
      _recentLogs.add(line);
      if (_recentLogs.length > 30) {
        _recentLogs.removeRange(0, _recentLogs.length - 30);
      }
    });
    await _process?.stop();
    // writeAndCheck 已校验过，start 不再重复 spawn 一次 check。
    final started = await process.start(configPath, alreadyChecked: true);
    if (!started) {
      _process = null;
      _current = null;
      _currentRequest = null;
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
        _currentRequest = request;
        _resetTraffic();
        await _afterConnected(node);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await process.stop();
    _process = null;
    _current = null;
    _currentRequest = null;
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
      try {
        final req = await _proxyClient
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
      final req = await _clashClient.getUrl(
        Uri.parse('http://127.0.0.1:$_clashPort/version'),
      );
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) return null;
      return (jsonDecode(body) as Map)['version'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> disconnect() async {
    _resetTraffic();
    _clashClientInstance?.close(force: true);
    _clashClientInstance = null;
    _proxyClientInstance?.close(force: true);
    _proxyClientInstance = null;
    _current = null;
    _currentRequest = null;
    _connectionStatus = null;
    _selfTestOk = null;
    if (Platform.isWindows) {
      try {
        await _proxy.restore();
      } catch (_) {}
    }
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        await _channel.invokeMethod('stop');
      } on PlatformException catch (e) {
        throw CoreException('移动核心停止失败：${e.message ?? e.code}');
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
    final request = _currentRequest;
    if (node == null) return;
    await disconnect();
    await connect(node, request: request);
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
    // 限并发 8：以前全部节点同时 Socket.connect，订阅几百节点时瞬间
    // 几百个连接/DNS 把系统和 UI 一起拖卡。结果顺序与输入一致。
    final results = List<NodeItem?>.filled(nodes.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < nodes.length) {
        final index = next++;
        final node = nodes[index];
        final n = node.coreNode;
        if (n == null) {
          results[index] = node.withLatency(null);
          continue;
        }
        final sw = Stopwatch()..start();
        try {
          final socket = await Socket.connect(
            n.server,
            n.port,
            timeout: const Duration(seconds: 3),
          );
          sw.stop();
          socket.destroy();
          // 同步回核心节点，持久化与自动选择选优都用这份真实延迟。
          n.latencyMs = sw.elapsedMilliseconds;
          results[index] = node.withLatency(sw.elapsedMilliseconds);
        } catch (_) {
          n.latencyMs = null;
          results[index] = node.withLatency(null);
        }
      }
    }

    final workers = nodes.length < 8 ? nodes.length : 8;
    await Future.wait(List.generate(workers, (_) => worker()));
    return [for (var i = 0; i < nodes.length; i++) results[i]!];
  }

  @override
  Future<List<NodeItem>> importSubscription(String url) async {
    String body;
    final uri = Uri.tryParse(url.trim());
    if (core.classifyImportInput(url) == core.ImportKind.subscriptionUrl &&
        uri != null) {
      try {
        final req = await _httpClient.getUrl(uri);
        final resp = await req.close();
        body = await resp.transform(utf8.decoder).join();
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
    // 订阅 URL 导入的节点打上来源标记，刷新订阅时只替换该来源的节点，
    // 手动添加的节点不受影响。
    final isSubscription =
        core.classifyImportInput(url) == core.ImportKind.subscriptionUrl;
    final nodes = core.parseSubscription(
      body,
      group: isSubscription ? url.trim() : null,
    );
    if (nodes.isEmpty) {
      throw CoreException('没解析到节点，请确认内容有效。${core.supportedImportFormats}');
    }
    return nodes.map(NodeItem.fromCore).toList();
  }

  /// 流量：优先 Clash API `/traffic` 长连接流（sing-box 每秒推一行
  /// `{"up":增量,"down":增量}`，本机 1.14.12 已实测该接口正常），
  /// 本地累加成累计值，traffic() 直接读内存、零请求。
  /// 以前每秒 GET `/connections`：连接多时响应是几百 KB 的大 JSON，
  /// 核心要全量序列化、UI 要全量 jsonDecode，只为取两个 totals。
  /// /traffic 还没推第一行（或核心不支持）时，兜底走 /connections
  /// 流式正则解析 totals（不全量 jsonDecode）。
  @override
  Future<TrafficStats?> traffic() async {
    if (_current == null) return null;
    // Android 与桌面统一走核心 Clash API（127.0.0.1:9090）。
    unawaited(_ensureTrafficStream());
    if (_trafficLastLineAt != null) {
      return TrafficStats(
        upTotal: _trafficUpTotal,
        downTotal: _trafficDownTotal,
      );
    }
    final fallback = await _trafficFromConnections();
    if (fallback == null) return null;
    // 兜底期间 /traffic 若已开始推，以流式累计为准，不用旧快照覆盖。
    if (_trafficLastLineAt == null) {
      _trafficUpTotal = fallback.upTotal;
      _trafficDownTotal = fallback.downTotal;
      _trafficBaselineSet = true;
      return fallback;
    }
    return TrafficStats(upTotal: _trafficUpTotal, downTotal: _trafficDownTotal);
  }

  Future<void> _ensureTrafficStream() async {
    if (_trafficSub != null ||
        _trafficStarting ||
        _trafficStreamUnsupported ||
        _current == null) {
      return;
    }
    _trafficStarting = true;
    final gen = _trafficGen;
    try {
      final req = await _clashClient.getUrl(
        Uri.parse('http://127.0.0.1:$_clashPort/traffic'),
      );
      final resp = await req.close();
      if (gen != _trafficGen || _current == null) {
        unawaited(resp.drain<void>().catchError((_) {}));
        return;
      }
      if (resp.statusCode != 200) {
        unawaited(resp.drain<void>().catchError((_) {}));
        _trafficStreamUnsupported = true;
        return; // 不支持 /traffic 时靠 /connections 兜底，不反复重试。
      }
      _trafficSub =
          resp.transform(utf8.decoder).transform(const LineSplitter()).listen(
        (line) {
          if (gen != _trafficGen) return;
          try {
            final j = jsonDecode(line) as Map;
            final upTotal = (j['upTotal'] as num?)?.toInt();
            final downTotal = (j['downTotal'] as num?)?.toInt();
            if (upTotal != null && downTotal != null) {
              // 部分核心直接带累计值，以它为准（不回退）。
              if (upTotal > _trafficUpTotal) _trafficUpTotal = upTotal;
              if (downTotal > _trafficDownTotal) {
                _trafficDownTotal = downTotal;
              }
            } else if (_trafficBaselineSet) {
              // 首行增量与兜底快照时间窗重叠，跳过避免重复累计。
              _trafficBaselineSet = false;
            } else {
              _trafficUpTotal += (j['up'] as num?)?.toInt() ?? 0;
              _trafficDownTotal += (j['down'] as num?)?.toInt() ?? 0;
            }
            _trafficLastLineAt = DateTime.now();
          } catch (_) {
            // 单行坏数据跳过，不断流。
          }
        },
        onError: (_) => _onTrafficStreamEnd(gen),
        onDone: () => _onTrafficStreamEnd(gen),
        cancelOnError: true,
      );
    } catch (_) {
      // 连不上时靠兜底；下次 traffic() 会再试建流。
    } finally {
      if (gen == _trafficGen) _trafficStarting = false;
    }
  }

  void _onTrafficStreamEnd(int gen) {
    if (gen != _trafficGen) return;
    _trafficSub = null;
    // 流曾经正常推过才自动重连（核心重启等）；从没推过说明接口
    // 不可用，交给 /connections 兜底，避免每 2 秒空转建连。
    if (_current != null && _trafficLastLineAt != null) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (gen == _trafficGen && _current != null) {
          unawaited(_ensureTrafficStream());
        }
      });
    }
  }

  /// /connections 兜底解析：流式正则找 totals，找到即取消订阅，
  /// 不做全量 jsonDecode（连接多时响应几百 KB、对象几千个）。
  /// 注意 sing-box 1.14 实测 totals 排在 connections 数组之后
  /// （键序 connections/downloadTotal/memory/uploadTotal），所以
  /// 不能只读头部就指望拿到；这里只保留尾部窗口增量搜索，
  /// 内存不随响应大小增长。这条只是 /traffic 不可用时的兜底，
  /// 正常路径走 /traffic 流，核心不用全量序列化连接表。
  Future<TrafficStats?> _trafficFromConnections() async {
    try {
      final req = await _clashClient.getUrl(
        Uri.parse('http://127.0.0.1:$_clashPort/connections'),
      );
      final resp = await req.close().timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) {
        unawaited(resp.drain<void>().catchError((_) {}));
        return null;
      }
      final upRe = RegExp(r'"uploadTotal"\s*:\s*(\d+)');
      final downRe = RegExp(r'"downloadTotal"\s*:\s*(\d+)');
      final completer = Completer<TrafficStats?>();
      int? upFound;
      int? downFound;
      var tail = '';
      late final StreamSubscription<String> sub;
      void finish(TrafficStats? value) {
        if (completer.isCompleted) return;
        completer.complete(value);
        unawaited(sub.cancel());
      }

      void scan(String text) {
        upFound ??= int.tryParse(upRe.firstMatch(text)?.group(1) ?? '');
        downFound ??= int.tryParse(downRe.firstMatch(text)?.group(1) ?? '');
        if (upFound != null && downFound != null) {
          finish(TrafficStats(upTotal: upFound!, downTotal: downFound!));
        }
      }

      sub = resp.transform(utf8.decoder).listen(
        (chunk) {
          final text = tail + chunk;
          scan(text);
          // 只留尾部窗口，防 totals 字段被 chunk 边界切断。
          tail = text.length > 256 ? text.substring(text.length - 256) : text;
        },
        onError: (_) => finish(null),
        onDone: () => finish(
          upFound != null && downFound != null
              ? TrafficStats(upTotal: upFound!, downTotal: downFound!)
              : null,
        ),
        cancelOnError: true,
      );
      return await completer.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          unawaited(sub.cancel());
          return null;
        },
      );
    } catch (_) {
      return null;
    }
  }
}
