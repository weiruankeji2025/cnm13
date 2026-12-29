/// 应用状态文件位置解析（v0.3.0 持久化，v0.3.2 修 Windows 落盘）。
///
/// 状态本身的序列化/读写在 cnm13_core 的 AppState/AppStateStore（本地 JSON，
/// 无第三方包），本文件只决定各平台存到哪：
/// - Windows：%APPDATA%\cnm13\state.json（稳定应用数据目录，
///   与程序解压位置无关，换目录/升级不丢）
/// - macOS：~/Library/Application Support/cnm13/state.json
/// - Linux：$XDG_CONFIG_HOME 或 ~/.config/cnm13/state.json
/// - iOS：沙盒 ~/Documents/cnm13/state.json（未真机验证）
/// - Android：经 MethodChannel 向 Kotlin 侧要 filesDir
///   （android-src MainActivity 已实现 filesDir），存
///   filesDir/cnm13-state.json；拿不到时回退系统临时目录并如实
///   标注——临时目录可能被系统清理，设置页会显示实际路径与说明。
///
/// 旧位置迁移：把旧版可能写过的位置传给 AppStateStore.legacyPaths，
/// 主文件缺失/损坏时自动读旧位置并迁移；旧版失败保存遗留的
/// state.json.tmp 由核心层 load() 自动恢复（见 app_state.dart）。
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

  /// 本次启动是否从旧版遗留文件找回了数据（界面提示用户）。
  bool get recoveredFromLegacy => store.recoveredFromLegacy;
}

Future<StateStorage> resolveStateStorage() async {
  final sep = Platform.pathSeparator;
  final tempState = '${Directory.systemTemp.path}${sep}cnm13${sep}state.json';
  if (Platform.isAndroid) {
    try {
      final dir = await const MethodChannel('org.weiruan.cnm13/core')
          .invokeMethod<String>('filesDir');
      if (dir != null && dir.isNotEmpty) {
        return StateStorage(
          core.AppStateStore(
            '$dir${sep}cnm13-state.json',
            // 旧版 filesDir 通道未接入时曾回退临时目录，迁移读取。
            legacyPaths: [tempState],
          ),
          'Android 应用 filesDir',
        );
      }
    } catch (_) {
      // 通道缺失/异常，走回退并如实标注。
    }
    return StateStorage(
      core.AppStateStore(tempState),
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
    core.AppStateStore(
      '$base${sep}cnm13${sep}state.json',
      legacyPaths: [
        // 核心配置目录同级旧猜测位置与临时目录回退位置，
        // 主文件缺失时迁移读取，避免旧数据找不回。
        '$base${sep}.cnm13${sep}state.json',
        tempState,
      ],
    ),
    note,
  );
}
