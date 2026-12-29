/// 桌面端托盘/全局热键的纯逻辑（v0.6.0）：热键规格解析、托盘菜单模型。
///
/// 这里不碰任何平台 API，只做可单测的字符串/数值变换；
/// Windows 实现（Shell_NotifyIcon/RegisterHotKey 等）在 UI 层
/// lib/ui/tray_hotkey.dart，安卓端不引用本文件的运行时行为。

/// 全局热键规格，如 Ctrl+Shift+P。
class HotkeySpec {
  const HotkeySpec({
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.win = false,
    required this.key,
  });

  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool win;

  /// 规范化按键名：A-Z / 0-9 / F1-F12 / Space / Home / End /
  /// PageUp / PageDown / Insert / Delete / Left / Right / Up / Down /
  /// , . / ; ' [ ] \ - = `
  final String key;

  static const HotkeySpec defaultSpec =
      HotkeySpec(ctrl: true, shift: true, key: 'P');

  /// Win32 RegisterHotKey 修饰键掩码（MOD_ALT/CTRL/SHIFT/WIN），
  /// 不含 MOD_NOREPEAT（注册时由平台层另加）。
  int get win32Modifiers =>
      (alt ? 0x0001 : 0) |
      (ctrl ? 0x0002 : 0) |
      (shift ? 0x0004 : 0) |
      (win ? 0x0008 : 0);

  /// Win32 虚拟键码（VK_*）。key 已规范化，查不到返回 null。
  int? get virtualKey => _virtualKeys[key];

  bool get isValid => validate() == null;

  /// 校验：必须含 Ctrl 或 Alt（只有 Shift/Win 会抢正常输入或系统键），
  /// 按键必须在支持表内。返回错误文案或 null。
  String? validate() {
    if (!ctrl && !alt) {
      return '热键必须包含 Ctrl 或 Alt（避免抢正常打字）';
    }
    if (virtualKey == null) return '不支持的按键：$key';
    return null;
  }

