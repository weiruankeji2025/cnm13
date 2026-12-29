import 'node.dart';

class ConfigOptions {
  final int mixedPort;
  final bool tun;
  final String logLevel;

  /// Clash API 监听端口（本机回环），用于真实流量统计/连接数。
  /// 0 表示不开启。
  final int clashApiPort;
  const ConfigOptions(
      {this.mixedPort = 2080,
      this.tun = false,
      this.logLevel = 'info',
      this.clashApiPort = 9090});
}

/// Generate sing-box config JSON (as Map) from nodes + selected + mode.
/// Core: sing-box (GPL-3.0, https://github.com/SagerNet/sing-box).
Map<String, dynamic> generateSingBoxConfig(
    List<ProxyNode> nodes, String? selectedId, ProxyMode mode,
    {ConfigOptions options = const ConfigOptions()}) {
  final outbounds = <Map<String, dynamic>>[
    {
      'type': 'selector',
      'tag': 'proxy',
      'outbounds':
          nodes.isEmpty ? ['direct'] : nodes.map((n) => n.tag).toList(),
      if (selectedId != null && nodes.any((n) => n.id == selectedId))
        'default': nodes.firstWhere((n) => n.id == selectedId).tag,
    },
    {'type': 'direct', 'tag': 'direct'},
    {'type': 'block', 'tag': 'block'},
    ...nodes.where((n) => n.protocol != Protocol.wireguard).map(_outbound),
  ];
  // sing-box 1.11+ WireGuard 是 endpoint 而非 outbound。
  final endpoints = nodes
      .where((n) => n.protocol == Protocol.wireguard)
      .map(_wireGuardEndpoint)
      .toList();

  final rules = <Map<String, dynamic>>[
    {'ip_is_private': true, 'outbound': 'direct'},
  ];
  String finalOut;
  switch (mode) {
    case ProxyMode.global:
      finalOut = 'proxy';
    case ProxyMode.direct:
      finalOut = 'direct';
    case ProxyMode.bypassCn:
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
          'rule_set': ['geosite-cn', 'geoip-cn'],
          'outbound': 'direct'
        },
      ]);
      finalOut = 'proxy';
  }

  return {
    'log': {'level': options.logLevel, 'timestamp': true},
    if (options.clashApiPort > 0)
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:${options.clashApiPort}',
        },
        'cache_file': {'enabled': true},
      },
    'dns': {
      'servers': [
        {
          'type': 'https',
          'tag': 'dns-remote',
          'server': '1.1.1.1',
          'detour': 'proxy'
        },
        {'type': 'udp', 'tag': 'dns-local', 'server': '223.5.5.5'},
      ],
      'final': mode == ProxyMode.direct ? 'dns-local' : 'dns-remote',
    },
    'inbounds': [
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': options.mixedPort
      },
      if (options.tun)
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': ['172.19.0.1/30'],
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
    if (mode == ProxyMode.bypassCn || mode == ProxyMode.rule)
      'http_clients': [
        {'tag': 'rule-set-client', 'detour': 'proxy'},
      ],
    'route': {
      'rules': rules,
      if (mode == ProxyMode.bypassCn || mode == ProxyMode.rule)
        'rule_set': [
          _ruleSet('geosite-cn',
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs'),
          _ruleSet('geoip-cn',
              'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs'),
          if (mode == ProxyMode.rule)
            _ruleSet('geosite-category-ads-all',
                'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs'),
        ],
      if (mode == ProxyMode.bypassCn || mode == ProxyMode.rule)
        'default_http_client': 'rule-set-client',
      'final': finalOut,
      'auto_detect_interface': true,
      // sing-box 1.12+ 必填：出站域名用本地 DNS 解析，避免绕回代理。
      'default_domain_resolver': 'dns-local',
    },
  };
}

Map<String, dynamic> _ruleSet(String tag, String url) => {
      'type': 'remote',
      'tag': tag,
      'format': 'binary',
      'url': url,
      'http_client': 'rule-set-client',
      'update_interval': '1d',
    };

Map<String, dynamic> _outbound(ProxyNode n) {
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
      base['security'] = 'auto';
    case Protocol.vless:
      base['uuid'] = n.uuid;
      if (n.flow != null) base['flow'] = n.flow;
    case Protocol.shadowsocks:
      base['method'] = n.method;
      base['password'] = n.password;
    case Protocol.trojan:
    case Protocol.hysteria2:
      base['password'] = n.password;
      if (n.obfs != null)
        base['obfs'] = {'type': n.obfs, 'password': n.obfsPassword};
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
  if (n.tls) {
    base['tls'] = {
      'enabled': true,
      if (n.sni != null) 'server_name': n.sni,
      'insecure': n.insecure,
      if (n.alpn != null) 'alpn': n.alpn!.split(','),
      if (n.fingerprint != null)
        'utls': {'enabled': true, 'fingerprint': n.fingerprint},
      if (n.publicKey != null)
        'reality': {
          'enabled': true,
          'public_key': n.publicKey,
          'short_id': n.shortId ?? ''
        },
    };
  }
  if (n.network == 'ws') {
    base['transport'] = {
      'type': 'ws',
      if (n.path != null) 'path': n.path,
      if (n.host != null) 'headers': {'Host': n.host},
    };
  } else if (n.network == 'grpc') {
    base['transport'] = {
      'type': 'grpc',
      if (n.path != null) 'service_name': n.path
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
