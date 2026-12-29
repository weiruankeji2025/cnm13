/**
 * cnm13 鸿蒙端订阅/节点链接解析（纯逻辑，无系统 Kit 依赖）。
 *
 * 解析口径与 Dart 核心 packages/cnm13_core/lib/src/parse.dart 对齐：
 * - 节点链接 vmess:// vless:// trojan:// ss:// hysteria2://（hy2://）
 *   tuic:// socks://（socks5://）、带 userinfo 的 http(s):// 代理链接；
 * - 裸 base64 vmess 内容、裸 vmess JSON、多行链接批量粘贴；
 * - base64 订阅体（解码后递归，限深 2 层防套娃）；
 * - sing-box JSON 的 outbounds；
 * - Clash YAML 的 proxies（子集解析：扁平键值 + ws-opts /
 *   reality-opts / headers 一层嵌套；锚点、合并键等高级 YAML
 *   语法不支持，解析不到时返回空、由 UI 明确报错，不猜）。
 * 订阅 URL 拉取在 SubscriptionFetch.ets（依赖 NetworkKit）。
 *
 * 状态：未经 DevEco Studio 编译；解析逻辑已用 Node 跑等价 TS
 * 测试（含各协议链接、base64 订阅、Clash 子集、sing-box JSON）。
 * 无示例假节点：解析不到就是空列表。
 */
import {
  NodeConfig, ProtocolType, TlsOptions, TransportOptions, TransportType,
} from './NodeModel';

/** 导入框支持的格式说明（UI 提示文案共用）。 */
export const SUPPORTED_IMPORT_FORMATS: string =
  '支持：http/https 订阅链接，或节点链接 vmess:// vless:// trojan:// ' +
  'ss:// hysteria2:// tuic:// socks://，也支持裸 base64 的 vmess ' +
  '内容、多行链接批量粘贴、Clash YAML 与 sing-box JSON';

/** 导入输入的智能识别结果（与 Dart ImportKind 对应）。 */
export enum ImportKind {
  SubscriptionUrl = 'subscriptionUrl',
  Nodes = 'nodes',
  Unknown = 'unknown',
}

let idSeq: number = 0;

function newId(): string {
  idSeq += 1;
  return 'n' + Date.now().toString() + '-' + idSeq.toString();
}

// ---- base64 / UTF-8（纯实现，不依赖 Kit，ArkTS 与 Node 都能跑） ----

const B64_ALPHABET: string =
  'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function base64ToBytes(input: string): number[] {
  const clean: string = input.replace(/\s/g, '')
    .replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '');
  const bytes: number[] = [];
  let buffer: number = 0;
  let bits: number = 0;
  for (let i = 0; i < clean.length; i++) {
    const value: number = B64_ALPHABET.indexOf(clean.charAt(i));
    if (value < 0) {
      throw new Error('invalid base64');
    }
    buffer = (buffer << 6) | value;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes.push((buffer >> bits) & 0xFF);
    }
  }
  return bytes;
}

function utf8Decode(bytes: number[]): string {
  let out: string = '';
  let i: number = 0;
  while (i < bytes.length) {
    const b0: number = bytes[i];
    let codePoint: number = 0;
    let extra: number = 0;
    if (b0 < 0x80) {
      codePoint = b0;
    } else if ((b0 & 0xE0) === 0xC0) {
      codePoint = b0 & 0x1F;
      extra = 1;
    } else if ((b0 & 0xF0) === 0xE0) {
      codePoint = b0 & 0x0F;
      extra = 2;
    } else if ((b0 & 0xF8) === 0xF0) {
      codePoint = b0 & 0x07;
      extra = 3;
    } else {
      throw new Error('invalid utf8');
    }
    if (i + extra >= bytes.length && extra > 0) {
      throw new Error('invalid utf8');
    }
    for (let j = 1; j <= extra; j++) {
      const bx: number = bytes[i + j];
      if ((bx & 0xC0) !== 0x80) {
        throw new Error('invalid utf8');
      }
      codePoint = (codePoint << 6) | (bx & 0x3F);
    }
    out += String.fromCodePoint(codePoint);
    i += extra + 1;
  }
  return out;
}

function base64DecodeText(input: string): string {
  return utf8Decode(base64ToBytes(input));
}

