import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'app_state.dart';
import 'node.dart';
import 'policy.dart';
import 'sync_crypto.dart';

/// 账号同步数据层（v0.7.0）：同步包打包/合并、REST 客户端、
/// 本地加密备份 .cnm13bak。加密在 sync_crypto.dart（零知识：
/// 服务器只存密文，同步口令永不上传）。

/// 设备专属设置不同步：端口/局域网/系统代理/自启/托盘/热键/检查更新。
const Set<String> kDeviceOnlySettings = {
  'mixedPort',
  'allowLan',
  'systemProxyMode',
  'autoStart',
  'checkUpdateOnStart',
  'closeToTray',
  'hotkeyEnabled',
  'hotkeySpec',
  'coreKind', // 安卓只有 sing-box，核心选择不同步
};

Map<String, dynamic> syncableSettings(AppSettings s) => {
      for (final e in s.toJson().entries)
        if (!kDeviceOnlySettings.contains(e.key)) e.key: e.value,
    };

/// 把可同步设置合并进本地设置（设备专属项保留本地值）。
void applySyncableSettings(AppSettings local, Map<String, dynamic> remote) {
  final merged = {...local.toJson()};
  for (final e in remote.entries) {
    if (!kDeviceOnlySettings.contains(e.key)) merged[e.key] = e.value;
  }
  final parsed = AppSettings.fromJson(merged);
  local
    ..sniff = parsed.sniff
    ..udpEnabled = parsed.udpEnabled
    ..remoteDnsServer = parsed.remoteDnsServer
    ..localDnsServer = parsed.localDnsServer
    ..dnsStrategy = parsed.dnsStrategy
    ..multiplex = parsed.multiplex
    ..tcpFastOpen = parsed.tcpFastOpen
    ..tlsFragment = parsed.tlsFragment
    ..nodeSort = parsed.nodeSort
    ..logLevel = parsed.logLevel;
}

/// 同步包明文（加密前）：节点/订阅/改名/设置/主题/模式/策略组/
/// 自定义规则 + 删除墓碑。流量统计、选中节点、TUN、链式不同步
/// （设备相关/易失效）。
Map<String, dynamic> buildSyncPayload(AppState state, {int? nowMs}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  return {
    'v': 1,
    'updated_at': now,
    'nodes': [for (final n in state.nodes) n.toJson()],
    'subscriptions': [for (final s in state.subscriptions) s.toJson()],
    'customNodeNames': state.customNodeNames,
    'settings': syncableSettings(state.settings),
    'themeMode': state.themeMode.name,
    'themeStyle': state.themeStyle.name,
    'mode': state.mode.name,
    'groups': [for (final g in state.groups) g.toJson()],
    'customRules': [for (final r in state.customRules) r.toJson()],
    'deletedNodeKeys': state.deletedNodeKeys,
    'deletedSubUrls': state.deletedSubUrls,
  };
}

class MergeReport {
  int addedNodes = 0;
  int removedNodes = 0;
  int addedSubs = 0;
  int removedSubs = 0;
  bool settingsApplied = false;

  /// 合并险些把本地节点清零时保险恢复的节点数（>0 说明云端
  /// 数据异常，已以本地为准并回传修复云端）。
  int guardRestoredNodes = 0;
  @override
  String toString() => '新增节点 $addedNodes、删除节点 $removedNodes、新增订阅 $addedSubs、'
      '删除订阅 $removedSubs${settingsApplied ? '、设置已更新' : ''}';
}

