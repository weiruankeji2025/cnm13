import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

/// v0.3.2 持久化回归测试。
///
/// 背景：用户 Windows 实测「关闭软件后再次打开，之前添加的节点不在了」。
/// 根因是旧 save() 在 Windows 上 rename 覆盖已存在的 state.json 必失败
/// （MoveFile 无 REPLACE_EXISTING），第二次保存起全部落不了盘。
/// Linux 上 rename 能覆盖，单靠本机跑测测不出 Windows 失败本身，
/// 因此这里重点锁住：重复保存覆盖、并发保存排队、遗留 .tmp 恢复、
/// 旧位置迁移、模拟重启后全部字段仍在。Windows 真机仍需用户复测。
void main() {
  late Directory dir;
  late String path;

  ProxyNode fakeNode(String id, String name, {String? group}) => ProxyNode(
        id: id,
        name: name,
        protocol: Protocol.vmess,
        server: 'fake-$id.example.com',
        port: 443,
        uuid: '00000000-0000-4000-8000-00000000000$id',
        group: group,
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cnm13_persist_test');
    path = '${dir.path}/cnm13/state.json';
  });
  tearDown(() => dir.delete(recursive: true));

  test('模拟重启：添加节点/订阅/选中/设置保存后重新加载全部仍在', () async {
    final groups = defaultStrategyGroups();
    groups[1].selectedNodeId = '2';
    final state = AppState(
      nodes: [
        fakeNode('1', '手动节点'),
        fakeNode('2', '订阅节点', group: 'https://sub.example.com/link'),
      ],
      subscriptionUrls: ['https://sub.example.com/link'],
      selectedNodeId: '2',
      themeMode: AppThemeMode.dark,
      mode: ProxyMode.rule,
      tunEnabled: true,
      groups: groups,
      activeGroupId: 'manual',
      chain: ChainConfig(enabled: true, entryNodeId: '1', exitNodeId: '2'),
      customRules: [
        CustomRule(
          id: 'r1',
          matchType: RuleMatchType.domainSuffix,
          value: 'example.com',
          action: RuleAction.direct,
        ),
      ],
    );
    await AppStateStore(path).save(state);

    // 新建 store 实例模拟关掉软件重新打开。
    final loaded = await AppStateStore(path).load();
    expect(loaded, isNotNull);
    expect(loaded!.nodes.map((n) => n.name), ['手动节点', '订阅节点']);
    expect(loaded.nodes[1].group, 'https://sub.example.com/link');
    expect(loaded.subscriptionUrls, ['https://sub.example.com/link']);
    expect(loaded.selectedNodeId, '2');
    expect(loaded.themeMode, AppThemeMode.dark);
    expect(loaded.mode, ProxyMode.rule);
    expect(loaded.tunEnabled, isTrue);
    expect(loaded.activeGroup!.id, 'manual');
    expect(loaded.groupByKind(StrategyKind.manual)!.selectedNodeId, '2');
    expect(loaded.chain.enabled, isTrue);
    expect(loaded.chain.entryNodeId, '1');
    expect(loaded.chain.exitNodeId, '2');
    expect(loaded.customRules.single.value, 'example.com');
  });

  test('重复保存覆盖已存在文件：先存空状态再加节点，重启节点仍在', () async {
    // 复刻用户场景：先触发任意保存（切主题等）让 state.json 存在，
    // 之后添加节点再保存——旧版正是在这一步 Windows 上失败丢节点。
    final store = AppStateStore(path);
    await store.save(AppState(themeMode: AppThemeMode.dark));
    expect(File(path).existsSync(), isTrue);

    final state = AppState(nodes: [fakeNode('1', '后加的节点')]);
    await store.save(state);
    await store.save(state); // 第三次保存同样覆盖

    final loaded = await AppStateStore(path).load();
    expect(loaded!.nodes.single.name, '后加的节点');
    // 不应残留临时/备份文件。
    final leftovers = Directory('${dir.path}/cnm13')
        .listSync()
        .where((e) => e.path.contains('.tmp') || e.path.contains('.bak-'));
    expect(leftovers, isEmpty);
  });

  test('并发保存排队：20 次同时保存，最终文件是最后一次状态且可解析', () async {
    final store = AppStateStore(path);
    final saves = <Future<void>>[
      for (var i = 0; i < 20; i++)
        store.save(AppState(
          nodes: [fakeNode('1', '节点$i')],
          selectedNodeId: '1',
        )),
    ];
    await Future.wait(saves);
    final loaded = await AppStateStore(path).load();
    expect(loaded!.nodes.single.name, '节点19');
  });

  test('旧版遗留 .tmp 恢复：正式文件是旧空状态，.tmp 有节点，加载自动找回并迁移', () async {
    await Directory('${dir.path}/cnm13').create(recursive: true);
    // v0.3.1 失败现场：state.json 停在加节点之前，最新数据在 .tmp。
    await File(path).writeAsString(AppState().encode());
    final withNodes = AppState(
      nodes: [fakeNode('1', '找回的节点')],
      subscriptionUrls: ['https://sub.example.com/link'],
      selectedNodeId: '1',
    );
    await File('$path.tmp').writeAsString(withNodes.encode());

    final store = AppStateStore(path);
    final loaded = await store.load();
    expect(loaded!.nodes.single.name, '找回的节点');
    expect(loaded.subscriptionUrls, ['https://sub.example.com/link']);
    expect(store.recoveredFromLegacy, isTrue);
    // 已迁移写回正式文件且 .tmp 清掉，再次重启仍在。
    expect(File('$path.tmp').existsSync(), isFalse);
    final again = await AppStateStore(path).load();
    expect(again!.nodes.single.name, '找回的节点');
  });

  test('正式文件损坏但 .tmp 完整：从 .tmp 恢复', () async {
    await Directory('${dir.path}/cnm13').create(recursive: true);
    await File(path).writeAsString('{损坏');
    await File('$path.tmp')
        .writeAsString(AppState(nodes: [fakeNode('1', '幸存节点')]).encode());
    final loaded = await AppStateStore(path).load();
    expect(loaded!.nodes.single.name, '幸存节点');
  });

  test('旧位置迁移：主文件不存在时读 legacyPaths 并写回主文件', () async {
    final legacyPath = '${dir.path}/old/state.json';
    await AppStateStore(legacyPath)
        .save(AppState(nodes: [fakeNode('1', '旧位置节点')]));

    final store = AppStateStore(path, legacyPaths: [legacyPath]);
    final loaded = await store.load();
    expect(loaded!.nodes.single.name, '旧位置节点');
    expect(store.recoveredFromLegacy, isTrue);
    expect(File(path).existsSync(), isTrue);
  });

  test('保存失败抛错不静默：目标路径是目录时 save 必须抛', () async {
    final dirAsFile = '${dir.path}/blocked';
    await Directory(dirAsFile).create(recursive: true);
    // filePath 指向已存在目录，替换必然失败，应抛错给 UI 提示。
    final store = AppStateStore(dirAsFile);
    await expectLater(
        store.save(AppState(nodes: [fakeNode('1', 'x')])), throwsA(anything));
  });

  test('删除节点后保存重启：节点确实不在（不被遗留文件复活）', () async {
    final store = AppStateStore(path);
    await store.save(AppState(nodes: [fakeNode('1', '要删的')]));
    await store.save(AppState());
    final loaded = await AppStateStore(path).load();
    expect(loaded!.nodes, isEmpty);
  });
}
