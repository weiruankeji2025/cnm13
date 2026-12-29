/**
 * cnm13 鸿蒙端核心数据模型（第一期骨架，未构建验证）。
 *
 * 字段与 Flutter/Dart 核心对齐：同一份订阅解析与配置生成测试用例
 * 应能在 Dart 版与本 ArkTS 版得到等价结果。字段增删必须四端同步，
 * 并同步更新 docs/ARCHITECTURE.md 的数据流说明。
 *
 * 约定：
 * - 所有时间戳为毫秒（Unix epoch ms）。
 * - latencyMs = -1 表示未测速，-2 表示超时/失败。
 * - 可选字段缺省即不写入 sing-box 配置（见 ConfigGen.ets）。
 */

/** 节点协议（与方案 §2.2 一致，sing-box 原生支持范围）。 */
export enum ProtocolType {
  VMess = 'vmess',
  VLESS = 'vless',
  Shadowsocks = 'shadowsocks',
  Trojan = 'trojan',
  Hysteria2 = 'hysteria2',
  TUIC = 'tuic',
  WireGuard = 'wireguard',
  SOCKS = 'socks',
  HTTP = 'http',
}

/** 四种连接模式（方案 §2.4），四端一致。 */
export enum ProxyMode {
  /** 全局：全部走选中节点。 */
  Global = 'global',
  /** 绕过大陆：大陆域名/IP 直连，其余走节点。 */
  BypassCN = 'bypass_cn',
  /** 规则：按分流规则集判定。 */
  Rule = 'rule',
  /** 直连：不走节点。 */
  Direct = 'direct',
}

/** 主题模式：默认亮色，可切换深色/跟随系统，四端一致并记住选择。 */
export enum ThemeMode {
  Light = 'light',
  Dark = 'dark',
  System = 'system',
}

/** 传输层类型（VMess/VLESS/Trojan 等的 transport）。 */
export enum TransportType {
  TCP = 'tcp',
  WS = 'ws',
  GRPC = 'grpc',
  HTTPUpgrade = 'httpupgrade',
  QUIC = 'quic',
}

/** TLS / Reality 相关字段。 */
export interface TlsOptions {
  enabled: boolean;
  serverName?: string;        // SNI
  insecure?: boolean;         // 跳过证书校验（默认 false）
  alpn?: string[];
  utlsFingerprint?: string;   // 如 'chrome'
  realityPublicKey?: string;  // Reality 公钥（VLESS）
  realityShortId?: string;    // Reality short_id
}

/** 传输层字段。 */
export interface TransportOptions {
  type: TransportType;
  path?: string;              // ws / httpupgrade 路径
  host?: string;              // ws Host 头
  serviceName?: string;       // grpc service_name
}

/**
 * 单个节点。协议专属字段按需填写，其余留空。
 * tag 在生成配置时由 ConfigGen 保证唯一（同名节点加后缀）。
 */
export interface NodeConfig {
  id: string;                 // 本地唯一 ID（UUID）
  name: string;               // 显示名（订阅节点名）
  protocol: ProtocolType;
  server: string;             // 地址（域名或 IP）
  port: number;
  subscriptionId?: string;    // 所属订阅，手动节点为空
  favorite?: boolean;         // 收藏/置顶
  latencyMs: number;          // -1 未测速，-2 超时

  // VMess / VLESS / TUIC
  uuid?: string;
  // VMess
  alterId?: number;
  security?: string;          // VMess 加密方式，如 'auto' / 'aes-128-gcm'
  // VLESS
  flow?: string;              // 如 'xtls-rprx-vision'
  // Shadowsocks / Trojan / Hysteria2 / TUIC / SOCKS / HTTP
  password?: string;
  // Shadowsocks
  method?: string;            // 如 'aes-256-gcm' / '2022-blake3-aes-128-gcm'
  plugin?: string;            // 如 'obfs-local'
  pluginOpts?: string;
  // Hysteria2
  obfsType?: string;          // 如 'salamander'（与 Dart ProxyNode.obfs 对应）
  obfsPassword?: string;      // salamander obfs 密码
  upMbps?: number;
  downMbps?: number;
  // TUIC
  congestionControl?: string; // 如 'bbr'
  udpRelayMode?: string;      // 如 'native'
  // WireGuard
  privateKey?: string;
  peerPublicKey?: string;
  preSharedKey?: string;
  localAddress?: string[];    // 如 ['172.16.0.2/32']
  mtu?: number;
  // SOCKS / HTTP
  username?: string;