/// 把远端同步包合并进本地状态（条目级合并）：
/// - 节点按 stableKey 并集，同 key 以远端字段为准（收藏取或）；
///   云端缺失某节点绝不删除本地（只有明确墓碑才删）；
/// - 墓碑只在删除时间新于本地最后变更（syncUpdatedAtMs）时才
///   删除本地条目：本地在墓碑之后重新添加的节点不能被旧墓碑
///   误删（v0.8.2 真机：云端留有旧墓碑，用户重新添加节点后
///   防抖自动同步拉到旧墓碑，节点当场消失变 0）；
/// - 订阅按 URL 并集，备注/分组取非空、自动更新取大；
/// - 设置/主题/模式整段 LWW：远端 updated_at 较新才覆盖；
///   云端空包（无节点/订阅/组/规则）不覆盖本地非空数据；
/// - 改名覆盖层并集，本地优先（刚改的别被旧包盖掉）。
MergeReport mergeSyncPayload(
  AppState local,
  Map<String, dynamic> remote, {
  int? localUpdatedAtMs,
}) {
  final report = MergeReport();
  final remoteUpdated = (remote['updated_at'] as num?)?.toInt() ?? 0;
  final localUpdated = localUpdatedAtMs ?? local.syncUpdatedAtMs;

  Map<String, int> tombstones(Object? raw) => {
        for (final e in ((raw as Map?) ?? const {}).entries)
          '${e.key}': (e.value as num?)?.toInt() ?? 0,
      };
  final remoteDelNodes = tombstones(remote['deletedNodeKeys']);
  final remoteDelSubs = tombstones(remote['deletedSubUrls']);
  // 只有新于本地最后变更的墓碑才有权删除本地条目；旧墓碑
  // （本地其后重新添加/修改过）一律忽略且不并入本地墓碑表，
  // 否则上传包会同时带节点+墓碑，别的设备合并时又把节点删掉。
  bool tombstoneWins(int deletedAt) => deletedAt > localUpdated;
  for (final e in remoteDelNodes.entries) {
    if (tombstoneWins(e.value) &&
        e.value > (local.deletedNodeKeys[e.key] ?? 0)) {
      local.deletedNodeKeys[e.key] = e.value;
    }
  }
  for (final e in remoteDelSubs.entries) {
    if (tombstoneWins(e.value) &&
        e.value > (local.deletedSubUrls[e.key] ?? 0)) {
      local.deletedSubUrls[e.key] = e.value;
    }
  }

  // 节点合并。
  final byKey = <String, ProxyNode>{
    for (final n in local.nodes) n.stableKey: n,
  };
  for (final raw in (remote['nodes'] as List? ?? const [])) {
    if (raw is! Map) continue;
    ProxyNode node;
    try {
      node = ProxyNode.fromJson(raw.cast<String, dynamic>());
    } catch (_) {
      continue;
    }
    final key = node.stableKey;
    // 本地墓碑晚于远端包时间 = 本地已删且远端还不知道，不复活。
    final tomb = local.deletedNodeKeys[key];
    if (tomb != null && tomb > remoteUpdated) continue;
    final existing = byKey[key];
    if (existing == null) {
      byKey[key] = node;
      report.addedNodes++;
    } else {
      node.favorite = node.favorite || existing.favorite;
      node.latencyMs = existing.latencyMs ?? node.latencyMs;
      byKey[key] = node;
    }
    local.deletedNodeKeys.remove(key);
  }
  final beforeNodes = byKey.length;
  local.nodes = [
    for (final n in byKey.values)
      if (!(remoteDelNodes[n.stableKey] != null &&
          tombstoneWins(remoteDelNodes[n.stableKey]!)))
        n,
  ];
  report.removedNodes = beforeNodes - local.nodes.length;
  // 存活节点清掉对应墓碑（含本地旧墓碑），上传包不再自相矛盾。
  for (final n in local.nodes) {
    local.deletedNodeKeys.remove(n.stableKey);
  }

  // 订阅合并。
  final subByUrl = <String, SubscriptionInfo>{
    for (final s in local.subscriptions) s.url: s,
  };
  for (final raw in (remote['subscriptions'] as List? ?? const [])) {
    if (raw is! Map) continue;
    SubscriptionInfo sub;
    try {
      sub = SubscriptionInfo.fromJson(raw.cast<String, dynamic>());
    } catch (_) {
      continue;
    }
    final tomb = local.deletedSubUrls[sub.url];
    if (tomb != null && tomb > remoteUpdated) continue;
    final existing = subByUrl[sub.url];
    if (existing == null) {
      subByUrl[sub.url] = sub;
      report.addedSubs++;
    } else {
      if (existing.remark.isEmpty) existing.remark = sub.remark;
      if (existing.group.isEmpty) existing.group = sub.group;
      if (sub.autoUpdateHours > existing.autoUpdateHours) {
        existing.autoUpdateHours = sub.autoUpdateHours;
      }
    }
    local.deletedSubUrls.remove(sub.url);
  }
  final beforeSubs = subByUrl.length;
  local.subscriptions = [
    for (final s in subByUrl.values)
      if (!(remoteDelSubs[s.url] != null &&
          tombstoneWins(remoteDelSubs[s.url]!)))
        s,
  ];
  report.removedSubs = beforeSubs - local.subscriptions.length;
  for (final s in local.subscriptions) {
    local.deletedSubUrls.remove(s.url);
  }

  // 改名覆盖层并集，本地优先。
  final remoteNames = (remote['customNodeNames'] as Map?) ?? const {};
  for (final e in remoteNames.entries) {
    local.customNodeNames.putIfAbsent('${e.key}', () => '${e.value}');
  }

  // 设置整段 LWW。云端空包（首次同步/云端被清）不覆盖本地
  // 非空数据：以本地为准，随后上传把云端补齐。
  final remoteEmpty = (remote['nodes'] as List? ?? const []).isEmpty &&
      (remote['subscriptions'] as List? ?? const []).isEmpty &&
      (remote['groups'] as List? ?? const []).isEmpty &&
      (remote['customRules'] as List? ?? const []).isEmpty;
  final localHasData = local.nodes.isNotEmpty ||
      local.subscriptions.isNotEmpty ||
      local.customRules.isNotEmpty;
  if (remoteUpdated > localUpdated && !(remoteEmpty && localHasData)) {
    if (remote['settings'] is Map) {
      applySyncableSettings(
          local.settings, (remote['settings'] as Map).cast<String, dynamic>());
    }
    // 主题随设置整段 LWW；远端旧版无 themeStyle 时按其 themeMode 迁移。
    local.setThemeStyle(AppThemeStyleX.parse(remote['themeStyle'],
        legacy: AppThemeMode.values.asNameMap()[remote['themeMode']] ??
            local.themeMode));
    local.mode = ProxyMode.values.asNameMap()[remote['mode']] ?? local.mode;
    final groups = <StrategyGroup>[];
    for (final raw in (remote['groups'] as List? ?? const [])) {
      if (raw is Map) {
        try {
          groups.add(StrategyGroup.fromJson(raw.cast<String, dynamic>()));
        } catch (_) {}
      }
    }
    if (groups.isNotEmpty) local.groups = groups;
    final rules = <CustomRule>[];
    for (final raw in (remote['customRules'] as List? ?? const [])) {
      if (raw is Map) {
        try {
          rules.add(CustomRule.fromJson(raw.cast<String, dynamic>()));
        } catch (_) {}
      }
    }
    if (rules.isNotEmpty || local.customRules.isEmpty) {
      local.customRules = rules;
    }
    local.syncUpdatedAtMs = remoteUpdated;
    report.settingsApplied = true;
  }
  return report;
}

