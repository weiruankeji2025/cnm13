/**
 * cnm13 鸿蒙端配置生成：NodeConfig[] + 模式 → sing-box JSON 字符串。
 *
 * 字段口径与 Dart 核心 packages/cnm13_core/lib/src/config_gen.dart
 * 逐项对齐（sing-box 1.14，四端同一设计、各自实现），2026-12-29
 * 按 Dart 版已实测的字段补齐旧骨架的缺口：
 * - dns 段（dns-remote https 经代理 / dns-local udp 本地）；
 * - route.default_domain_resolver（sing-box 1.12+ 必填，缺了核心
 *   拒绝启动）；
 * - 远程规则集 geosite-cn / geoip-cn（绕过大陆/规则模式）+
 *   geosite-category-ads-all（仅规则模式），经 http_clients
 *   走代理下载；全局/直连不带规则集，避免核心启动先经代理拉
 *   规则集、节点不通整机起不来（Dart 版 2026-12-29 实测 FATAL）；
 * - WireGuard 走 endpoints（sing-box 1.11+ 不是 outbound）；
 * - TUN inbound 带 address 172.19.0.1/30、stack mixed；
 * - experimental.clash_api（流量统计）+ cache_file；
 * - Hysteria2 obfs {type,password}、SOCKS version '5'；
 * - 节点 tag 用完整 id 清洗后拼接（截断会撞 tag，核心拒绝启动）。
 *
 * 状态：**未经 DevEco Studio 编译、未经 sing-box 核心校验**
 * （本机无鸿蒙 SDK）。逻辑层已用 Node 跑等价 TS 测试对拍字段，
 * 但 ArkTS 严格模式的 Record/可选字段用法仍需在 DevEco 里核。
 * TUN 的 fd 注入方式接 VPN Kit 核心时定稿（见 VpnCore.ets）。
 * sing-box 为 GPL-3.0，署名见 docs/ARCHITECTURE.md。
 */
import {
  NodeConfig, ProtocolType, ProxyMode, RoutingRule, RuleAction,
} from './NodeModel';

/** 配置生成选项（与 Dart ConfigOptions 对应）。 */
export interface ConfigGenOptions {
  /** 本地混合入站端口（socks+http），默认 2080。 */
  mixedPort?: number;
  /** 是否生成 TUN 入站（鸿蒙端由 VPN Kit 建 TUN 后把 fd 交核心）。 */
  tunEnabled?: boolean;
  /** Clash API 监听端口（本机回环，流量统计用），默认 9090，0 关闭。 */
  clashApiPort?: number;
  /** 自定义规则，按顺序优先于预置规则（Dart 版暂无此项，鸿蒙先行）。 */
  customRules?: RoutingRule[];
  /** 日志级别：trace/debug/info/warn/error。 */
  logLevel?: string;
  /**
   * 已废弃：旧骨架用本地 .srs 规则集，现与 Dart 版统一走远程
   * 规则集，此字段保留仅为兼容旧调用，传入会被忽略。
   */
  ruleSetDir?: string;
}

// ---- sing-box 配置结构（只声明本生成器用到的字段） ----

interface SbLog {
  level: string;
  timestamp: boolean;
}

interface SbClashApi {
  external_controller: string;
}

interface SbCacheFile {
  enabled: boolean;
}

interface SbExperimental {
  clash_api: SbClashApi;
  cache_file: SbCacheFile;
}

interface SbDnsServer {
  type: string;
  tag: string;
  server: string;
  detour?: string;
}

interface SbDns {
  servers: SbDnsServer[];
  final: string;
}

interface SbInbound {
  type: string;
  tag: string;
  listen?: string;
  listen_port?: number;
  address?: string[];
  auto_route?: boolean;
  strict_route?: boolean;
  stack?: string;
}

interface SbTlsReality {
  enabled: boolean;
  public_key?: string;
  short_id?: string;
}

interface SbTlsUtls {
  enabled: boolean;
  fingerprint?: string;
}

interface SbTls {
  enabled: boolean;
  server_name?: string;
  insecure?: boolean;
  alpn?: string[];
  utls?: SbTlsUtls;
  reality?: SbTlsReality;
}

interface SbTransport {
  type: string;
  path?: string;
  headers?: Record<string, string>;
  service_name?: string;
}

