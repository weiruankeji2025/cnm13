import 'dart:convert';

import 'config_gen.dart';
import 'node.dart';
import 'policy.dart';

/// Xray-core 配置生成（v0.8.0 双核心第二核心）。
///
/// 核心为 Xray-core（MPL-2.0，https://github.com/XTLS/Xray-core），
/// 固定 v26.12.22：该版本已移除 outbound 的 vnext/servers 嵌套格式，
/// 本生成器一律输出 flat settings（address/port/id... 平铺），
/// 已用官方 v26.12.22 二进制 `xray run -test` 本机校验通过
/// （mixed 入站、XHTTP+REALITY、mKCP、Hysteria2、WireGuard、
/// balancer+observatory、Stats API 均覆盖）。
///
/// 与 sing-box 路径的差异（如实）：
/// - 策略组自动选择用 Xray balancer(leastPing)+observatory 实现，
///   手动组/直选把选中节点克隆为 tag=proxy 的 outbound；
/// - 链式代理用 streamSettings.sockopt.dialerProxy 指向入口节点
///   （v26.12.22 已移除 outbound proxySettings，本机实测报错后改）；
/// - 流量统计走 Stats API（dokodemo-door 入站 + statsquery），
///   没有 Clash API，真实延迟改走经代理 HTTP 探测；
/// - TUN 暂不支持（路线图第 4 项单独做），开 TUN 时上层明确报错；
/// - multiplex/tcpFastOpen/tlsFragment 是 sing-box 专有设置，Xray 下忽略；
/// - DNS 远程服务器走 DoH（https://remoteDnsServer/dns-query），
///   本地服务器直连；不做 sing-box 式 detour 分流。

/// Xray Stats API 本机端口（dokodemo-door 入站）。
const int kXrayApiPort = 10085;

/// 节点是否必须用 Xray 核心（sing-box 不支持的传输）。
bool nodeRequiresXray(ProxyNode n) =>
    n.network == 'xhttp' || n.network == 'splithttp' || n.network == 'kcp';

/// 节点在指定核心下能否连接；不能时返回中文原因，能时返回 null。
String? coreSupportError(ProxyNode n, CoreKind kind) {
  if (kind == CoreKind.singBox) {
    if (n.network == 'kcp') {
      return '节点「${n.name}」使用 mKCP 传输，sing-box 核心不支持，'
          '请在设置里切换到 Xray 核心（Windows）再连接。';
    }
    if (n.network == 'xhttp' || n.network == 'splithttp') {
      return '节点「${n.name}」使用 XHTTP 传输，这是 Xray 专有协议，'
          'sing-box 核心不支持，请在设置里切换到 Xray 核心（Windows）再连接。';
    }
    return null;
  }
  // Xray：TUIC/AnyTLS 无对应 outbound（v26.12.22 实测 unknown config id）。
  if (n.protocol == Protocol.tuic) {
    return '节点「${n.name}」是 TUIC 协议，Xray 核心不支持，'
        '请切换回 sing-box 核心再连接。';
  }
  if (n.protocol == Protocol.anytls) {
    return '节点「${n.name}」是 AnyTLS 协议，Xray 核心不支持，'
        '请切换回 sing-box 核心再连接。';
  }
  if (n.network == 'quic') {
    return '节点「${n.name}」使用 QUIC 传输，Xray 核心已移除该传输，'
        '请切换回 sing-box 核心再连接。';
  }
  return null;
}

