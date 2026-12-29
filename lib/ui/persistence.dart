/// 应用状态文件位置解析（v0.3.0 持久化）。
///
/// 状态本身的序列化/读写在 cnm13_core 的 AppState/AppStateStore（本地 JSON，
/// 无第三方包），本文件只决定各平台存到哪：
/// - Windows：%APPDATA%\cnm13\state.json
/// - macOS：~/Library/Application Support/cnm13/state.json
/// - Linux：$XDG_CONFIG_HOME 或 ~/.config/cnm13/state.json
/// - iOS：沙盒 ~/Documents/cnm13/state.json（未真机验证）
/// - Android：经 MethodChannel 向 Kotlin 侧要 filesDir；
///   Kotlin 侧尚未实现 filesDir 方法（android-src 不在本次改动范围），
///   拿不到时回退系统临时目录并如实标注——临时目录可能被系统清理，
///   Android 持久化在补上 Kotlin 一行 `result.success(filesDir.absolutePath)`
///   之前不算可靠，设置页会显示当前实际路径与说明。
library;

import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/services.dart';

class StateStorage {
  StateStorage(this.store, this.note);

  final core.AppStateStore store;

  /// 当前存储位置的说明（设置页展示，如实标注回退情况）。
  final String note;

  String get path => store.filePath;
}

Future<StateStorage> resolveStateStorage() async {
  final sep = Platform.pathSeparator;
  if (Platform.isAndroid) {
    try {
      final dir = await const MethodChannel('org.weiruan.cnm13/core')
          .invokeMethod<String>('filesDir');
      if (dir != null && dir.isNotEmpty) {
        return StateStorage(
          core.AppStateStore('$dir${sep}cnm13-state.json'),
          'Android 应用 filesDir',
        );
      }
    } catch (_) {
      // Kotlin 侧未实现 filesDir（notImplemented）或通道缺失，走回退。
    }
    return StateStorage(
      core.AppStateStore(
        '${Directory.systemTemp.path}${sep}cnm13${sep}state.json',
      ),
      'Android filesDir 通道未接入，暂存系统临时目录，可能被系统清理',
    );
  }

  final env = Platform.environment;
  final home = env['HOME'] ?? Directory.systemTemp.path;
  final String base;
  final String note;
  if (Platform.isWindows) {
    base = env['APPDATA'] ?? Directory.systemTemp.path;
    note = 'Windows APPDATA';
  } else if (Platform.isMacOS) {
    base = '$home/Library/Application Support';
    note = 'macOS Application Support';
  } else if (Platform.isIOS) {
    base = '$home/Documents';
    note = 'iOS 沙盒 Documents（未真机验证）';
  } else {
    base = env['XDG_CONFIG_HOME'] ?? '$home/.config';
    note = 'Linux 配置目录';
  }
  return StateStorage(
    core.AppStateStore('$base${sep}cnm13${sep}state.json'),
    note,
  );
}
