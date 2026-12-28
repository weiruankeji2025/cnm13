/**
 * cnm13 配置生成骨架：NodeConfig[] + 模式 → sing-box JSON 字符串。
 *
 * 与 Dart 核心对齐的接口约定（四端同一设计、各自实现）：
 *   generateConfig(nodes, selectedNodeId, mode, options) -> string(JSON)
 * 单元测试应覆盖每种协议至少 1 例，并与 Dart 版共用测试用例。
 *
 * 第一期状态：接口与主流字段映射已写，**未经 DevEco Studio 编译、
 * 未经 sing-box 核心校验**。规则集（geosite/geoip）文件路径、
 * TUN inbound 的 fd 传递方式在第二期接 VPN Kit 时定稿。
 * sing-box 为 GPL-3.0，署名见 docs/ARCHITECTURE.md。
 */
import {
  NodeConfig, ProtocolType, ProxyMode, RoutingRule, RuleAction,
} from './NodeModel';

/** 配置生成选项。 */
export interface ConfigGenOptions {
  /** 本地混合入站端口（socks+http），默认 2080。 */
  mixedPort?: number;
  /** 是否生成 TUN 入站（鸿蒙端由 VPN Kit 提供 fd，第二期定稿）。 */
  tunEnabled?: boolean;
  tunMtu?: number;
  /** 规则集文件目录（.srs），如应用沙箱 files/rules。 */
  ruleSetDir?: string;
  /** 自定义规则（第三期），按顺序优先于预置规则。 */
  customRules?: RoutingRule[];
  /** 日志级别：trace/debug/info/warn/error。 */
  logLevel?: string;
}

// ---- sing-box 配置结构（只声明本生成器用到的字段） ----

interface SbLog {
  level: string;
  timestamp: boolean;
}

interface SbInbound {
  type: string;
  tag: string;
  listen?: string;
  listen_port?: number;
  mtu?: number;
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

interface SbOutbound {
  type: string;
  tag: string;
  server?: string;
  server_port?: number;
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
  private_key?: string;
  peer_public_key?: string;
  pre_shared_key?: string;
  local_address?: string[];
  mtu?: number;
  tls?: SbTls;
  transport?: SbTransport;
  outbounds?: string[];   // selector 组
  default?: string;
}

interface SbRuleSet {
  type: string;
  tag: string;
  format: string;
  path: string;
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
  final: string;
  auto_detect_interface: boolean;
}

interface SbConfig {
  log: SbLog;
  inbounds: SbInbound[];
  outbounds: SbOutbound[];
  route: SbRoute;
}

/** 内置出站 tag（四端统一，勿改名，UI/日志靠它识别）。 */
export const TAG_PROXY: string = 'proxy';
export const TAG_DIRECT: string = 'direct';
export const TAG_BLOCK: string = 'block';

/** 节点 tag：node-<id 前 8 位>，保证唯一且不含特殊字符。 */
export function nodeTag(node: NodeConfig): string {
  return 'node-' + node.id.substring(0, 8);
}

function buildTls(node: NodeConfig): SbTls | undefined {
  if (node.tls === undefined || !node.tls.enabled) {
    return undefined;
  }
  const tls: SbTls = { enabled: true };
  tls.server_name = node.tls.serverName;
  tls.insecure = node.tls.insecure;
  tls.alpn = node.tls.alpn;
  if (node.tls.utlsFingerprint !== undefined) {
    tls.utls = { enabled: true, fingerprint: node.tls.utlsFingerprint };
  }
  if (node.tls.realityPublicKey !== undefined) {
    tls.reality = {
      enabled: true,
      public_key: node.tls.realityPublicKey,
      short_id: node.tls.realityShortId,
    };
  }
  return tls;
}

function buildTransport(node: NodeConfig): SbTransport | undefined {
  if (node.transport === undefined) {
    return undefined;
  }
  const transport: SbTransport = { type: node.transport.type };
  transport.path = node.transport.path;
  transport.service_name = node.transport.serviceName;
  if (node.transport.host !== undefined) {
    const headers: Record<string, string> = {};
    headers['Host'] = node.transport.host;
    transport.headers = headers;
  }
  return transport;
}

/** 单节点 → sing-box outbound。协议字段映射与 Dart 版保持一致。 */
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
      // TODO(二期): obfs salamander 字段结构按锁定核心版本核对后补。
      break;
    case ProtocolType.TUIC:
      outbound.uuid = node.uuid;
      outbound.password = node.password;
      outbound.congestion_control = node.congestionControl ?? 'bbr';
      outbound.udp_relay_mode = node.udpRelayMode ?? 'native';
      break;
    case ProtocolType.WireGuard:
      outbound.private_key = node.privateKey;
      outbound.peer_public_key = node.peerPublicKey;
      outbound.pre_shared_key = node.preSharedKey;
      outbound.local_address = node.localAddress;
      outbound.mtu = node.mtu;
      break;
    case ProtocolType.SOCKS:
    case ProtocolType.HTTP:
      outbound.username = node.username;
      outbound.password = node.password;
      break;
    default:
      break;
  }
  outbound.tls = buildTls(node);
  outbound.transport = buildTransport(node);
  return outbound;
}