/// 生成 Xray 配置 JSON（Map）。参数与 [generateSingBoxConfig] 对齐，
/// 便于上层按核心切换调用。选中节点在 Xray 下不可用时抛 [ArgumentError]，
/// 列表里其他不可用节点直接不生成 outbound（不拖垮整份配置）。
Map<String, dynamic> generateXrayConfig(
    List<ProxyNode> nodes, String? selectedId, ProxyMode mode,
    {ConfigOptions options = const ConfigOptions(),
    List<StrategyGroup> groups = const [],
    String? activeGroupId,
    ChainConfig? chain,
    List<CustomRule> customRules = const []}) {
  final chainError = chain?.validate(nodes);
  if (chainError != null) throw ArgumentError(chainError);
  for (final rule in customRules.where((r) => r.enabled)) {
    final error = rule.validate();
    if (error != null) {
      throw ArgumentError('自定义分流规则无效（${rule.value}）：$error');
    }
  }
  final chainOn = chain != null && chain.enabled;
  final usable = [
    for (final n in nodes)
      if (coreSupportError(n, CoreKind.xray) == null) n,
  ];
  final selected = nodes.where((n) => n.id == selectedId).firstOrNull;
  if (selected != null) {
    final err = coreSupportError(selected, CoreKind.xray);
    if (err != null) throw ArgumentError(err);
  }

  // 顶层出口：链式 > 生效策略组 > 直选节点，与 sing-box 路径同优先级。
  // auto 组用 balancer，其余把目标节点克隆为 tag=proxy。
  String? balancerTag;
  ProxyNode? proxyNode = selected;
  String? proxySettingsTag;
  List<ProxyNode> balancerMembers = const [];
  StrategyGroup? activeGroup;
  if (chainOn) {
    proxyNode = nodes.firstWhere((n) => n.id == chain.exitNodeId);
    final entry = nodes.firstWhere((n) => n.id == chain.entryNodeId);
    for (final n in [proxyNode, entry]) {
      final err = coreSupportError(n, CoreKind.xray);
      if (err != null) throw ArgumentError(err);
    }
    proxySettingsTag = entry.tag;
  } else if (groups.isNotEmpty) {
    activeGroup = groups.where((g) => g.id == activeGroupId).firstOrNull ??
        groups.where((g) => g.kind == StrategyKind.manual).firstOrNull ??
        groups.first;
    final members = [
      for (final n in activeGroup.members(nodes))
        if (coreSupportError(n, CoreKind.xray) == null) n,
    ];
    if (activeGroup.kind == StrategyKind.auto && members.isNotEmpty) {
      balancerTag = 'auto-balancer';
      balancerMembers = members;
      proxyNode = null;
    } else if (members.isNotEmpty) {
      final preferredId = activeGroup.selectedNodeId ?? selectedId;
      proxyNode =
          members.where((n) => n.id == preferredId).firstOrNull ?? members.first;
    }
  }
  proxyNode ??= usable.firstOrNull;

  final outbounds = <Map<String, dynamic>>[
    if (proxyNode != null)
      _outbound(proxyNode,
          tag: 'proxy', proxySettingsTag: proxySettingsTag),
    {'tag': 'direct', 'protocol': 'freedom'},
    {'tag': 'block', 'protocol': 'blackhole'},
    for (final n in usable) _outbound(n),
  ];

  final rules = <Map<String, dynamic>>[
    {'type': 'field', 'inboundTag': ['api'], 'outboundTag': 'api'},
    if (!options.udpEnabled)
      {'type': 'field', 'network': 'udp', 'outboundTag': 'block'},
    for (final rule in customRules.where((r) => r.enabled))
      _customRule(rule),
    {'type': 'field', 'ip': ['geoip:private'], 'outboundTag': 'direct'},
  ];
  switch (mode) {
    case ProxyMode.global:
      break;
    case ProxyMode.direct:
      break;
    case ProxyMode.bypassCn:
      rules.addAll([
        {'type': 'field', 'domain': ['geosite:cn'], 'outboundTag': 'direct'},
        {'type': 'field', 'ip': ['geoip:cn'], 'outboundTag': 'direct'},
      ]);
    case ProxyMode.rule:
      rules.addAll([
        {
          'type': 'field',
          'domain': ['geosite:category-ads-all'],
          'outboundTag': 'block'
        },
        {'type': 'field', 'domain': ['geosite:cn'], 'outboundTag': 'direct'},
        {'type': 'field', 'ip': ['geoip:cn'], 'outboundTag': 'direct'},
      ]);
  }
  // QUIC 阻断只保留全局模式（v1.1.8，同 sing-box 配置）：
  // 绕过大陆/规则模式下 geoip/geosite 漏判的国内 QUIC
  // （微信 HTTPDNS 直连 IP 等）被 block 后反复重试；
  // 境外 QUIC 经 final 走代理，节点 UDP 不通应用自回退。
  if (options.udpEnabled && mode == ProxyMode.global) {
    rules.add(
        {'type': 'field', 'network': 'udp', 'port': '443', 'outboundTag': 'block'});
  }
  // 兜底规则：Xray 无 final 字段，靠最后一条全匹配规则定出口。
  final finalTag = mode == ProxyMode.direct
      ? 'direct'
      : (proxyNode == null && balancerTag == null ? 'direct' : 'proxy');
  rules.add({
    'type': 'field',
    'network': 'tcp,udp',
    if (mode != ProxyMode.direct && balancerTag != null)
      'balancerTag': balancerTag
    else
      'outboundTag': finalTag,
  });

  return {
    'log': {'loglevel': _logLevel(options.logLevel)},
    'api': {
      'tag': 'api',
      'services': ['StatsService'],
    },
    'stats': <String, dynamic>{},
    'policy': {
      'system': {
        'statsInboundUplink': true,
        'statsInboundDownlink': true,
        'statsOutboundUplink': true,
        'statsOutboundDownlink': true,
      },
    },
    'dns': {
      'servers': [
        if (mode != ProxyMode.direct)
          {
            'address': 'https://${options.remoteDnsServer}/dns-query',
            'skipFallback': true,
          },
        options.localDnsServer,
      ],
      'queryStrategy': _queryStrategy(options.dnsStrategy),
    },
    'inbounds': [
      {
        'tag': 'mixed-in',
        'listen': options.allowLan ? '0.0.0.0' : '127.0.0.1',
        'port': options.mixedPort,
        'protocol': 'mixed',
        'settings': {'auth': 'noauth', 'udp': options.udpEnabled},
        if (options.sniff)
          'sniffing': {
            'enabled': true,
            'destOverride': ['http', 'tls', 'quic'],
          },
      },
      {
        'tag': 'api',
        'listen': '127.0.0.1',
        'port': kXrayApiPort,
        'protocol': 'dokodemo-door',
        'settings': {'address': '127.0.0.1'},
      },
    ],
    'outbounds': outbounds,
    if (balancerTag != null && activeGroup != null)
      'observatory': {
        'subjectSelector': [for (final n in balancerMembers) n.tag],
        'pingConfig': {
          'destination': activeGroup.testUrl,
          'interval': '${activeGroup.intervalSeconds}s',
          'sampling': 2,
          'timeout': '5s',
        },
      },
    'routing': {
      'domainStrategy': 'IPIfNonMatch',
      if (balancerTag != null)
        'balancers': [
          {
            'tag': balancerTag,
            'selector': [for (final n in balancerMembers) n.tag],
            'strategy': {'type': 'leastPing'},
          },
        ],
      'rules': rules,
    },
  };
}

