import 'package:flutter/material.dart';

import 'ui/home_page.dart';
import 'ui/theme.dart';

void main() {
  runApp(const Cnm13App());
}

/// cnm13 — 威软科技多核心代理客户端（第一期 UI 骨架）。
///
/// 默认亮色主题，可在顶栏切换 亮色 / 深色 / 跟随系统。
/// TODO(core): 主题选择目前只保存在内存中，重启后回到默认亮色；
/// 接入持久化存储后应恢复上次选择。
class Cnm13App extends StatefulWidget {
  const Cnm13App({super.key});

  @override
  State<Cnm13App> createState() => _Cnm13AppState();
}

class _Cnm13AppState extends State<Cnm13App> {
  // 默认亮色，不跟随系统（产品口径，见效果图）。
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'cnm13',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _themeMode,
      // TODO(i18n): 界面文案先写中文；如需系统语言/多语言，
      // 再引入 flutter_localizations 并配置 supportedLocales。
      home: HomePage(
        themeMode: _themeMode,
        onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
      ),
    );
  }
}
