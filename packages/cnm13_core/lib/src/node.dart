import 'dart:convert';

enum Protocol {
  vmess,
  vless,
  shadowsocks,
  trojan,
  hysteria2,
  tuic,
  wireguard,
  socks,
  http,
  anytls
}

enum ProxyMode { global, bypassCn, rule, direct }

/// 代理核心（v0.8.0 双核心）：sing-box 默认，Xray 为第二核心。
/// Xray 先行 Windows 桌面端；安卓仍 sing-box（libbox），
/// 选 Xray 时安卓连接明确报错提示切回，不假装可用。
enum CoreKind {
  singBox('sing-box'),
  xray('Xray');

  const CoreKind(this.label);
  final String label;
}

class ProxyNode {
  String id;
  String name;
  Protocol protocol;
  String server;
  int port;
  String? uuid;
  String? password;
  String? method; // ss cipher
  String? flow; // vless
  String? network; // tcp/ws/grpc/h2
  String? path;
  String? host;
  bool tls;
  String? sni;
  bool insecure;
  String? alpn;
  String? fingerprint;
  String? publicKey; // reality
  String? shortId;
  String? obfs; // hysteria2
  String? obfsPassword;
  String? congestion; // tuic
  String? privateKey; // wireguard
  String? peerPublicKey;
  String? localAddress;
  int? alterId;
  String? security; // vmess scy: auto/aes-128-gcm/chacha20-poly1305/none/zero
  String? headerType; // vmess type: none/http（tcp 伪装头）；kcp header type
  String? extra; // xhttp extra（原始 JSON 文本，Xray 核心用）
  String? transportMode; // xhttp mode: auto/stream-one/stream-up/packet-up
  String? seed; // mKCP seed（Xray 核心用）
  String? plugin; // ss plugin: obfs-local/v2ray-plugin（v1.1.4）
  String? pluginOpts; // ss plugin_opts 原始字符串
  String? group;
  int? latencyMs;
  /// 真延迟（经节点代理请求 generate_204 计时，v1.0.0）；
  /// 与 TCP 延迟 latencyMs 区分：TCP 通不代表能代理。
  int? realLatencyMs;
  bool favorite;

  ProxyNode({
    required this.id,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.uuid,
    this.password,
    this.method,
    this.flow,
    this.network,
    this.path,
    this.host,
    this.tls = false,
    this.sni,
    this.insecure = false,
    this.alpn,
    this.fingerprint,
    this.publicKey,
    this.shortId,
    this.obfs,
    this.obfsPassword,
    this.congestion,
    this.privateKey,
    this.peerPublicKey,
    this.localAddress,
    this.alterId,
    this.security,
    this.headerType,
    this.extra,
    this.transportMode,
    this.seed,
    this.plugin,
    this.pluginOpts,
    this.group,
    this.latencyMs,
    this.realLatencyMs,
    this.favorite = false,
  });