// ---- URI 手工解析（不依赖 URL 全局对象，ArkTS 可用性未验证） ----

interface ParsedUri {
  scheme: string;
  userInfo: string;
  host: string;
  port: number;       // 0 = 未写端口
  query: Record<string, string>;
  fragment: string;
}

function safeDecode(text: string): string {
  try {
    return decodeURIComponent(text.replace(/\+/g, ' '));
  } catch (e) {
    return text;
  }
}

function parseUri(link: string): ParsedUri | undefined {
  const schemeEnd: number = link.indexOf('://');
  if (schemeEnd <= 0) {
    return undefined;
  }
  const scheme: string = link.substring(0, schemeEnd).toLowerCase();
  let rest: string = link.substring(schemeEnd + 3);
  let fragment: string = '';
  const hashIndex: number = rest.indexOf('#');
  if (hashIndex >= 0) {
    fragment = safeDecode(rest.substring(hashIndex + 1));
    rest = rest.substring(0, hashIndex);
  }
  const query: Record<string, string> = {};
  const queryIndex: number = rest.indexOf('?');
  if (queryIndex >= 0) {
    const queryText: string = rest.substring(queryIndex + 1);
    rest = rest.substring(0, queryIndex);
    for (const pair of queryText.split('&')) {
      if (pair.length === 0) {
        continue;
      }
      const eq: number = pair.indexOf('=');
      if (eq >= 0) {
        query[safeDecode(pair.substring(0, eq))] =
          safeDecode(pair.substring(eq + 1));
      } else {
        query[safeDecode(pair)] = '';
      }
    }
  }
  // 去掉 path（节点链接的 path 在 query 的 path 参数里）。
  const slashIndex: number = rest.indexOf('/');
  if (slashIndex >= 0) {
    rest = rest.substring(0, slashIndex);
  }
  let userInfo: string = '';
  const atIndex: number = rest.lastIndexOf('@');
  if (atIndex >= 0) {
    userInfo = safeDecode(rest.substring(0, atIndex));
    rest = rest.substring(atIndex + 1);
  }
  let host: string = rest;
  let port: number = 0;
  if (rest.startsWith('[')) {
    // IPv6 字面量 [::1]:443
    const closeIndex: number = rest.indexOf(']');
    if (closeIndex < 0) {
      return undefined;
    }
    host = rest.substring(1, closeIndex);
    if (rest.length > closeIndex + 1 && rest.charAt(closeIndex + 1) === ':') {
      port = parseInt(rest.substring(closeIndex + 2));
    }
  } else {
    const colonIndex: number = rest.lastIndexOf(':');
    if (colonIndex >= 0) {
      host = rest.substring(0, colonIndex);
      port = parseInt(rest.substring(colonIndex + 1));
    }
  }
  if (host.length === 0 || isNaN(port)) {
    return undefined;
  }
  const uri: ParsedUri = {
    scheme: scheme,
    userInfo: userInfo,
    host: host,
    port: port,
    query: query,
    fragment: fragment,
  };
  return uri;
}

function transportFrom(network: string, path: string | undefined,
  host: string | undefined): TransportOptions | undefined {
  switch (network) {
    case 'ws':
      return { type: TransportType.WS, path: path, host: host };
    case 'grpc':
      return { type: TransportType.GRPC, serviceName: path };
    case 'httpupgrade':
      return { type: TransportType.HTTPUpgrade, path: path, host: host };
    case 'quic':
      return { type: TransportType.QUIC };
    default:
      return undefined; // tcp 及其余不写 transport 段
  }
}

function tlsFrom(enabled: boolean, sni: string | undefined,
  insecure: boolean, alpn: string | undefined,
  fingerprint: string | undefined, realityPublicKey: string | undefined,
  realityShortId: string | undefined): TlsOptions | undefined {
  if (!enabled) {
    return undefined;
  }
  const tls: TlsOptions = {
    enabled: true,
    serverName: sni,
    insecure: insecure,
    alpn: alpn !== undefined && alpn.length > 0 ? alpn.split(',') : undefined,
    utlsFingerprint: fingerprint,
    realityPublicKey: realityPublicKey,
    realityShortId: realityShortId,
  };
  return tls;
}