  tls?: TlsOptions;
  transport?: TransportOptions;
}

/** 订阅来源。 */
export interface Subscription {
  id: string;
  name: string;
  url: string;
  updatedAtMs: number;        // 上次更新时间，0 = 从未
  autoUpdateHours: number;    // 0 = 不自动更新
  uploadBytes?: number;       // 订阅响应头解析的已用上行
  downloadBytes?: number;     // 已用下行
  totalBytes?: number;        // 总流量，0/缺省 = 不限或未知
  expireAtMs?: number;        // 到期时间
}

/** 策略组类型（第三期实现，模型先行）。 */
export enum GroupType {
  LowestLatency = 'urltest',   // sing-box urltest
  Failover = 'selector',       // 首期以 selector + 手动/自动切换近似
  LoadBalance = 'loadbalance', // 视核心版本支持情况
}

export interface ProxyGroup {
  id: string;
  name: string;
  type: GroupType;
  memberNodeIds: string[];
  filterRegex?: string;        // 按节点名正则自动加入
  subscriptionIds?: string[];  // 限定来源订阅
}

/** 自定义分流规则（第三期实现，模型先行）。 */
export enum RuleAction {
  Direct = 'direct',
  Proxy = 'proxy',
  Block = 'block',
}

export interface RoutingRule {
  id: string;
  domainSuffix?: string[];     // 域名后缀
  domainKeyword?: string[];    // 域名关键词
  ipCidr?: string[];           // IP CIDR
  action: RuleAction;
  enabled: boolean;
}

/** 连接状态（UI 展示与流量统计）。 */
export enum ConnectionState {
  Disconnected = 'disconnected',
  Connecting = 'connecting',
  Connected = 'connected',
  Disconnecting = 'disconnecting',
  Error = 'error',
}

export interface TrafficStats {
  uploadBytesPerSec: number;
  downloadBytesPerSec: number;
  uploadTotalBytes: number;
  downloadTotalBytes: number;
  connectedSinceMs: number;    // 0 = 未连接
}

/** 应用设置（持久化键名四端统一，见 ARCHITECTURE.md）。 */
export interface AppSettings {
  themeMode: ThemeMode;        // 默认 Light
  proxyMode: ProxyMode;        // 默认 BypassCN
  selectedNodeId?: string;
  tunEnabled: boolean;         // TUN 开关（与四模式叠加）
  systemProxyEnabled: boolean; // 桌面端；移动端忽略
  autoReconnect: boolean;
  language: string;            // 'zh-CN' | 'en'
}

/** 默认设置：亮色主题 + 绕过大陆（新手默认，方案 §7）。 */
export function defaultSettings(): AppSettings {
  const settings: AppSettings = {
    themeMode: ThemeMode.Light,
    proxyMode: ProxyMode.BypassCN,
    tunEnabled: true,
    systemProxyEnabled: false,
    autoReconnect: true,
    language: 'zh-CN',
  };
  return settings;
}

/** 延迟着色分档（方案 §2.3）：绿 <150ms，黄 <400ms，红 ≥400ms/超时。 */
export enum LatencyLevel {
  Unknown = 'unknown',
  Good = 'good',
  Fair = 'fair',
  Bad = 'bad',
}

export function latencyLevel(latencyMs: number): LatencyLevel {
  if (latencyMs === -1) {
    return LatencyLevel.Unknown;
  }
  if (latencyMs < 0 || latencyMs >= 400) {
    return LatencyLevel.Bad;
  }
  if (latencyMs < 150) {
    return LatencyLevel.Good;
  }
  return LatencyLevel.Fair;
}
