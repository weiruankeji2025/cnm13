// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'ui/home_page.dart';
import 'ui/persistence.dart';
import 'ui/tray_hotkey.dart';
import 'ui/theme.dart';

Future<void> main() async {
  // Windows 单实例（v0.8.1）：窗口藏进托盘后再次双击 exe，
  // 唤醒已有窗口而不是再开一个实例（托盘点不开时的兜底）。
  if (!WindowsSingleInstance.acquireOrWakeExisting()) {
    exit(0);
  }
  WidgetsFlutterBinding.ensureInitialized();
  // 内存：图片缓存封顶（默认 100MB，logo 是 1024px 大图，
  // 解码缓存不封顶是内存虚高来源之一）。
  PaintingBinding.instance.imageCache.maximumSizeBytes = 16 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 64;
  // window_manager（托盘版窗口显隐/关窗拦截）须在 runApp 前初始化；
  // 失败不阻塞启动，托盘不可用时关窗走正常退出。
  if (Platform.isWindows) {
    try {
      await windowManager.ensureInitialized();
    } catch (_) {}
  }
  // 启动恢复持久化状态（节点/订阅/主题/模式/TUN/策略/链式/规则）；
  // 读不到或文件损坏（核心层会改名备份）时用默认状态，不假装恢复成功。
  final storage = await resolveStateStorage();
  final state = await storage.store.load() ?? core.AppState();
  runApp(Cnm13App(state: state, storage: storage));
}

/// cnm13 — 威软科技多核心代理客户端。
///
/// 四主题 A/B/C/D + 跟随系统可切换（v1.0.0）；选择持久化到本地 JSON 并纳入账号同步，
/// 重启自动恢复（状态文件位置见 ui/persistence.dart）。
class Cnm13App extends StatefulWidget {
  const Cnm13App({super.key, required this.state, required this.storage});

  final core.AppState state;
  final StateStorage storage;

  @override
  State<Cnm13App> createState() => _Cnm13AppState();
}

class _Cnm13AppState extends State<Cnm13App> with WidgetsBindingObserver {
  late core.AppThemeStyle _themeStyle = widget.state.themeStyle;

  /// 保存失败提示走全局 messenger，主题切换等不在 HomePage 内的
  /// 保存失败也必须让用户看见（v0.3.1 主题保存失败被静默吞，
  /// 正是节点丢了却没人知道的原因之一）。
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 切后台/退出前再落盘一次：每次变更本已立即保存，这里兜底
  /// 最后一笔变更与关窗口之间的竞态。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_saveWithFeedback());
    }
  }

  Future<void> _save() => widget.storage.store.save(widget.state);

  void _onThemeStyleChanged(core.AppThemeStyle style) {
    setState(() => _themeStyle = style);
    widget.state.setThemeStyle(style);
    // 主题纳入账号同步设置（LWW）：更新变更时间供合并比较。
    widget.state.syncUpdatedAtMs = DateTime.now().millisecondsSinceEpoch;
    // 保存失败不阻塞切换，但必须可见提示，绝不静默吞。
    unawaited(_saveWithFeedback());
  }

  Future<void> _saveWithFeedback() async {
    try {
      await _save();
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text('保存设置失败，重启可能丢失：$e\n路径：${widget.storage.path}'),
          duration: const Duration(seconds: 8),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: _messengerKey,
      title: 'cnm13',
      debugShowCheckedModeBanner: false,
      // 四主题：system 时亮=A/深=B 走 ThemeMode.system，
      // 其余风格固定一套主题（亮/深由风格本身决定）。
      theme: AppTheme.of(_themeStyle),
      darkTheme: AppTheme.of(_themeStyle, systemDark: true),
      themeMode: _themeStyle == core.AppThemeStyle.system
          ? ThemeMode.system
          : (_themeStyle.isDark ? ThemeMode.dark : ThemeMode.light),
      // TODO(i18n): 界面文案先写中文；如需系统语言/多语言，
      // 再引入 flutter_localizations 并配置 supportedLocales。
      home: HomePage(
        themeStyle: _themeStyle,
        onThemeStyleChanged: _onThemeStyleChanged,
        state: widget.state,
        storage: widget.storage,
        onSave: _save,
      ),
    );
  }
}
