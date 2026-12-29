import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';

import 'ui/home_page.dart';
import 'ui/persistence.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 启动恢复持久化状态（节点/订阅/主题/模式/TUN/策略/链式/规则）；
  // 读不到或文件损坏（核心层会改名备份）时用默认状态，不假装恢复成功。
  final storage = await resolveStateStorage();
  final state = await storage.store.load() ?? core.AppState();
  runApp(Cnm13App(state: state, storage: storage));
}

/// cnm13 — 威软科技多核心代理客户端。
///
/// 默认亮色主题，可切换 亮色 / 深色 / 跟随系统；选择持久化到本地 JSON，
/// 重启自动恢复（状态文件位置见 ui/persistence.dart）。
class Cnm13App extends StatefulWidget {
  const Cnm13App({super.key, required this.state, required this.storage});

  final core.AppState state;
  final StateStorage storage;

  @override
  State<Cnm13App> createState() => _Cnm13AppState();
}

class _Cnm13AppState extends State<Cnm13App> {
  late ThemeMode _themeMode = _toThemeMode(widget.state.themeMode);

  static ThemeMode _toThemeMode(core.AppThemeMode mode) => switch (mode) {
    core.AppThemeMode.light => ThemeMode.light,
    core.AppThemeMode.dark => ThemeMode.dark,
    core.AppThemeMode.system => ThemeMode.system,
  };

  static core.AppThemeMode _fromThemeMode(ThemeMode mode) => switch (mode) {
    ThemeMode.light => core.AppThemeMode.light,
    ThemeMode.dark => core.AppThemeMode.dark,
    ThemeMode.system => core.AppThemeMode.system,
  };

  Future<void> _save() => widget.storage.store.save(widget.state);

  void _onThemeModeChanged(ThemeMode mode) {
    setState(() => _themeMode = mode);
    widget.state.themeMode = _fromThemeMode(mode);
    // 保存失败不阻塞切换；设置页可看存储路径排查。
    _saveQuietly();
  }

  Future<void> _saveQuietly() async {
    try {
      await _save();
    } catch (_) {}
  }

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
        onThemeModeChanged: _onThemeModeChanged,
        state: widget.state,
        storage: widget.storage,
        onSave: _save,
      ),
    );
  }
}
