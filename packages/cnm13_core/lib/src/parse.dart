import 'dart:convert';
import 'package:yaml/yaml.dart';
import 'node.dart';

int _seq = 0;
String _newId() => 'n${DateTime.now().microsecondsSinceEpoch}-${_seq++}';

String _b64decode(String s) {
  var t = s.trim().replaceAll('-', '+').replaceAll('_', '/');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return utf8.decode(base64.decode(t));
}

/// Parse one share link. Returns null if unsupported/invalid.
ProxyNode? parseShareLink(String link, {String? group}) {
  final s = link.trim();
  try {
    if (s.startsWith('vmess://')) return _vmess(s, group);
    if (s.startsWith('vless://')) return _uriNode(s, Protocol.vless, group);
    if (s.startsWith('trojan://')) return _uriNode(s, Protocol.trojan, group);
    if (s.startsWith('ss://')) return _ss(s, group);
    if (s.startsWith('hysteria2://') || s.startsWith('hy2://')) {
      return _uriNode(
          s.replaceFirst('hy2://', 'hysteria2://'), Protocol.hysteria2, group);
    }
    if (s.startsWith('tuic://')) return _uriNode(s, Protocol.tuic, group);
    if (s.startsWith('socks://') || s.startsWith('socks5://')) {
      return _uriNode(
          s.replaceFirst('socks5://', 'socks://'), Protocol.socks, group);
    }
    if (s.startsWith('http://') || s.startsWith('https://')) {
      // Only treat as proxy link if it has userinfo or explicit proxy form host:port with fragment handled by caller;
      // subscription URLs are fetched by caller, not parsed here.
      return _uriNode(s, Protocol.http, group);
    }
  } catch (_) {
    return null;
  }
  return null;
}

ProxyNode _vmess(String s, String? group) {
  final j = jsonDecode(_b64decode(s.substring(8))) as Map<String, dynamic>;
  final net = (j['net'] as String?) ?? 'tcp';
  return ProxyNode(
    id: _newId(),
    name: (j['ps'] as String?) ?? '${j['add']}:${j['port']}',
    protocol: Protocol.vmess,
    server: j['add'] as String,
    port: int.parse('${j['port']}'),
    uuid: j['id'] as String?,
    alterId: int.tryParse('${j['aid'] ?? 0}') ?? 0,
    network: net,
    path: j['path'] as String?,
    host: j['host'] as String?,
    tls: (j['tls'] as String?) == 'tls',
    sni: j['sni'] as String? ?? j['host'] as String?,
    alpn: j['alpn'] as String?,
    fingerprint: j['fp'] as String?,
    group: group,
  );
}

ProxyNode _uriNode(String s, Protocol proto, String? group) {
  final u = Uri.parse(s);
  final q = u.queryParameters;
  final name = u.fragment.isNotEmpty
      ? Uri.decodeComponent(u.fragment)
      : '${u.host}:${u.port}';
  final user = Uri.decodeComponent(u.userInfo);
  final parts = user.split(':');
  final security = q['security'] ?? '';
  final isTls = security == 'tls' ||
      security == 'reality' ||
      proto == Protocol.trojan ||
      proto == Protocol.hysteria2 ||
      proto == Protocol.tuic ||
      s.startsWith('https://');
  return ProxyNode(
    id: _newId(),
    name: name,
    protocol: proto,
    server: u.host,
    port: u.hasPort ? u.port : (isTls ? 443 : 80),
    uuid: (proto == Protocol.vless || proto == Protocol.tuic)
        ? parts.first
        : null,
    password: proto == Protocol.vless
        ? null
        : (proto == Protocol.tuic
            ? (parts.length > 1 ? parts.sublist(1).join(':') : null)
            : (parts.length > 1 ? parts.sublist(1).join(':') : parts.first)),
    flow: q['flow'],
    network: q['type'] ?? q['network'] ?? 'tcp',
    path: q['path'],
    host: q['host'],
    tls: isTls,
    sni: q['sni'] ?? q['peer'] ?? q['host'],
    insecure: q['allowInsecure'] == '1' ||
        q['insecure'] == '1' ||
        q['allow_insecure'] == '1',
    alpn: q['alpn'],
    fingerprint: q['fp'],
    publicKey: q['pbk'],
    shortId: q['sid'],
    obfs: q['obfs'],
    obfsPassword: q['obfs-password'],
    congestion: q['congestion_control'] ?? q['congestion'],
    group: group,
  );
}

ProxyNode _ss(String s, String? group) {
  var body = s.substring(5);
  String? name;
  final hash = body.indexOf('#');
  if (hash >= 0) {
    name = Uri.decodeComponent(body.substring(hash + 1));
    body = body.substring(0, hash);
  }
  String method, password, host;
  int port;
  if (body.contains('@')) {
    final at = body.lastIndexOf('@');
    var userinfo = body.substring(0, at);
    final hostport = body.substring(at + 1).split('?').first;
    if (!userinfo.contains(':')) userinfo = _b64decode(userinfo);
    final c = userinfo.indexOf(':');
    method = Uri.decodeComponent(userinfo.substring(0, c));
    password = Uri.decodeComponent(userinfo.substring(c + 1));
    final hp = hostport.lastIndexOf(':');
    host = hostport.substring(0, hp);
    port = int.parse(hostport.substring(hp + 1));
  } else {
    final decoded = _b64decode(body.split('?').first);
    // method:password@host:port
    final at = decoded.lastIndexOf('@');
    final c = decoded.indexOf(':');
    method = decoded.substring(0, c);
    password = decoded.substring(c + 1, at);
    final hostport = decoded.substring(at + 1);
    final hp = hostport.lastIndexOf(':');
    host = hostport.substring(0, hp);
    port = int.parse(hostport.substring(hp + 1));
  }
  return ProxyNode(
      id: _newId(),
      name: name ?? '$host:$port',
      protocol: Protocol.shadowsocks,
      server: host,
      port: port,
      method: method,
      password: password,
      group: group);
}

