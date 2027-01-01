// ignore_for_file: deprecated_member_use
import 'dart:io';
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:cnm13/ui/home_page.dart';
import 'package:cnm13/ui/persistence.dart';
import 'package:cnm13/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  core.AppState fakeState() {
    final s = core.AppState();
    s.nodes = [
      for (var i = 0; i < 12; i++)
        core.ProxyNode(
          id: 'n$i',
          name: ['日本东京 01','香港 02','新加坡 01','美国洛杉矶 03'][i % 4],
          protocol: core.Protocol.vless,
          server: 'jp$i.example.com',
          port: 443,
          latencyMs: 40 + i * 20,
          favorite: i == 1,
        ),
    ];
    s.selectedNodeId = 'n0';
    return s;
  }

  for (final size in [const Size(1200, 800), const Size(390, 780)]) {
    for (final style in core.AppThemeStyle.values) {
      testWidgets('home ${size.width} theme=${style.name}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final dir = Directory.systemTemp.createTempSync('cnm13ui');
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
        expect(find.text('主页'), findsWidgets);
        expect(find.text('日本东京 01'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
