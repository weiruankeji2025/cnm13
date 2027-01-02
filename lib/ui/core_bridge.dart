/// UI 与代理核心之间的真实接口层（v0.3.0，v0.8.0 双核心）。
///
/// - Windows/Linux/macOS：内置核心二进制子进程（sing-box 默认 /
///   Xray 第二核心，设置里切换），配置校验不过不启动；
/// - Android：MethodChannel -> Kotlin VpnService + libbox（只有 sing-box，
///   选 Xray 时明确报错提示切回）；
/// - iOS/鸿蒙：未接入，连接时明确报错，不静默假装成功。
///
/// 核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/services.dart';

import 'system_proxy.dart';
import 'tun_admin.dart';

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

/// 国内应用分应用绕过名单（v1.1.10，绕过大陆/规则模式）：
/// 对齐 SFA「China apps」思路——国内应用本就应直连，系统层
/// exclude_package 硬隔离 + route package_name 直连双保险
/// （厂商 ROM 分应用失效/锁定时后者兜底，见 SFA 文档）。
/// 新增包名必须同步 android-src/patch_android.py 的
/// <queries> 名单，否则 Android 11+ 包不可见、排除抛
/// NameNotFound。未安装的包 openTun 侧跳过并记日志。
const domesticBypassPackages = <String>[
  'com.tencent.mm', // 微信
  'com.tencent.mobileqq', // QQ
  'com.tencent.tim', // TIM
  'com.tencent.wework', // 企业微信
  'com.eg.android.AlipayGphone', // 支付宝
  'com.taobao.taobao', // 淘宝
  'com.jingdong.app.mall', // 京东
  'com.xunmeng.pinduoduo', // 拼多多
  'com.sankuai.meituan', // 美团
  'tv.danmaku.bili', // 哔哩哔哩
  'com.ss.android.ugc.aweme', // 抖音
  'com.autonavi.minimap', // 高德地图
  'com.baidu.BaiduMap', // 百度地图
  'com.netease.cloudmusic', // 网易云音乐
  'com.sina.weibo', // 微博
  'com.xingin.xhs', // 小红书
  'com.zhihu.android', // 知乎
  'com.MobileTicket', // 12306
  'com.alibaba.android.rimet', // 钉钉
  'com.unionpay', // 云闪付
];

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
    this.settings,
  });

  final List<NodeItem> nodes;
  final NodeItem selected;
  final List<core.StrategyGroup> groups;
  final String? activeGroupId;
  final core.ChainConfig? chain;
  final List<core.CustomRule> customRules;

  /// 应用设置（入站/DNS/系统代理/高级参数），null 用默认。
  final core.AppSettings? settings;
}

class NodeItem {
  const NodeItem({
    required this.name,
    required this.protocol,
    required this.address,
    this.latencyMs,
    this.realLatencyMs,
    this.coreNode,
  });

  final String name;
  final String protocol;
  final String address;

  /// TCP 延迟（直连服务器端口）。
  final int? latencyMs;

  /// 真延迟（经节点代理 generate_204）；null=未测/测不到。
  final int? realLatencyMs;

  /// 真实节点（订阅/链接解析而来）。
  final core.ProxyNode? coreNode;

  NodeItem withLatency(int? ms) => NodeItem(
        name: name,
        protocol: protocol,
        address: address,
        latencyMs: ms,
        realLatencyMs: realLatencyMs,
        coreNode: coreNode,
      );

  NodeItem withRealLatency(int? ms) => NodeItem(
        name: name,
        protocol: protocol,
        address: address,
        latencyMs: latencyMs,
        realLatencyMs: ms,
        coreNode: coreNode,
      );

  NodeItem withName(String newName) => NodeItem(
        name: newName,
        protocol: protocol,
        address: address,
        latencyMs: latencyMs,
        realLatencyMs: realLatencyMs,
        coreNode: coreNode,
      );

  factory NodeItem.fromCore(core.ProxyNode n, {String? displayName}) =>
      NodeItem(
        name: displayName ?? n.name,
        protocol: n.protocol.name,
        address: '${n.server}:${n.port}',
        latencyMs: n.latencyMs,
        realLatencyMs: n.realLatencyMs,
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

  /// 已连接时复核系统代理仍指向本地端口，被清掉则补回。
  Future<void> reassertSystemProxy();

  /// 一键恢复系统代理（设置页按钮），返回结果说明，失败抛错。
  Future<String> restoreSystemProxyNow();

  /// 最近一次断开/退出恢复系统代理的失败原因（成功为 null），
  /// 界面必须明示，不能静默留死端口。
  String? get proxyRestoreError;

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

  /// 核心日志（最近若干行，日志页查看）。
  List<String> get logs;
  void clearLogs();

  /// 最近一次生成的 sing-box 配置 JSON（配置查看/导出，未连接过为 null）。
  String? get lastConfigJson;

  /// 真连接延迟（Clash API 对 outbound 做 urltest 式探测）；
  /// 未连接返回 null 并在 [connectionStatus] 说明。
  Future<int?> testRealLatency(NodeItem node);

  /// 全部节点真延迟（限并发，经各 outbound 探测 generate_204）；
  /// 需已连接；真延迟不可用逐个回退 TCP 握手写 latencyMs，
  /// realLatencyMs=null 明示真延迟未测通，不冒充。
  Future<List<NodeItem>> testAllRealLatency(List<NodeItem> nodes);

  /// 连接健康探活：经本地代理请求 generate_204，返回 (是否通, 毫秒)。
  Future<(bool, int?)> probeHealth();

  /// 下载测速（经代理拉测速文件算 Mbps）；未连接抛 CoreException。
  Future<double> speedTestMbps();

  /// 一键诊断：逐项检查返回人话报告行。
  Future<List<String>> diagnose({required bool connected});

  /// 检查更新：返回 (最新版本号, Release 页 URL)，无更新/失败返回 null。
  Future<(String, String)?> checkUpdate(String currentVersion);

  /// 清理规则集/DNS 缓存（Geo 数据更新：下次连接重新下载）。
  Future<void> clearRuleCache();

  /// 同步设置（端口/系统代理模式等，连接与诊断共用）。
  void applySettings(core.AppSettings settings);
}

class RealCoreBridge implements CoreBridge {
  RealCoreBridge();

  static const _channel = MethodChannel('org.weiruan.cnm13/core');
  int _mixedPort = 2080;
  core.AppSettings _settings = core.AppSettings();
  final PacServer _pacServer = PacServer();
  String? _lastConfigJson;
  static const _clashPort = 9090;

  ProxyMode _mode = ProxyMode.bypassMainland;
  bool _tun = false;
  NodeItem? _current;
  ConnectRequest? _currentRequest;
  core.CoreProcess? _process;

