import 'dart:convert';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

/// 个人中心删减节点/订阅 + 同步墓碑（v0.8.4）。
/// 场景口径：新墓碑（别台设备刚删）必须生效；旧墓碑（本地
/// 其后重新添加）绝不误删；有意删光不能被清零保险复活。

ProxyNode node(String id, String server, {String? group}) => ProxyNode(
      id: id,
      name: 'n-$server',
      protocol: Protocol.vless,
      server: server,
      port: 443,
      uuid: 'uuid-$server',
      group: group,
    );

void main() {
  group('个人中心删除操作', () {
    test('批量删节点：写墓碑、清自定义名与选中、其余不动', () {
      final a = node('1', 'a.com');
      final b = node('2', 'b.com');
      final c = node('3', 'c.com');
      final state = AppState(nodes: [a, b, c]);
      state.customNodeNames[a.stableKey] = '我的A';
      state.customNodeNames[c.stableKey] = '我的C';
      state.selectedNodeId = '1';
      state.syncUpdatedAtMs = 1000;

      final removed = state.deleteNodesByIds({'1', '2'}, nowMs: 5000);
      expect(removed, 2);
      expect(state.nodes.map((n) => n.server), ['c.com']);
      expect(state.deletedNodeKeys[a.stableKey], 5000);
      expect(state.deletedNodeKeys[b.stableKey], 5000);
      expect(state.deletedNodeKeys.containsKey(c.stableKey), isFalse);
      expect(state.customNodeNames.containsKey(a.stableKey), isFalse);
      expect(state.customNodeNames[c.stableKey], '我的C');
      expect(state.selectedNodeId, isNull);
      expect(state.syncUpdatedAtMs, 5000);
    });

    test('删不存在/空集合：返回 0 且不写墓碑不动时间', () {
      final state = AppState(nodes: [node('1', 'a.com')]);
      state.syncUpdatedAtMs = 1000;
      expect(state.deleteNodesByIds({}, nowMs: 5000), 0);
      expect(state.deleteNodesByIds({'nope'}, nowMs: 5000), 0);
      expect(state.nodes.length, 1);
      expect(state.deletedNodeKeys, isEmpty);
      expect(state.syncUpdatedAtMs, 1000);
    });

    test('同 stableKey 重复节点删一份：不写墓碑，存活份保留', () {
      final a1 = node('1', 'a.com');
      final a2 = node('2', 'a.com'); // 同连接参数 → 同 stableKey
      expect(a1.stableKey, a2.stableKey);
      final state = AppState(nodes: [a1, a2]);
      state.customNodeNames[a1.stableKey] = '我的A';
      expect(state.deleteNodesByIds({'1'}, nowMs: 5000), 1);
      expect(state.nodes.single.id, '2');
      expect(state.deletedNodeKeys, isEmpty);
      expect(state.customNodeNames[a1.stableKey], '我的A');
      // 两份都删才写墓碑。
      expect(state.deleteNodesByIds({'2'}, nowMs: 6000), 1);
      expect(state.deletedNodeKeys[a1.stableKey], 6000);
    });

    test('删订阅：订阅+其节点双墓碑，手动节点与别的订阅不动', () {
      const url = 'https://x/sub';
      final state = AppState(
        nodes: [
          node('1', 'a.com', group: url),
          node('2', 'b.com', group: url),
          node('3', 'c.com'), // 手动
          node('4', 'd.com', group: 'https://y/sub'),
        ],
        subscriptions: [
          SubscriptionInfo(url: url, remark: '机场X'),
          SubscriptionInfo(url: 'https://y/sub'),
        ],
      );
      final (subs, nodes) = state.deleteSubscriptionByUrl(url, nowMs: 5000);
      expect((subs, nodes), (1, 2));
      expect(state.subscriptions.single.url, 'https://y/sub');
      expect(state.nodes.map((n) => n.server), ['c.com', 'd.com']);
      expect(state.deletedSubUrls[url], 5000);
      expect(state.deletedNodeKeys.length, 2);
      // 不存在的订阅：不改数据。
      expect(state.deleteSubscriptionByUrl(url, nowMs: 9000), (0, 0));
      expect(state.syncUpdatedAtMs, 5000);
    });

    test('搜索过滤：展示名/协议/地址/来源命中，空词全量', () {
      final state = AppState(nodes: [
        node('1', 'jp.example.com'),
        node('2', 'hk.example.com', group: 'https://x/sub'),
      ]);
      state.renameNode(state.nodes[0], '东京主力');
      List<ProxyNode> q(String s) =>
          filterNodes(state.nodes, s, displayName: state.displayName);
      expect(q('').length, 2);
      expect(q('东京').single.server, 'jp.example.com');
      expect(q('HK').single.server, 'hk.example.com');
      expect(q('vless').length, 2);
      expect(q('不存在'), isEmpty);
    });
  });

  group('删减后同步墓碑', () {
    test('A 批量删 → 同步包 → B 合并：删的没了、留的还在', () {
      final a = AppState(nodes: [
        node('1', 'a.com'),
        node('2', 'b.com'),
        node('3', 'c.com'),
      ]);
      a.syncUpdatedAtMs = 1000;
      a.deleteNodesByIds({'1', '2'}, nowMs: 5000);
      final payload = buildSyncPayload(a, nowMs: 5000);
      // 上传包不带已删节点、带新墓碑，不自相矛盾。
      expect((payload['nodes'] as List).length, 1);
      expect((payload['deletedNodeKeys'] as Map).length, 2);

      final b = AppState(nodes: [
        node('1', 'a.com'),
        node('2', 'b.com'),
        node('3', 'c.com'),
      ]);
      b.syncUpdatedAtMs = 1000; // B 上次同步早于删除
      final report = mergeSyncPayload(b, payload);
      expect(b.nodes.map((n) => n.server), ['c.com']);
      expect(report.removedNodes, 2);
    });

    test('A 删订阅 → B 合并：订阅与节点一起没，手动节点保留', () {
      const url = 'https://x/sub';
      AppState device() => AppState(
            nodes: [node('1', 'a.com', group: url), node('2', 'm.com')],
            subscriptions: [SubscriptionInfo(url: url)],
          );
      final a = device()..syncUpdatedAtMs = 1000;
      a.deleteSubscriptionByUrl(url, nowMs: 5000);
      final b = device()..syncUpdatedAtMs = 1000;
      final report = mergeSyncPayload(b, buildSyncPayload(a, nowMs: 5000));
      expect(b.subscriptions, isEmpty);
      expect(b.nodes.map((n) => n.server), ['m.com']);
      expect(report.removedSubs, 1);
      expect(report.removedNodes, 1);
    });

    test('旧墓碑不误删重新添加的节点（个人中心删后又加回）', () {
      final state = AppState(nodes: [node('1', 'a.com')]);
      state.deleteNodesByIds({'1'}, nowMs: 3000);
      // 用户 t=8000 重新添加同一节点：清墓碑、更新变更时间。
      final reAdded = node('9', 'a.com');
      state.nodes.add(reAdded);
      state.deletedNodeKeys.remove(reAdded.stableKey);
      state.syncUpdatedAtMs = 8000;
      // 云端还留着 t=3000 的旧墓碑包。
      final cloud = AppState();
      cloud.deletedNodeKeys[reAdded.stableKey] = 3000;
      final report =
          mergeSyncPayload(state, buildSyncPayload(cloud, nowMs: 3000));
      expect(state.nodes.length, 1);
      expect(report.removedNodes, 0);
    });

    test('改名随同步包到 B；B 本地已有改名不被覆盖', () {
      final a = AppState(nodes: [node('1', 'a.com')]);
      a.renameNode(a.nodes.single, '东京主力');
      final payload = buildSyncPayload(a, nowMs: 5000);

      final b = AppState(nodes: [node('1', 'a.com')]);
      mergeSyncPayload(b, payload);
      expect(b.displayName(b.nodes.single), '东京主力');

      final c = AppState(nodes: [node('1', 'a.com')]);
      c.renameNode(c.nodes.single, 'C 自己的名');
      mergeSyncPayload(c, payload);
      expect(c.displayName(c.nodes.single), 'C 自己的名');
    });

    test('有意删光全部节点：performSync 不被清零保险复活', () async {
      // A 把节点删光并上传：云端包 0 节点 + 全覆盖新墓碑。
      final a = AppState(nodes: [node('1', 'a.com'), node('2', 'b.com')]);
      a.syncUpdatedAtMs = 1000;
      a.deleteNodesByIds({'1', '2'}, nowMs: 5000);
      final mk = secureRandomBytes(32);
      var serverCipher =
          encryptSyncBlob(mk, jsonEncode(buildSyncPayload(a, nowMs: 5000)));
      var serverVersion = 1;
      final client = SyncClient(transport: (method, uri, headers, body) async {
        if (method == 'GET') {
          return (
            status: 200,
            body: jsonEncode(
                {'version': serverVersion, 'ciphertext': serverCipher})
          );
        }
        serverCipher =
            (jsonDecode(body!) as Map<String, dynamic>)['ciphertext'] as String;
        serverVersion++;
        return (status: 200, body: jsonEncode({'version': serverVersion}));
      });
      final account =
          SyncAccount(email: 'a@b.c', token: 'tok', masterKeyB64: b64(mk));
      // B 还留着两节点，上次同步 t=1000，早于删除 t=5000。
      final b = AppState(nodes: [node('1', 'a.com'), node('2', 'b.com')]);
      b.syncUpdatedAtMs = 1000;
      final report =
          await performSync(client: client, account: account, state: b);
      expect(b.nodes, isEmpty);
      expect(report.guardRestoredNodes, 0);
      expect(report.removedNodes, 2);
      // 回传云端仍是 0 节点，删除不被复活。
      final uploaded =
          jsonDecode(decryptSyncBlob(mk, serverCipher)) as Map<String, dynamic>;
      expect((uploaded['nodes'] as List), isEmpty);
    });

    test('云端异常清零（墓碑没覆盖全）保险仍恢复', () async {
      // 云端包 0 节点，只有一条新墓碑盖住 a.com，b.com 无墓碑
      // 却也不见了 = 云端异常，保险恢复本地并回传。
      final cloud = AppState();
      cloud.deletedNodeKeys[node('1', 'a.com').stableKey] = 5000;
      final mk = secureRandomBytes(32);
      var serverCipher =
          encryptSyncBlob(mk, jsonEncode(buildSyncPayload(cloud, nowMs: 5000)));
      var serverVersion = 1;
      final client = SyncClient(transport: (method, uri, headers, body) async {
        if (method == 'GET') {
          return (
            status: 200,
            body: jsonEncode(
                {'version': serverVersion, 'ciphertext': serverCipher})
          );
        }
        serverCipher =
            (jsonDecode(body!) as Map<String, dynamic>)['ciphertext'] as String;
        serverVersion++;
        return (status: 200, body: jsonEncode({'version': serverVersion}));
      });
      final account =
          SyncAccount(email: 'a@b.c', token: 'tok', masterKeyB64: b64(mk));
      final b = AppState(nodes: [node('1', 'a.com'), node('2', 'b.com')]);
      b.syncUpdatedAtMs = 1000;
      final report =
          await performSync(client: client, account: account, state: b);
      // a.com 被新墓碑合法删除，b.com 无墓碑必须保留，未清零。
      expect(b.nodes.map((n) => n.server), ['b.com']);
      expect(report.removedNodes, 1);
      expect(report.guardRestoredNodes, 0);
    });
  });
}
