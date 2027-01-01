// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:cnm13/ui/account_sync.dart';
import 'package:cnm13/ui/personal_center.dart';
import 'package:cnm13/ui/theme.dart';
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late core.AppState state;
  late AccountSyncController controller;
  late List<Set<String>> deletedBatches;
  late List<String> deletedSubs;

  core.ProxyNode node(String id, String name, {String? group}) =>
      core.ProxyNode(
        id: id,
        name: name,
        protocol: core.Protocol.vless,
        server: '$id.example.com',
        port: 443,
        group: group,
      );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cnm13profile');
    state = core.AppState(
      nodes: [
        node('1', '日本东京 01', group: 'https://x/sub'),
        node('2', '香港 02', group: 'https://x/sub'),
        node('3', '手动节点'),
      ],
      subscriptions: [core.SubscriptionInfo(url: 'https://x/sub', remark: '机场X')],
    );
    state.selectedNodeId = '1';
    controller = AccountSyncController(
      accountFilePath: '${dir.path}/cnm13-account.json',
      state: state,
      onMerged: () {},
      showMessage: (_) {},
    );
    deletedBatches = [];
    deletedSubs = [];
  });

  tearDown(() {
    controller.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester tester, {bool loggedIn = true}) async {
    if (loggedIn) {
      controller.account = core.SyncAccount(
        email: 'user@example.com',
        token: 'tok',
        masterKeyB64: core.b64(core.secureRandomBytes(32)),
        lastSyncMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: PersonalCenterPage(
          controller: controller,
          state: state,
          onDeleteNodes: (ids) async {
            deletedBatches.add(ids);
            return state.deleteNodesByIds(ids);
          },
          onDeleteSubscription: (url) async {
            deletedSubs.add(url);
            state.deleteSubscriptionByUrl(url);
          },
          onRenameNode: state.renameNode,
          onGoSettings: () {},
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('已登录：邮箱/同步状态/节点订阅列表可见', (tester) async {
    await pump(tester);
    expect(find.text('个人中心'), findsOneWidget);
    expect(find.text('user@example.com'), findsOneWidget);
    expect(find.textContaining('最近同步'), findsOneWidget);
    expect(find.text('日本东京 01'), findsOneWidget);
    expect(find.text('机场X'), findsWidgets);
    expect(find.text('使用中'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索过滤节点', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, '香港');
    await tester.pump();
    expect(find.text('香港 02'), findsOneWidget);
    expect(find.text('日本东京 01'), findsNothing);
    expect(find.textContaining('全选筛选结果 1 个'), findsOneWidget);
  });

  testWidgets('勾选批量删除：确认后删除并写墓碑', (tester) async {
    await pump(tester);
    // 勾第一、二个节点（Checkbox 顺序：全选 + 各行）。
    final boxes = find.byType(Checkbox);
    await tester.tap(boxes.at(1));
    await tester.pump();
    await tester.tap(boxes.at(2));
    await tester.pump();
    expect(find.text('批量删除 (2)'), findsOneWidget);
    await tester.tap(find.text('批量删除 (2)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('共 2 个节点，删除后不可恢复'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(deletedBatches.single, {'1', '2'});
    expect(state.nodes.map((n) => n.id), ['3']);
    expect(state.deletedNodeKeys.length, 2);
    expect(find.text('日本东京 01'), findsNothing);
  });

  testWidgets('单个删除取消不删', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('删除节点').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(deletedBatches, isEmpty);
    expect(state.nodes.length, 3);
  });

  testWidgets('改名生效并显示新名', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('改名').first);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, '日本东京 01'), '东京主力');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(state.displayName(state.nodes.first), '东京主力');
    expect(find.text('东京主力'), findsOneWidget);
  });

  testWidgets('删订阅连带节点', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('删除订阅及其节点'));
    await tester.pumpAndSettle();
    expect(find.textContaining('及其 2 个节点'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除订阅'));
    await tester.pumpAndSettle();
    expect(deletedSubs, ['https://x/sub']);
    expect(state.subscriptions, isEmpty);
    expect(state.nodes.map((n) => n.id), ['3']);
    expect(state.deletedSubUrls.containsKey('https://x/sub'), isTrue);
  });

  testWidgets('未登录：提示去设置登录，节点仍可管理', (tester) async {
    await pump(tester, loggedIn: false);
    expect(find.text('未登录'), findsOneWidget);
    expect(find.text('去设置登录 / 注册'), findsOneWidget);
    expect(find.text('日本东京 01'), findsOneWidget);
  });
}