interface SbObfs {
  type: string;
  password?: string;
}

interface SbOutbound {
  type: string;
  tag: string;
  server?: string;
  server_port?: number;
  version?: string;       // socks
  uuid?: string;
  alter_id?: number;
  security?: string;
  flow?: string;
  password?: string;
  method?: string;
  plugin?: string;
  plugin_opts?: string;
  username?: string;
  congestion_control?: string;
  udp_relay_mode?: string;
  up_mbps?: number;
  down_mbps?: number;
  obfs?: SbObfs;
  tls?: SbTls;
  transport?: SbTransport;
  outbounds?: string[];   // selector 组
  default?: string;
}

interface SbWireGuardPeer {
  address: string;
  port: number;
  public_key?: string;
  pre_shared_key?: string;
  allowed_ips: string[];
}

interface SbEndpoint {
  type: string;
  tag: string;
  address?: string[];
  private_key?: string;
  mtu?: number;
  peers: SbWireGuardPeer[];
}

interface SbHttpClient {
  tag: string;
  detour: string;
}

interface SbRuleSet {
  type: string;
  tag: string;
  format: string;
  url: string;
  http_client: string;
  update_interval: string;
}

interface SbRouteRule {
  domain_suffix?: string[];
  domain_keyword?: string[];
  ip_cidr?: string[];
  rule_set?: string[];
  ip_is_private?: boolean;
  outbound: string;
}

interface SbRoute {
  rules: SbRouteRule[];
  rule_set?: SbRuleSet[];
  default_http_client?: string;
  final: string;
  auto_detect_interface: boolean;
  default_domain_resolver: string;
}

interface SbConfig {
  log: SbLog;
  experimental?: SbExperimental;
  dns: SbDns;
  inbounds: SbInbound[];
  outbounds: SbOutbound[];
  endpoints?: SbEndpoint[];
  http_clients?: SbHttpClient[];
  route: SbRoute;
}

/** 内置出站 tag（四端统一，勿改名，UI/日志靠它识别）。 */
export const TAG_PROXY: string = 'proxy';
export const TAG_DIRECT: string = 'direct';
export const TAG_BLOCK: string = 'block';

/**
 * 节点 tag：node-<完整 id 清洗>。必须全 id 参与，截断会让同批
 * 导入的时间戳 id 撞 tag、核心直接拒绝启动（Dart 版实测结论）。
 */
export function nodeTag(node: NodeConfig): string {
  return 'node-' + node.id.replace(/[^A-Za-z0-9_-]/g, '_');
}

function buildTls(node: NodeConfig): SbTls | undefined {
  if (node.tls === undefined || !node.tls.enabled) {
    return undefined;
  }
  const tls: SbTls = {
    enabled: true,
    server_name: node.tls.serverName,
    insecure: node.tls.insecure ?? false,
    alpn: node.tls.alpn,
  };
  if (node.tls.utlsFingerprint !== undefined) {
    tls.utls = { enabled: true, fingerprint: node.tls.utlsFingerprint };
  }
  if (node.tls.realityPublicKey !== undefined) {
    tls.reality = {
      enabled: true,
      public_key: node.tls.realityPublicKey,
      short_id: node.tls.realityShortId ?? '',
    };
  }
  return tls;
}

function buildTransport(node: NodeConfig): SbTransport | undefined {
  if (node.transport === undefined) {
    return undefined;
  }
  // 与 Dart 版一致：只映射 ws / grpc；tcp 不写 transport 段，
  // 其余类型（httpupgrade/quic）按 sing-box 字段透传 path/host。
  const type: string = node.transport.type;
  if (type === 'tcp') {
    return undefined;
  }
  const transport: SbTransport = { type: type };
  if (type === 'grpc') {
    transport.service_name = node.transport.serviceName ?? node.transport.path;
  } else {
    transport.path = node.transport.path;
    if (node.transport.host !== undefined) {
      const headers: Record<string, string> = {};
      headers['Host'] = node.transport.host;
      transport.headers = headers;
    }
  }
  return transport;
}

