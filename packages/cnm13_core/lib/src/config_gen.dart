import 'node.dart';
import 'policy.dart';

class ConfigOptions {
  final int mixedPort;
  final bool tun;
  final String logLevel;

  /// Clash API 监听端口（本机回环），用于真实流量统计/连接数。
  /// 0 表示不开启。
  final int clashApiPort;

  /// TCP Fast Open（dial field）：重复连接省一个 RTT。
  /// 只加在 TCP 类 outbound（vmess/vless/trojan/ss/socks/http/direct），
  /// QUIC 类（hysteria2/tuic）不加。个别中间盒会丢带数据的 SYN，
  /// 若某网络下连接反而变慢/失败，可关掉。
  final bool tcpFastOpen;

  /// 多路复用（h2mux）：多条连接复用一条到节点的连接，省握手。
  /// 默认关：服务端必须支持 sing-box mux 协议，不支持的节点开了会连不上，
  /// 只能由用户确认服务端支持后手动开。仅对无传输层、无 vision flow 的
  /// vmess/vless/trojan/shadowsocks 生效。
  final bool multiplex;

  /// cache_file 路径（规则集 + DNS 缓存持久化）。
  /// null 用核心默认（工作目录 cache.db）；上层若工作目录不可写
  /// （如 Windows 装在 Program Files），应传可写目录下的绝对路径。
  final String? cacheFilePath;

  /// 本地规则集目录（v1.1.1）：geosite-cn.srs / geoip-cn.srs /
  /// geosite-category-ads-all.srs 随包分发、启动前由上层释放到此目录，
  /// 配置用 local 类型 rule_set，启动零网络依赖。null 时退回远程
  /// rule_set（旧行为，仅测试/未释放时）。
  /// 背景：远程规则集在 TUN/代理起来前经 detour 拉 GitHub，安卓上
  /// 平台接口未就绪报 no available network interface 直接连接失败
  /// （guo 2027-01-01 v1.1.0 真机实测）；成熟客户端（sing-box 官方/
  /// NekoBox）规则集均本地内置/缓存，不在启动路径上远程拉取。
  final String? ruleSetDir;

  /// 规则集是否可用（v1.1.1 兜底）：本地文件缺失/损坏时上层传 false，
  /// 绕过大陆/规则模式降级为全局（不带 rule_set 引用）照常启动，
  /// 并由上层提示用户，而不是直接连接失败。
  final bool ruleSetsEnabled;

  /// 允许局域网连接：mixed 入站监听 0.0.0.0（默认只听回环）。
  final bool allowLan;

  /// 嗅探（还原域名做分流）；关掉则域名分流只对明文域名生效。
  final bool sniff;

  /// UDP 转发；关掉时路由层拦截 UDP（mixed 入站本身无 UDP 开关，
  /// sing-box 1.14.12 check 实测 inbounds.udp 为未知字段）。
  final bool udpEnabled;

  /// 远程/本地 DNS 服务器与策略（设置页可改）。
  final String remoteDnsServer;
  final String localDnsServer;
  final String dnsStrategy;

  /// TLS Fragment（sing-box tls.fragment，1.14.12 check 实测支持）：
  /// 分片 ClientHello 抗 SNI 阻断；个别服务端不兼容，默认关。
  final bool tlsFragment;

  const ConfigOptions(
      {this.mixedPort = 2080,
      this.tun = false,
      this.allowLan = false,
      this.sniff = true,
      this.udpEnabled = true,
      this.remoteDnsServer = '1.1.1.1',
      this.localDnsServer = '223.5.5.5',
      this.dnsStrategy = 'prefer_ipv4',
      this.tlsFragment = false,
      // 默认 warn：info 级别每条连接都写日志，Windows 上高并发时
      // 日志 IO 本身拖慢系统；排障时上层可传 'info'/'debug'。
      this.logLevel = 'warn',
      this.clashApiPort = 9090,
      this.tcpFastOpen = false,
      this.multiplex = false,
      this.cacheFilePath,
      this.ruleSetDir,
      this.ruleSetsEnabled = true});
}

