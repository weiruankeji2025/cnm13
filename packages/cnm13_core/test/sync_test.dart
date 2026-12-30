import 'dart:convert';
import 'dart:typed_data';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

String hex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

ProxyNode node(String id, String server, {bool favorite = false}) => ProxyNode(
      id: id,
      name: 'n-$server',
      protocol: Protocol.vless,
      server: server,
      port: 443,
      uuid: 'uuid-$server',
      favorite: favorite,
    );

void main() {
  group('加密原语标准向量', () {
    test('SHA-256 FIPS 180-4', () {
      expect(hex(sha256(utf8.encode('abc'))),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(hex(sha256(const [])),
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    });

    test('PBKDF2-HMAC-SHA256 RFC 7914', () {
      expect(
          hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'),
              iterations: 1)),
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
      expect(
          hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'),
              iterations: 4096)),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    });

    test('AES-256-GCM NIST 向量（零钥零 IV）', () {
      final r = aes256GcmEncrypt(Uint8List(32), Uint8List(12), Uint8List(16));
      expect(hex(r.ciphertext), 'cea7403d4d606b6e074ec5d3baf39d18');
      expect(hex(r.tag), 'd0d1c8a799996bf0265b98b5d48ab919');
      expect(
          aes256GcmDecrypt(Uint8List(32), Uint8List(12), r.ciphertext, r.tag),
          Uint8List(16));
    });

    test('GCM 篡改密文/tag/AAD 均拒绝', () {
      final key = secureRandomBytes(32);
      final iv = secureRandomBytes(12);
      final r = aes256GcmEncrypt(key, iv, utf8.encode('secret'),
          aad: utf8.encode('aad'));
      final badCt = Uint8List.fromList(r.ciphertext)..[0] ^= 1;
      expect(
          () =>
              aes256GcmDecrypt(key, iv, badCt, r.tag, aad: utf8.encode('aad')),
          throwsFormatException);
      final badTag = Uint8List.fromList(r.tag)..[0] ^= 1;
      expect(
          () => aes256GcmDecrypt(key, iv, r.ciphertext, badTag,
              aad: utf8.encode('aad')),
          throwsFormatException);
      expect(
          () => aes256GcmDecrypt(key, iv, r.ciphertext, r.tag,
              aad: utf8.encode('other')),
          throwsFormatException);
      expect(
          () => aes256GcmDecrypt(secureRandomBytes(32), iv, r.ciphertext, r.tag,
              aad: utf8.encode('aad')),
          throwsFormatException);
    });
  });

  group('密钥包裹与恢复码', () {
    test('密码派生：KEK 与 auth_key 分离，包裹往返', () {
      final salt = secureRandomBytes(16);
      final keys = deriveKeys('correct horse', salt, iterations: 1000);
      final mk = secureRandomBytes(32);
      final wrapped = wrapMasterKey(keys.kek, mk);
      expect(unwrapMasterKey(keys.kek, wrapped), mk);
      // auth_key 不能当 KEK 解包裹。
      expect(() => unwrapMasterKey(unb64(keys.authKeyB64), wrapped),
          throwsFormatException);
      // 错误密码解不开。
      final wrong = deriveKeys('wrong', salt, iterations: 1000);
      expect(() => unwrapMasterKey(wrong.kek, wrapped), throwsFormatException);
      expect(wrong.authKeyB64, isNot(keys.authKeyB64));
    });

    test('恢复码生成/解析往返，抄错一位校验拒绝', () {
      final code = generateRecoveryCode();
      final seed = parseRecoveryCode(code);
      expect(seed.length, 32);
      expect(parseRecoveryCode(code.toLowerCase().replaceAll('-', ' ')), seed);
      // 确定性坏码：同一种子 + 故意写错的校验字节再编码。
      // （随机改一位有 1/256 概率新种子校验字节偶然相等，是 flake。）
      const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
      final bad = [...seed, sha256(seed)[0] ^ 0xff];
      final sb = StringBuffer();
      var buffer = 0, bits = 0;
      for (final byte in bad) {
        buffer = (buffer << 8) | byte;
        bits += 8;
        while (bits >= 5) {
          bits -= 5;
          sb.write(alphabet[(buffer >> bits) & 31]);
        }
      }
      if (bits > 0) sb.write(alphabet[(buffer << (5 - bits)) & 31]);
      expect(() => parseRecoveryCode(sb.toString()), throwsFormatException);
      expect(() => parseRecoveryCode('ABCD'), throwsFormatException);
    });

    test('同步信封往返 + 篡改拒绝', () {
      final mk = secureRandomBytes(32);
      final env = encryptSyncBlob(mk, '{"nodes":[]}');
      expect(decryptSyncBlob(mk, env), '{"nodes":[]}');
      final j = jsonDecode(env) as Map<String, dynamic>;
      final ct = unb64(j['ciphertext'] as String)..[0] ^= 1;
      j['ciphertext'] = b64(ct);
      expect(() => decryptSyncBlob(mk, jsonEncode(j)), throwsFormatException);
      expect(() => decryptSyncBlob(secureRandomBytes(32), env),
          throwsFormatException);
    });
  });

  group('同步包与合并', () {
    test('打包剔除设备专属设置，保留可同步项', () {
      final state = AppState(nodes: [node('1', 'a.com')]);
      state.settings.mixedPort = 9999;
      state.settings.hotkeySpec = 'Ctrl+Alt+X';
      final payload = buildSyncPayload(state, nowMs: 1000);
      final settings = payload['settings'] as Map;
      expect(settings.containsKey('mixedPort'), isFalse);
      expect(settings.containsKey('hotkeySpec'), isFalse);
      expect(settings.containsKey('autoStart'), isFalse);
      expect(settings['remoteDnsServer'], '1.1.1.1');
      expect((payload['nodes'] as List).length, 1);
    });

    test('节点并集合并 + 收藏取或 + 改名本地优先', () {
      final local = AppState(nodes: [node('1', 'a.com', favorite: true)]);
      local.customNodeNames['k1'] = '本地名';
      final remoteState = AppState(nodes: [
        node('2', 'a.com'),
        node('3', 'b.com'),
      ]);
      remoteState.customNodeNames['k1'] = '远端名';
      remoteState.customNodeNames['k2'] = '远端独有';
      final report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 2000));
      expect(local.nodes.length, 2);
      expect(report.addedNodes, 1);
      expect(
          local.nodes.firstWhere((n) => n.server == 'a.com').favorite, isTrue);
      expect(local.customNodeNames['k1'], '本地名');
      expect(local.customNodeNames['k2'], '远端独有');
    });

    test('远端墓碑删除本地节点；本地墓碑防旧包复活', () {
      final victim = node('1', 'a.com');
      final local = AppState(nodes: [victim, node('2', 'b.com')]);
      final remoteState = AppState();
      remoteState.deletedNodeKeys[victim.stableKey] = 3000;
      final report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 3000));
      expect(local.nodes.map((n) => n.server), ['b.com']);
      expect(report.removedNodes, 1);

      // 本地删了 c.com（墓碑 t=5000），远端旧包 t=4000 还带着它。
      final c = node('3', 'c.com');
      final local2 = AppState();
      local2.deletedNodeKeys[c.stableKey] = 5000;
      final oldRemote = AppState(nodes: [c]);
      mergeSyncPayload(local2, buildSyncPayload(oldRemote, nowMs: 4000));
      expect(local2.nodes, isEmpty);
    });

    test('订阅合并与墓碑', () {
      final local = AppState(subscriptions: [
        SubscriptionInfo(url: 'https://x/sub', remark: '本地备注'),
      ]);
      final remoteState = AppState(subscriptions: [
        SubscriptionInfo(url: 'https://x/sub', autoUpdateHours: 12),
        SubscriptionInfo(url: 'https://y/sub'),
      ]);
      final report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 2000));
      expect(local.subscriptions.length, 2);
      expect(report.addedSubs, 1);
      expect(local.subscriptionByUrl('https://x/sub')!.remark, '本地备注');
      expect(local.subscriptionByUrl('https://x/sub')!.autoUpdateHours, 12);
    });

    test('设置 LWW：远端新才覆盖，设备项不动', () {
      final local = AppState();
      local.settings.mixedPort = 7777;
      local.settings.remoteDnsServer = '8.8.8.8';
      local.syncUpdatedAtMs = 5000;
      final remoteState = AppState();
      remoteState.settings.remoteDnsServer = '9.9.9.9';
      // 远端旧包不覆盖。
      var report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 4000));
      expect(report.settingsApplied, isFalse);
      expect(local.settings.remoteDnsServer, '8.8.8.8');
      // 远端新包覆盖可同步项，端口保留本地。
      report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 6000));
      expect(report.settingsApplied, isTrue);
      expect(local.settings.remoteDnsServer, '9.9.9.9');
      expect(local.settings.mixedPort, 7777);
    });
  });

  group('加密备份 .cnm13bak', () {
    test('导出/导入往返，错口令拒绝，短口令拒绝', () {
      final state = AppState(nodes: [node('1', 'a.com')]);
      final bak =
          exportEncryptedBackup(state, 'passphrase-123', iterations: 100000);
      expect(bak.contains('a.com'), isFalse); // 密文不漏明文
      final restored = importEncryptedBackup(bak, 'passphrase-123');
      expect(restored.nodes.single.server, 'a.com');
      expect(() => importEncryptedBackup(bak, 'wrong-pass'),
          throwsFormatException);
      expect(
          () => exportEncryptedBackup(state, 'short'), throwsFormatException);
      expect(() => importEncryptedBackup('{"x":1}', 'passphrase-123'),
          throwsFormatException);
    });
  });

  group('同步防丢数据回归（v0.8.3 真机视频）', () {
    test('云端空包不覆盖本地节点/订阅/规则', () {
      final local = AppState(nodes: [node('1', 'a.com')]);
      local.syncUpdatedAtMs = 1000;
      final remote = buildSyncPayload(AppState(), nowMs: 9000);
      mergeSyncPayload(local, remote);
      expect(local.nodes.length, 1);
    });

    test('云端缺失节点不删本地（无墓碑）', () {
      final local = AppState(nodes: [node('1', 'a.com'), node('2', 'b.com')]);
      local.syncUpdatedAtMs = 1000;
      final remote =
          buildSyncPayload(AppState(nodes: [node('2', 'b.com')]), nowMs: 9000);
      final report = mergeSyncPayload(local, remote);
      expect(local.nodes.length, 2);
      expect(report.removedNodes, 0);
    });

    test('旧墓碑不删重新添加的节点，且不进上传包', () {
      // 视频场景：云端留有 t=3000 墓碑，用户 t=8000 重新添加，
      // 防抖自动同步拉到旧墓碑，节点不能消失。
      final reAdded = node('1', 'a.com');
      final local = AppState(nodes: [reAdded]);
      local.syncUpdatedAtMs = 8000;
      final remoteState = AppState();
      remoteState.deletedNodeKeys[reAdded.stableKey] = 3000;
      final report =
          mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 3000));
      expect(local.nodes.length, 1);
      expect(report.removedNodes, 0);
      expect(local.deletedNodeKeys.containsKey(reAdded.stableKey), isFalse);
      final upload = buildSyncPayload(local, nowMs: 9000);
      expect((upload['nodes'] as List).length, 1);
      expect((upload['deletedNodeKeys'] as Map).containsKey(reAdded.stableKey),
          isFalse);
    });

    test('新墓碑仍能删除（别台设备刚删）', () {
      final victim = node('1', 'a.com');
      final local = AppState(nodes: [victim]);
      local.syncUpdatedAtMs = 1000;
      final remoteState = AppState();
      remoteState.deletedNodeKeys[victim.stableKey] = 5000;
      mergeSyncPayload(local, buildSyncPayload(remoteState, nowMs: 5000));
      expect(local.nodes, isEmpty);
    });

    test('performSync 云端空包+旧墓碑：本地保留并回传修复', () async {
      final mk = secureRandomBytes(32);
      final localNode = node('1', 'a.com');
      final cloudState = AppState();
      cloudState.deletedNodeKeys[localNode.stableKey] = 3000;
      var serverCipher = encryptSyncBlob(
          mk, jsonEncode(buildSyncPayload(cloudState, nowMs: 3000)));
      var serverVersion = 1;
      final client = SyncClient(transport: (method, uri, headers, body) async {
        if (method == 'GET') {
          return (
            status: 200,
            body: jsonEncode(
                {'version': serverVersion, 'ciphertext': serverCipher})
          );
        }
        final req = jsonDecode(body!) as Map<String, dynamic>;
        serverCipher = req['ciphertext'] as String;
        serverVersion++;
        return (status: 200, body: jsonEncode({'version': serverVersion}));
      });
      final account =
          SyncAccount(email: 'a@b.c', token: 'tok', masterKeyB64: b64(mk));
      final state = AppState(nodes: [localNode]);
      state.syncUpdatedAtMs = 8000; // 重新添加时间晚于墓碑
      await performSync(client: client, account: account, state: state);
      expect(state.nodes.length, 1);
      // 回传云端的包里有节点、无墓碑。
      final uploaded =
          jsonDecode(decryptSyncBlob(mk, serverCipher)) as Map<String, dynamic>;
      expect((uploaded['nodes'] as List).length, 1);
      expect(
          (uploaded['deletedNodeKeys'] as Map).containsKey(localNode.stableKey),
          isFalse);
    });

    test('performSync 云端无数据（首次同步）以本地为准上传', () async {
      final mk = secureRandomBytes(32);
      String? uploadedCipher;
      final client = SyncClient(transport: (method, uri, headers, body) async {
        if (method == 'GET') {
          return (
            status: 200,
            body: jsonEncode({'version': 0, 'ciphertext': null})
          );
        }
        uploadedCipher =
            (jsonDecode(body!) as Map<String, dynamic>)['ciphertext'] as String;
        return (status: 200, body: jsonEncode({'version': 1}));
      });
      final account =
          SyncAccount(email: 'a@b.c', token: 'tok', masterKeyB64: b64(mk));
      final state = AppState(nodes: [node('1', 'a.com')]);
      await performSync(client: client, account: account, state: state);
      expect(state.nodes.length, 1);
      final uploaded = jsonDecode(decryptSyncBlob(mk, uploadedCipher!))
          as Map<String, dynamic>;
      expect((uploaded['nodes'] as List).length, 1);
    });
  });

  group('REST 客户端与完整同步（假服务器）', () {
    test('默认 base 走 /index.php/wp-json/（根路径 PUT/DELETE 被 nginx 405）', () async {
      final seen = <String>[];
      final client = SyncClient(transport: (method, uri, headers, body) async {
        seen.add('$method $uri');
        return (status: 200, body: jsonEncode({'version': 1}));
      });
      await client.putBlob('tok', 0, 'cipher');
      await client.deleteAccount('tok');
      expect(seen, [
        'PUT https://weiruan.org/index.php/wp-json/cnm13-sync/v1/blob',
        'DELETE https://weiruan.org/index.php/wp-json/cnm13-sync/v1/account',
      ]);
    });

    test('performSync 拉合并传 + 409 重试', () async {
      final mk = secureRandomBytes(32);
      var serverVersion = 1;
      var serverCipher = encryptSyncBlob(
          mk,
          jsonEncode(buildSyncPayload(
              AppState(nodes: [node('9', 'remote.com')]),
              nowMs: 1000)));
      var putAttempts = 0;
      final client = SyncClient(transport: (method, uri, headers, body) async {
        expect(headers['Authorization'], 'Bearer tok');
        if (method == 'GET') {
          return (
            status: 200,
            body: jsonEncode(
                {'version': serverVersion, 'ciphertext': serverCipher})
          );
        }
        // PUT：第一次模拟别的设备抢先更新 → 409。
        putAttempts++;
        final req = jsonDecode(body!) as Map<String, dynamic>;
        if (putAttempts == 1) {
          serverVersion++;
          return (status: 409, body: jsonEncode({'message': 'conflict'}));
        }
        expect(req['base_version'], serverVersion);
        serverCipher = req['ciphertext'] as String;
        serverVersion++;
        return (status: 200, body: jsonEncode({'version': serverVersion}));
      });
      final account = SyncAccount(
          email: 'a@b.c', token: 'tok', masterKeyB64: b64(mk), dirty: true);
      final state = AppState(nodes: [node('1', 'local.com')]);
      final report =
          await performSync(client: client, account: account, state: state);
      expect(state.nodes.map((n) => n.server).toSet(),
          {'local.com', 'remote.com'});
      expect(report.addedNodes, 1);
      expect(account.dirty, isFalse);
      expect(account.baseVersion, serverVersion);
      // 服务器上存的是密文，明文节点域名不出现。
      expect(serverCipher.contains('local.com'), isFalse);
    });

    test('token 过期 401 抛可读错误，本地不受影响', () async {
      final client = SyncClient(
          transport: (m, u, h, b) async =>
              (status: 401, body: jsonEncode({'code': 'token_expired'})));
      final account = SyncAccount(
          email: 'a@b.c',
          token: 'old',
          masterKeyB64: b64(secureRandomBytes(32)));
      final state = AppState(nodes: [node('1', 'a.com')]);
      await expectLater(
        performSync(client: client, account: account, state: state),
        throwsA(isA<SyncApiException>()
            .having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
      );
      expect(state.nodes.length, 1);
    });
  });
}