// ---- vmess JSON（vmess:// 与裸 JSON 共用） ----

interface VmessJson {
  ps?: string;
  add?: string;
  port?: number | string;
  id?: string;
  aid?: number | string;
  net?: string;
  path?: string;
  host?: string;
  tls?: string;
  sni?: string;
  alpn?: string;
  fp?: string;
}

function nodeFromVmessJson(json: VmessJson,
  subscriptionId: string | undefined): NodeConfig | undefined {
  if (json.add === undefined || json.port === undefined) {
    return undefined;
  }
  const port: number = parseInt(json.port.toString());
  if (isNaN(port)) {
    return undefined;
  }
  const network: string = json.net ?? 'tcp';
  const node: NodeConfig = {
    id: newId(),
    name: json.ps ?? (json.add + ':' + port.toString()),
    protocol: ProtocolType.VMess,
    server: json.add,
    port: port,
    subscriptionId: subscriptionId,
    latencyMs: -1,
    uuid: json.id,
    alterId: parseInt((json.aid ?? 0).toString()) || 0,
    security: 'auto',
    tls: tlsFrom(json.tls === 'tls', json.sni ?? json.host, false,
      json.alpn, json.fp, undefined, undefined),
    transport: transportFrom(network, json.path, json.host),
  };
  return node;
}

function tryBareVmess(text: string,
  subscriptionId: string | undefined): NodeConfig | undefined {
  let jsonText: string | undefined = undefined;
  if (text.startsWith('{')) {
    jsonText = text;
  } else if (/^[A-Za-z0-9+/=_-]+$/.test(text) && text.length >= 20) {
    try {
      jsonText = base64DecodeText(text);
    } catch (e) {
      return undefined;
    }
  }
  if (jsonText === undefined || !jsonText.trimStart().startsWith('{')) {
    return undefined;
  }
  try {
    const json: VmessJson = JSON.parse(jsonText) as VmessJson;
    return nodeFromVmessJson(json, subscriptionId);
  } catch (e) {
    return undefined;
  }
}

// ---- 通用 URI 节点（vless/trojan/hysteria2/tuic/socks/http） ----

function nodeFromUri(uri: ParsedUri, protocol: ProtocolType,
  subscriptionId: string | undefined): NodeConfig {
  const q: Record<string, string> = uri.query;
  const security: string = q['security'] ?? '';
  const isTls: boolean = security === 'tls' || security === 'reality' ||
    protocol === ProtocolType.Trojan ||
    protocol === ProtocolType.Hysteria2 ||
    protocol === ProtocolType.TUIC ||
    uri.scheme === 'https';
  const port: number = uri.port > 0 ? uri.port : (isTls ? 443 : 80);
  const name: string = uri.fragment.length > 0
    ? uri.fragment : (uri.host + ':' + port.toString());
  const userParts: string[] = uri.userInfo.split(':');
  const node: NodeConfig = {
    id: newId(),
    name: name,
    protocol: protocol,
    server: uri.host,
    port: port,
    subscriptionId: subscriptionId,
    latencyMs: -1,
    flow: q['flow'],
    tls: tlsFrom(isTls, q['sni'] ?? q['peer'] ?? q['host'],
      q['allowInsecure'] === '1' || q['insecure'] === '1' ||
        q['allow_insecure'] === '1',
      q['alpn'], q['fp'], q['pbk'], q['sid']),
    transport: transportFrom(q['type'] ?? q['network'] ?? 'tcp',
      q['path'], q['host']),
  };
  switch (protocol) {
    case ProtocolType.VLESS:
      node.uuid = userParts[0];
      break;
    case ProtocolType.TUIC:
      node.uuid = userParts[0];
      node.password = userParts.length > 1
        ? userParts.slice(1).join(':') : undefined;
      node.congestionControl = q['congestion_control'] ?? q['congestion'];
      node.udpRelayMode = q['udp_relay_mode'];
      break;
    case ProtocolType.Trojan:
    case ProtocolType.Hysteria2:
      node.password = uri.userInfo;
      node.obfsType = q['obfs'];
      node.obfsPassword = q['obfs-password'];
      break;
    case ProtocolType.SOCKS:
    case ProtocolType.HTTP:
      if (userParts.length > 1) {
        node.username = userParts[0];
        node.password = userParts.slice(1).join(':');
      } else if (uri.userInfo.length > 0) {
        node.username = uri.userInfo;
      }
      break;
    default:
      break;
  }
  return node;
}