/* ---------------- 本地加密备份 .cnm13bak ---------------- */

/// 导出加密备份：口令 PBKDF2 派生钥匙加密完整状态（含设备设置），
/// 文件为 JSON 信封，可存网盘/发给自己。口令忘 = 无法恢复。
String exportEncryptedBackup(AppState state, String passphrase,
    {int iterations = kPbkdf2Iterations}) {
  if (passphrase.length < 8) {
    throw const FormatException('备份口令至少 8 位');
  }
  final salt = secureRandomBytes(16);
  final keys = deriveKeys(passphrase, salt, iterations: iterations);
  final iv = secureRandomBytes(12);
  final r = aes256GcmEncrypt(
    keys.kek,
    iv,
    utf8.encode(state.exportBackup()),
    aad: utf8.encode('cnm13-backup-v1'),
  );
  return jsonEncode({
    'app': 'cnm13',
    'format': 'cnm13bak',
    'v': 1,
    'kdf': {
      'name': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'salt': b64(salt),
    },
    'iv': b64(iv),
    'ciphertext': b64(r.ciphertext),
    'tag': b64(r.tag),
  });
}

AppState importEncryptedBackup(String text, String passphrase) {
  final j = jsonDecode(text.trim());
  if (j is! Map || j['format'] != 'cnm13bak') {
    throw const FormatException('不是 cnm13 加密备份文件');
  }
  final map = j.cast<String, dynamic>();
  final kdf = (map['kdf'] as Map).cast<String, dynamic>();
  final iterations = (kdf['iterations'] as num?)?.toInt() ?? kPbkdf2Iterations;
  if (iterations < 100000 || iterations > 5000000) {
    throw const FormatException('备份 KDF 参数异常，拒绝导入');
  }
  final keys = deriveKeys(passphrase, unb64(kdf['salt'] as String),
      iterations: iterations);
  final pt = aes256GcmDecrypt(
    keys.kek,
    unb64(map['iv'] as String),
    unb64(map['ciphertext'] as String),
    unb64(map['tag'] as String),
    aad: utf8.encode('cnm13-backup-v1'),
  );
  return AppState.importBackup(utf8.decode(pt));
}

