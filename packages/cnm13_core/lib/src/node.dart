enum Protocol {
  vmess,
  vless,
  shadowsocks,
  trojan,
  hysteria2,
  tuic,
  wireguard,
  socks,
  http
}

enum ProxyMode { global, bypassCn, rule, direct }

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
  String? headerType; // vmess type: none/http（tcp 伪装头）
  String? group;
  int? latencyMs;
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
    this.group,
    this.latencyMs,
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
        'group': group,
        'latencyMs': latencyMs,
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
        group: j['group'] as String?,
        latencyMs: (j['latencyMs'] as num?)?.toInt(),
        favorite: j['favorite'] as bool? ?? false,
      );

  ProxyNode copy() => ProxyNode.fromJson(toJson());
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