/** 单节点 → sing-box outbound（WireGuard 除外，走 endpoint）。 */
export function nodeToOutbound(node: NodeConfig): SbOutbound {
  const outbound: SbOutbound = {
    type: node.protocol,
    tag: nodeTag(node),
    server: node.server,
    server_port: node.port,
  };
  switch (node.protocol) {
    case ProtocolType.VMess:
      outbound.uuid = node.uuid;
      outbound.alter_id = node.alterId ?? 0;
      outbound.security = node.security ?? 'auto';
      break;
    case ProtocolType.VLESS:
      outbound.uuid = node.uuid;
      outbound.flow = node.flow;
      break;
    case ProtocolType.Shadowsocks:
      outbound.method = node.method;
      outbound.password = node.password;
      outbound.plugin = node.plugin;
      outbound.plugin_opts = node.pluginOpts;
      break;
    case ProtocolType.Trojan:
      outbound.password = node.password;
      break;
    case ProtocolType.Hysteria2:
      outbound.password = node.password;
      outbound.up_mbps = node.upMbps;
      outbound.down_mbps = node.downMbps;
      if (node.obfsType !== undefined) {
        outbound.obfs = { type: node.obfsType, password: node.obfsPassword };
      }
      break;
    case ProtocolType.TUIC:
      outbound.uuid = node.uuid;
      outbound.password = node.password;
      outbound.congestion_control = node.congestionControl;
      outbound.udp_relay_mode = node.udpRelayMode;
      break;
    case ProtocolType.SOCKS:
      outbound.version = '5';
      outbound.username = node.username;
      outbound.password = node.password;
      break;
    case ProtocolType.HTTP:
      outbound.username = node.username;
      outbound.password = node.password;
      break;
    default:
      // WireGuard 不进 outbounds（见 nodeToEndpoint），其余未知协议
      // 只写 type/tag/server，核心校验会报错，不在此假装支持。
      break;
  }
  outbound.tls = buildTls(node);
  outbound.transport = buildTransport(node);
  return outbound;
}

/** WireGuard 节点 → sing-box endpoint（1.11+ 字段结构）。 */
export function nodeToEndpoint(node: NodeConfig): SbEndpoint {
  const endpoint: SbEndpoint = {
    type: 'wireguard',
    tag: nodeTag(node),
    address: node.localAddress,
    private_key: node.privateKey,
    mtu: node.mtu,
    peers: [{
      address: node.server,
      port: node.port,
      public_key: node.peerPublicKey,
      pre_shared_key: node.preSharedKey,
      allowed_ips: ['0.0.0.0/0', '::/0'],
    }],
  };
  return endpoint;
}

function remoteRuleSet(tag: string, url: string): SbRuleSet {
  return {
    type: 'remote',
    tag: tag,
    format: 'binary',
    url: url,
    http_client: 'rule-set-client',
    update_interval: '1d',
  };
}

function needsRuleSets(mode: ProxyMode): boolean {
  return mode === ProxyMode.BypassCN || mode === ProxyMode.Rule;
}