/// Generate sing-box config JSON (as Map) from nodes + selected + mode.
/// Core: sing-box (GPL-3.0, https://github.com/SagerNet/sing-box).
///
/// v0.3.0 高级功能（可选参数，不传时与旧行为完全一致）：
/// - [groups] 策略组：自动组生成 urltest、手动组生成 selector outbound，
///   顶层 proxy selector 在各组间切换，default 为 [activeGroupId] 组；
/// - [chain] 两跳链式：出口节点克隆为 tag=chain 且 detour 指向入口，
///   proxy default 指向 chain（优先于策略组）；校验不过抛 [ArgumentError]；
/// - [customRules] 自定义分流：生成 route rules 排在内置规则之前，
///   校验不过抛 [ArgumentError]。
Map<String, dynamic> generateSingBoxConfig(
    List<ProxyNode> nodes, String? selectedId, ProxyMode mode,
    {ConfigOptions options = const ConfigOptions(),
    List<StrategyGroup> groups = const [],
    String? activeGroupId,
    ChainConfig? chain,
    List<CustomRule> customRules = const []}) {
  // 链式/规则先校验，配置生成失败要明确报错，不能带病启动核心。
  final chainError = chain?.validate(nodes);
  if (chainError != null) throw ArgumentError(chainError);
  for (final rule in customRules.where((r) => r.enabled)) {
    final error = rule.validate();
    if (error != null) {
      throw ArgumentError('自定义分流规则无效（${rule.value}）：$error');
    }
  }
  final chainOn = chain != null && chain.enabled;
  // 坏节点隔离：未选中的不支持传输（mKCP/XHTTP/未知）节点不生成
  // outbound，一个坏节点不再拖垮整份配置（订阅混有 XHTTP 时
  // 连普通节点也失败，全链路审查）。选中/链式用到的仍明确报错。
  const unsupportedNetworks = {'kcp', 'xhttp', 'splithttp'};
  bool isUnsupported(ProxyNode n) =>
      unsupportedNetworks.contains((n.network ?? '').toLowerCase());
  final requiredIds = <String>{
    if (selectedId != null) selectedId,
    if (chainOn) chain.entryNodeId!,
    if (chainOn) chain.exitNodeId!,
  };
  final usableNodes = [
    for (final n in nodes)
      if (!isUnsupported(n) || requiredIds.contains(n.id)) n,
  ];
  // 规则集不可用时绕过大陆/规则降级全局：不引用 rule_set，
  // 否则核心初始化 rule-set 失败整机起不来。
  final effectiveMode = (!options.ruleSetsEnabled &&
          (mode == ProxyMode.bypassCn || mode == ProxyMode.rule))
      ? ProxyMode.global
      : mode;

  final groupOutbounds = [
    for (final g in groups) _groupOutbound(g, usableNodes, selectedId),
  ];

  // 顶层 proxy selector 的候选与默认：
  // 链式开启 -> 默认 chain；有策略组 -> 默认生效组；都没有 -> 旧行为（节点直选）。
  final List<String> proxyCandidates;
  final String? proxyDefault;
  if (chainOn) {
    proxyCandidates = [
      'chain',
      ...groups.map((g) => g.tag),
      if (groups.isEmpty) ...usableNodes.map((n) => n.tag),
    ];
    proxyDefault = 'chain';
  } else if (groups.isNotEmpty) {
    proxyCandidates = groups.map((g) => g.tag).toList();
    final active = groups.where((g) => g.id == activeGroupId).firstOrNull ??
        groups.where((g) => g.kind == StrategyKind.manual).firstOrNull ??
        groups.first;
    proxyDefault = active.tag;
  } else {
    if (usableNodes.isEmpty) {
      throw ArgumentError('没有可连接的节点，请先导入订阅或添加节点。');
    }
    proxyCandidates = usableNodes.map((n) => n.tag).toList();
    proxyDefault = (selectedId != null && usableNodes.any((n) => n.id == selectedId))
        ? usableNodes.firstWhere((n) => n.id == selectedId).tag
        : null;
  }

  final outbounds = <Map<String, dynamic>>[
    {
      'type': 'selector',
      'tag': 'proxy',
      'outbounds': proxyCandidates,
      if (proxyDefault != null) 'default': proxyDefault,
      // 钉死不中断存量连接（v1.1.5）：selector 切换只影响新
      // 连接，不打断正在加载的页面，不依赖核心默认值记忆。
      'interrupt_exist_connections': false,
    },
    {
      'type': 'direct',
      'tag': 'direct',
      // 对齐 SFA 模板的裸 direct（v1.1.10）：域名解析走
      // route.default_domain_resolver（本地 DNS），不在
      // direct 上再钉 domain_resolver，避免直连拨号与
      // dns-local detour 互相等待这一变量类。
      if (options.tcpFastOpen) 'tcp_fast_open': true,
    },
    {'type': 'block', 'tag': 'block'},
    ...groupOutbounds,
    if (chainOn) _chainOutbound(chain, usableNodes, options),
    ...usableNodes
        .where((n) => n.protocol != Protocol.wireguard)
        .map((n) => _outbound(n, options)),
  ];
  // sing-box 1.11+ WireGuard 是 endpoint 而非 outbound。
  final endpoints = usableNodes
      .where((n) => n.protocol == Protocol.wireguard)
      .map(_wireGuardEndpoint)
      .toList();

  final rules = <Map<String, dynamic>>[
    // 嗅探必须排第一：mixed/TUN 进来的是 IP 时，从 TLS SNI / HTTP Host /
    // QUIC 里还原域名，后面的域名分流（含自定义规则）才命中得了。
    // sing-box 1.13+ 入站 legacy sniff 字段已移除（1.14.12 check 实测
    // FATAL），只能用 route rule action；该 action 默认不覆盖目标地址
    // （等价旧 sniff_override_destination: false，该字段在 action 里不存在）。
    // 对齐官方示例 client.md：sniff 不限 sniffer（含 dns），
    // 否则 DNS 包嗅探不出 protocol:dns。
    if (options.sniff) {'action': 'sniff'},
    // TUN 下劫持全部 53 端口 DNS 进核心解析器。必须排在 UDP
    // block 之前：关 UDP 时 UDP/53 先被 block 则系统 DNS 全挂
    // （全链路审查发现）。
    if (options.tun) {'protocol': 'dns', 'action': 'hijack-dns'},
    if (options.tun) {'port': 53, 'action': 'hijack-dns'},
    if (!options.udpEnabled) {'network': 'udp', 'outbound': 'block'},
    // 用户自定义规则排在内置规则之前，优先命中。
    for (final rule in customRules.where((r) => r.enabled)) rule.toRouteRule(),
    {'ip_is_private': true, 'outbound': 'direct'},
  ];
  String finalOut;
  switch (effectiveMode) {
    case ProxyMode.global:
      finalOut = 'proxy';
    case ProxyMode.direct:
      finalOut = 'direct';
    case ProxyMode.bypassCn:
      // 腾讯系域名硬直连（v1.1.10）：微信/QQ 域名不全在
      // geosite-cn（如 servicewechat.com/weixinbridge.com），
      // 漏判即 final 走代理、长连接心跳经节点反复断。域名
      // 规则对 TUN sniff 与 mixed CONNECT 域名均生效。
      rules.add({
        'domain_suffix': _tencentDomainSuffixes,
        'outbound': 'direct'
      });
      rules.add({
        'rule_set': ['geosite-cn', 'geoip-cn'],
        'outbound': 'direct'
      });
      finalOut = 'proxy';
    case ProxyMode.rule:
      rules.addAll([
        {
          'rule_set': ['geosite-category-ads-all'],
          'outbound': 'block'
        },
        {
          'domain_suffix': _tencentDomainSuffixes,
          'outbound': 'direct'
        },
        {
          'rule_set': ['geosite-cn', 'geoip-cn'],
          'outbound': 'direct'
        },
      ]);
      finalOut = 'proxy';
  }
  // 853(DoT)+UDP443(QUIC)+STUN reject 只保留全局模式
  // （v1.1.8）：v1.1.7 把 reject 移到国内直连之后，仍杀
  // geoip/geosite 漏判的国内服务 UDP——微信等用 HTTPDNS
  // 直连 IP、IP 池含港澳/海外节点，漏判的 QUIC/STUN/DoT
  // 被 reject 后反复重试（guo v1.1.7 真机微信仍反复断网）。
  // 绕过大陆/规则模式语义是国内直连、境外走代理：境外
  // QUIC 经 final 走代理 UDP，节点 UDP 不通时应用自行
  // 回退 TCP，不需要 reject 强制；国内漏判流量至少能
  // 直连/走代理通，不被一刀切。全局模式保留 reject 防
  // QUIC 绕代理泄漏；直连模式不拦。reject 而非 block：
  // UDP 回 ICMP 不可达，应用立即回退。
  // v1.1.10：reject 只留全局（恢复 v1.1.8 本意，v1.1.9 改到
  // 国内直连之后仍杀 geoip/geosite 漏判的国内 UDP：guo 真机
  // 微信+QQ 均「网络不可用」，腾讯长连接/QUIC/STUN 的 IP 池
  // 漏判即被 reject 反复重试。绕过大陆/规则模式境外 QUIC 经
  // final 走代理 UDP，节点 UDP 不通时应用自行回退 TCP。）
  if (options.udpEnabled && effectiveMode == ProxyMode.global) {
    rules.add({
      'type': 'logical',
      'mode': 'or',
      'rules': [
        {'port': 853},
        {'network': 'udp', 'port': 443},
        {'protocol': 'stun'},
      ],
      'action': 'reject',
    });
  }

  return {
    'log': {'level': options.logLevel, 'timestamp': true},
    'experimental': {
      if (options.clashApiPort > 0)
        'clash_api': {
          'external_controller': '127.0.0.1:${options.clashApiPort}',
        },
      // cache_file 与 clash_api 解耦、始终开：远程规则集和 DNS 缓存
      // 落盘，重启不用重新经代理下载规则集、不用冷启动解析。
      // store_dns 是 1.14 新字段（替代已弃用的 store_rdrc），
      // 配合 dns.optimistic 跨重启仍能先用旧缓存秒回。
      'cache_file': {
        'enabled': true,
        if (options.cacheFilePath != null) 'path': options.cacheFilePath,
        'store_dns': true,
      },
    },
    'dns': {
      'servers': [
        {
          'type': 'https',
          'tag': 'dns-remote',
          'server': options.remoteDnsServer,
          'path': '/dns-query',
          // DoH 用 IP 直连时必须显式 SNI/Host（v1.1.4）：省略时
          // sing-box 以 IP 作 server_name，Cloudflare 证书虽含 IP SAN
          // 多数能过，但经节点出口时个别中间设备按 SNI 拦截 IP 形态
          // ClientHello，DNS 全灭表现为所有节点转发 RST。
          if (options.remoteDnsServer == '1.1.1.1' ||
              options.remoteDnsServer == '1.0.0.1') ...{
            'headers': {'Host': 'cloudflare-dns.com'},
            'tls': {'enabled': true, 'server_name': 'cloudflare-dns.com'},
          },
          'detour': 'proxy'
        },
        {
          'type': 'udp',
          'tag': 'dns-local',
          'server': options.localDnsServer,
          // 不写 detour：新格式 DNS 默认直连；写 detour:'direct'
          // 而 direct 是空 outbound，sing-box 1.12+ 报
          // detour to an empty direct outbound，核心启动失败
          // （v1.1.11 独立审查确认）。
        },
      ],
      // DNS 分流（绕过大陆/规则模式）：大陆域名走本地 DNS 直连解析
      // （快、且拿到国内 CDN 就近 IP），其余走远程 DoH 经代理
      // （防污染、按出口地理位置解析）。全局模式不分流、直连模式全本地，
      // 且这两种模式不带规则集，dns rules 引了会让核心起不来。
      if (effectiveMode == ProxyMode.bypassCn || effectiveMode == ProxyMode.rule)
        'rules': [
          // 腾讯系域名本地解析（v1.1.10）：走远程 DoH 会拿到
          // 港澳/海外节点 IP，geoip 漏判后流量走代理/被拦，
          // 微信/QQ 表现为网络不可用。本地 DNS 拿国内就近 IP。
          {
            'domain_suffix': _tencentDomainSuffixes,
            'server': 'dns-local'
          },
          {
            'rule_set': ['geosite-cn'],
            'server': 'dns-local'
          },
        ],
      'final': effectiveMode == ProxyMode.direct ? 'dns-local' : 'dns-remote',
      // 优先 IPv4：国内很多网络 IPv6 不通/很慢，AAAA 排前面会拖慢首连；
      // 不用 ipv4_only，避免 IPv6-only 站点直接打不开。
      'strategy': options.dnsStrategy,
      // 乐观缓存（1.14+）：缓存过期先秒回旧结果、后台刷新，
      // 消除 TTL 到期那一次的解析等待。
      'optimistic': true,
      'cache_capacity': 8192,
      // 默认 10s 太长：远程 DoH 经代理卡住时页面干等 10 秒；
      // 5s 足够覆盖高延迟节点，又能更快失败重试。
      'timeout': '5s',
    },
    'inbounds': [
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': options.allowLan ? '0.0.0.0' : '127.0.0.1',
        'listen_port': options.mixedPort
      },
      if (options.tun)
        {
          'type': 'tun',
          'tag': 'tun-in',
          // 固定网卡名：失败回滚/残留清理时能按名定位，
          // 也方便用户在适配器列表里认出 cnm13 的网卡。
          'interface_name': 'cnm13-tun',
          // 双栈地址（对照 SFA 模板）：只有 IPv4 地址时安卓
          // VpnService 无 IPv6 地址却可能收到 ::/0 路由，IPv6
          // 流量进 TUN 后无地址可用；dns_address 取每族下一地址。
          'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
          'mtu': 9000,
          // 不写 dns_mode/dns_address（v1.1.6 对齐官方示例）：
          // auto_route 时 dns_mode 默认 hijack，dns_address
          // 不写核心自动取下一地址并在 JudgeFlow 层直达劫持；
          // 显式写死会使核心自动劫持失效（inbound.go 仅
          // DNSAddress 为空时填 dnsHijackAddress）。
          // 写死默认路由：安卓 openTun 靠 libbox inet4/6RouteAddress
          // 加路由，为空时旧版不加任何路由、流量不进 TUN（假连接
          // v1.1.1 真机：已连接、网页不通、流量 0）。
          'route_address': ['0.0.0.0/0', '::/0'],
          'endpoint_independent_nat': true,
          // auto_route 把默认路由指向 TUN；strict_route 在
          // Windows 加防火墙规则防多宿主 DNS 泄漏（官方文档）。
          // 两者都需管理员权限，上层连接前先查提权。
          'auto_route': true,
          'strict_route': true,
          'stack': 'mixed'
        },
    ],
    'outbounds': outbounds,
    if (endpoints.isNotEmpty) 'endpoints': endpoints,
    // 只带本模式真正引用的远程规则集：全局/直连不带，
    // 否则核心启动要先经代理下载规则集，节点不通就整机起不来
    // （2026-12-29 本机实测 FATAL）。
    if (options.ruleSetDir == null &&
        (effectiveMode == ProxyMode.bypassCn || effectiveMode == ProxyMode.rule))
      'http_clients': [
        {'tag': 'rule-set-client', 'detour': 'proxy'},
      ],
    'route': {
      'rules': rules,
      if (effectiveMode == ProxyMode.bypassCn || effectiveMode == ProxyMode.rule)
        'rule_set': [
          _ruleSet('geosite-cn',
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
              options.ruleSetDir),
          _ruleSet('geoip-cn',
              'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
              options.ruleSetDir),
          if (effectiveMode == ProxyMode.rule)
            _ruleSet('geosite-category-ads-all',
                'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
                options.ruleSetDir),
        ],
      if (options.ruleSetDir == null &&
          (effectiveMode == ProxyMode.bypassCn ||
              effectiveMode == ProxyMode.rule))
        'default_http_client': 'rule-set-client',
      'final': finalOut,
      'auto_detect_interface': true,
      // sing-box 1.12+ 必填：出站域名用本地 DNS 解析，避免绕回代理；
      // 对象形式带 strategy，节点域名优先解析 IPv4。
      'default_domain_resolver': _localResolver,
    },
  };
}