function nodeFromSs(link: string,
  subscriptionId: string | undefined): NodeConfig | undefined {
  let body: string = link.substring('ss://'.length);
  let name: string | undefined = undefined;
  const hashIndex: number = body.indexOf('#');
  if (hashIndex >= 0) {
    name = safeDecode(body.substring(hashIndex + 1));
    body = body.substring(0, hashIndex);
  }
  let plugin: string | undefined = undefined;
  let pluginOpts: string | undefined = undefined;
  const queryIndex: number = body.indexOf('?');
  if (queryIndex >= 0) {
    const queryText: string = body.substring(queryIndex + 1);
    body = body.substring(0, queryIndex);
    for (const pair of queryText.split('&')) {
      const eq: number = pair.indexOf('=');
      if (eq > 0 && pair.substring(0, eq) === 'plugin') {
        const pluginText: string = safeDecode(pair.substring(eq + 1));
        const semi: number = pluginText.indexOf(';');
        if (semi >= 0) {
          plugin = pluginText.substring(0, semi);
          pluginOpts = pluginText.substring(semi + 1);
        } else {
          plugin = pluginText;
        }
      }
    }
  }
  let method: string = '';
  let password: string = '';
  let hostPort: string = '';
  const atIndex: number = body.lastIndexOf('@');
  if (atIndex >= 0) {
    let userInfo: string = body.substring(0, atIndex);
    hostPort = body.substring(atIndex + 1);
    if (userInfo.indexOf(':') < 0) {
      userInfo = base64DecodeText(userInfo);
    }
    const colon: number = userInfo.indexOf(':');
    method = safeDecode(userInfo.substring(0, colon));
    password = safeDecode(userInfo.substring(colon + 1));
  } else {
    const decoded: string = base64DecodeText(body);
    const at: number = decoded.lastIndexOf('@');
    const colon: number = decoded.indexOf(':');
    method = decoded.substring(0, colon);
    password = decoded.substring(colon + 1, at);
    hostPort = decoded.substring(at + 1);
  }
  const hpColon: number = hostPort.lastIndexOf(':');
  const host: string = hostPort.substring(0, hpColon);
  const port: number = parseInt(hostPort.substring(hpColon + 1));
  if (host.length === 0 || isNaN(port) || method.length === 0) {
    return undefined;
  }
  const node: NodeConfig = {
    id: newId(),
    name: name ?? (host + ':' + port.toString()),
    protocol: ProtocolType.Shadowsocks,
    server: host,
    port: port,
    subscriptionId: subscriptionId,
    latencyMs: -1,
    password: password,
    method: method,
    plugin: plugin,
    pluginOpts: pluginOpts,
  };
  return node;
}

/** 解析单个节点链接；不支持/无效返回 undefined（不抛错给 UI）。 */
export function parseShareLink(link: string,
  subscriptionId?: string): NodeConfig | undefined {
  const text: string = link.trim();
  try {
    if (text.startsWith('vmess://')) {
      const json: VmessJson =
        JSON.parse(base64DecodeText(text.substring(8))) as VmessJson;
      return nodeFromVmessJson(json, subscriptionId);
    }
    if (text.startsWith('ss://')) {
      return nodeFromSs(text, subscriptionId);
    }
    const uri: ParsedUri | undefined = parseUri(text);
    if (uri !== undefined) {
      switch (uri.scheme) {
        case 'vless':
          return nodeFromUri(uri, ProtocolType.VLESS, subscriptionId);
        case 'trojan':
          return nodeFromUri(uri, ProtocolType.Trojan, subscriptionId);
        case 'hysteria2':
        case 'hy2':
          return nodeFromUri(uri, ProtocolType.Hysteria2, subscriptionId);
        case 'tuic':
          return nodeFromUri(uri, ProtocolType.TUIC, subscriptionId);
        case 'socks':
        case 'socks5':
          return nodeFromUri(uri, ProtocolType.SOCKS, subscriptionId);
        case 'http':
        case 'https':
          // 无 userinfo 的 http(s) 是订阅链接，不是代理节点；
          // 调用方 classifyImportInput 已先分流，这里只认带凭据的。
          if (uri.userInfo.length > 0) {
            return nodeFromUri(uri, ProtocolType.HTTP, subscriptionId);
          }
          return undefined;
        default:
          break;
      }
    }
    return tryBareVmess(text, subscriptionId);
  } catch (e) {
    return undefined;
  }
}