String _logLevel(String level) => switch (level) {
      'debug' => 'debug',
      'info' => 'info',
      _ => 'warning',
    };

String _queryStrategy(String strategy) => switch (strategy) {
      'ipv4_only' => 'UseIPv4',
      'ipv6_only' => 'UseIPv6',
      'prefer_ipv6' => 'UseIPv6',
      _ => 'UseIPv4',
    };

Map<String, dynamic> _customRule(CustomRule rule) {
  final base = <String, dynamic>{
    'type': 'field',
    'outboundTag': rule.action.outboundTag,
  };
  switch (rule.matchType) {
    case RuleMatchType.domainSuffix:
      base['domain'] = ['domain:${rule.normalizedValue}'];
    case RuleMatchType.domainKeyword:
      base['domain'] = ['keyword:${rule.normalizedValue}'];
    case RuleMatchType.ipCidr:
      base['ip'] = [rule.normalizedValue];
  }
  return base;
}

Map<String, dynamic> _outbound(ProxyNode n,
    {String? tag, String? proxySettingsTag}) {
  final settings = <String, dynamic>{};
  final stream = <String, dynamic>{};
  switch (n.protocol) {
    case Protocol.vmess:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        'id': n.uuid,
        'alterId': n.alterId ?? 0,
        'security': n.security ?? 'auto',
      });
    case Protocol.vless:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        'id': n.uuid,
        'encryption': 'none',
        if (n.flow != null && n.flow!.isNotEmpty) 'flow': n.flow,
      });
    case Protocol.trojan:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        'password': n.password,
      });
    case Protocol.shadowsocks:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        'method': n.method,
        'password': n.password,
      });
    case Protocol.socks:
    case Protocol.http:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        if (n.password != null && n.password!.isNotEmpty) 'user': n.uuid ?? '',
        if (n.password != null && n.password!.isNotEmpty) 'pass': n.password,
      });
    case Protocol.hysteria2:
      settings.addAll({
        'address': n.server,
        'port': n.port,
        'version': 2,
      });
    case Protocol.wireguard:
      settings.addAll({
        'secretKey': n.privateKey,
        if (n.localAddress != null) 'address': [n.localAddress],
        'peers': [
          {
            'publicKey': n.peerPublicKey,
            'endpoint': '${n.server}:${n.port}',
            'allowedIPs': ['0.0.0.0/0', '::/0'],
          },
        ],
        'mtu': 1280,
      });
    case Protocol.tuic:
    case Protocol.anytls:
      // coreSupportError 已拦截，走到这里说明调用方漏检，明确抛错。
      throw ArgumentError(coreSupportError(n, CoreKind.xray)!);
  }

  // 传输层（hysteria2/wireguard 自带传输，不走 network 映射）。
  if (n.protocol == Protocol.hysteria2) {
    stream['network'] = 'hysteria';
    stream['hysteriaSettings'] = {'version': 2, 'auth': n.password};
    if (n.obfs != null && n.obfs!.isNotEmpty) {
      if (n.obfs != 'salamander') {
        throw ArgumentError(
            '节点「${n.name}」Hysteria2 混淆类型 ${n.obfs}，Xray 核心只支持 salamander。');
      }
      stream['finalmask'] = {
        'udp': [
          {
            'type': 'salamander',
            'settings': {'password': n.obfsPassword ?? ''},
          },
        ],
      };
    }
  } else if (n.protocol != Protocol.wireguard &&
      n.protocol != Protocol.shadowsocks) {
    switch (n.network) {
      case 'ws':
        stream['network'] = 'ws';
        stream['wsSettings'] = {
          if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
          if (n.host != null && n.host!.isNotEmpty) 'host': n.host,
        };
      case 'grpc':
        stream['network'] = 'grpc';
        stream['grpcSettings'] = {
          if (n.path != null && n.path!.isNotEmpty) 'serviceName': n.path,
          if (n.host != null && n.host!.isNotEmpty) 'authority': n.host,
        };
      case 'xhttp':
      case 'splithttp':
        stream['network'] = 'xhttp';
        stream['xhttpSettings'] = {
          if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
          if (n.host != null && n.host!.isNotEmpty) 'host': n.host,
          if (n.transportMode != null && n.transportMode!.isNotEmpty)
            'mode': n.transportMode,
          if (n.extra != null && n.extra!.isNotEmpty)
            'extra': _parseExtra(n),
        };
      case 'kcp':
        stream['network'] = 'kcp';
        stream['kcpSettings'] = {
          if (n.seed != null && n.seed!.isNotEmpty) 'seed': n.seed,
          if (n.headerType != null &&
              n.headerType!.isNotEmpty &&
              n.headerType != 'none')
            'header': {'type': n.headerType},
        };
      case 'httpupgrade':
        stream['network'] = 'httpupgrade';
        stream['httpupgradeSettings'] = {
          if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
          if (n.host != null && n.host!.isNotEmpty) 'host': n.host,
        };
      case 'h2':
      case 'http':
        stream['network'] = 'http';
        stream['httpSettings'] = {
          if (n.host != null && n.host!.isNotEmpty) 'host': [n.host],
          if (n.path != null && n.path!.isNotEmpty) 'path': n.path,
        };
      case 'tcp':
      case null:
      case '':
        stream['network'] = 'tcp';
        if (n.headerType == 'http') {
          stream['tcpSettings'] = {
            'header': {
              'type': 'http',
              'request': {
                'path': [n.path ?? '/'],
                if (n.host != null && n.host!.isNotEmpty)
                  'headers': {
                    'Host': [n.host],
                  },
              },
            },
          };
        }
      default:
        throw ArgumentError(
            '节点「${n.name}」传输方式 ${n.network} 在 Xray 核心下不受支持，无法连接。');
    }
  }

  // 安全层：REALITY 优先（publicKey 存在），其次 TLS。
  if (n.publicKey != null && n.publicKey!.isNotEmpty) {
    stream['security'] = 'reality';
    stream['realitySettings'] = {
      'serverName': n.sni ?? n.host ?? '',
      'fingerprint': n.fingerprint ?? 'chrome',
      'publicKey': n.publicKey,
      'shortId': n.shortId ?? '',
    };
  } else if (n.tls) {
    stream['security'] = 'tls';
    stream['tlsSettings'] = {
      if (n.sni != null && n.sni!.isNotEmpty) 'serverName': n.sni,
      'allowInsecure': n.insecure,
      if (n.alpn != null && n.alpn!.isNotEmpty) 'alpn': n.alpn!.split(','),
      if (n.fingerprint != null && n.fingerprint!.isNotEmpty)
        'fingerprint': n.fingerprint,
    };
  }

  if (proxySettingsTag != null) {
    stream['sockopt'] = {'dialerProxy': proxySettingsTag};
  }
  return {
    'tag': tag ?? n.tag,
    'protocol': switch (n.protocol) {
      Protocol.hysteria2 => 'hysteria',
      _ => n.protocol.name,
    },
    'settings': settings..removeWhere((k, v) => v == null),
    if (stream.isNotEmpty) 'streamSettings': stream,
  };
}

Object _parseExtra(ProxyNode n) {
  try {
    final decoded = jsonDecode(n.extra!);
    if (decoded is Map) return decoded;
  } catch (_) {
    // 落到下面统一报错。
  }
  throw ArgumentError('节点「${n.name}」XHTTP extra 不是合法 JSON 对象，无法连接。');
}