/* ---------------- REST 客户端 ---------------- */

class SyncApiException implements Exception {
  SyncApiException(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;
  bool get isConflict => statusCode == 409;
  bool get isUnauthorized => statusCode == 401;
  @override
  String toString() => message;
}

typedef SyncTransport = Future<({int status, String body})> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
);

Future<({int status, String body})> _ioTransport(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.openUrl(method, uri);
    headers.forEach(req.headers.set);
    if (body != null) req.write(body);
    final resp = await req.close().timeout(const Duration(seconds: 30));
    final text = await resp.transform(utf8.decoder).join();
    return (status: resp.statusCode, body: text);
  } finally {
    client.close(force: true);
  }
}

/// 同步服务器客户端。base 默认 weiruan.org REST 路由。
/// 必须走 /index.php/wp-json/ 形式：站点 nginx 对根路径 /
/// 只放行 GET/POST，PUT/DELETE 打到 /?rest_route=... 会被
/// nginx 直接 405 拦下、根本进不了 WordPress（v0.8.1 真机
/// 同步 405 根因，2026-12-29 实测：PUT /?rest_route=/cnm13-sync/v1/blob
/// 回 nginx 405，PUT /index.php/wp-json/cnm13-sync/v1/blob 正常进 WP）。
class SyncClient {
  SyncClient({
    this.baseUrl = 'https://weiruan.org/index.php/wp-json/cnm13-sync/v1',
    SyncTransport? transport,
  }) : _transport = transport ?? _ioTransport;

  final String baseUrl;
  final SyncTransport _transport;