/// 本地 DNS 解析器（dial/route 共用）：直连解析、优先 IPv4。
const _localResolver = {'server': 'dns-local', 'strategy': 'prefer_ipv4'};

/// 腾讯系（微信/QQ）域名后缀：绕过大陆/规则模式路由直连 +
/// 本地 DNS。覆盖长连接、图片、支付、WebView 桥域名。
const _tencentDomainSuffixes = [
  'qq.com',
  'tencent.com',
  'wechat.com',
  'servicewechat.com',
  'weixinbridge.com',
  'wechatpay.cn',
  'tenpay.com',
  'gtimg.com',
  'gtimg.cn',
  'qpic.cn',
  'qlogo.cn',
  'myqcloud.com',
];

/// 生效 ALPN：裸 TCP 剥离 h2（见 tls 块注释），其余原样透传。
List<String> _effectiveAlpn(ProxyNode n) {
  if (n.alpn == null || n.alpn!.isEmpty) return const [];
  var list = n.alpn!.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  final net = (n.network ?? '').toLowerCase();
  final bareTcp = net.isEmpty || net == 'tcp';
  if (bareTcp) list = list.where((e) => e != 'h2').toList();
  return list;
}

Map<String, dynamic> _ruleSet(String tag, String url, String? localDir) =>
    localDir != null
        ? {
            // 本地内置规则集（v1.1.1）：启动零网络依赖。
            'type': 'local',
            'tag': tag,
            'format': 'binary',
            'path': '$localDir/$tag.srs',
          }
        : {
            'type': 'remote',
      'tag': tag,
      'format': 'binary',
      'url': url,
      'http_client': 'rule-set-client',
      // 7 天更新一次足够（geosite/geoip 变化慢）；1d 会频繁经代理
      // 拉几 MB 规则集，抢带宽且节点慢时拖启动。有 cache_file 落盘，
      // 重启直接用缓存、后台到期才更新。
            'update_interval': '7d',
          };