  /// 解析 "ctrl+shift+p" / "Ctrl + Alt + F9" 等写法（大小写不敏感）。
  /// 解析或校验失败抛 [FormatException]，message 为中文原因。
  static HotkeySpec parse(String text) {
    final parts = text
        .split('+')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) throw const FormatException('热键不能为空');
    var ctrl = false, alt = false, shift = false, win = false;
    String? key;
    for (final part in parts) {
      switch (part.toLowerCase()) {
        case 'ctrl' || 'control':
          if (ctrl) throw const FormatException('Ctrl 重复了');
          ctrl = true;
        case 'alt':
          if (alt) throw const FormatException('Alt 重复了');
          alt = true;
        case 'shift':
          if (shift) throw const FormatException('Shift 重复了');
          shift = true;
        case 'win' || 'meta' || 'super':
          if (win) throw const FormatException('Win 重复了');
          win = true;
        default:
          if (key != null) {
            throw FormatException('只能有一个主键：$key 与 $part');
          }
          key = _normalizeKey(part);
          if (key == null) throw FormatException('不支持的按键：$part');
      }
    }
    if (key == null) throw const FormatException('热键缺主键，如 Ctrl+Shift+P');
    final spec =
        HotkeySpec(ctrl: ctrl, alt: alt, shift: shift, win: win, key: key);
    final error = spec.validate();
    if (error != null) throw FormatException(error);
    return spec;
  }

  /// 解析失败返回 null（设置恢复等容错场景用，不抛）。
  static HotkeySpec? tryParse(String text) {
    try {
      return parse(text);
    } on FormatException {
      return null;
    }
  }

  static String? _normalizeKey(String part) {
    if (part.length == 1) {
      final up = part.toUpperCase();
      return _virtualKeys.containsKey(up) ? up : null;
    }
    const aliases = {
      'space': 'Space',
      'home': 'Home',
      'end': 'End',
      'pageup': 'PageUp',
      'pgup': 'PageUp',
      'pagedown': 'PageDown',
      'pgdn': 'PageDown',
      'insert': 'Insert',
      'ins': 'Insert',
      'delete': 'Delete',
      'del': 'Delete',
      'left': 'Left',
      'right': 'Right',
      'up': 'Up',
      'down': 'Down',
      'minus': '-',
      'equal': '=',
      'comma': ',',
      'period': '.',
      'slash': '/',
      'semicolon': ';',
      'quote': "'",
      'bracketleft': '[',
      'bracketright': ']',
      'backslash': r'\',
      'backquote': '`',
    };
    final lower = part.toLowerCase();
    if (aliases.containsKey(lower)) return aliases[lower];
    final f = RegExp(r'^f([1-9]|1[0-2])$').firstMatch(lower);
    if (f != null) return 'F${f.group(1)}';
    return null;
  }

  static final Map<String, int> _virtualKeys = {
    for (var i = 0; i < 26; i++) String.fromCharCode(0x41 + i): 0x41 + i,
    for (var i = 0; i < 10; i++) '$i': 0x30 + i,
    for (var i = 1; i <= 12; i++) 'F$i': 0x70 + i - 1,
    'Space': 0x20,
    'PageUp': 0x21,
    'PageDown': 0x22,
    'End': 0x23,
    'Home': 0x24,
    'Left': 0x25,
    'Up': 0x26,
    'Right': 0x27,
    'Down': 0x28,
    'Insert': 0x2D,
    'Delete': 0x2E,
    ';': 0xBA,
    '=': 0xBB,
    ',': 0xBC,
    '-': 0xBD,
    '.': 0xBE,
    '/': 0xBF,
    '`': 0xC0,
    '[': 0xDB,
    r'\': 0xDC,
    ']': 0xDD,
    "'": 0xDE,
  };

  @override
  String toString() => [
        if (ctrl) 'Ctrl',
        if (alt) 'Alt',
        if (shift) 'Shift',
        if (win) 'Win',
        key,
      ].join('+');

  @override
  bool operator ==(Object other) =>
      other is HotkeySpec &&
      ctrl == other.ctrl &&
      alt == other.alt &&
      shift == other.shift &&
      win == other.win &&
      key == other.key;

  @override
  int get hashCode => Object.hash(ctrl, alt, shift, win, key);
}

/// 托盘菜单动作。
enum TrayAction { toggleWindow, toggleConnection, setMode, exit }

/// 托盘菜单一项（纯模型，平台层照此 AppendMenu）。
class TrayMenuEntry {
  const TrayMenuEntry({
    required this.id,
    required this.label,
    this.action,
    this.modeIndex,
    this.checked = false,
    this.separator = false,
    this.children = const [],
  });

  final int id;
  final String label;
  final TrayAction? action;

  /// action=setMode 时的模式下标。
  final int? modeIndex;
  final bool checked;
  final bool separator;
  final List<TrayMenuEntry> children;

  bool get isSubmenu => children.isNotEmpty;
}

/// 托盘菜单命令 ID（Win32 菜单 ID 须为正整数且互不重复）。
abstract final class TrayMenuIds {
  static const int toggleWindow = 1001;
  static const int toggleConnection = 1002;
  static const int exit = 1003;
  static const int modeBase = 1100; // + modeIndex
}