// ---- sing-box JSON outbounds ----

interface SingBoxTlsJson {
  enabled?: boolean;
  server_name?: string;
  insecure?: boolean;
  alpn?: string[];
  utls?: { enabled?: boolean; fingerprint?: string };
  reality?: { enabled?: boolean; public_key?: string; short_id?: string };
}

interface SingBoxTransportJson {
  type?: string;
  path?: string;
  headers?: Record<string, string>;
  service_name?: string;
}

interface SingBoxOutboundJson {
  type?: string;
  tag?: string;
  server?: string;
  server_port?: number;
  uuid?: string;
  password?: string;
  method?: string;
  flow?: string;
  username?: string;
  congestion_control?: string;
  private_key?: string;
  peer_public_key?: string;
  local_address?: string[];
  obfs?: { type?: string; password?: string };
  tls?: SingBoxTlsJson;
  transport?: SingBoxTransportJson;
}

interface SingBoxConfigJson {
  outbounds?: SingBoxOutboundJson[];
}

function protocolFromSingBoxType(type: string): ProtocolType | undefined {
  switch (type) {
    case 'vmess': return ProtocolType.VMess;
    case 'vless': return ProtocolType.VLESS;
    case 'shadowsocks': return ProtocolType.Shadowsocks;
    case 'trojan': return ProtocolType.Trojan;
    case 'hysteria2': return ProtocolType.Hysteria2;
    case 'tuic': return ProtocolType.TUIC;
    case 'wireguard': return ProtocolType.WireGuard;
    case 'socks': return ProtocolType.SOCKS;
    case 'http': return ProtocolType.HTTP;
    default: return undefined;
  }
}

export function parseSingBoxOutbounds(outbounds: SingBoxOutboundJson[],
  subscriptionId?: string): NodeConfig[] {
  const result: NodeConfig[] = [];
  for (const outbound of outbounds) {
    if (outbound.type === undefined || outbound.server === undefined) {
      continue;
    }
    const protocol: ProtocolType | undefined =
      protocolFromSingBoxType(outbound.type);
    if (protocol === undefined) {
      continue;
    }
    const port: number = outbound.server_port ?? 443;
    const node: NodeConfig = {
      id: newId(),
      name: outbound.tag ?? (outbound.server + ':' + port.toString()),
      protocol: protocol,
      server: outbound.server,
      port: port,
      subscriptionId: subscriptionId,
      latencyMs: -1,
      uuid: outbound.uuid,
      password: outbound.password,
      method: outbound.method,
      flow: outbound.flow,
      username: outbound.username,
      congestionControl: outbound.congestion_control,
      obfsType: outbound.obfs?.type,
      obfsPassword: outbound.obfs?.password,
      privateKey: outbound.private_key,
      peerPublicKey: outbound.peer_public_key,
      localAddress: outbound.local_address,
    };
    if (outbound.tls !== undefined && outbound.tls.enabled === true) {
      node.tls = {
        enabled: true,
        serverName: outbound.tls.server_name,
        insecure: outbound.tls.insecure ?? false,
        alpn: outbound.tls.alpn,
        utlsFingerprint: outbound.tls.utls?.fingerprint,
        realityPublicKey: outbound.tls.reality?.public_key,
        realityShortId: outbound.tls.reality?.short_id,
      };
    }
    if (outbound.transport !== undefined &&
      outbound.transport.type !== undefined) {
      node.transport = transportFrom(outbound.transport.type,
        outbound.transport.service_name ?? outbound.transport.path,
        outbound.transport.headers?.['Host']);
    }
    result.push(node);
  }
  return result;
}

// ---- Clash YAML 子集 ----

