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

/// 导入框支持的格式说明（UI 提示文案共用）。
const supportedImportFormats =
    '支持：http/https 订阅链接，或节点链接 vmess:// vless:// trojan:// '
    'ss:// hysteria2:// tuic:// socks://，也支持裸 base64 的 vmess '
    '内容（无 vmess:// 前缀）和多行链接批量粘贴';

/// 导入输入的智能识别结果。
enum ImportKind {
  /// 单个 http/https 链接：按订阅拉取。
  subscriptionUrl,

  /// 节点链接 / 裸 base64 / 多行链接 / 订阅文本内容：直接解析添加。
  nodes,

  /// 识别不了。
  unknown,
}

/// 智能识别导入框输入：订阅 URL、单个/多行节点链接、裸 base64 vmess 等。
ImportKind classifyImportInput(String input) {
  final text = input.trim();
  if (text.isEmpty) return ImportKind.unknown;
  final tokens = text.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  if (tokens.length == 1) {
    final uri = Uri.tryParse(tokens.single);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return ImportKind.subscriptionUrl;
    }
  }
  if (parseSubscription(text).isNotEmpty) return ImportKind.nodes;
  return ImportKind.unknown;
}

/// Parse one share link. Returns null if unsupported/invalid.
///
/// 除 vmess:// vless:// trojan:// ss:// hysteria2:// tuic:// socks://
/// 等带前缀链接外，也接受裸 base64 的 vmess 内容（解码后为 vmess JSON，
/// 无 vmess:// 前缀，用户从 v2ray 客户端复制时常见）和裸 vmess JSON。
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
    if (s.startsWith('anytls://')) return _uriNode(s, Protocol.anytls, group);
    if (s.startsWith('socks://') || s.startsWith('socks5://')) {
      return _uriNode(
          s.replaceFirst('socks5://', 'socks://'), Protocol.socks, group);
    }
    if (s.startsWith('http://') || s.startsWith('https://')) {
      // Only treat as proxy link if it has userinfo or explicit proxy form host:port with fragment handled by caller;
      // subscription URLs are fetched by caller, not parsed here.
      return _uriNode(s, Protocol.http, group);
    }
    // 裸 vmess JSON 或裸 base64 vmess（无 vmess:// 前缀）。
    final bare = _tryBareVmess(s, group);
    if (bare != null) return bare;
  } catch (_) {
    return null;
  }
  return null;
}

/// 尝试把裸 vmess JSON / 裸 base64（解码后为 vmess JSON）解析为节点。
ProxyNode? _tryBareVmess(String s, String? group) {
  String? jsonText;
  if (s.startsWith('{')) {
    jsonText = s;
  } else if (RegExp(r'^[A-Za-z0-9+/=_-]+$').hasMatch(s) && s.length >= 20) {
    try {
      jsonText = _b64decode(s);
    } catch (_) {
      return null;
    }
  }
  if (jsonText == null || !jsonText.trimLeft().startsWith('{')) return null;
  try {
    final j = jsonDecode(jsonText);
    if (j is Map<String, dynamic> && j['add'] != null && j['port'] != null) {
      return _vmessJson(j, group);
    }
  } catch (_) {}
  return null;
}

ProxyNode _vmess(String s, String? group) {
  final j = jsonDecode(_b64decode(s.substring(8))) as Map<String, dynamic>;
  return _vmessJson(j, group);
}

String? _nonEmpty(Object? v) {
  final s = (v as String?)?.trim();
  return (s == null || s.isEmpty) ? null : s;
}

