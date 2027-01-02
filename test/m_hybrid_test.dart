// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:cnm13/ui/home_page.dart';
import 'package:cnm13/ui/persistence.dart';
import 'package:cnm13/ui/theme.dart';
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// M 混搭版 UI（v1.1.0）：桌面侧栏+深色大卡+节点卡，
/// 安卓大圆钮主页+常用节点卡，节点页分组列表。数据全真实注入。
void main() {
  core.AppState fakeState() {
    final s = core.AppState();
    s.nodes = [
      core.ProxyNode(
        id: 'n0',
        name: '香港 HKT 01',
        protocol: core.Protocol.vless,
        server: 'hk.example.com',
        port: 443,
        latencyMs: 38,
        favorite: true,
      ),
      core.ProxyNode(
        id: 'n1',
        name: '日本东京 02',
        protocol: core.Protocol.trojan,
        server: 'jp.example.com',
        port: 443,
        latencyMs: 62,
      ),
    ];
    s.selectedNodeId = 'n0';
    return s;
  }

  Future<void> pumpHome(
    WidgetTester tester,
    Size size, {
    core.AppThemeStyle style = core.AppThemeStyle.minimal,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('cnm13m');
    final storage = StateStorage(
      core.AppStateStore('${dir.path}/state.json'),
      'test',
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.of(style),
      darkTheme: AppTheme.of(style, systemDark: true),
      themeMode: style == core.AppThemeStyle.system
          ? ThemeMode.system
          : (style.isDark ? ThemeMode.dark : ThemeMode.light),
      home: HomePage(
        themeStyle: style,
        onThemeStyleChanged: (_) {},
        state: fakeState(),
        storage: storage,
        onSave: () async {},
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('桌面 M 版：侧栏系统代理卡+深色大卡+模式钮+节点卡',
      (tester) async {
    await pumpHome(tester, const Size(1280, 860));
    expect(find.text('v1.1.11'), findsOneWidget);
    expect(find.text('系统代理'), findsWidgets);
    expect(find.textContaining('已开启'), findsWidgets);
    expect(find.textContaining('当前代理组'), findsOneWidget);
    expect(find.text('香港 HKT 01'), findsWidgets);
    expect(find.text('规则'), findsWidgets);
    expect(find.text('全局'), findsWidgets);
    expect(find.text('直连'), findsWidgets);
    expect(find.text('连接'), findsOneWidget);
    expect(find.text('38'), findsWidgets); // 延迟弧环数字（真实注入）
    expect(tester.takeException(), isNull);
  });

  testWidgets('安卓 M 版：大圆钮+未连接状态+常用节点卡', (tester) async {
    await pumpHome(tester, const Size(390, 844));
    expect(find.byIcon(Icons.power_settings_new), findsOneWidget);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('香港 HKT 01'), findsWidgets);
    expect(find.text('38'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('安卓节点页：选择节点分组列表+打勾', (tester) async {
    await pumpHome(tester, const Size(390, 844));
    await tester.tap(find.text('节点').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('选择节点'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.textContaining('38 ms'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('M 深色桌面可渲染', (tester) async {
    await pumpHome(tester, const Size(1280, 860),
        style: core.AppThemeStyle.proDark);
    expect(find.textContaining('当前代理组'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