  /// 当前连接实际用的核心（流量/延迟统计路径按它分流）。
  core.CoreKind _activeCore = core.CoreKind.singBox;
  core.CoreKind get activeCore => _activeCore;
  DateTime? _xrayTrafficAt;
  TrafficStats? _xrayTrafficCache;
  final List<String> _recentLogs = [];
  @override
  List<String> get logs => List.unmodifiable(_recentLogs);
  @override
  void clearLogs() => _recentLogs.clear();
  @override
  String? get lastConfigJson => _lastConfigJson;
  @override
  void applySettings(core.AppSettings settings) {
    _settings = settings;
    _mixedPort = settings.mixedPort;
    _proxy.port = settings.mixedPort;
  }

  String? _connectionStatus;
  String? _androidFilesDir;

  /// 本地规则集目录（v1.1.1 内置 .srs 释放后）；null 表示释放失败，
  /// 绕过大陆/规则模式降级全局启动并提示，不直接连接失败。
  String? _ruleSetDir;
  bool _ruleSetsReady = false;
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
    ..userAgent = 'cnm13/1.0.0';

  // /traffic 流式累计（见 traffic()）。
  StreamSubscription<String>? _trafficSub;
  bool _trafficStarting = false;
  int _trafficGen = 0;
  int _trafficUpTotal = 0;
  int _trafficDownTotal = 0;
  DateTime? _trafficLastLineAt;
  bool _trafficStreamUnsupported = false;
  bool _trafficBaselineSet = false;