ProxyNode _vmessJson(Map<String, dynamic> j, String? group) {
  final net = _nonEmpty(j['net']) ?? 'tcp';
  return ProxyNode(
    id: _newId(),
    name: (j['ps'] as String?) ?? '${j['add']}:${j['port']}',
    protocol: Protocol.vmess,
    server: j['add'] as String,
    port: int.parse('${j['port']}'),
    uuid: j['id'] as String?,
    alterId: int.tryParse('${j['aid'] ?? 0}') ?? 0,
    network: net,
    path: _nonEmpty(j['path']),
    host: _nonEmpty(j['host']),
    tls: j['tls'] == true || '${j['tls'] ?? ''}'.toLowerCase() == 'tls',
    insecure: j['allowInsecure'] == true || j['insecure'] == true || '${j['allowInsecure'] ?? j['insecure'] ?? ''}' == '1' || '${j['allowInsecure'] ?? j['insecure'] ?? ''}'.toLowerCase() == 'true',
    sni: _nonEmpty(j['sni']) ?? _nonEmpty(j['host']),
    alpn: _nonEmpty(j['alpn']),
    fingerprint: _nonEmpty(j['fp']),
    // scy 此前被丢弃、配置一律 auto；type 此前被丢弃。
    security: _nonEmpty(j['scy']),
    headerType: _nonEmpty(j['type']),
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
  final security = (q['security'] ?? '').toLowerCase();
  final isTls = security == 'tls' ||
      security == 'reality' ||
      proto == Protocol.trojan ||
      proto == Protocol.hysteria2 ||
      proto == Protocol.tuic ||
      proto == Protocol.anytls ||
      (q['pbk']?.isNotEmpty ?? false) ||
      s.startsWith('https://');
  return ProxyNode(
    id: _newId(),
    name: name,
    protocol: proto,
    server: u.host,
    port: u.hasPort ? u.port : (proto == Protocol.socks ? 1080 : (isTls ? 443 : 80)),
    // vless/tuic 的 uuid；socks/http 的用户名也存 uuid 字段
    // （config_gen 读 n.uuid 作 username，此前解析丢弃用户名，
    // 带账号的 socks/http 节点连不上）。
    uuid: (proto == Protocol.vless || proto == Protocol.tuic)
        ? parts.first
        : ((proto == Protocol.socks || proto == Protocol.http) &&
                parts.length > 1
            ? parts.first
            : null),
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
    insecure: const {'1', 'true'}.contains(q['allowInsecure']) ||
        const {'1', 'true'}.contains(q['insecure']) ||
        const {'1', 'true'}.contains(q['allow_insecure']) ||
        const {'1', 'true'}.contains(q['skip-cert-verify']) ||
        const {'1', 'true'}.contains(q['skip_cert_verify']),
    alpn: q['alpn'],
    fingerprint: q['fp'],
    publicKey: q['pbk'],
    shortId: q['sid'],
    obfs: q['obfs'],
    obfsPassword: q['obfs-password'],
    congestion: q['congestion_control'] ?? q['congestion'],
    extra: q['extra'],
    transportMode: q['mode'],
    seed: q['seed'],
    headerType: q['headerType'],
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
  String? plugin, pluginOpts;
  final qIndex = body.indexOf('?');
  if (qIndex >= 0) {
    final query = Uri.splitQueryString(body.substring(qIndex + 1));
    final rawPlugin = query['plugin'];
    if (rawPlugin != null && rawPlugin.isNotEmpty) {
      final semi = rawPlugin.indexOf(';');
      plugin = semi >= 0 ? rawPlugin.substring(0, semi) : rawPlugin;
      pluginOpts = semi >= 0 ? rawPlugin.substring(semi + 1) : null;
    }
  }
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
      plugin: plugin,
      pluginOpts: pluginOpts,
      group: group);
}

/// Parse subscription content: base64 list, plain link list, Clash YAML, or sing-box JSON.
///
/// 也接受直接粘贴的单个/多行节点链接、裸 base64 vmess（解码后为 vmess
/// JSON 或节点链接列表），供导入框智能识别共用。
List<ProxyNode> parseSubscription(String content, {String? group}) =>
    _parseSubscription(content, group: group, depth: 0);

List<ProxyNode> _parseSubscription(String content,
    {String? group, required int depth}) {
  final text = content.trim();
  if (text.isEmpty || depth > 2) return [];
  // sing-box JSON / 裸 vmess JSON
  if (text.startsWith('{')) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['outbounds'] is List) {
        return parseSingBoxOutbounds(j['outbounds'] as List, group: group);
      }
      // SIP008 Shadowsocks JSON 订阅：{"servers":[{server,server_port,
      // password,method,remarks,plugin,plugin_opts}]}
      if (j['servers'] is List) {
        return [
          for (final e in j['servers'] as List)
            if (e is Map && e['server'] != null)
              ProxyNode(
                id: _newId(),
                name: (e['remarks'] as String?) ??
                    '${e['server']}:${e['server_port']}',
                protocol: Protocol.shadowsocks,
                server: '${e['server']}',
                port: int.parse('${e['server_port']}'),
                method: e['method'] as String?,
                password: e['password'] as String?,
                plugin: e['plugin'] as String?,
                pluginOpts: e['plugin_opts'] as String?,
                group: group,
              ),
        ];
      }
      if (j['add'] != null && j['port'] != null) {
        return [_vmessJson(j, group)];
      }
    } catch (_) {}
  }
  // Clash YAML
  if (text.contains('proxies:')) {
    try {
      final nodes = parseClashYaml(text, group: group);
      if (nodes.isNotEmpty) return nodes;
    } catch (_) {}
  }
  // 单个/多行节点链接，或每行一个裸 base64 vmess。
  final tokens = text.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  final nodes = tokens
      .where((l) {
        // 无 userinfo 的 http/https 是订阅链接，不是 http 代理节点。
        final uri = Uri.tryParse(l);
        return !(uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.userInfo.isEmpty);
      })
      .map((l) => parseShareLink(l, group: group))
      .whereType<ProxyNode>()
      .toList();
  if (nodes.isNotEmpty) return nodes;
  // 整体是 base64 订阅体（可能带换行）：解码后递归，
  // 解码结果可以是链接列表、单个 vmess JSON、Clash YAML 等。
  try {
    final decoded = _b64decode(text.replaceAll(RegExp(r'\s'), ''));
    if (decoded.trim() != text) {
      return _parseSubscription(decoded, group: group, depth: depth + 1);
    }
  } catch (_) {}
  return [];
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
      'anytls' => Protocol.anytls,
      _ => null,
    };
    if (proto == null || m['server'] == null) continue;
    final tls = m['tls'] as Map?;
    final reality = tls?['reality'] as Map?;
    final utls = tls?['utls'] as Map?;
    final transport = m['transport'] as Map?;
    final headers = transport?['headers'] as Map?;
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
      path: (transport?['path'] ?? transport?['service_name']) as String?,
      host: (headers?['Host'] ?? headers?['host'] ?? (transport?['host'] is List ? (transport!['host'] as List).firstOrNull : transport?['host']))?.toString(),
      tls: tls != null && tls['enabled'] != false || proto == Protocol.trojan || reality != null,
      sni: (tls?['server_name'] as String?) ?? (headers?['Host'] ?? headers?['host'])?.toString(),
      insecure: tls?['insecure'] == true,
      alpn: tls?['alpn'] is List ? (tls!['alpn'] as List).join(',') : null,
      fingerprint: utls?['fingerprint'] as String?,
      publicKey: reality?['public_key'] as String?,
      shortId: reality?['short_id'] as String?,
      obfs: (m['obfs'] as Map?)?['type'] as String?,
      obfsPassword: (m['obfs'] as Map?)?['password'] as String?,
      congestion: m['congestion_control'] as String?,
      plugin: m['plugin'] as String?,
      pluginOpts: m['plugin_opts'] as String?,
      alterId: (m['alter_id'] as num?)?.toInt(),
      security: m['security'] as String?,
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
      'anytls' => Protocol.anytls,
      _ => null,
    };
    if (proto == null) continue;
    final wsOpts = p['ws-opts'] as YamlMap?;
    final grpcOpts = p['grpc-opts'] as YamlMap?;
    final reality = p['reality-opts'] as YamlMap?;
    result.add(ProxyNode(
      id: _newId(),
      name: '${p['name'] ?? '${p['server']}:${p['port']}'}',
      protocol: proto,
      server: '${p['server']}',
      port: int.parse('${p['port']}'),
      uuid: p['uuid']?.toString() ?? p['username']?.toString(),
      password: p['password']?.toString(),
      method: proto == Protocol.shadowsocks ? p['cipher']?.toString() : null,
      security: proto == Protocol.vmess ? p['cipher']?.toString() : null,
      flow: p['flow']?.toString(),
      network: p['network']?.toString() ?? 'tcp',
      path: wsOpts?['path']?.toString() ??
          grpcOpts?['grpc-service-name']?.toString(),
      host: (wsOpts?['headers'] as YamlMap?)?['Host']?.toString(),
      tls: p['tls'] == true || '${p['tls']}'.toLowerCase() == 'true' || reality != null ||
          proto == Protocol.trojan ||
          proto == Protocol.hysteria2 ||
          proto == Protocol.tuic ||
          proto == Protocol.anytls,
      sni: (p['sni'] ?? p['servername'] ?? (wsOpts?['headers'] as YamlMap?)?['Host'])?.toString(),
      insecure: p['skip-cert-verify'] == true || '${p['skip-cert-verify']}'.toLowerCase() == 'true',
      fingerprint: p['client-fingerprint']?.toString(),
      publicKey: reality?['public-key']?.toString(),
      shortId: reality?['short-id']?.toString(),
      alpn: p['alpn'] is YamlList
          ? (p['alpn'] as YamlList).join(',')
          : p['alpn']?.toString(),
      congestion: p['congestion-controller']?.toString(),
      obfs: p['obfs']?.toString(),
      obfsPassword: p['obfs-password']?.toString(),
      privateKey: p['private-key']?.toString(),
      peerPublicKey: p['public-key']?.toString(),
      localAddress: p['ip']?.toString(),
      plugin: p['plugin']?.toString(),
      pluginOpts: p['plugin-opts'] is YamlMap
          ? (p['plugin-opts'] as YamlMap).entries.map((e) => e.value == true ? '${e.key}' : '${e.key}=${e.value}').join(';')
          : p['plugin-opts']?.toString(),
      alterId: int.tryParse('${p['alterId'] ?? 0}') ?? 0,
      group: group,
    ));
  }
  return result;
}