Map<String, dynamic> _outbound(ProxyNode n, ConfigOptions options) {
  final base = <String, dynamic>{
    'type': switch (n.protocol) {
      Protocol.shadowsocks => 'shadowsocks',
      _ => n.protocol.name,
    },
    'tag': n.tag,
    'server': n.server,
    'server_port': n.port,
  };
  switch (n.protocol) {
    case Protocol.vmess:
      base['uuid'] = n.uuid;
      base['alter_id'] = n.alterId ?? 0;
      // scy 原样透传（sing-box 支持 auto/aes-128-gcm/
      // chacha20-poly1305/none/zero）；未知值回退 auto，
      // 避免整份配置被核心拒绝。
      const vmessSecurity = {
        'auto',
        'aes-128-gcm',
        'chacha20-poly1305',
        'none',
        'zero',
      };
      base['security'] =
          vmessSecurity.contains(n.security) ? n.security : 'auto';
    case Protocol.vless:
      base['uuid'] = n.uuid;
      if (n.flow != null && n.flow!.trim().isNotEmpty) base['flow'] = n.flow!.trim();
    case Protocol.shadowsocks:
      base['method'] = n.method;
      base['password'] = n.password;
      if (n.plugin != null && n.plugin!.isNotEmpty) {
        base['plugin'] = n.plugin;
        if (n.pluginOpts != null && n.pluginOpts!.isNotEmpty) {
          base['plugin_opts'] = n.pluginOpts;
        }
      }
    case Protocol.trojan:
    case Protocol.anytls:
      base['password'] = n.password;
    case Protocol.hysteria2:
      base['password'] = n.password;
      // obfs 只有 Hy2 有此字段；Trojan/AnyTLS 写了核心整份拒绝。
      if (n.obfs != null && n.obfs!.isNotEmpty) {
        base['obfs'] = {'type': n.obfs, 'password': n.obfsPassword ?? ''};
      }
    case Protocol.tuic:
      base['uuid'] = n.uuid;
      base['password'] = n.password;
      if (n.congestion != null) base['congestion_control'] = n.congestion;
    case Protocol.wireguard:
      // 走 _wireGuardEndpoint，不进 outbounds。
      break;
    case Protocol.socks:
      base['version'] = '5';
      if (n.password != null) {
        base['username'] = n.uuid ?? '';
        base['password'] = n.password;
      }
    case Protocol.http:
      if (n.password != null) {
        base['username'] = n.uuid ?? '';
        base['password'] = n.password;
      }
  }
  // AnyTLS/TUIC/Hysteria2 的 TLS 是协议必填，解析层漏标也要兜底，
  // 否则无 tls 块整份配置启动失败（全链路审查）。
  final forceTls = n.protocol == Protocol.anytls ||
      n.protocol == Protocol.tuic ||
      n.protocol == Protocol.hysteria2 ||
      n.protocol == Protocol.trojan ||
      (n.publicKey != null && n.publicKey!.isNotEmpty);
  final isQuic = n.protocol == Protocol.tuic ||
      n.protocol == Protocol.hysteria2;
  if (n.tls || forceTls) {
    base['tls'] = {
      'enabled': true,
      if (n.sni != null && n.sni!.isNotEmpty) 'server_name': n.sni,
      'insecure': n.insecure,
      // 裸 TCP（无 ws/grpc/http 传输）剥离 alpn 的 h2：服务端协商
      // h2 后会把原始协议字节当 HTTP/2 解析并 RST，TCP 延迟却正常。
      if (_effectiveAlpn(n).isNotEmpty) 'alpn': _effectiveAlpn(n),
      // Reality 必须带 uTLS；uTLS/fragment 只适用于 TCP TLS，
      // 套到 QUIC（Hy2/TUIC）是无效/致命字段，一律剥离。
      if (!isQuic &&
          ((n.fingerprint != null &&
                  n.fingerprint!.trim().isNotEmpty &&
                  n.fingerprint!.trim().toLowerCase() != 'none') ||
              n.publicKey != null))
        'utls': {
          'enabled': true,
          'fingerprint': (n.fingerprint == null ||
                  n.fingerprint!.trim().isEmpty ||
                  n.fingerprint!.trim().toLowerCase() == 'none')
              ? 'chrome'
              : n.fingerprint!.trim()
        },
      if (options.tlsFragment && !isQuic && n.publicKey == null)
        'fragment': true,
      if (options.tlsFragment && !isQuic && n.publicKey == null)
        'fragment_fallback_delay': '500ms',
      if (n.publicKey != null)
        'reality': {
          'enabled': true,
          'public_key': n.publicKey,
          'short_id': n.shortId ?? ''
        },
    };
  }
  // 传输层映射（vmess net / vless type 共用）：
  // ws/grpc 直通；h2/http -> sing-box http transport；
  // quic -> quic transport；kcp sing-box 不支持，明确报错
  // 而不是生成一份连不上的配置装成功。
  final network = switch ((n.network ?? '').toLowerCase()) {
    'websocket' => 'ws',
    'gun' => 'grpc',
    'http2' => 'h2',
    'raw' => 'tcp',
    final v => v,
  };
  switch (network) {
    case 'ws':
      base['transport'] = {
        'type': 'ws',
        if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
        if (n.host != null && n.host!.isNotEmpty) 'headers': {'Host': n.host},
      };
    case 'grpc':
      base['transport'] = {
        'type': 'grpc',
        if (n.path != null && n.path!.isNotEmpty) 'service_name': n.path,
      };
    case 'h2':
    case 'http':
      base['transport'] = {
        'type': 'http',
        if (n.host != null && n.host!.isNotEmpty) 'host': [n.host],
        if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
      };
    case 'quic':
      base['transport'] = {'type': 'quic'};
    case 'httpupgrade':
      base['transport'] = {
        'type': 'httpupgrade',
        if (n.host != null && n.host!.isNotEmpty) 'host': n.host,
        if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
      };
    case 'kcp':
      throw ArgumentError('节点「${n.name}」使用 mKCP 传输，sing-box 核心不支持，请在设置里切换到 Xray 核心（Windows）再连接。');
    case 'xhttp':
    case 'splithttp':
      // sing-box 1.14.12 check 实测 unknown transport type: xhttp，
      // 这是 Xray 专有传输，明确报错不装能连。
      throw ArgumentError(
          '节点「${n.name}」使用 XHTTP 传输，这是 Xray 专有协议，sing-box 核心不支持，请在设置里切换到 Xray 核心（Windows）再连接。');
    case 'tcp':
    case '':
      // network 已 ?? '' 归一为非空 String，null 走 '' 分支。
      // vmess type=http 是 TCP HTTP 伪装头，sing-box 无对应字段；
      // 多数服务端不校验伪装头，按裸 TCP 连（自检会验证真通不通）。
      break;
    default:
      throw ArgumentError('节点「${n.name}」传输方式 ${n.network} 不受支持，无法连接。');
  }
  // Dial fields：节点服务器域名用本地 DNS 解析（优先 IPv4），
  // 不绕代理、不等 IPv6；TCP 类协议开 Fast Open 省重复连接 RTT。
  // udp_fragment 不显式设：文档默认 false，显式改可能动 QUIC 类
  // outbound 的内部默认，大包 UDP 场景反而出问题，保持默认最稳。
  base['domain_resolver'] = _localResolver;
  const tcpProtocols = {
    Protocol.vmess,
    Protocol.vless,
    Protocol.shadowsocks,
    Protocol.trojan,
    Protocol.socks,
    Protocol.http,
  };
  if (options.tcpFastOpen && tcpProtocols.contains(n.protocol)) {
    base['tcp_fast_open'] = true;
  }
  // Multiplex 默认关（见 ConfigOptions.multiplex）；开启时也只给
  // 裸 TCP 的 vmess/vless/trojan/ss：vision flow 与 mux 互斥，
  // ws/grpc 等传输层叠 mux 服务端兼容性差，一律不加。
  const muxProtocols = {
    Protocol.vmess,
    Protocol.vless,
    Protocol.shadowsocks,
    Protocol.trojan,
  };
  final bareTcp = network == '' || network == 'tcp';
  if (options.multiplex &&
      muxProtocols.contains(n.protocol) &&
      bareTcp &&
      n.flow == null) {
    base['multiplex'] = {
      'enabled': true,
      'protocol': 'h2mux',
      'max_connections': 4,
      'min_streams': 4,
      'padding': false,
    };
  }
  base.removeWhere((k, v) => v == null);
  return base;
}

