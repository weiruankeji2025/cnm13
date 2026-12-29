import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

void main() {
  group('HotkeySpec 解析', () {
    test('默认 Ctrl+Shift+P', () {
      final spec = HotkeySpec.parse('Ctrl+Shift+P');
      expect(spec, HotkeySpec.defaultSpec);
      expect(spec.win32Modifiers, 0x0002 | 0x0004);
      expect(spec.virtualKey, 0x50); // VK_P
      expect(spec.toString(), 'Ctrl+Shift+P');
    });

    test('大小写/空格/别名容错', () {
      expect(HotkeySpec.parse(' control + alt + f9 '),
          const HotkeySpec(ctrl: true, alt: true, key: 'F9'));
      expect(HotkeySpec.parse('alt+space').virtualKey, 0x20);
      expect(HotkeySpec.parse('Ctrl+PgUp').key, 'PageUp');
      expect(HotkeySpec.parse('Ctrl+minus').key, '-');
      expect(HotkeySpec.parse('win+ctrl+1').win32Modifiers, 0x0008 | 0x0002);
    });

    test('字母数字功能键虚拟键码', () {
      expect(HotkeySpec.parse('Ctrl+A').virtualKey, 0x41);
      expect(HotkeySpec.parse('Ctrl+0').virtualKey, 0x30);
      expect(HotkeySpec.parse('Ctrl+F1').virtualKey, 0x70);
      expect(HotkeySpec.parse('Ctrl+F12').virtualKey, 0x7B);
      expect(HotkeySpec.parse('Alt+Delete').virtualKey, 0x2E);
    });

    test('非法规格报错不崩', () {
      for (final bad in [
        '',
        'P', // 无修饰键抢打字
        'Shift+P', // 只有 Shift
        'Win+P', // 只有 Win
        'Ctrl+', // 缺主键
        'Ctrl+P+Q', // 两个主键
        'Ctrl+Ctrl+P', // 修饰键重复
        'Ctrl+Foo', // 不支持的键
        'Ctrl+F13', // 功能键越界
      ]) {
        expect(() => HotkeySpec.parse(bad), throwsFormatException, reason: bad);
        expect(HotkeySpec.tryParse(bad), isNull, reason: bad);
      }
    });
  });

  group('托盘菜单模型', () {
    const modes = ['全局', '绕过大陆', '规则', '直连'];

    test('未连接+窗口可见：连接/隐藏/模式打勾/退出', () {
      final menu = buildTrayMenu(
        connected: false,
        windowVisible: true,
        modeIndex: 1,
        modeLabels: modes,
      );
      expect(menu.map((e) => e.label), ['隐藏窗口', '连接', '代理模式', '', '退出 cnm13']);
      final sub = menu[2].children;
      expect(sub.map((e) => e.label), modes);
      expect(sub.map((e) => e.checked), [false, true, false, false]);
      expect(menu[3].separator, isTrue);
    });

    test('已连接+窗口隐藏：断开/显示', () {
      final menu = buildTrayMenu(
        connected: true,
        windowVisible: false,
        modeIndex: 0,
        modeLabels: modes,
      );
      expect(menu[0].label, '显示窗口');
      expect(menu[1].label, '断开连接');
      expect(menu[2].children[0].checked, isTrue);
    });

    test('命令 ID 映射往返，未知 ID 返回 null', () {
      expect(trayActionForId(TrayMenuIds.toggleWindow, modeCount: 4),
          (TrayAction.toggleWindow, null));
      expect(trayActionForId(TrayMenuIds.toggleConnection, modeCount: 4),
          (TrayAction.toggleConnection, null));
      expect(trayActionForId(TrayMenuIds.exit, modeCount: 4),
          (TrayAction.exit, null));
      expect(trayActionForId(TrayMenuIds.modeBase + 2, modeCount: 4),
          (TrayAction.setMode, 2));
      expect(trayActionForId(TrayMenuIds.modeBase + 4, modeCount: 4), isNull);
      expect(trayActionForId(0, modeCount: 4), isNull);
      expect(trayActionForId(9999, modeCount: 4), isNull);
      // 菜单里所有可点 ID 互不重复。
      final menu = buildTrayMenu(
        connected: false,
        windowVisible: true,
        modeIndex: 0,
        modeLabels: modes,
      );
      final ids = <int>[
        for (final e in menu) ...[
          if (e.id != 0) e.id,
          for (final c in e.children) c.id,
        ],
      ];
      expect(ids.toSet().length, ids.length);
    });
  });

  group('关窗决策与设置持久化', () {
    test('托盘不可用时绝不藏窗口', () {
      expect(shouldMinimizeToTray(closeToTraySetting: true, trayReady: true),
          isTrue);
      expect(shouldMinimizeToTray(closeToTraySetting: true, trayReady: false),
          isFalse);
      expect(shouldMinimizeToTray(closeToTraySetting: false, trayReady: true),
          isFalse);
    });

    test('AppSettings 托盘/热键默认值与往返', () {
      final s = AppSettings();
      expect(s.closeToTray, isTrue);
      expect(s.hotkeyEnabled, isTrue);
      expect(s.hotkeySpec, 'Ctrl+Shift+P');
      expect(s.validate(), isNull);

      s.closeToTray = false;
      s.hotkeySpec = 'alt+f9';
      final back = AppSettings.fromJson(s.toJson());
      expect(back.closeToTray, isFalse);
      expect(back.hotkeySpec, 'Alt+F9'); // 恢复时规范化
    });

    test('旧存档缺字段/坏规格回退默认', () {
      final old = AppSettings.fromJson({});
      expect(old.closeToTray, isTrue);
      expect(old.hotkeySpec, 'Ctrl+Shift+P');
      final broken = AppSettings.fromJson({'hotkeySpec': 'Shift+P'});
      expect(broken.hotkeySpec, 'Ctrl+Shift+P');
    });

    test('热键开启时校验规格，关闭时不拦', () {
      final s = AppSettings(hotkeySpec: 'Shift+P');
      expect(s.validate(), contains('全局热键'));
      s.hotkeyEnabled = false;
      expect(s.validate(), isNull);
    });
  });

  group('托盘点击事件映射（v0.8.1 单击恢复）', () {
    test('单击/双击/中键/键盘选择都恢复窗口', () {
      for (final e in [
        TrayEventCodes.lButtonUp,
        TrayEventCodes.lButtonDblClk,
        TrayEventCodes.mButtonUp,
        TrayEventCodes.ninSelect,
        TrayEventCodes.ninKeySelect,
        TrayEventCodes.ninBalloonUserClick,
      ]) {
        expect(trayClickActionForEvent(e), TrayClickAction.showWindow,
            reason: 'event 0x${e.toRadixString(16)}');
      }
    });

    test('右键/上下文菜单弹菜单，其余忽略', () {
      expect(trayClickActionForEvent(TrayEventCodes.rButtonUp),
          TrayClickAction.showMenu);
      expect(trayClickActionForEvent(TrayEventCodes.contextMenu),
          TrayClickAction.showMenu);
      expect(trayClickActionForEvent(0x0201), TrayClickAction.ignore);
      expect(trayClickActionForEvent(0x0200), TrayClickAction.ignore);
      expect(trayClickActionForEvent(0), TrayClickAction.ignore);
    });
  });
}