interface ClashProxyRaw {
  fields: Record<string, string>;
  wsOpts: Record<string, string>;
  realityOpts: Record<string, string>;
  headers: Record<string, string>;
}

function stripYamlValue(value: string): string {
  let text: string = value.trim();
  // 去掉行尾注释（值本身含 # 时须带引号，子集解析不处理该情形）。
  if (!text.startsWith('"') && !text.startsWith("'")) {
    const hashIndex: number = text.indexOf(' #');
    if (hashIndex >= 0) {
      text = text.substring(0, hashIndex).trim();
    }
  }
  if (text.length >= 2 &&
    ((text.startsWith('"') && text.endsWith('"')) ||
      (text.startsWith("'") && text.endsWith("'")))) {
    text = text.substring(1, text.length - 1);
  }
  return text;
}

function splitYamlKeyValue(line: string): string[] | undefined {
  const colon: number = line.indexOf(':');
  if (colon <= 0) {
    return undefined;
  }
  const key: string = line.substring(0, colon).trim();
  const value: string = stripYamlValue(line.substring(colon + 1));
  return [key, value];
}

/**
 * Clash YAML 子集解析：只认 proxies: 列表里的扁平键值与
 * ws-opts / reality-opts / headers 一层嵌套。锚点、流式映射
 * （{name: x, ...}）等写法解析不到就跳过，不猜、不造节点。
 */
export function parseClashYaml(text: string,
  subscriptionId?: string): NodeConfig[] {
  const raws: ClashProxyRaw[] = [];
  let inProxies: boolean = false;
  let current: ClashProxyRaw | undefined = undefined;
  let section: string = ''; // '' | 'ws-opts' | 'reality-opts' | 'headers'
  for (const rawLine of text.split('\n')) {
    const line: string = rawLine.replace(/\r$/, '');
    if (line.trim().length === 0 || line.trim().startsWith('#')) {
      continue;
    }
    const indent: number = line.length - line.trimStart().length;
    const trimmed: string = line.trim();
    if (indent === 0) {
      inProxies = trimmed.startsWith('proxies:');
      current = undefined;
      section = '';
      continue;
    }
    if (!inProxies) {
      continue;
    }
    if (trimmed.startsWith('- ')) {
      current = { fields: {}, wsOpts: {}, realityOpts: {}, headers: {} };
      raws.push(current);
      section = '';
      const rest: string = trimmed.substring(2).trim();
      if (rest.length > 0) {
        const kv: string[] | undefined = splitYamlKeyValue(rest);
        if (kv !== undefined) {
          current.fields[kv[0]] = kv[1];
        }
      }
      continue;
    }
    if (current === undefined) {
      continue;
    }
    const kv: string[] | undefined = splitYamlKeyValue(trimmed);
    if (kv === undefined) {
      continue;
    }
    if (kv[1].length === 0 &&
      (kv[0] === 'ws-opts' || kv[0] === 'reality-opts' ||
        kv[0] === 'headers')) {
      section = kv[0];
      continue;
    }
    if (section === 'ws-opts') {
      current.wsOpts[kv[0]] = kv[1];
    } else if (section === 'reality-opts') {
      current.realityOpts[kv[0]] = kv[1];
    } else if (section === 'headers') {
      current.headers[kv[0]] = kv[1];
    } else {
      current.fields[kv[0]] = kv[1];
      section = '';
    }
  }

  const result: NodeConfig[] = [];
  for (const raw of raws) {
    const f: Record<string, string> = raw.fields;
    let protocol: ProtocolType | undefined = undefined;
    switch (f['type']) {
      case 'vmess': protocol = ProtocolType.VMess; break;
      case 'vless': protocol = ProtocolType.VLESS; break;
      case 'ss': protocol = ProtocolType.Shadowsocks; break;
      case 'trojan': protocol = ProtocolType.Trojan; break;
      case 'hysteria2':
      case 'hy2': protocol = ProtocolType.Hysteria2; break;
      case 'tuic': protocol = ProtocolType.TUIC; break;
      case 'wireguard': protocol = ProtocolType.WireGuard; break;
      case 'socks5': protocol = ProtocolType.SOCKS; break;
      case 'http': protocol = ProtocolType.HTTP; break;
      default: break;
    }
    const port: number = parseInt(f['port'] ?? '');
    if (protocol === undefined || f['server'] === undefined || isNaN(port)) {
      continue;
    }
    const isTls: boolean = f['tls'] === 'true' ||
      protocol === ProtocolType.Trojan ||
      protocol === ProtocolType.Hysteria2;
    const node: NodeConfig = {
      id: newId(),
      name: f['name'] ?? (f['server'] + ':' + port.toString()),
      protocol: protocol,
      server: f['server'],
      port: port,
      subscriptionId: subscriptionId,
      latencyMs: -1,
      uuid: f['uuid'],
      password: f['password'],
      method: f['cipher'],
      flow: f['flow'],
      alterId: parseInt(f['alterId'] ?? '0') || 0,
      obfsType: f['obfs'],
      obfsPassword: f['obfs-password'],
      privateKey: f['private-key'],
      peerPublicKey: f['public-key'],
      localAddress: f['ip'] !== undefined ? [f['ip']] : undefined,
      tls: tlsFrom(isTls, f['sni'] ?? f['servername'],
        f['skip-cert-verify'] === 'true', f['alpn'],
        f['client-fingerprint'], raw.realityOpts['public-key'],
        raw.realityOpts['short-id']),
      transport: transportFrom(f['network'] ?? 'tcp',
        raw.wsOpts['path'], raw.headers['Host']),
    };
    result.push(node);
  }
  return result;
}