function buildRoute(mode: ProxyMode, options: ConfigGenOptions): SbRoute {
  const rules: SbRouteRule[] = [];
  // 自定义规则优先（第三期数据，第一期接口先行）。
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
  // 局域网/私有地址始终直连。
  rules.push({ ip_is_private: true, outbound: TAG_DIRECT });

  const route: SbRoute = {
    rules: rules,
    final: TAG_PROXY,
    auto_detect_interface: true,
  };

  if (mode === ProxyMode.Direct) {
    route.final = TAG_DIRECT;
  } else if (mode === ProxyMode.BypassCN || mode === ProxyMode.Rule) {
    // 预置规则集：geosite-cn / geoip-cn 直连（.srs 随包或订阅更新）。
    // TODO(二期): 规则集来源与更新策略定稿；Rule 模式另加常用服务规则。
    const dir = options.ruleSetDir ?? 'rules';
    route.rule_set = [
      { type: 'local', tag: 'geosite-cn', format: 'binary', path: dir + '/geosite-cn.srs' },
      { type: 'local', tag: 'geoip-cn', format: 'binary', path: dir + '/geoip-cn.srs' },
    ];
    rules.push({ rule_set: ['geosite-cn', 'geoip-cn'], outbound: TAG_DIRECT });
    route.final = TAG_PROXY;
  }
  // Global：除私有地址外全部走 proxy（final 已是 proxy）。
  return route;
}

/**
 * 生成完整 sing-box 配置 JSON。
 * selectedNodeId 缺省或找不到时，proxy 组默认选第一个节点；
 * 无节点时 proxy 组为空——调用方应在连接前拦截并提示导入订阅。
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
    // 鸿蒙：VPN Kit 建立 TUN 后把 fd 交给核心；此处仅占位结构，
    // fd 注入方式（libbox 接口）第二期接核心时定稿，勿直接当可用配置。
    inbounds.push({
      type: 'tun',
      tag: 'tun-in',
      mtu: options.tunMtu ?? 9000,
      auto_route: true,
      strict_route: true,
      stack: 'system',
    });
  }

  const outbounds: SbOutbound[] = [];
  const memberTags: string[] = [];
  let defaultTag: string = '';
  for (const node of nodes) {
    outbounds.push(nodeToOutbound(node));
    memberTags.push(nodeTag(node));
    if (node.id === selectedNodeId) {
      defaultTag = nodeTag(node);
    }
  }
  if (defaultTag === '' && memberTags.length > 0) {
    defaultTag = memberTags[0];
  }
  outbounds.push({
    type: 'selector',
    tag: TAG_PROXY,
    outbounds: memberTags,
    default: defaultTag,
  });
  outbounds.push({ type: 'direct', tag: TAG_DIRECT });
  outbounds.push({ type: 'block', tag: TAG_BLOCK });

  const config: SbConfig = {
    log: { level: options.logLevel ?? 'info', timestamp: true },
    inbounds: inbounds,
    outbounds: outbounds,
    route: buildRoute(mode, options),
  };
  // 注：undefined 字段在 JSON.stringify 时自动省略。
  return JSON.stringify(config);
}