Map<String, dynamic> _wireGuardEndpoint(ProxyNode n) => {
      'type': 'wireguard',
      'tag': n.tag,
      if (n.localAddress != null) 'address': [n.localAddress],
      'private_key': n.privateKey,
      'peers': [
        {
          'address': n.server,
          'port': n.port,
          'public_key': n.peerPublicKey,
          'allowed_ips': ['0.0.0.0/0', '::/0'],
        }
      ],
    };

/// 策略组 outbound：自动组 urltest（核心周期测延迟选优），
/// 手动组 selector（default 为组内选中节点，缺省回退全局选中/首个成员）。
/// 成员为空时回退 direct，保证 selector/urltest 候选非空、核心能启动。
Map<String, dynamic> _groupOutbound(
    StrategyGroup group, List<ProxyNode> nodes, String? selectedId) {
  final members = group.members(nodes);
  // 组内无可用节点时 fail-closed 报错，绝不回退 direct 静默泄漏
  // （UI 还显示代理模式、流量却直连，全链路审查）。
  if (members.isEmpty) {
    throw ArgumentError('策略组「${group.name}」没有可用节点，请先导入/修复节点再连接。');
  }
  final tags = members.map((n) => n.tag).toList();
  if (group.kind == StrategyKind.auto) {
    return {
      'type': 'urltest',
      'tag': group.tag,
      'outbounds': tags,
      'url': group.testUrl,
      'interval': _intervalText(group.intervalSeconds),
      'tolerance': group.toleranceMs,
      // 空闲 30 分钟后停止周期测速：没人用时不再每 3 分钟
      // 把全部节点挨个测一遍（费电、占带宽、Windows 上唤醒 CPU）；
      // 恢复使用时核心会重新测速选优。
      'idle_timeout': '30m',
      // urltest 选优切换不中断存量连接（v1.1.5，同 selector）。
      'interrupt_exist_connections': false,
    };
  }
  // 组内选中 id 失效（订阅刷新换 id）时回退全局选中，不能静默
  // 选第一个成员——第一个若是失效/信息类节点，UI 显示的节点
  // 延迟正常但实际出口全 RST（v1.1.4 审查）。
  final preferred = members.where((n) => n.id == group.selectedNodeId).firstOrNull ??
      members.where((n) => n.id == selectedId).firstOrNull;
  return {
    'type': 'selector',
    'tag': group.tag,
    'outbounds': tags,
    'default': preferred?.tag ?? tags.first,
    'interrupt_exist_connections': false,
  };
}