/// Parse subscription content: base64 list, plain link list, Clash YAML, or sing-box JSON.
List<ProxyNode> parseSubscription(String content, {String? group}) {
  final text = content.trim();
  if (text.isEmpty) return [];
  // sing-box JSON
  if (text.startsWith('{')) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['outbounds'] is List)
        return parseSingBoxOutbounds(j['outbounds'] as List, group: group);
    } catch (_) {}
  }
  // Clash YAML
  if (text.contains('proxies:')) {
    try {
      return parseClashYaml(text, group: group);
    } catch (_) {}
  }
  // plain links?
  var lines =
      text.split(RegExp(r'\s+')).where((e) => e.contains('://')).toList();
  if (lines.isEmpty) {
    try {
      final decoded = _b64decode(text.replaceAll(RegExp(r'\s'), ''));
      lines = decoded
          .split(RegExp(r'\s+'))
          .where((e) => e.contains('://'))
          .toList();
    } catch (_) {
      return [];
    }
  }
  return lines
      .map((l) => parseShareLink(l, group: group))
      .whereType<ProxyNode>()
      .toList();
}

List<ProxyNode> parseSingBoxOutbounds(List outbounds, {String? group}) {
  final result = <ProxyNode>[];
  for (final o in outbounds) {
    if (o is! Map) continue;
    final m = o.cast<String, dynamic>();
    final type = m['type'] as String?;
    final proto = switch (type) {
      'vmess' => Protocol.vmess,
      'vless' => Protocol.vless,
      'shadowsocks' => Protocol.shadowsocks,
      'trojan' => Protocol.trojan,
      'hysteria2' => Protocol.hysteria2,
      'tuic' => Protocol.tuic,
      'wireguard' => Protocol.wireguard,
      'socks' => Protocol.socks,
      'http' => Protocol.http,
      _ => null,
    };
    if (proto == null || m['server'] == null) continue;
    final tls = m['tls'] as Map?;
    final transport = m['transport'] as Map?;
    result.add(ProxyNode(
      id: _newId(),
      name: (m['tag'] as String?) ?? '${m['server']}:${m['server_port']}',
      protocol: proto,
      server: m['server'] as String,
      port: (m['server_port'] as num?)?.toInt() ?? 443,
      uuid: m['uuid'] as String?,
      password: m['password'] as String?,
      method: m['method'] as String?,
      flow: m['flow'] as String?,
      network: transport?['type'] as String?,
      path: transport?['path'] as String?,
      tls: tls?['enabled'] == true,
      sni: tls?['server_name'] as String?,
      insecure: tls?['insecure'] == true,
      privateKey: m['private_key'] as String?,
      peerPublicKey: m['peer_public_key'] as String?,
      localAddress: (m['local_address'] as List?)?.firstOrNull?.toString(),
      group: group,
    ));
  }
  return result;
}

List<ProxyNode> parseClashYaml(String text, {String? group}) {
  final doc = loadYaml(text);
  if (doc is! YamlMap || doc['proxies'] is! YamlList) return [];
  final result = <ProxyNode>[];
  for (final p in doc['proxies'] as YamlList) {
    if (p is! YamlMap) continue;
    final type = '${p['type']}';
    final proto = switch (type) {
      'vmess' => Protocol.vmess,
      'vless' => Protocol.vless,
      'ss' => Protocol.shadowsocks,
      'trojan' => Protocol.trojan,
      'hysteria2' || 'hy2' => Protocol.hysteria2,
      'tuic' => Protocol.tuic,
      'wireguard' => Protocol.wireguard,
      'socks5' => Protocol.socks,
      'http' => Protocol.http,
      _ => null,
    };
    if (proto == null) continue;
    final wsOpts = p['ws-opts'] as YamlMap?;
    final reality = p['reality-opts'] as YamlMap?;
    result.add(ProxyNode(
      id: _newId(),
      name: '${p['name'] ?? '${p['server']}:${p['port']}'}',
      protocol: proto,
      server: '${p['server']}',
      port: int.parse('${p['port']}'),
      uuid: p['uuid']?.toString(),
      password: p['password']?.toString(),
      method: p['cipher']?.toString(),
      flow: p['flow']?.toString(),
      network: p['network']?.toString() ?? 'tcp',
      path: wsOpts?['path']?.toString(),
      host: (wsOpts?['headers'] as YamlMap?)?['Host']?.toString(),
      tls: p['tls'] == true ||
          proto == Protocol.trojan ||
          proto == Protocol.hysteria2,
      sni: (p['sni'] ?? p['servername'])?.toString(),
      insecure: p['skip-cert-verify'] == true,
      fingerprint: p['client-fingerprint']?.toString(),
      publicKey: reality?['public-key']?.toString(),
      shortId: reality?['short-id']?.toString(),
      obfs: p['obfs']?.toString(),
      obfsPassword: p['obfs-password']?.toString(),
      privateKey: p['private-key']?.toString(),
      peerPublicKey: p['public-key']?.toString(),
      localAddress: p['ip']?.toString(),
      alterId: int.tryParse('${p['alterId'] ?? 0}') ?? 0,
      group: group,
    ));
  }
  return result;
}