  Uri _uri(String path) {
    // base 形如 https://weiruan.org/?rest_route=/cnm13-sync/v1
    if (baseUrl.contains('rest_route=')) {
      return Uri.parse('$baseUrl$path');
    }
    return Uri.parse('${baseUrl.replaceAll(RegExp(r'/$'), '')}$path');
  }

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) async {
    ({int status, String body}) resp;
    try {
      resp = await _transport(
        method,
        _uri(path),
        {
          'Content-Type': 'application/json',
          'User-Agent': 'cnm13/0.8.4',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body == null ? null : jsonEncode(body),
      );
    } on SocketException {
      throw SyncApiException('连不上同步服务器，请检查网络');
    } on TimeoutException {
      throw SyncApiException('同步服务器响应超时，请稍后再试');
    }
    Map<String, dynamic> json = {};
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) json = decoded.cast<String, dynamic>();
    } catch (_) {}
    if (resp.status >= 200 && resp.status < 300) return json;
    final message = (json['message'] as String?) ??
        switch (resp.status) {
          401 => '登录已过期，请重新登录',
          403 => '请求被拒绝（注册未开放或邮箱未验证）',
          409 => '云端已有更新版本',
          429 => '请求太频繁，请稍后再试',
          _ => '同步服务器错误（${resp.status}）',
        };
    throw SyncApiException(message,
        statusCode: resp.status, code: json['code'] as String?);
  }

  Future<void> register({
    required String email,
    required String authKeyB64,
    required String saltB64,
    required String wrappedMk,
    required String wrappedMkRecovery,
    required String recoveryAuthKeyB64,
    String? turnstileToken,
  }) =>
      _call('POST', '/register', body: {
        'email': email,
        'auth_key': authKeyB64,
        'salt': saltB64,
        'wrapped_mk': wrappedMk,
        'wrapped_mk_recovery': wrappedMkRecovery,
        'recovery_auth_key': recoveryAuthKeyB64,
        if (turnstileToken != null) 'cf-turnstile-response': turnstileToken,
      });

  Future<void> verify(String email, String code) =>
      _call('POST', '/verify', body: {'email': email, 'code': code});

  Future<Map<String, dynamic>> getConfig() => _call('GET', '/config');

  /// 预登录取 salt（未注册邮箱服务器回伪 salt，客户端无从区分）。
  Future<String> preloginSalt(String email) async {
    final r = await _call('POST', '/prelogin', body: {'email': email});
    return r['salt'] as String;
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String authKeyB64,
    required String deviceLabel,
  }) =>
      _call('POST', '/login', body: {
        'email': email,
        'auth_key': authKeyB64,
        'device_label': deviceLabel,
      });

  Future<void> logout(String token) =>
      _call('POST', '/logout', token: token, body: {});

  Future<Map<String, dynamic>> getBlob(String token) =>
      _call('GET', '/blob', token: token);

  Future<int> putBlob(String token, int baseVersion, String ciphertext) async {
    final r = await _call('PUT', '/blob', token: token, body: {
      'base_version': baseVersion,
      'ciphertext': ciphertext,
    });
    return (r['version'] as num?)?.toInt() ?? baseVersion + 1;
  }

  Future<String?> fetchRecoveryWrapped(String email) async {
    final r = await _call('POST', '/recover/fetch', body: {'email': email});
    return r['wrapped_mk_recovery'] as String?;
  }

  Future<void> recoverReset({
    required String email,
    required String recoveryAuthKeyB64,
    required String newAuthKeyB64,
    required String newSaltB64,
    required String newWrappedMk,
  }) =>
      _call('POST', '/recover', body: {
        'email': email,
        'recovery_auth_key': recoveryAuthKeyB64,
        'new_auth_key': newAuthKeyB64,
        'new_salt': newSaltB64,
        'new_wrapped_mk': newWrappedMk,
      });

  Future<void> changePassword({
    required String token,
    required String oldAuthKeyB64,
    required String newAuthKeyB64,
    required String newSaltB64,
    required String newWrappedMk,
  }) =>
      _call('POST', '/password', token: token, body: {
        'old_auth_key': oldAuthKeyB64,
        'new_auth_key': newAuthKeyB64,
        'new_salt': newSaltB64,
        'new_wrapped_mk': newWrappedMk,
      });

  Future<void> deleteAccount(String token) =>
      _call('DELETE', '/account', token: token);
}

/// 本地账号会话（存 account.json，与 state.json 同目录同权限；
/// state.json 本就含节点明文，MK/token 不进同步包、不上云）。
class SyncAccount {
  String email;
  String token;
  String masterKeyB64;
  int baseVersion;
  int? lastSyncMs;
  bool dirty;

  SyncAccount({
    required this.email,
    required this.token,
    required this.masterKeyB64,
    this.baseVersion = 0,
    this.lastSyncMs,
    this.dirty = false,
  });

  Uint8List get masterKey => unb64(masterKeyB64);

  Map<String, dynamic> toJson() => {
        'email': email,
        'token': token,
        'masterKeyB64': masterKeyB64,
        'baseVersion': baseVersion,
        'lastSyncMs': lastSyncMs,
        'dirty': dirty,
      };