/// 按当前状态构建托盘右键菜单：
/// 显示/隐藏窗口、连接/断开、代理模式（子菜单，当前模式打勾）、退出。
List<TrayMenuEntry> buildTrayMenu({
  required bool connected,
  required bool windowVisible,
  required int modeIndex,
  required List<String> modeLabels,
}) {
  return [
    TrayMenuEntry(
      id: TrayMenuIds.toggleWindow,
      label: windowVisible ? '隐藏窗口' : '显示窗口',
      action: TrayAction.toggleWindow,
    ),
    TrayMenuEntry(
      id: TrayMenuIds.toggleConnection,
      label: connected ? '断开连接' : '连接',
      action: TrayAction.toggleConnection,
    ),
    TrayMenuEntry(
      id: 0,
      label: '代理模式',
      children: [
        for (var i = 0; i < modeLabels.length; i++)
          TrayMenuEntry(
            id: TrayMenuIds.modeBase + i,
            label: modeLabels[i],
            action: TrayAction.setMode,
            modeIndex: i,
            checked: i == modeIndex,
          ),
      ],
    ),
    const TrayMenuEntry(id: 0, label: '', separator: true),
    const TrayMenuEntry(
      id: TrayMenuIds.exit,
      label: '退出 cnm13',
      action: TrayAction.exit,
    ),
  ];
}

/// 菜单命令 ID → 动作（+模式下标）；未知 ID 返回 null。
(TrayAction, int?)? trayActionForId(int id, {required int modeCount}) {
  switch (id) {
    case TrayMenuIds.toggleWindow:
      return (TrayAction.toggleWindow, null);
    case TrayMenuIds.toggleConnection:
      return (TrayAction.toggleConnection, null);
    case TrayMenuIds.exit:
      return (TrayAction.exit, null);
    default:
      final modeIndex = id - TrayMenuIds.modeBase;
      if (modeIndex >= 0 && modeIndex < modeCount) {
        return (TrayAction.setMode, modeIndex);
      }
      return null;
  }
}

/// 关窗决策：托盘可用且设置开启时最小化到托盘，否则正常退出。
/// 托盘初始化失败时必须走退出，绝不能把窗口藏了却找不回来。
bool shouldMinimizeToTray({
  required bool closeToTraySetting,
  required bool trayReady,
}) =>
    closeToTraySetting && trayReady;

/// 托盘图标鼠标/键盘事件 → 动作（纯逻辑，平台层照此执行）。
///
/// v0.8.1 修复真机反馈「进托盘后点不开」：旧版只认双击
/// （WM_LBUTTONDBLCLK），但 Windows 11 托盘隐藏图标溢出区里
/// 第一次点击就会收起溢出面板，双击事件根本传不到应用，
/// 用户单击/双击都恢复不了窗口。改为单击即恢复窗口
/// （WM_LBUTTONUP / NIN_SELECT / NIN_KEYSELECT），双击同样
/// 只恢复不隐藏（事件序列 UP→DBLCLK→UP 若做 toggle 会互相
/// 抵消），隐藏窗口走右键菜单。
enum TrayClickAction { showWindow, showMenu, ignore }

/// Win32 托盘回调事件码（NOTIFYICON_VERSION_4 时在 lParam 低 16 位）。
abstract final class TrayEventCodes {
  static const int lButtonUp = 0x0202; // WM_LBUTTONUP
  static const int lButtonDblClk = 0x0203; // WM_LBUTTONDBLCLK
  static const int rButtonUp = 0x0205; // WM_RBUTTONUP
  static const int mButtonUp = 0x0208; // WM_MBUTTONUP
  static const int contextMenu = 0x007B; // WM_CONTEXTMENU
  static const int ninSelect = 0x0400; // NIN_SELECT
  static const int ninKeySelect = 0x0401; // NIN_KEYSELECT
  static const int ninBalloonUserClick = 0x0405; // NIN_BALLOONUSERCLICK
}

TrayClickAction trayClickActionForEvent(int event) {
  switch (event) {
    case TrayEventCodes.lButtonUp:
    case TrayEventCodes.lButtonDblClk:
    case TrayEventCodes.mButtonUp:
    case TrayEventCodes.ninSelect:
    case TrayEventCodes.ninKeySelect:
    case TrayEventCodes.ninBalloonUserClick:
      return TrayClickAction.showWindow;
    case TrayEventCodes.rButtonUp:
    case TrayEventCodes.contextMenu:
      return TrayClickAction.showMenu;
    default:
      return TrayClickAction.ignore;
  }
}
