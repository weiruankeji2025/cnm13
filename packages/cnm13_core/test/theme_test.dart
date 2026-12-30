import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

void main() {
  group('四主题迁移与持久化', () {
    test('旧设置迁移：亮→A、深→B、跟随→跟随', () {
      expect(AppState.fromJson({'themeMode': 'light'}).themeStyle,
          AppThemeStyle.minimal);
      expect(AppState.fromJson({'themeMode': 'dark'}).themeStyle,
          AppThemeStyle.proDark);
      expect(AppState.fromJson({'themeMode': 'system'}).themeStyle,
          AppThemeStyle.system);
      expect(AppState().themeStyle, AppThemeStyle.minimal);
    });

    test('themeStyle 优先于旧 themeMode，未知值回退迁移', () {
      final s = AppState.fromJson(
          {'themeMode': 'light', 'themeStyle': 'glass'});
      expect(s.themeStyle, AppThemeStyle.glass);
      expect(s.themeMode, AppThemeMode.dark); // 兼容字段同步
      final bad = AppState.fromJson(
          {'themeMode': 'dark', 'themeStyle': '不存在'});
      expect(bad.themeStyle, AppThemeStyle.proDark);
    });

    test('切换持久化往返，兼容字段同步', () {
      for (final style in AppThemeStyle.values) {
        final s = AppState()..setThemeStyle(style);
        final back = AppState.decode(s.encode());
        expect(back.themeStyle, style);
        expect(back.themeMode, style.legacyMode);
      }
    });
  });

  group('四主题账号同步 LWW', () {
    test('远端较新时主题随设置整段应用', () {
      final local = AppState(syncUpdatedAtMs: 100)
        ..setThemeStyle(AppThemeStyle.minimal);
      final remote = AppState()..setThemeStyle(AppThemeStyle.playful);
      final payload = buildSyncPayload(remote, nowMs: 200);
      expect(payload['themeStyle'], 'playful');
      mergeSyncPayload(local, payload);
      expect(local.themeStyle, AppThemeStyle.playful);
    });

    test('远端较旧时不覆盖本地主题', () {
      final local = AppState(syncUpdatedAtMs: 300)
        ..setThemeStyle(AppThemeStyle.glass);
      final remote = AppState()..setThemeStyle(AppThemeStyle.minimal);
      mergeSyncPayload(local, buildSyncPayload(remote, nowMs: 200));
      expect(local.themeStyle, AppThemeStyle.glass);
    });

    test('远端旧版无 themeStyle 时按 themeMode 迁移', () {
      final local = AppState(syncUpdatedAtMs: 100);
      final remote = AppState(themeMode: AppThemeMode.dark);
      final payload = buildSyncPayload(remote, nowMs: 200)
        ..remove('themeStyle');
      mergeSyncPayload(local, payload);
      expect(local.themeStyle, AppThemeStyle.proDark);
    });
  });
}