  /// 安卓 VPN 服务是否还在跑（界面重开恢复已连接状态用）。
  Future<bool> androidServiceRunning() async {
    if (!Platform.isAndroid) return false;
    try {
      final status =
          await _channel.invokeMapMethod<dynamic, dynamic>('status');
      return status?['running'] == true || status?['state'] == 'running';
    } catch (_) {
      return false;
    }
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel
              .invokeMethod<bool>('isIgnoringBatteryOptimizations') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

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

  String? _proxyRestoreError;
  @override
  String? get proxyRestoreError => _proxyRestoreError;

  /// 恢复系统代理带一次重试；仍失败记录原因供界面明示。
  Future<void> _restoreProxyGuarded() async {
    if (!Platform.isWindows) return;
    Object? last;
    for (var i = 0; i < 2; i++) {
      try {
        await _proxy.restore();
        _proxyRestoreError = null;
        return;
      } catch (e) {
        last = e;
      }
    }
    _proxyRestoreError = '系统代理恢复失败：$last。'
        '浏览器可能仍指向本地死端口，请到设置页点「一键恢复系统代理」重试。';
  }

  @override
  Future<String> restoreSystemProxyNow() async {
    if (!Platform.isWindows) return '当前平台无需恢复系统代理';
    final msg = await _proxy.forceRestore();
    _proxyRestoreError = null;
    return msg;
  }

  @override
  Future<void> restoreStaleSystemProxy() async {
    if (Platform.isWindows) await _proxy.restoreStale();
  }

  @override
  Future<void> reassertSystemProxy() async {
    if (Platform.isWindows && _current != null && !_tun) {
      await _proxy.verifyAndRepair();
    }
  }

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  String _locateBinary(core.CoreKind kind) {
    final base = kind == core.CoreKind.xray ? 'xray' : 'sing-box';
    final exeName = Platform.isWindows ? '$base.exe' : base;
    final envKey = kind == core.CoreKind.xray ? 'CNM13_XRAY' : 'CNM13_SINGBOX';
    final candidates = <String>[
      if (Platform.environment[envKey] != null) Platform.environment[envKey]!,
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

  /// 释放随包内置规则集到可写目录（v1.1.1）：geosite-cn / geoip-cn /
  /// geosite-category-ads-all 三个 .srs 共约 108KB，启动零网络依赖。
  /// 校验 SRS 魔数与大小，损坏/缺失返回 false 走降级全局。
  Future<bool> _ensureRuleSets() async {
    if (_ruleSetsReady && _ruleSetDir != null) return true;
    try {
      final base = Platform.isAndroid && _androidFilesDir != null
          ? _androidFilesDir!
          : _configDir().path;
      final dir = Directory('$base${Platform.pathSeparator}rules');
      await dir.create(recursive: true);
      for (final name in const [
        'geosite-cn',
        'geoip-cn',
        'geosite-category-ads-all',
      ]) {
        // 规则集以 base64 文本随包（.srs.b64），启动时解码释放；
        // 二进制资产无法经文本快照推送进仓，base64 保证源码自包含。
        final encoded =
            await rootBundle.loadString('assets/rules/$name.srs.b64');
        final bytes = base64Decode(encoded.replaceAll(RegExp(r'\s'), ''));
        // SRS 魔数 'SRS' + 版本字节，防空文件/损坏包混入。
        if (bytes.length < 1024 ||
            bytes[0] != 0x53 ||
            bytes[1] != 0x52 ||
            bytes[2] != 0x53) {
          return false;
        }
        final file = File('${dir.path}${Platform.pathSeparator}$name.srs');
        if (!await file.exists() || await file.length() != bytes.length) {
          await file.writeAsBytes(bytes, flush: true);
        }
      }
      _ruleSetDir = dir.path;
      _ruleSetsReady = true;
      return true;
    } catch (_) {
      _ruleSetDir = null;
      return false;
    }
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
      final generated = _settings.coreKind == core.CoreKind.xray
          ? core.generateXrayConfig(
              coreNodes,
              node.coreNode?.id,
              _mode.coreMode,
              options: core.ConfigOptions(
                mixedPort: _mixedPort,
                allowLan: _settings.allowLan,
                sniff: _settings.sniff,
                udpEnabled: _settings.udpEnabled,
                remoteDnsServer: _settings.remoteDnsServer,
                localDnsServer: _settings.localDnsServer,
                dnsStrategy: _settings.dnsStrategy,
                logLevel: _settings.logLevel,
              ),
              groups: request?.groups ?? const [],
              activeGroupId: request?.activeGroupId,
              chain: request?.chain,
              customRules: request?.customRules ?? const [],
            )
          : core.generateSingBoxConfig(
        coreNodes,
        node.coreNode?.id,
        _mode.coreMode,
        options: core.ConfigOptions(
          mixedPort: _mixedPort,
          tun: tun,
          clashApiPort: _clashPort,
          allowLan: _settings.allowLan,
          sniff: _settings.sniff,
          udpEnabled: _settings.udpEnabled,
          remoteDnsServer: _settings.remoteDnsServer,
          localDnsServer: _settings.localDnsServer,
          dnsStrategy: _settings.dnsStrategy,
          multiplex: _settings.multiplex,
          tcpFastOpen: _settings.tcpFastOpen,
          tlsFragment: _settings.tlsFragment,
          // 安卓至少 info：warn 级别看不到 outbound 选择/拨号失败
          // 原因，v1.1.1-v1.1.3 三轮假连接都因无日志盲修。
          logLevel: Platform.isAndroid && _settings.logLevel == 'warn'
              ? 'info'
              : _settings.logLevel,
          // cache.db 放可写配置目录：装 Program Files 时工作目录
          // 可能不可写，DNS/规则集缓存落不了盘会每次重下重解析。
          // 安卓 cache.db 必须落在应用 filesDir（HOME/临时目录在安卓
          // 不可靠、可能不可写致核心起不来）；filesDir 由连接前经
          // MethodChannel 取得，未取得时不写 path 用 libbox 工作目录。
          cacheFilePath: Platform.isAndroid
              ? (_androidFilesDir == null
                  ? null
                  : '$_androidFilesDir/cache.db')
              : '${_configDir().path}${Platform.pathSeparator}cache.db',
          // 本地内置规则集（v1.1.1）；释放失败降级全局不带规则集。
          ruleSetDir: _ruleSetDir,
          ruleSetsEnabled: _ruleSetDir != null,
        ),
        groups: request?.groups ?? const [],
        activeGroupId: request?.activeGroupId,
        chain: request?.chain,
        customRules: request?.customRules ?? const [],
      );
      _lastConfigJson = const JsonEncoder.withIndent('  ').convert(generated);
      return generated;
    } on ArgumentError catch (e) {
      throw CoreException('${e.message}');
    }
  }

  // 连接操作串行队列：并发 connect/disconnect/切模式/切 TUN
  // 排队执行，杜绝双核心进程/孤儿连接/状态翻转（全链路审查）。
  Future<void> _opQueue = Future.value();
  Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _opQueue.then((_) => op());
    _opQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<void> connect(NodeItem node, {ConnectRequest? request}) =>
      _serialized(() => _connectLocked(node, request: request));

  Future<void> _connectLocked(NodeItem node,
      {ConnectRequest? request}) async {
    if (node.coreNode == null) {
      throw CoreException('没有可连接的节点，请先导入订阅或添加节点。');
    }
    if (Platform.isAndroid || Platform.isIOS) {
      if (_settings.coreKind == core.CoreKind.xray) {
        throw CoreException(
          'Xray 核心目前只有 Windows 版，安卓请在设置里切换回 sing-box 核心再连接。',
        );
      }
      // 先拿应用 filesDir 给 cache.db 用；拿不到也不阻塞连接。
      try {
        _androidFilesDir =
            await _channel.invokeMethod<String>('filesDir');
      } catch (_) {
        _androidFilesDir = null;
      }
      final rulesOk = await _ensureRuleSets();
      if (!rulesOk &&
          (_mode == ProxyMode.bypassMainland || _mode == ProxyMode.rule)) {
        _connectionStatus = '规则集文件缺失，已降级全局模式连接（国内流量也走代理）';
      }
      final config = _configFor(node, tun: true, request: request);
      // 安卓 TUN 由 VpnService 管理：interface_name/strict_route 是
      // 桌面字段，去掉避免核心校验/建 TUN 失败。
      for (final inbound in (config['inbounds'] as List? ?? const [])) {
        if (inbound is Map && inbound['type'] == 'tun') {
          inbound.remove('interface_name');
          inbound.remove('strict_route');
          // 显式钉 stack=system（v1.1.6）：删字段走默认时，
          // libbox 带 gvisor tag 默认 mixed（system TCP +
          // gVisor UDP），不带才 system，变量不可控。官方
          // 文档 tun.md stack 默认值以 build tag 为准。
          inbound['stack'] = 'gvisor'; // v1.1.11: mixed 的 system TCP 监听+自身排除致 TUN TCP 回包丢失，gvisor 绕开
          // 安卓 TUN 只给 IPv4 地址/路由（v1.1.7，对齐官方
          // client.md「Basic TUN IPv4 only」示例：inet4 +
          // ipv4_only）。双栈时系统有 ::/0 路由，微信等应用
          // 用 HTTPDNS（绕过核心 DNS，ipv4_only 管不到）拿到
          // IPv6 地址直连 IP 进 TUN，命中 geoip-cn 走 direct，
          // 底层网络无 IPv6 时出站 no route、应用反复重试
          // 拉取、朋友圈图片不加载（guo v1.1.6 真机）。去掉
          // TUN IPv6 后系统无 VPN IPv6 路由，应用立即回退
          // IPv4；底层真有 IPv6 时 IPv6 流量绕 TUN 直连，
          // 国内直连本就是最优路径，境外域名经 DNS ipv4_only
          // 仍走 TUN 代理。openTun 侧同步：无 IPv6 地址时
          // 不再兜底加 ::/0 路由。
          inbound['address'] = ['172.19.0.1/30'];
          inbound['route_address'] = ['0.0.0.0/0'];
          // 恢复 platform.http_proxy（v1.1.9 回滚 v1.1.8）：v1.1.8 移除后 Chrome 全走 TUN、github/nodeseek ERR_CONNECTION_ABORTED，v1.1.6/7 经 mixed 已验证通；对齐 SFA 默认 systemProxy。原 v1.1.8 理由：TUN 已接管
          // 全部流量，系统代理只是给 Chrome 的优化，却把守
          // 系统代理的应用（微信 WebView/X5 内核等）对所有
          // 目的地都发 CONNECT 拖进 mixed（Android 文档：
          // 应用无法区分 VPN 路由内外）；bypass_domain 通配
          // 格式虽合法（*.example.com），但覆盖不了
          // servicewechat.com/weixinbridge.com 等未列域名与
          // IP 直连的 CONNECT，v1.1.7 真机微信仍反复断网。
          // 官方 SFA 的 http_proxy 是用户可关的开关、且不传
          // bypassDomain；v2rayNG/CMFA 默认不设系统代理。
          // 全部流量统一走 TUN 分流，消除这一变量类。
          inbound['platform'] = {
            'http_proxy': {
              'enabled': true,
              'server': '127.0.0.1',
              'server_port': _mixedPort,
              if (_mode == ProxyMode.bypassMainland ||
                  _mode == ProxyMode.rule)
                // bypass 补全腾讯系（v1.1.10）：微信/QQ 的
                // WebView/X5 守系统代理，servicewechat/
                // weixinbridge/qpic/qlogo/tenpay 等未列域名
                // 此前被 CONNECT 拖进 mixed 漏判走代理。
                'bypass_domain': [
                  '*.cn', 'qq.com', '*.qq.com', 'tencent.com',
                  '*.tencent.com', 'wechat.com', '*.wechat.com',
                  'servicewechat.com', '*.servicewechat.com',
                  'weixinbridge.com', '*.weixinbridge.com',
                  'wechatpay.cn', '*.wechatpay.cn',
                  'tenpay.com', '*.tenpay.com',
                  'gtimg.com', '*.gtimg.com', '*.gtimg.cn',
                  '*.qpic.cn', '*.qlogo.cn', '*.myqcloud.com',
                  // 主要国内 .com 域名（v1.1.10）：守系统代理
                  // 的国内应用对未 bypass 域名发 CONNECT 进
                  // mixed，国内流量全挤直连出站一条路；bypass
                  // 后应用直拨、TUN 内仍按规则直连。
                  'baidu.com', '*.baidu.com', 'taobao.com',
                  '*.taobao.com', 'tmall.com', '*.tmall.com',
                  'jd.com', '*.jd.com', 'bilibili.com',
                  '*.bilibili.com', 'douyin.com', '*.douyin.com',
                  'meituan.com', '*.meituan.com', 'alipay.com',
                  '*.alipay.com', '163.com', '*.163.com',
                  'weibo.com', '*.weibo.com', 'zhihu.com',
                  '*.zhihu.com', 'xiaohongshu.com',
                  '*.xiaohongshu.com', 'amap.com', '*.amap.com',
                  'netease.com', '*.netease.com', 'pinduoduo.com',
                  '*.pinduoduo.com', 'kuaishou.com',
                  '*.kuaishou.com', 'iqiyi.com', '*.iqiyi.com',
                  'youku.com', '*.youku.com',
                ],
            }
          };
          // 微信分应用绕过（v1.1.8，绕过大陆/规则模式）：微信
          // 长连接走 HTTPDNS/硬编码 IP 直连 + mmtls 私有协议
          // （非标准 TLS，sniff 嗅不到 SNI），域名分流对它
          // 无效、只能靠 geoip-cn 判 IP；其 IP 池含港澳/海外
          // 节点，geoip 漏判即 final 走代理（长连接心跳经
          // 节点反复断）或被 QUIC/STUN reject。域名/IP 覆盖
          // 已用随包规则集实测完整，漏判是这类流量形态的
          // 必然。官方 SFA 的成熟解法是「China apps」分应用
          // 绕过（exclude_package，系统层硬隔离，DNS/长连接/
          // 图片全不进 VPN）；绕过大陆语义下微信本就应直连，
          // 故默认排除。全局模式不排除（用户要全走代理）；
          // 直连模式全直连、无需排除。openTun 已有
          // excludePackage→addDisallowedApplication 落地，
          // 包名不存在时 runCatching 忽略。
          if (_mode == ProxyMode.bypassMainland ||
              _mode == ProxyMode.rule) {
            inbound['exclude_package'] = domesticBypassPackages;
            // package_name 直连兜底（v1.1.10）：exclude 在
            // 个别厂商 ROM/始终开启+锁定下失效时，流量进
            // TUN 后仍按包名直连（SFA 官方文档推荐的锁定
            // 场景解法）。插在 sniff/hijack-dns 之后、其余
            // 规则之前；findConnectionOwner 需 <queries>
            // 包可见性（patch_android.py 同步名单）。
            final route = config['route'];
            if (route is Map && route['rules'] is List) {
              final rules = route['rules'] as List;
              var insertAt = 0;
              while (insertAt < rules.length &&
                  rules[insertAt] is Map &&
                  ((rules[insertAt] as Map)['action'] == 'sniff' ||
                      (rules[insertAt] as Map)['action'] ==
                          'hijack-dns')) {
                insertAt++;
              }
              rules.insert(insertAt, {
                'package_name': domesticBypassPackages,
                'outbound': 'direct',
              });
            }
          }
          // endpoint_independent_nat 只对 gVisor/mixed 栈有意义，
          // 安卓 system 栈下是 no-op，删掉免误导排障（v1.1.5）。
          inbound['endpoint_independent_nat'] = true;
          // 安卓 TUN MTU 9000（v1.1.9 对齐 libbox 安卓默认 9000 + mixed 栈；v1.1.6 起钉 system+1500 后 TUN TCP 路径真机不通、靠 http_proxy 掩盖）。原注释：
          // 蜂窝/WiFi 底层 MTU 多为 1500 以下，9000 的 TUN 包在
          // system stack 下靠分片，部分 OEM/运营商网络分片黑洞，
          // 表现为已连接但转发不通/大包全丢。
          inbound['mtu'] = 9000;
        }
      }
      // 安卓 DNS 只回 IPv4（v1.1.5）：prefer_ipv4 仍返回 AAAA，
      // Chrome Happy Eyeballs 可能先用 IPv6 建连，节点不支持
      // IPv6 出站时新连接被 RST，表现为页面刚出随即
      // ERR_CONNECTION_ABORTED，而走 IPv4 的 mixed 探活毫无
      // 察觉（真连通却打不开）。TUN 双栈地址/路由保留防泄漏，
      // 只是解析不给 AAAA。桌面不改（用户策略生效）。
      final dns = config['dns'];
      if (dns is Map) dns['strategy'] = 'ipv4_only';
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
      } catch (e) {
        throw CoreException('移动核心启动失败：$e');
      }
      // 回读原生状态：核心在后台线程启动失败时把真实错误报给用户，
      // 不假装已连接（失败原因在 VpnService.lastError）。
      var confirmedRunning = false;
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        Map<dynamic, dynamic>? status;
        try {
          status = await _channel.invokeMapMethod<dynamic, dynamic>('status');
        } catch (_) {
          continue;
        }
        if (status == null) continue;
        final error = status['error'] as String?;
        if (error != null && error.isNotEmpty) {
          throw CoreException('移动核心启动失败：$error');
        }
        if (status['running'] == true) {
          confirmedRunning = true;
          break;
        }
      }
      if (!confirmedRunning) {
        // 状态没确认绝不报已连接（假连接根源之一）：先停原生再报错。
        try {
          await _channel.invokeMethod('stop');
        } catch (_) {}
        throw CoreException('移动核心启动超时（10 秒未确认运行），已自动停止，请重试或换节点。');
      }
      _current = node;
      _currentRequest = request;
      _resetTraffic();
      // 安卓连接后立即经本地代理自检（桌面走 _afterConnected，
      // 安卓此前没自检、假连接要等 20 秒探活才暴露 v1.1.1）。
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final selectorNote = await _enforceSelector(node, request);
      final (ok, detail) = await _selfTest();
      _selfTestOk = ok;
      final degradeNote = (!rulesOk &&
              (_mode == ProxyMode.bypassMainland || _mode == ProxyMode.rule))
          ? '规则集缺失已降级全局；'
          : '';
      _connectionStatus = ok
          ? '${degradeNote}自检通过：经代理访问外网正常（$detail）'
          : '$degradeNote⚠ 自检未通过（$detail）：已连接但转发可能不通，换个节点或检查节点信息';
      if (selectorNote != null) _connectionStatus = '$_connectionStatus；$selectorNote';
      return;
    }
    if (!_isDesktop) {
      throw CoreException(
        '${Platform.operatingSystem} 核心尚未接入（待开发者账号/权限审核），无法连接。',
      );
    }
    final kind = _settings.coreKind;
    // TUN 决策先行（互斥/提权/Xray 不支持）：不满足在停旧连接
    // 之前就明确报错，旧连接保持，不留半截状态。
    final plan = core.resolveTunPlan(
      tunEnabled: _tun,
      systemProxyMode: _settings.systemProxyMode,
      isWindows: Platform.isWindows,
      isMobile: false,
      isElevated: await TunAdmin.isElevated(),
      coreIsXray: kind == core.CoreKind.xray,
    );
    if (plan.blockingError != null) {
      throw CoreException(plan.blockingError!);
    }
    if (plan.needsElevation) {
      throw CoreException(
          'TUN 模式需要管理员权限。请在界面上重新打开 TUN 开关，'
          '按提示以管理员身份重启 cnm13 后再连接。');
    }
    final binary = _locateBinary(kind);
    if (_tun && Platform.isWindows) {
      // wintun.dll 必须与 sing-box.exe 同目录（官方包内含，
      // CI 打包时随包复制）；缺了核心起 TUN 必失败，先明说。
      final sep = Platform.pathSeparator;
      final dir = binary.contains(sep)
          ? binary.substring(0, binary.lastIndexOf(sep))
          : '.';
      if (!File('$dir${sep}wintun.dll').existsSync()) {
        throw CoreException(
            'TUN 需要的 wintun.dll 不在核心目录（$dir），安装包不完整，'
            '请重新下载完整安装包。');
      }
    }
    final core.CoreProcess process = kind == core.CoreKind.xray
        ? core.XrayProcess(binaryPath: binary)
        : core.SingBoxProcess(binaryPath: binary);
    final version = await process.version();
    if (version == null) {
      throw CoreException(
        '找不到 ${kind.label} 核心（$binary）。请确认安装包完整，或把核心程序放到程序目录。',
      );
    }
    final configPath =
        '${_configDir().path}${Platform.pathSeparator}'
        '${kind == core.CoreKind.xray ? 'xray-config.json' : 'config.json'}';
    if (kind != core.CoreKind.xray) {
      final rulesOk = await _ensureRuleSets();
      if (!rulesOk &&
          (_mode == ProxyMode.bypassMainland || _mode == ProxyMode.rule)) {
        _connectionStatus = '规则集文件缺失，已降级全局模式连接（国内流量也走代理）';
      }
    }
    final config = _configFor(node, tun: _tun, request: request);
    final (ok, out) = await process.writeAndCheck(configPath, config);
    if (!ok) {
      throw CoreException('核心配置校验失败：$out');
    }
    _recentLogs.clear();
    process.logs.listen((line) {
      _recentLogs.add(line);
      if (_recentLogs.length > 300) {
        _recentLogs.removeRange(0, _recentLogs.length - 30);
      }
    });
    await _process?.stop();
    // writeAndCheck 已校验过，start 不再重复 spawn 一次 check。
    final started = await process.start(configPath, alreadyChecked: true);
    if (!started) {
      await _rollbackFailedConnect(process);
      throw CoreException(
        '${kind.label} 启动失败${_tun ? '（TUN 路由已回滚）' : ''}。'
        '最近日志：\n${_recentLogs.take(5).join('\n')}',
      );
    }
    _process = process;
    _activeCore = kind;
    _xrayTrafficCache = null;
    _xrayTrafficAt = null;
    // 等核心 API/入站就绪，确认核心真起来了再报已连接。
    // sing-box 查 Clash API /version；Xray 查 Stats API。
    for (var i = 0; i < 25; i++) {
      if (!process.isRunning) {
        await _rollbackFailedConnect(process);
        throw CoreException(
          '${kind.label} 启动后退出${_tun ? '（TUN 路由已回滚）' : ''}。'
          '最近日志：\n${_recentLogs.take(5).join('\n')}',
        );
      }
      final ready = kind == core.CoreKind.xray
          ? await (process as core.XrayProcess).queryTraffic() != null
          : await _clashVersion() != null;
      if (ready) {
        _current = node;
        _currentRequest = request;
        _resetTraffic();
        await _afterConnected(node);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await _rollbackFailedConnect(process);
    throw CoreException(
      '${kind.label} 启动超时（核心 API 未就绪）'
      '${_tun ? '，TUN 路由已回滚' : ''}。'
      '最近日志：\n${_recentLogs.take(5).join('\n')}',
    );
  }

  /// 核心起来后：接管系统代理（Windows 非 TUN）+ 经本地代理自检。
  /// v0.2.2 教训：只起 2080 不设系统代理，浏览器不走代理，
  /// 界面却报「已连接」，流量 0 网页超时。
  Future<void> _afterConnected(NodeItem node) async {
    final parts = <String>[];
    var proxyError = '';
    // 互斥：TUN 开时 effective 为 off，绝不叠加系统代理。
    final effectiveProxyMode = core
        .resolveTunPlan(
          tunEnabled: _tun,
          systemProxyMode: _settings.systemProxyMode,
          isWindows: Platform.isWindows,
          isMobile: false,
          isElevated: true,
          coreIsXray: false,
        )
        .effectiveSystemProxyMode;
    if (Platform.isWindows &&
        effectiveProxyMode != core.SystemProxyMode.off) {
      try {
        if (effectiveProxyMode == core.SystemProxyMode.pac) {
          final pacUrl = await _pacServer
              .start(core.generatePacScript(mixedPort: _mixedPort));
          await _proxy.enablePac(pacUrl);
          parts.add('系统代理 PAC 已接管（国内直连/其余走代理）');
        } else {
          await _proxy.enable();
          parts.add('系统代理已接管 127.0.0.1:$_mixedPort，浏览器直接可用');
        }
      } catch (e) {
        proxyError = '$e';
        parts.add(
          '⚠ 系统代理设置失败（$e），浏览器不会走代理，'
          '请手动设代理 127.0.0.1:$_mixedPort 或开 TUN',
        );
      }
    } else if (_tun) {
      parts.add('TUN 模式，全部流量走节点');
    } else if (Platform.isWindows &&
        effectiveProxyMode == core.SystemProxyMode.off &&
        !_tun) {
      parts.add('系统代理未接管（设置里关了），浏览器需手动指向 127.0.0.1:$_mixedPort');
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


  /// 强制 selector 指向用户当前选择并回读校验（v1.1.4）。
  /// cache_file 会持久化 selector 选择（Clash API 写过才存），
  /// 配置 default 可能被旧缓存覆盖，UI 显示已切节点、实际出口
  /// 仍是旧节点，表现为切哪个节点都不通。连接后经 Clash API
  /// 显式 PUT 并 GET 回读 now，不一致时在状态里明示。
  Future<String?> _enforceSelector(NodeItem node, ConnectRequest? request) async {
    if (_settings.coreKind == core.CoreKind.xray) return null;
    final chainOn = request?.chain?.enabled ?? false;
    final groups = request?.groups ?? const <core.StrategyGroup>[];
    String expected;
    String? manualGroupTag;
    if (chainOn) {
      expected = 'chain';
    } else if (groups.isNotEmpty) {
      final active = groups.where((g) => g.id == request?.activeGroupId).firstOrNull ??
          groups.where((g) => g.kind == core.StrategyKind.manual).firstOrNull ??
          groups.first;
      expected = active.tag;
      if (active.kind == core.StrategyKind.manual) manualGroupTag = active.tag;
    } else {
      expected = node.coreNode?.tag ?? '';
    }
    if (expected.isEmpty) return null;
    Future<bool> put(String selector, String name) async {
      try {
        final req = await _clashClient.putUrl(Uri.parse(
            'http://127.0.0.1:$_clashPort/proxies/${Uri.encodeComponent(selector)}'));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'name': name}));
        final resp = await req.close().timeout(const Duration(seconds: 3));
        await resp.drain<void>();
        return resp.statusCode >= 200 && resp.statusCode < 300;
      } catch (_) {
        return false;
      }
    }

    // 先 GET 回读、一致就不 PUT（v1.1.5）：旧版连接后无条件
    // PUT 两个 selector，Clash API 切换 selector 可能中断存量
    // 连接，用户刚打开的页面随即 ERR_CONNECTION_ABORTED。
    // running 也不等于 Clash API 已监听：轮询就绪再操作，
    // 失败必须明示、不能静默吞掉让旧缓存 selector 继续生效。
    Future<String?> getNow(String selector) async {
      try {
        final req = await _clashClient.getUrl(Uri.parse(
            'http://127.0.0.1:$_clashPort/proxies/${Uri.encodeComponent(selector)}'));
        final resp = await req.close().timeout(const Duration(seconds: 2));
        final body = await resp.transform(utf8.decoder).join();
        if (resp.statusCode != 200) return null;
        return (jsonDecode(body) as Map)['now'] as String?;
      } catch (_) {
        return null;
      }
    }

    Future<String?> enforce(String selector, String want) async {
      String? now;
      for (var i = 0; i < 10; i++) {
        now = await getNow(selector);
        if (now != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (now == null) return '⚠ Clash API 未就绪，selector $selector 未校验';
      if (now == want) return null; // 已一致，不 PUT、不打断连接
      if (!await put(selector, want)) {
        return '⚠ selector $selector 切换失败（实际 $now，所选 $want）';
      }
      final after = await getNow(selector);
      if (after != null && after != want) {
        return '⚠ selector 实际出口 $after 与所选 $want 不一致';
      }
      return null;
    }

    final notes = <String>[];
    final topNote = await enforce('proxy', expected);
    if (topNote != null) notes.add(topNote);
    final nodeTag = node.coreNode?.tag;
    if (manualGroupTag != null && nodeTag != null) {
      final manualNote = await enforce(manualGroupTag, nodeTag);
      if (manualNote != null) notes.add(manualNote);
    }
    return notes.isEmpty ? null : notes.join('；');
  }

  static String sanitizeLogLine(String line) => line
      .replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}\b'), 'x.x.x.x')
      .replaceAll(
          RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
          '<uuid>')
      .replaceAll(RegExp(r'\b[0-9a-fA-F]{32,}\b'), '<hex>');

  /// 经本地 mixed 代理真请求外网（generate_204），不经代理的
  /// 直连结果不算数。两个目标任一通即通过。
  Future<(bool, String)> _selfTest() async {
    const targets = core.realLatencyTargets;
    Object? lastError;
    for (final target in targets) {
      final sw = Stopwatch()..start();
      try {
        final req = await _proxyClient
            .getUrl(Uri.parse(target))
            .timeout(const Duration(seconds: 5));
        final resp = await req.close().timeout(const Duration(seconds: 5));
        await resp.drain<void>().timeout(const Duration(seconds: 3));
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

  @override
  Future<(bool, int?)> probeHealth() async {
    if (_current == null) return (false, null);
    final (ok, detail) = await _selfTest();
    _selfTestOk = ok;
    final ms = int.tryParse(detail.replaceAll('ms', ''));
    return (ok, ok ? ms : null);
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
  Future<void> disconnect() => _serialized(_disconnectLocked);

  Future<void> _disconnectLocked() async {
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
      await _restoreProxyGuarded();
      await _pacServer.stop();
    }
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        await _channel.invokeMethod('stop');
        var stopped = false;
        // 等原生真正停完再返回：stop 是异步投递到 VpnService 的
        // executor，立刻重连会与 stop 竞态，establish 报
        // "Cannot bind Cnm13VpnService"（v1.1.2 真机）。轮询
        // status 到 running=false 再多等 300ms 让系统解绑完成。
        for (var i = 0; i < 25; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          Map<dynamic, dynamic>? status;
          try {
            status =
                await _channel.invokeMapMethod<dynamic, dynamic>('status');
          } catch (_) {
            break;
          }
          if (status != null && status['running'] != true &&
              status['state'] == 'stopped') {
            stopped = true;
            break;
          }
        }
        if (!stopped) {
          throw CoreException('移动核心停止超时，VPN 可能仍在运行，请稍后再试。');
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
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

  /// 连接失败回滚：停核心（sing-box 正常退出会撤掉 TUN 网卡与
  /// auto_route 路由；kill 兜底见 CoreProcess.stop）、恢复系统
  /// 代理原状、清连接状态。绝不留指向死端口的系统代理或
  /// 指向已消失 TUN 网卡的残留路由让整机断网。
  Future<void> _rollbackFailedConnect(core.CoreProcess process) async {
    try {
      await process.stop();
    } catch (_) {}
    _process = null;
    _current = null;
    _currentRequest = null;
    _connectionStatus = null;
    _selfTestOk = null;
    if (Platform.isWindows) {
      await _restoreProxyGuarded();
      try {
        await _pacServer.stop();
      } catch (_) {}
    }
  }

  Future<void> _restartIfConnected() async {
    final node = _current;
    final request = _currentRequest;
    if (node == null) return;
    await _disconnectLocked();
    await _connectLocked(node, request: request);
  }

  @override
  Future<void> setProxyMode(ProxyMode mode) =>
      _serialized(() async {
        final prevMode = _mode;
        final prevNode = _current;
        final prevRequest = _currentRequest;
        _mode = mode;
        try {
          await _restartIfConnected();
        } catch (e) {
          // 切模式失败回滚旧模式并尝试恢复旧连接，不留三方分叉。
          _mode = prevMode;
          if (prevNode != null && _current == null) {
            try {
              await _connectLocked(prevNode, request: prevRequest);
            } catch (_) {}
          }
          rethrow;
        }
      });

  @override
  Future<void> setTunEnabled(bool enabled) =>
      _serialized(() => _setTunLocked(enabled));

  Future<void> _setTunLocked(bool enabled) async {
    final prevTun = _tun;
    final rollbackNode = _current;
    final rollbackRequest = _currentRequest;
    final wasConnected = rollbackNode != null;
    _tun = enabled;
    try {
      await _restartIfConnected();
    } catch (e) {
      // 切换失败回滚到切换前状态：恢复 TUN 开关原值，
      // 原来连着就按原状态重连；重连也失败则彻底断开并
      // 恢复系统代理，不留残留路由/死代理。
      _tun = prevTun;
      if (wasConnected) {
        try {
          await _disconnectLocked();
          await _connectLocked(rollbackNode, request: rollbackRequest);
        } catch (_) {
          try {
            await _disconnectLocked();
          } catch (_) {}
        }
      }
      throw CoreException('TUN ${enabled ? '开启' : '关闭'}失败，已回滚到切换前状态：$e');
    }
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
        // 很多订阅面板按 UA 分发格式/拦截无 UA 请求：带浏览器式 UA，
        // 并加超时，拉不到明确报错而不是一直转圈。
        final req = await _httpClient.getUrl(uri).timeout(
              const Duration(seconds: 20),
              onTimeout: () => throw CoreException('订阅拉取超时（20 秒），检查网络/链接'),
            );
        req.headers.set('User-Agent',
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) cnm13/1.0.0');
        req.headers.set('Accept', '*/*');
        final resp = await req.close().timeout(const Duration(seconds: 20),
            onTimeout: () => throw CoreException('订阅拉取超时（20 秒），检查网络/链接'));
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
    if (_activeCore == core.CoreKind.xray) {
      // Xray 无 Clash API：Stats API 子命令查询累计值，1.5 秒缓存
      // 避免 UI 每秒刷新都 spawn 一次进程。
      final now = DateTime.now();
      if (_xrayTrafficCache != null &&
          _xrayTrafficAt != null &&
          now.difference(_xrayTrafficAt!) <
              const Duration(milliseconds: 1500)) {
        return _xrayTrafficCache;
      }
      final proc = _process;
      if (proc is! core.XrayProcess) return null;
      final result = await proc.queryTraffic();
      if (result == null) return _xrayTrafficCache;
      _xrayTrafficCache =
          TrafficStats(upTotal: result.$1, downTotal: result.$2);
      _xrayTrafficAt = now;
      return _xrayTrafficCache;
    }
    // Android 与桌面统一走核心 Clash API（127.0.0.1:9090）。
    unawaited(_ensureTrafficStream());
    if (_trafficLastLineAt != null &&
        DateTime.now().difference(_trafficLastLineAt!) <
            const Duration(seconds: 5)) {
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

  @override
  Future<int?> testRealLatency(NodeItem node) async {
    final tag = node.coreNode?.tag;
    if (tag == null || _current == null) return null;
    if (_activeCore == core.CoreKind.xray) {
      // Xray 无 Clash delay 接口：经本地代理真请求 generate_204 计时，
      // 测的是当前出口的真实延迟（与 sing-box outbound 探测口径接近）。
      final sw = Stopwatch()..start();
      try {
        final req = await _proxyClient
            .getUrl(Uri.parse(core.realLatencyTargets.first))
            .timeout(const Duration(seconds: 8));
        final resp = await req.close().timeout(const Duration(seconds: 8));
        await resp.drain<void>();
        sw.stop();
        return resp.statusCode >= 200 && resp.statusCode < 400
            ? sw.elapsedMilliseconds
            : null;
      } catch (_) {
        return null;
      }
    }
    try {
      final uri = Uri.parse(
          'http://127.0.0.1:$_clashPort/proxies/${Uri.encodeComponent(tag)}/delay'
          '?url=${Uri.encodeComponent('https://www.gstatic.com/generate_204')}'
          '&timeout=5000');
      final req = await _clashClient.getUrl(uri);
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) return null;
      return ((jsonDecode(body) as Map)['delay'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<NodeItem>> testAllRealLatency(List<NodeItem> nodes) async {
    // 限并发 4：真延迟要经每个 outbound 建连探测，并发太高
    // 会把节点/本地连接打满反而测不准（v2rayN 同理限并发）。
    // 真延迟不可用（未连接/超时/核心无 delay 接口）逐个回退
    // TCP 握手：结果写 TCP 延迟，真延迟保持 null 不冒充真通。
    final byNode = <core.ProxyNode, NodeItem>{
      for (final n in nodes)
        if (n.coreNode != null) n.coreNode!: n,
    };
    final probed = await core.probeRealLatencyWithFallback(
      byNode.keys.toList(),
      realProbe: (node) => testRealLatency(byNode[node]!),
      concurrency: 4,
    );
    final resultByNode = {for (final r in probed) r.node: r};
    return [
      for (final n in nodes)
        if (n.coreNode == null || resultByNode[n.coreNode] == null)
          n.withRealLatency(null)
        else
          n
              .withRealLatency(resultByNode[n.coreNode]!.realMs)
              .withLatency(
                  resultByNode[n.coreNode]!.tcpMs ?? n.latencyMs),
    ];
  }

  @override
  Future<double> speedTestMbps() async {
    if (_current == null) {
      throw CoreException('先连接节点再测速（测速走代理流量）。');
    }
    const bytes = 10000000;
    final sw = Stopwatch()..start();
    var got = 0;
    final req = await _proxyClient
        .getUrl(Uri.parse('https://speed.cloudflare.com/__down?bytes=$bytes'));
    final resp = await req.close().timeout(const Duration(seconds: 20));
    await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
      got += chunk.length;
    }
    sw.stop();
    if (got == 0 || sw.elapsedMilliseconds == 0) {
      throw CoreException('测速没拉到数据，节点可能不通。');
    }
    return got * 8 / (sw.elapsedMilliseconds / 1000) / 1000000;
  }

  @override
  Future<List<String>> diagnose({required bool connected}) async {
    final lines = <String>[];
    lines.add(connected
        ? '✓ 核心状态：${_activeCore.label} 已连接 ${_current?.name ?? ''}'
        : '✗ 核心状态：未连接（设置核心 ${_settings.coreKind.label}）');
    // 本地代理端口
    try {
      final socket = await Socket.connect('127.0.0.1', _mixedPort,
          timeout: const Duration(seconds: 2));
      socket.destroy();
      lines.add('✓ 本地代理端口 127.0.0.1:$_mixedPort 监听正常');
    } catch (_) {
      lines.add('✗ 本地代理端口 127.0.0.1:$_mixedPort 未监听（未连接或核心没起来）');
    }
    if (Platform.isWindows) {
      lines.add(_tun
          ? '• 系统代理：TUN 模式接管全部流量'
          : switch (_settings.systemProxyMode) {
              core.SystemProxyMode.auto => '• 系统代理：自动接管模式',
              core.SystemProxyMode.pac => '• 系统代理：PAC 模式（国内直连）',
              core.SystemProxyMode.off => '⚠ 系统代理：已关闭，浏览器不会自动走代理',
            });
    }
    // 出口 IP（经代理 vs 直连对比，粗查代理是否真生效/DNS 泄漏风险）
    Future<String?> exitIp(HttpClient client) async {
      try {
        final req = await client
            .getUrl(Uri.parse('https://www.cloudflare.com/cdn-cgi/trace'));
        final resp = await req.close().timeout(const Duration(seconds: 8));
        final body = await resp.transform(utf8.decoder).join();
        for (final line in body.split('\n')) {
          if (line.startsWith('ip=')) return line.substring(3).trim();
        }
      } catch (_) {}
      return null;
    }

    final directClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..findProxy = (_) => 'DIRECT';
    final directIp = await exitIp(directClient);
    directClient.close(force: true);
    lines.add(
        directIp == null ? '⚠ 直连出口 IP：测不到（本机直连外网可能受限）' : '• 直连出口 IP：$directIp');
    if (connected) {
      final proxyIp = await exitIp(_proxyClient);
      if (proxyIp == null) {
        lines.add('✗ 代理出口 IP：测不到，节点可能不通（延迟通不代表能代理）');
      } else if (directIp != null && proxyIp == directIp) {
        lines.add('⚠ 代理出口 IP 与直连相同（$proxyIp），流量可能没走代理');
      } else {
        lines.add('✓ 代理出口 IP：$proxyIp（与直连不同，代理真生效）');
      }
      lines.add(_selfTestOk == true ? '✓ 连接自检：通过' : '⚠ 连接自检：未通过或未测，见连接状态提示');
    }
    lines.add('• DNS：远程 ${_settings.remoteDnsServer}（经代理）/ '
        '本地 ${_settings.localDnsServer}（国内域名），策略 ${_settings.dnsStrategy}');
    // 国内直连全链路状态（v1.1.10）：模式/规则集/排除名单，
    // 规则集释放失败会降级全局、国内流量全走代理，必须可见。
    lines.add('• 模式：${_mode.label}，规则集：'
        '${_ruleSetDir != null ? '已加载（$_ruleSetDir）' : '未加载（降级全局，国内也走代理）'}');
    if (Platform.isAndroid &&
        (_mode == ProxyMode.bypassMainland || _mode == ProxyMode.rule)) {
      lines.add('• 国内应用绕过名单：${domesticBypassPackages.length} 个'
          '（含微信/QQ，exclude+package_name 双保险，逐个结果见核心日志）');
    }
    if (connected) {
      // 国内直连实测：经 mixed 访问国内站，绕过大陆/规则模式
      // 应命中 direct 出站；失败说明直连/DNS/规则链有问题。
      try {
        final req = await _proxyClient
            .getUrl(Uri.parse('https://www.baidu.com/'));
        final resp = await req.close().timeout(const Duration(seconds: 8));
        await resp.drain<void>();
        lines.add(resp.statusCode < 400
            ? '✓ 国内直连实测：baidu.com 经本地代理可达（HTTP ${resp.statusCode}）'
            : '⚠ 国内直连实测：baidu.com HTTP ${resp.statusCode}');
      } catch (e) {
        lines.add('✗ 国内直连实测失败：baidu.com 不可达（$e），'
            '国内直连/DNS/规则链异常');
      }
    }
    if (Platform.isAndroid) {
      try {
        final status =
            await _channel.invokeMapMethod<dynamic, dynamic>('status');
        if (status != null) {
          lines.add('• 默认接口：${status['defaultInterface']} '
              '(index ${status['defaultInterfaceIndex']})，'
              'protect 失败 ${status['protectFailures']} 次');
        }
        final logs = await _channel.invokeListMethod<dynamic>('coreLogs');
        if (logs != null && logs.isNotEmpty) {
          lines.add('— 核心日志（最近 30 行，已脱敏 IP/UUID）—');
          lines.addAll(logs
              .skip(logs.length > 30 ? logs.length - 30 : 0)
              .map((e) => sanitizeLogLine('$e')));
        } else {
          lines.add('⚠ 核心日志为空（核心未回传日志）');
        }
      } catch (e) {
        lines.add('⚠ 读取核心日志失败：$e');
      }
    }
    return lines;
  }

  @override
  Future<(String, String)?> checkUpdate(String currentVersion) async {
    try {
      final req = await _httpClient.getUrl(Uri.parse(
          'https://api.github.com/repos/weiruankeji2025/cnm13/releases/latest'));
      req.headers.set('Accept', 'application/vnd.github+json');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(body) as Map;
      final tag = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
      final url = j['html_url'] as String? ?? '';
      if (tag.isEmpty || url.isEmpty) return null;
      int cmp(String a, String b) {
        final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
        final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
        for (var i = 0; i < 3; i++) {
          final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
          if (d != 0) return d;
        }
        return 0;
      }

      return cmp(tag, currentVersion) > 0 ? (tag, url) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearRuleCache() async {
    final path = Platform.isAndroid && _androidFilesDir != null
        ? '$_androidFilesDir/cache.db'
        : '${_configDir().path}${Platform.pathSeparator}cache.db';
    final cache = File(path);
    if (await cache.exists()) await cache.delete();
  }
}