// ---- 订阅体总入口 ----

function parseSubscriptionDepth(content: string,
  subscriptionId: string | undefined, depth: number): NodeConfig[] {
  const text: string = content.trim();
  if (text.length === 0 || depth > 2) {
    return [];
  }
  if (text.startsWith('{')) {
    try {
      const json: SingBoxConfigJson = JSON.parse(text) as SingBoxConfigJson;
      if (json.outbounds !== undefined) {
        return parseSingBoxOutbounds(json.outbounds, subscriptionId);
      }
      const vmess: NodeConfig | undefined = tryBareVmess(text, subscriptionId);
      if (vmess !== undefined) {
        return [vmess];
      }
    } catch (e) {
      // 不是 JSON，继续按链接/base64 尝试。
    }
  }
  if (text.indexOf('proxies:') >= 0) {
    const clashNodes: NodeConfig[] = parseClashYaml(text, subscriptionId);
    if (clashNodes.length > 0) {
      return clashNodes;
    }
  }
  const tokens: string[] = text.split(/\s+/)
    .filter((token: string) => token.length > 0);
  const nodes: NodeConfig[] = [];
  for (const token of tokens) {
    const node: NodeConfig | undefined = parseShareLink(token, subscriptionId);
    if (node !== undefined) {
      nodes.push(node);
    }
  }
  if (nodes.length > 0) {
    return nodes;
  }
  // 整体是 base64 订阅体：解码后递归（链接列表/Clash/JSON 都可能）。
  try {
    const decoded: string = base64DecodeText(text.replace(/\s/g, ''));
    if (decoded.trim() !== text) {
      return parseSubscriptionDepth(decoded, subscriptionId, depth + 1);
    }
  } catch (e) {
    // 不是 base64，落到空结果。
  }
  return [];
}

/** 解析订阅内容或直接粘贴的链接文本；解析不到返回空数组。 */
export function parseSubscription(content: string,
  subscriptionId?: string): NodeConfig[] {
  return parseSubscriptionDepth(content, subscriptionId, 0);
}

/** 智能识别导入框输入：订阅 URL / 节点文本 / 识别不了。 */
export function classifyImportInput(input: string): ImportKind {
  const text: string = input.trim();
  if (text.length === 0) {
    return ImportKind.Unknown;
  }
  const tokens: string[] = text.split(/\s+/)
    .filter((token: string) => token.length > 0);
  if (tokens.length === 1) {
    const uri: ParsedUri | undefined = parseUri(tokens[0]);
    if (uri !== undefined &&
      (uri.scheme === 'http' || uri.scheme === 'https') &&
      uri.host.length > 0 && uri.userInfo.length === 0) {
      return ImportKind.SubscriptionUrl;
    }
  }
  if (parseSubscription(text).length > 0) {
    return ImportKind.Nodes;
  }
  return ImportKind.Unknown;
}