  factory SyncAccount.fromJson(Map<String, dynamic> j) => SyncAccount(
        email: j['email'] as String,
        token: j['token'] as String,
        masterKeyB64: j['masterKeyB64'] as String,
        baseVersion: (j['baseVersion'] as num?)?.toInt() ?? 0,
        lastSyncMs: (j['lastSyncMs'] as num?)?.toInt(),
        dirty: j['dirty'] as bool? ?? false,
      );
}

/// 一次完整同步：拉远端→合并→上传（乐观锁冲突重试最多 3 次）。
/// 返回合并报告；失败抛 SyncApiException，本地数据不受影响。
Future<MergeReport> performSync({
  required SyncClient client,
  required SyncAccount account,
  required AppState state,
}) async {
  var report = MergeReport();
  for (var attempt = 0; attempt < 3; attempt++) {
    final blob = await client.getBlob(account.token);
    final version = (blob['version'] as num?)?.toInt() ?? 0;
    final ciphertext = blob['ciphertext'] as String?;
    if (ciphertext != null && ciphertext.isNotEmpty) {
      final plain = decryptSyncBlob(account.masterKey, ciphertext);
      final remote = (jsonDecode(plain) as Map).cast<String, dynamic>();
      // 清零保险：合并前本地有节点、合并后变 0 且云端包里
      // 本来就没有节点（空包/旧墓碑）时，判定云端异常，
      // 恢复本地节点并在本次上传时回传修复，绝不让同步把
      // 用户节点清零。云端有节点时的合法墓碑删除不受影响。
      // 例外（v0.8.4 个人中心）：用户在别台设备把节点删光时，
      // 云端包同样是 0 节点，但每个本地节点都有新于本地变更
      // 的墓碑——这是有意删光，保险不能拦，否则删光的节点
      // 会被本机恢复并回传复活。墓碑没覆盖全才算异常。
      final preNodes = List<ProxyNode>.of(state.nodes);
      final preSubs = List<SubscriptionInfo>.of(state.subscriptions);
      final preUpdated = state.syncUpdatedAtMs;
      final r = mergeSyncPayload(state, remote);
      final remoteNodeCount = (remote['nodes'] as List? ?? const []).length;
      final remoteTombs = <String, int>{
        for (final e
            in ((remote['deletedNodeKeys'] as Map?) ?? const {}).entries)
          '${e.key}': (e.value as num?)?.toInt() ?? 0,
      };
      final intentionallyDeletedAll = preNodes.isNotEmpty &&
          preNodes.every((n) => (remoteTombs[n.stableKey] ?? 0) > preUpdated);
      if (preNodes.isNotEmpty &&
          state.nodes.isEmpty &&
          remoteNodeCount == 0 &&
          !intentionallyDeletedAll) {
        state.nodes = preNodes;
        if (state.subscriptions.isEmpty) state.subscriptions = preSubs;
        for (final n in state.nodes) {
          state.deletedNodeKeys.remove(n.stableKey);
        }
        r.guardRestoredNodes = preNodes.length;
        r.removedNodes = 0;
      }
      report.guardRestoredNodes += r.guardRestoredNodes;
      // 409 重试时累计报告，不被第二轮空合并覆盖。
      report.addedNodes += r.addedNodes;
      report.removedNodes += r.removedNodes;
      report.addedSubs += r.addedSubs;
      report.removedSubs += r.removedSubs;
      report.settingsApplied = report.settingsApplied || r.settingsApplied;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    state.syncUpdatedAtMs = now;
    final payload = buildSyncPayload(state, nowMs: now);
    final encrypted = encryptSyncBlob(account.masterKey, jsonEncode(payload));
    try {
      account.baseVersion =
          await client.putBlob(account.token, version, encrypted);
      account.lastSyncMs = now;
      account.dirty = false;
      return report;
    } on SyncApiException catch (e) {
      if (!e.isConflict || attempt == 2) rethrow;
      // 409：云端刚被别的设备更新，循环拉取合并再传。
    }
  }
  return report;
}