  /// sing-box outbound/endpoint tag。必须全 id 参与：
  /// 截断会让同批导入的时间戳 id 撞 tag，核心直接拒绝启动
  /// （2026-12-29 本机 sing-box 1.14.12 check 实测 duplicate tag）。
  String get tag => 'node-${id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocol.name,
        'server': server,
        'port': port,
        'uuid': uuid,
        'password': password,
        'method': method,
        'flow': flow,
        'network': network,
        'path': path,
        'host': host,
        'tls': tls,
        'sni': sni,
        'insecure': insecure,
        'alpn': alpn,
        'fingerprint': fingerprint,
        'publicKey': publicKey,
        'shortId': shortId,
        'obfs': obfs,
        'obfsPassword': obfsPassword,
        'congestion': congestion,
        'privateKey': privateKey,
        'peerPublicKey': peerPublicKey,
        'localAddress': localAddress,
        'alterId': alterId,
        'security': security,
        'headerType': headerType,
        'extra': extra,
        'transportMode': transportMode,
        'seed': seed,
        'plugin': plugin,
        'pluginOpts': pluginOpts,
        'group': group,
        'latencyMs': latencyMs,
        'realLatencyMs': realLatencyMs,
        'favorite': favorite,
      }..removeWhere((k, v) => v == null);

  factory ProxyNode.fromJson(Map<String, dynamic> j) => ProxyNode(
        id: j['id'] as String,
        name: j['name'] as String,
        protocol: Protocol.values.byName(j['protocol'] as String),
        server: j['server'] as String,
        port: (j['port'] as num).toInt(),
        uuid: j['uuid'] as String?,
        password: j['password'] as String?,
        method: j['method'] as String?,
        flow: j['flow'] as String?,
        network: j['network'] as String?,
        path: j['path'] as String?,
        host: j['host'] as String?,
        tls: j['tls'] as bool? ?? false,
        sni: j['sni'] as String?,
        insecure: j['insecure'] as bool? ?? false,
        alpn: j['alpn'] as String?,
        fingerprint: j['fingerprint'] as String?,
        publicKey: j['publicKey'] as String?,
        shortId: j['shortId'] as String?,
        obfs: j['obfs'] as String?,
        obfsPassword: j['obfsPassword'] as String?,
        congestion: j['congestion'] as String?,
        privateKey: j['privateKey'] as String?,
        peerPublicKey: j['peerPublicKey'] as String?,
        localAddress: j['localAddress'] as String?,
        alterId: (j['alterId'] as num?)?.toInt(),
        security: j['security'] as String?,
        headerType: j['headerType'] as String?,
        extra: j['extra'] as String?,
        transportMode: j['transportMode'] as String?,
        seed: j['seed'] as String?,
        group: j['group'] as String?,
        latencyMs: (j['latencyMs'] as num?)?.toInt(),
        realLatencyMs: (j['realLatencyMs'] as num?)?.toInt(),
        favorite: j['favorite'] as bool? ?? false,
      );

  ProxyNode copy() => ProxyNode.fromJson(toJson());

  /// 跨导入/刷新稳定的节点标识（v0.3.3 节点改名用）。
  ///
  /// 节点 [id] 是导入时的时间戳随机值，订阅每次刷新整批换新 id，
  /// 拿 id 存自定义名刷新即丢。stableKey 只由连接参数决定
  /// （协议/服务器/端口/凭据/传输/来源订阅），不含 id、名称、延迟：
  /// 同一节点重新导入或订阅刷新后 key 不变，自定义名覆盖层据此命中；
  /// 服务器/端口/凭据变了视为另一个节点，旧自定义名不套用。
  /// 两条连接参数完全相同的节点 key 相同、共用自定义名（本就无法区分）。
  /// 凭据只参与哈希，key 本身不含明文。
  String get stableKey {
    final parts = [
      protocol.name,
      server.toLowerCase(),
      '$port',
      uuid ?? '',
      password ?? '',
      method ?? '',
      flow ?? '',
      network ?? '',
      path ?? '',
      host ?? '',
      tls ? 'tls' : '',
      sni ?? '',
      insecure ? 'insecure' : '',
      alpn ?? '',
      fingerprint ?? '',
      publicKey ?? '',
      shortId ?? '',
      obfs ?? '',
      obfsPassword ?? '',
      congestion ?? '',
      privateKey ?? '',
      peerPublicKey ?? '',
      localAddress ?? '',
      '${alterId ?? ''}',
      security ?? '',
      headerType ?? '',
      extra ?? '',
      transportMode ?? '',
      seed ?? '',
      plugin ?? '',
      pluginOpts ?? '',
      group ?? '',
    ];
    // FNV-1a 32 位双路（不同初值），拼成 16 位 hex，避免引入 crypto 依赖。
    int fnv(String s, int seed) {
      var h = seed;
      for (final b in utf8.encode(s)) {
        h ^= b;
        h = (h * 0x01000193) & 0xFFFFFFFF;
      }
      return h;
    }

    final joined = parts.join('\u0000');
    final a = fnv(joined, 0x811c9dc5);
    final b = fnv(joined, 0x01000193 ^ 0x811c9dc5);
    return 'k${a.toRadixString(16).padLeft(8, '0')}'
        '${b.toRadixString(16).padLeft(8, '0')}';
  }

  /// 生成分享链接（复制链接/编辑链接用），[displayName] 为展示名
  /// （自定义名优先）。WireGuard 无通用分享链接格式，返回 null。
  String? toShareLink({String? displayName}) {
    final label = displayName ?? name;
    final frag = Uri.encodeComponent(label);
    String enc(String? v) => Uri.encodeComponent(v ?? '');
    final hostPort = server.contains(':') && !server.startsWith('[')
        ? '[$server]:$port'
        : '$server:$port';
    Map<String, String> q(Map<String, String?> m) => {
          for (final e in m.entries)
            if (e.value != null && e.value!.isNotEmpty) e.key: e.value!,
        };
    String query(Map<String, String> m) => m.isEmpty
        ? ''
        : '?${m.entries.map((e) => '${e.key}=${enc(e.value)}').join('&')}';
    switch (protocol) {
      case Protocol.vmess:
        final j = <String, dynamic>{
          'v': '2',
          'ps': label,
          'add': server,
          'port': '$port',
          'id': uuid ?? '',
          'aid': '${alterId ?? 0}',
          'scy': security ?? 'auto',
          'net': network ?? 'tcp',
          'type': headerType ?? 'none',
          'host': host ?? '',
          'path': path ?? '',
          'tls': tls ? 'tls' : '',
          'sni': sni ?? '',
          'alpn': alpn ?? '',
          'fp': fingerprint ?? '',
        };
        return 'vmess://${base64.encode(utf8.encode(jsonEncode(j)))}';
      case Protocol.vless:
        final params = q({
          'encryption': 'none',
          'security': publicKey != null ? 'reality' : (tls ? 'tls' : 'none'),
          'flow': flow,
          'type': network ?? 'tcp',
          'path': path,
          'host': host,
          'sni': sni,
          'fp': fingerprint,
          'pbk': publicKey,
          'sid': shortId,
          'alpn': alpn,
          'allowInsecure': insecure ? '1' : null,
          'extra': extra,
          'mode': transportMode,
          'seed': seed,
          'headerType': headerType,
        });
        return 'vless://${enc(uuid)}@$hostPort${query(params)}#$frag';
      case Protocol.trojan:
        final params = q({
          'security': 'tls',
          'type': network ?? 'tcp',
          'path': path,
          'host': host,
          'sni': sni,
          'fp': fingerprint,
          'alpn': alpn,
          'allowInsecure': insecure ? '1' : null,
        });
        return 'trojan://${enc(password)}@$hostPort${query(params)}#$frag';
      case Protocol.shadowsocks:
        final userinfo =
            base64.encode(utf8.encode('${method ?? ''}:${password ?? ''}'));
        return 'ss://$userinfo@$hostPort#$frag';
      case Protocol.hysteria2:
        final params = q({
          'sni': sni,
          'insecure': insecure ? '1' : null,
          'obfs': obfs,
          'obfs-password': obfsPassword,
          'alpn': alpn,
        });
        return 'hysteria2://${enc(password)}@$hostPort${query(params)}#$frag';
      case Protocol.tuic:
        final params = q({
          'congestion_control': congestion,
          'sni': sni,
          'alpn': alpn,
          'allow_insecure': insecure ? '1' : null,
        });
        return 'tuic://${enc(uuid)}:${enc(password)}@$hostPort'
            '${query(params)}#$frag';
      case Protocol.socks:
        final auth = (password == null || password!.isEmpty)
            ? ''
            : '${enc(uuid ?? '')}:${enc(password)}@';
        return 'socks://$auth$hostPort#$frag';
      case Protocol.http:
        final auth = (password == null || password!.isEmpty)
            ? ''
            : '${enc(uuid ?? '')}:${enc(password)}@';
        return '${tls ? 'https' : 'http'}://$auth$hostPort#$frag';
      case Protocol.anytls:
        final params = q({
          'sni': sni,
          'insecure': insecure ? '1' : null,
          'fp': fingerprint,
          'alpn': alpn,
        });
        return 'anytls://${enc(password)}@$hostPort${query(params)}#$frag';
      case Protocol.wireguard:
        return null;
    }
  }
}

class NodeStore {
  final List<ProxyNode> _nodes = [];
  List<ProxyNode> get nodes => List.unmodifiable(_nodes);
  void add(ProxyNode n) => _nodes.add(n);
  void addAll(Iterable<ProxyNode> ns) => _nodes.addAll(ns);
  bool update(ProxyNode n) {
    final i = _nodes.indexWhere((e) => e.id == n.id);
    if (i < 0) return false;
    _nodes[i] = n;
    return true;
  }

  bool remove(String id) {
    final before = _nodes.length;
    _nodes.removeWhere((e) => e.id == id);
    return _nodes.length < before;
  }

  ProxyNode? byId(String id) {
    for (final n in _nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  List<ProxyNode> sortedByLatency() {
    final list = [..._nodes];
    list.sort(
        (a, b) => (a.latencyMs ?? 1 << 30).compareTo(b.latencyMs ?? 1 << 30));
    return list;
  }

  ProxyNode? fastest() {
    final s = sortedByLatency();
    return (s.isEmpty || s.first.latencyMs == null) ? null : s.first;
  }
}