function buildRoute(mode: ProxyMode, options: ConfigGenOptions): SbRoute {
  const rules: SbRouteRule[] = [];
  // 自定义规则优先（鸿蒙先行，Dart 版暂无）。
  if (options.customRules !== undefined) {
    for (const rule of options.customRules) {
      if (!rule.enabled) {
        continue;
      }
      const outbound = rule.action === RuleAction.Direct ? TAG_DIRECT
        : rule.action === RuleAction.Block ? TAG_BLOCK : TAG_PROXY;
      rules.push({
        domain_suffix: rule.domainSuffix,
        domain_keyword: rule.domainKeyword,
        ip_cidr: rule.ipCidr,
        outbound: outbound,
      });
    }
  }
  // 局域网/私有地址始终直连（与 Dart 版一致，排在预置规则前）。
  rules.push({ ip_is_private: true, outbound: TAG_DIRECT });

  let finalOut: string = TAG_PROXY;
  if (mode === ProxyMode.Direct) {
    finalOut = TAG_DIRECT;
  } else if (mode === ProxyMode.Rule) {
    rules.push({ rule_set: ['geosite-category-ads-all'], outbound: TAG_BLOCK });
    rules.push({ rule_set: ['geosite-cn', 'geoip-cn'], outbound: TAG_DIRECT });
  } else if (mode === ProxyMode.BypassCN) {
    rules.push({ rule_set: ['geosite-cn', 'geoip-cn'], outbound: TAG_DIRECT });
  }
  // Global：除私有地址/自定义规则外全部走 proxy（final 已是 proxy）。

  const route: SbRoute = {
    rules: rules,
    final: finalOut,
    auto_detect_interface: true,
    // sing-box 1.12+ 必填：出站域名用本地 DNS 解析，避免绕回代理。
    default_domain_resolver: 'dns-local',
  };
  if (needsRuleSets(mode)) {
    const ruleSets: SbRuleSet[] = [
      remoteRuleSet('geosite-cn',
        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs'),
      remoteRuleSet('geoip-cn',
        'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs'),
    ];
    if (mode === ProxyMode.Rule) {
      ruleSets.push(remoteRuleSet('geosite-category-ads-all',
        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs'));
    }
    route.rule_set = ruleSets;
    route.default_http_client = 'rule-set-client';
  }
  return route;
}

/**
 * 生成完整 sing-box 配置 JSON 字符串。
 * selectedNodeId 缺省或找不到时 proxy 组不写 default（核心选
 * 第一个成员）；无节点时 proxy 组只含 direct 兜底，调用方应在
 * 连接前拦截并提示导入订阅，不要拿空配置去启动核心。
 */
export function generateConfig(
  nodes: NodeConfig[],
  selectedNodeId: string,
  mode: ProxyMode,
  options: ConfigGenOptions,
): string {
  const inbounds: SbInbound[] = [
    {
      type: 'mixed',
      tag: 'mixed-in',
      listen: '127.0.0.1',
      listen_port: options.mixedPort ?? 2080,
    },
  ];
  if (options.tunEnabled === true) {
    // 鸿蒙：VPN Kit 建立 TUN 后把 fd 交给核心；字段与 Dart 版
    // tun inbound 一致，fd 注入方式接核心时定稿（VpnCore.ets）。
    inbounds.push({
      type: 'tun',
      tag: 'tun-in',
      address: ['172.19.0.1/30'],
      auto_route: true,
      strict_route: true,
      stack: 'mixed',
    });
  }

  const memberTags: string[] = [];
  let defaultTag: string | undefined = undefined;
  for (const node of nodes) {
    memberTags.push(nodeTag(node));
    if (node.id === selectedNodeId) {
      defaultTag = nodeTag(node);
    }
  }
  const selector: SbOutbound = {
    type: 'selector',
    tag: TAG_PROXY,
    outbounds: memberTags.length > 0 ? memberTags : [TAG_DIRECT],
    default: defaultTag,
  };
  const outbounds: SbOutbound[] = [
    selector,
    { type: 'direct', tag: TAG_DIRECT },
    { type: 'block', tag: TAG_BLOCK },
  ];
  const endpoints: SbEndpoint[] = [];
  for (const node of nodes) {
    if (node.protocol === ProtocolType.WireGuard) {
      endpoints.push(nodeToEndpoint(node));
    } else {
      outbounds.push(nodeToOutbound(node));
    }
  }

  const clashPort: number = options.clashApiPort ?? 9090;
  const config: SbConfig = {
    log: { level: options.logLevel ?? 'info', timestamp: true },
    dns: {
      servers: [
        { type: 'https', tag: 'dns-remote', server: '1.1.1.1', detour: TAG_PROXY },
        { type: 'udp', tag: 'dns-local', server: '223.5.5.5' },
      ],
      final: mode === ProxyMode.Direct ? 'dns-local' : 'dns-remote',
    },
    inbounds: inbounds,
    outbounds: outbounds,
    route: buildRoute(mode, options),
  };
  if (clashPort > 0) {
    config.experimental = {
      clash_api: { external_controller: '127.0.0.1:' + clashPort.toString() },
      cache_file: { enabled: true },
    };
  }
  if (endpoints.length > 0) {
    config.endpoints = endpoints;
  }
  if (needsRuleSets(mode)) {
    // 只带本模式真正引用的远程规则集下载通道（理由见文件头）。
    config.http_clients = [{ tag: 'rule-set-client', detour: TAG_PROXY }];
  }
  // 注：undefined 字段在 JSON.stringify 时自动省略。
  return JSON.stringify(config);
}