/// 链式出口 outbound：克隆出口节点配置，tag=chain，detour 指向入口节点，
/// 即连接出口服务器时先经入口节点转发（两跳）。调用前已 validate。
Map<String, dynamic> _chainOutbound(
    ChainConfig chain, List<ProxyNode> nodes, ConfigOptions options) {
  final entry = nodes.firstWhere((n) => n.id == chain.entryNodeId);
  final exit = nodes.firstWhere((n) => n.id == chain.exitNodeId);
  final outbound = _outbound(exit, options);
  outbound['tag'] = 'chain';
  outbound['detour'] = entry.tag;
  // detour 生效时其余 dial fields 被核心忽略（官方文档），
  // 出口域名应由入口节点远程解析，故去掉本地解析/TFO 免误导；
  // multiplex 是到出口服务器的协议层复用、经入口转发仍有效，保留。
  outbound.remove('domain_resolver');
  outbound.remove('tcp_fast_open');
  return outbound;
}

/// 秒数转 sing-box duration 文本（整分钟用 m，否则 s）。
String _intervalText(int seconds) {
  // 下限 60s（v1.1.5）：10s 级 urltest 会频繁对全部节点测速
  // 并可能反复切换出口，页面加载中途新连接被打到另一出口。
  final s = seconds < 60 ? 60 : seconds;
  return s % 60 == 0 ? '${s ~/ 60}m' : '${s}s';
}
