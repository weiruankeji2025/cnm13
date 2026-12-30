/// Windows 托盘图标 + 窗口显隐 + 全局热键（v0.8.3 重做）。
///
/// v0.6.0–v0.8.2 的手写 Win32 FFI 托盘（独立 isolate 消息循环）
/// 真机三轮修复仍点不开（单击/双击/右键全无反应），根因始终
/// 没在真机日志里坐实。v0.8.3 改用成熟插件方案，不再手写：
/// - tray_manager 0.5.3（经典版，leanflutter，Windows 原生
///   Shell_NotifyIcon 实现，大量桌面应用在用）管托盘图标/菜单；
/// - window_manager 0.5.2 管窗口隐藏/恢复与关窗拦截
///   （setPreventClose + onWindowClose）。
/// 两插件均锁定经典版：新版 tray_manager 0.9+ 依赖 nativeapi
/// 且要求 Flutter 3.50/Dart 3.14，经典版兼容面更宽、API 稳定。
///
/// 全局热键保留 FFI 实现（独立 isolate 只跑 RegisterHotKey
/// 消息循环，不再碰托盘图标）：热键与托盘解耦，托盘插件
/// 出问题不影响热键，反之亦然。
///
/// 非 Windows 平台所有入口直接返回不支持，安卓端不受影响
/// （插件 Dart 代码可编译，运行时不调用）。
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// 托盘诊断日志：落盘到系统临时目录 cnm13-tray.log，
/// 只记事件，不记节点/账号等任何用户数据；超 256KB 清空。
void trayDiagnosticLog(String message) {
  if (!Platform.isWindows) return;
  try {
    final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}cnm13-tray.log');
    if (file.existsSync() && file.lengthSync() > 256 * 1024) {
      file.writeAsStringSync('');
    }
    file.writeAsStringSync(
      '${DateTime.now().toIso8601String()} $message\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // 日志失败绝不影响托盘本身。
  }
}

/// Windows 单实例：窗口藏进托盘后再次双击 exe，唤醒已有
/// 窗口而不是再开一个实例。命名互斥体判断已有实例，找到
/// 其主窗口恢复前台后本进程退出。互斥体句柄保持到进程结束。
abstract final class WindowsSingleInstance {
  static Pointer<Void> _mutex = nullptr;
  static Pointer<Void> _wakeEvent = nullptr;
  static void Function()? _onWake;
  static bool _listenerStarted = false;

  /// 首个实例注册唤醒回调（托盘 showWindow）；第二进程 SetEvent 后
  /// 本进程等待 isolate 收到并回调，窗口恢复前台。
  static void setWakeCallback(void Function() cb) => _onWake = cb;

  static void _startWakeListener() {
    if (_listenerStarted || _wakeEvent == nullptr) return;
    _listenerStarted = true;
    final port = ReceivePort();
    port.listen((_) {
      trayDiagnosticLog('single-instance: 收到第二进程唤醒信号');
      final cb = _onWake;
      if (cb != null) {
        cb();
      }
    });
    Isolate.spawn(_wakeWaitEntry,
        {'sendPort': port.sendPort, 'event': _wakeEvent.address},
        debugName: 'cnm13-wake');
  }

  /// 返回 true 表示本进程是首个实例，继续正常启动；
  /// false 表示已有实例且已尝试唤醒其窗口，调用方应退出。
  /// 非 Windows 或互斥体创建失败时返回 true（不拦正常启动）。
  static bool acquireOrWakeExisting() {
    if (!Platform.isWindows) return true;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final user32 = DynamicLibrary.open('user32.dll');
      final createMutex = kernel32.lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Int32, Pointer<Uint16>),
          Pointer<Void> Function(
              Pointer<Void>, int, Pointer<Uint16>)>('CreateMutexW');
      final getLastError = kernel32
          .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
      final name = _utf16(r'Local\cnm13-single-instance');
      _mutex = createMutex(nullptr, 0, name.ptr.cast<Uint16>());
      final error = getLastError();
      name.free();
      if (_mutex == nullptr) {
        trayDiagnosticLog('single-instance: CreateMutex 失败 err=$error，放行');
        return true;
      }
      if (error != 183) {
        // ERROR_ALREADY_EXISTS=183。首个实例建命名事件，
        // 第二进程靠 SetEvent 唤醒（不依赖找窗口/标题匹配，
        // 窗口藏托盘、改标题、管理员权限差异下都可靠）。
        final createEvent = kernel32.lookupFunction<
            Pointer<Void> Function(
                Pointer<Void>, Int32, Int32, Pointer<Uint16>),
            Pointer<Void> Function(Pointer<Void>, int, int,
                Pointer<Uint16>)>('CreateEventW');
        final evName = _utf16(r'Local\cnm13-wake-event');
        _wakeEvent =
            createEvent(nullptr, 0, 0, evName.ptr.cast<Uint16>());
        evName.free();
        trayDiagnosticLog(
            'single-instance: 首个实例 wakeEvent=${_wakeEvent != nullptr}');
        _startWakeListener();
        return true;
      }
      // 已有实例：先 SetEvent 唤醒（主路径），再 FindWindow 兜底。
      var woke = false;
      try {
        final openEvent = kernel32.lookupFunction<
            Pointer<Void> Function(Uint32, Int32, Pointer<Uint16>),
            Pointer<Void> Function(
                int, int, Pointer<Uint16>)>('OpenEventW');
        final setEvent = kernel32.lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('SetEvent');
        final evName = _utf16(r'Local\cnm13-wake-event');
        final ev = openEvent(0x0002, 0, evName.ptr.cast<Uint16>());
        evName.free();
        if (ev != nullptr) {
          woke = setEvent(ev) != 0;
          trayDiagnosticLog('single-instance: SetEvent 唤醒=$woke');
        }
      } catch (e) {
        trayDiagnosticLog('single-instance: SetEvent 异常 $e');
      }
      trayDiagnosticLog('single-instance: 已有实例，尝试唤醒其主窗口');
      final findWindow = user32.lookupFunction<
          Pointer<Void> Function(Pointer<Uint16>, Pointer<Uint16>),
          Pointer<Void> Function(
              Pointer<Uint16>, Pointer<Uint16>)>('FindWindowW');
      final showWindow = user32.lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)>('ShowWindow');
      final isIconic = user32.lookupFunction<Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)>('IsIconic');
      final setForegroundWindow = user32.lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)>('SetForegroundWindow');
      Pointer<Void> find(String? cls, String? title) {
        final c = cls == null ? null : _utf16(cls);
        final t = title == null ? null : _utf16(title);
        final hwnd = findWindow(
          c?.ptr.cast<Uint16>() ?? nullptr,
          t?.ptr.cast<Uint16>() ?? nullptr,
        );
        c?.free();
        t?.free();
        return hwnd;
      }

      var hwnd = find('FLUTTER_RUNNER_WIN32_WINDOW', 'cnm13');
      if (hwnd == nullptr) hwnd = find('FLUTTER_RUNNER_WIN32_WINDOW', null);
      if (hwnd == nullptr) hwnd = find(null, 'cnm13');
      if (hwnd != nullptr) {
        // SW_RESTORE=9 / SW_SHOW=5
        showWindow(hwnd, isIconic(hwnd) != 0 ? 9 : 5);
        setForegroundWindow(hwnd);
        woke = true;
        trayDiagnosticLog(
            'single-instance: 已唤醒 hwnd=0x${hwnd.address.toRadixString(16)}');
      } else {
        trayDiagnosticLog('single-instance: 未找到已有主窗口');
      }
      if (!woke) {
        // 唤醒全失败也不能像闪退：弹窗明示，用户知道去托盘找。
        try {
          final messageBox = user32.lookupFunction<
              Int32 Function(
                  Pointer<Void>, Pointer<Uint16>, Pointer<Uint16>, Uint32),
              int Function(Pointer<Void>, Pointer<Uint16>, Pointer<Uint16>,
                  int)>('MessageBoxW');
          final text = _utf16(
              'cnm13 已经在运行，但没能把窗口唤到前台。\n'
              '请点任务栏右下角托盘里的 cnm13 图标打开；'
              '找不到就先在任务管理器结束 cnm13 再重新打开。');
          final caption = _utf16('cnm13 已在运行');
          messageBox(nullptr, text.ptr.cast<Uint16>(),
              caption.ptr.cast<Uint16>(), 0x40);
          text.free();
          caption.free();
        } catch (_) {}
      }
      return false;
    } catch (e) {
      trayDiagnosticLog('single-instance: 异常 $e，放行');
      return true;
    }
  }
}

/// 托盘/热键服务。所有方法失败都不抛异常到 UI，
/// 以返回值/回调告知，托盘不可用时应用照常运行、关窗走正常退出。
class WindowsTrayHotkey with TrayListener, WindowListener {
  WindowsTrayHotkey({
    required this.onAction,
    required this.onHotkey,
    required this.onError,
    this.onCloseRequested,
  });

  /// 托盘菜单动作（连接/断开、切模式、退出；显示/隐藏本类直接处理）。
  final void Function(core.TrayAction action, int? modeIndex) onAction;

  /// 全局热键被按下（开关代理）。
  final void Function() onHotkey;

  /// 非致命错误提示（热键冲突等），UI 弹 SnackBar。
  final void Function(String message) onError;

  /// 用户点窗口关闭按钮（window_manager 拦截后回调）；
  /// 由 UI 决定藏到托盘还是退出。未设置时默认藏到托盘。
  final void Function()? onCloseRequested;

  static bool get supported => Platform.isWindows;

  bool _ready = false;
  bool get ready => _ready;

  /// 托盘初始化失败原因（界面明示，绝不静默）。
  String? lastError;

  /// 启动时热键是否注册成功（冲突时 false，托盘本身仍可用）。
  bool hotkeyOk = false;

  bool _connected = false;
  int _modeIndex = 0;
  List<String> _modeLabels = const [];
  bool _windowVisible = true;
  DateTime? _lastTrayClick;

  // 热键 isolate（只跑 RegisterHotKey，不碰托盘）。
  Isolate? _hotkeyIsolate;
  ReceivePort? _hotkeyPort;
  int _hotkeyHwnd = 0;
  int _nextRequestId = 1;
  final Map<int, Completer<bool>> _hotkeyWaiters = {};

  static final _postMessage = DynamicLibrary.open('user32.dll').lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, IntPtr, IntPtr),
      int Function(Pointer<Void>, int, int, int)>('PostMessageW');

  String get _tooltip => _connected ? 'cnm13 · 已连接' : 'cnm13 · 未连接';

  /// 启动托盘+关窗拦截+热键。托盘插件初始化失败返回 false
  /// 并经 [onError] 说明，此时不拦截关窗，应用照常运行。
  Future<bool> start({
    required bool connected,
    required int modeIndex,
    required List<String> modeLabels,
    required bool hotkeyEnabled,
    required core.HotkeySpec hotkey,
  }) async {
    if (!supported || _ready) return _ready;
    _connected = connected;
    _modeIndex = modeIndex;
    _modeLabels = modeLabels;
    try {
      await windowManager.ensureInitialized();
      trayManager.addListener(this);
      // tray_manager 原生 LoadImage 按相对路径找文件（相对 CWD，
      // 不是 exe 目录）：必须传绝对路径。图标在
      // <exe目录>/data/flutter_assets/assets/logo.ico。
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final sep = Platform.pathSeparator;
      final candidates = [
        '$exeDir${sep}data${sep}flutter_assets${sep}assets${sep}logo.ico',
        '$exeDir${sep}assets${sep}logo.ico',
      ];
      final iconPath =
          candidates.where((p) => File(p).existsSync()).firstOrNull;
      if (iconPath == null) {
        throw StateError('托盘图标文件不存在（已查 ${candidates.join('、')}）');
      }
      trayDiagnosticLog('tray: icon=$iconPath');
      await trayManager.setIcon(iconPath);
      await trayManager.setToolTip(_tooltip);
      await _refreshMenu();
      windowManager.addListener(this);
      // 关窗拦截：点关闭按钮先回调 onCloseRequested，
      // UI 决定藏托盘还是真退出。托盘没起来绝不拦截。
      await windowManager.setPreventClose(true);
      _ready = true;
      trayDiagnosticLog('tray: plugin init ok');
    } catch (e) {
      lastError = '$e';
      trayDiagnosticLog('tray: plugin init failed $e');
      onError('托盘初始化失败：$e（关窗将直接退出，不会藏窗口）');
      return false;
    }
    // 热键独立启动，失败不影响托盘。
    hotkeyOk = await _startHotkey(
      enabled: hotkeyEnabled,
      spec: hotkey,
    );
    if (hotkeyEnabled && !hotkeyOk) {
      onError('全局热键 $hotkey 注册失败（可能已被其他程序占用），可在设置里换一个');
    }
    return true;
  }

  Menu _buildMenu() {
    MenuItem convert(core.TrayMenuEntry entry) {
      if (entry.separator) return MenuItem.separator();
      if (entry.isSubmenu) {
        return MenuItem.submenu(
          label: entry.label,
          submenu: Menu(items: [for (final c in entry.children) convert(c)]),
        );
      }
      if (entry.action == core.TrayAction.setMode) {
        return MenuItem.checkbox(
          key: '${entry.id}',
          label: entry.label,
          checked: entry.checked,
        );
      }
      return MenuItem(key: '${entry.id}', label: entry.label);
    }

    final entries = core.buildTrayMenu(
      connected: _connected,
      windowVisible: _windowVisible,
      modeIndex: _modeIndex,
      modeLabels: _modeLabels,
    );
    return Menu(items: [for (final e in entries) convert(e)]);
  }

  Future<void> _refreshMenu() async {
    if (!supported) return;
    try {
      await trayManager.setContextMenu(_buildMenu());
      await trayManager.setToolTip(_tooltip);
    } catch (e) {
      trayDiagnosticLog('tray: refreshMenu failed $e');
    }
  }

  /// 同步连接状态/代理模式到托盘菜单与提示文字。
  void updateState({required bool connected, required int modeIndex}) {
    _connected = connected;
    _modeIndex = modeIndex;
    if (_ready) unawaited(_refreshMenu());
  }

  // ---- TrayListener ----

  // tray_manager 0.5.3 Windows 原生在 WM_LBUTTONUP 时发的事件名是
  // onTrayIconMouseDown、右键 onTrayIconRightMouseDown（名字带 Down
  // 但实际是松开时触发）。v0.8.3 误监听 MouseUp/RightMouseUp，
  // Windows 上永远不触发——托盘点不动的根因。
  @override
  void onTrayIconMouseDown() {
    // 单击弹出；500ms 内第二次点击视为双击，隐藏到托盘。
    // (插件只报单击事件,无双击回调,靠时间间隔判定)
    final now = DateTime.now();
    final last = _lastTrayClick;
    _lastTrayClick = now;
    if (last != null && now.difference(last).inMilliseconds < 500) {
      trayDiagnosticLog('tray: double click, hide window');
      _lastTrayClick = null;
      hideWindow();
    } else {
      trayDiagnosticLog('tray: left click, show window');
      showWindow();
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    trayDiagnosticLog('tray: right click, popup menu');
    unawaited(_refreshMenu().then((_) => trayManager.popUpContextMenu()));
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final id = int.tryParse(menuItem.key ?? '');
    trayDiagnosticLog('tray: menu click key=${menuItem.key}');
    if (id == null) return;
    final resolved = core.trayActionForId(id, modeCount: _modeLabels.length);
    if (resolved == null) return;
    final (action, mode) = resolved;
    if (action == core.TrayAction.toggleWindow) {
      toggleWindow();
    } else {
      if (action == core.TrayAction.setMode && mode != null) {
        _modeIndex = mode;
        unawaited(_refreshMenu());
      }
      onAction(action, mode);
    }
  }

  // ---- WindowListener ----

  @override
  void onWindowClose() {
    trayDiagnosticLog('tray: window close requested');
    if (onCloseRequested != null) {
      onCloseRequested!();
    } else {
      hideWindow();
    }
  }

  // ---- 窗口显隐 ----

  void showWindow() {
    if (!supported) return;
    _windowVisible = true;
    unawaited(() async {
      try {
        await windowManager.restore();
        await windowManager.show();
        await windowManager.focus();
      } catch (e) {
        trayDiagnosticLog('tray: show failed $e');
      }
      await _refreshMenu();
    }());
  }

  /// 隐藏主窗口到托盘；[balloon] 保留参数兼容旧调用，
  /// 插件版不再弹气泡（菜单/图标本身即入口）。
  void hideWindow({bool balloon = false}) {
    if (!supported) return;
    _windowVisible = false;
    unawaited(() async {
      try {
        await windowManager.hide();
        trimWorkingSet();
      } catch (e) {
        trayDiagnosticLog('tray: hide failed $e');
      }
      await _refreshMenu();
    }());
  }

  void toggleWindow() {
    if (_windowVisible) {
      hideWindow();
    } else {
      showWindow();
    }
  }

  /// 移除托盘图标、解除关窗拦截、停热键（退出前调用）。
  void shutdown() {
    trayDiagnosticLog('tray: shutdown ready=$_ready');
    if (supported && _ready) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
      unawaited(() async {
        try {
          await windowManager.setPreventClose(false);
          await trayManager.destroy();
        } catch (_) {}
      }());
    }
    _ready = false;
    if (_hotkeyHwnd != 0) {
      _postMessage(
          Pointer<Void>.fromAddress(_hotkeyHwnd), _hotkeyCommandMsg, 3, 0);
      _hotkeyHwnd = 0;
    }
    _hotkeyPort?.close();
    _hotkeyIsolate?.kill(priority: Isolate.beforeNextEvent);
    _hotkeyIsolate = null;
  }

  // ---- 全局热键（FFI isolate，只跑 RegisterHotKey） ----

  Future<bool> _startHotkey({
    required bool enabled,
    required core.HotkeySpec spec,
  }) async {
    try {
      final port = ReceivePort();
      _hotkeyPort = port;
      final readyCompleter = Completer<bool>();
      port.listen((dynamic raw) {
        if (raw is! Map) return;
        final msg = raw.cast<String, dynamic>();
        switch (msg['type']) {
          case 'ready':
            _hotkeyHwnd = (msg['hwnd'] as num).toInt();
            final ok = msg['hotkeyOk'] as bool? ?? false;
            if (!readyCompleter.isCompleted) readyCompleter.complete(ok);
          case 'hotkeyPressed':
            onHotkey();
          case 'hotkeyResult':
            final id = (msg['requestId'] as num).toInt();
            _hotkeyWaiters.remove(id)?.complete(msg['ok'] as bool? ?? false);
        }
      });
      _hotkeyIsolate = await Isolate.spawn(
        _hotkeyIsolateEntry,
        <String, dynamic>{
          'sendPort': port.sendPort,
          'enabled': enabled,
          'modifiers': spec.win32Modifiers,
          'vk': spec.virtualKey ?? 0,
        },
        debugName: 'cnm13-hotkey',
      );
      return await readyCompleter.future
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
    } catch (e) {
      trayDiagnosticLog('hotkey: start failed $e');
      return false;
    }
  }

  /// 更新/开关全局热键。注册失败（冲突）返回 false，
  /// 热键侧会尝试恢复旧热键，UI 应回退设置并提示用户换一个。
  Future<bool> updateHotkey(core.HotkeySpec spec,
      {required bool enabled}) async {
    if (_hotkeyHwnd == 0) return false;
    final requestId = _nextRequestId++;
    final completer = Completer<bool>();
    _hotkeyWaiters[requestId] = completer;
    // 打包：bit0=enabled，bit1-4=修饰键掩码，bit5-12=虚拟键码，
    // bit13+=requestId。
    final packed = (enabled ? 1 : 0) |
        (spec.win32Modifiers << 1) |
        ((spec.virtualKey ?? 0) << 5) |
        (requestId << 13);
    _postMessage(
        Pointer<Void>.fromAddress(_hotkeyHwnd), _hotkeyCommandMsg, 2, packed);
    return completer.future.timeout(const Duration(seconds: 3), onTimeout: () {
      _hotkeyWaiters.remove(requestId);
      return false;
    });
  }
}

// ---------------------------------------------------------------------------
// 热键 isolate：消息窗口 + RegisterHotKey + GetMessage 循环。
// 只处理 WM_HOTKEY 与主 isolate 的更新/退出命令，不碰托盘。
// ---------------------------------------------------------------------------

const int _wmHotkey = 0x0312;
const int _hotkeyCommandMsg = 0x8000 + 2; // WM_APP+2
const int _hotkeyId = 1;
const int _modNoRepeat = 0x4000;

/// VirtualAlloc 分配的原生内存块（零初始化）。
class _Mem {
  _Mem(this.size) : ptr = _alloc(size);

  final int size;
  final Pointer<Uint8> ptr;

  static final _virtualAlloc = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
          Pointer<Void> Function(Pointer<Void>, IntPtr, Uint32, Uint32),
          Pointer<Void> Function(Pointer<Void>, int, int, int)>('VirtualAlloc');
  static final _virtualFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Int32 Function(Pointer<Void>, IntPtr, Uint32),
          int Function(Pointer<Void>, int, int)>('VirtualFree');

  static Pointer<Uint8> _alloc(int size) {
    final p = _virtualAlloc(nullptr, size, 0x3000, 0x04);
    if (p == nullptr) throw StateError('VirtualAlloc($size) 失败');
    return p.cast<Uint8>();
  }

  void u32(int offset, int value) =>
      (ptr + offset).cast<Uint32>().value = value & 0xFFFFFFFF;
  void ptrAt(int offset, Pointer<Void> value) =>
      (ptr + offset).cast<Pointer<Void>>().value = value;
  int readU32(int offset) => (ptr + offset).cast<Uint32>().value;
  Pointer<Void> readPtr(int offset) =>
      (ptr + offset).cast<Pointer<Void>>().value;

  void str16(int offset, String text, int maxChars) {
    final units = text.codeUnits;
    final n = units.length < maxChars - 1 ? units.length : maxChars - 1;
    final dst = (ptr + offset).cast<Uint16>();
    for (var i = 0; i < n; i++) {
      (dst + i).value = units[i];
    }
    (dst + n).value = 0;
  }

  void free() => _virtualFree(ptr.cast<Void>(), 0, 0x8000); // MEM_RELEASE
}

_Mem _utf16(String text) {
  final mem = _Mem((text.length + 1) * 2);
  mem.str16(0, text, text.length + 1);
  return mem;
}

void _hotkeyIsolateEntry(Map<String, dynamic> config) {
  final send = config['sendPort'] as SendPort;
  var enabled = config['enabled'] as bool? ?? false;
  var modifiers = config['modifiers'] as int? ?? 0;
  var vk = config['vk'] as int? ?? 0;
  var registered = false;

  final user32 = DynamicLibrary.open('user32.dll');
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final registerClassEx = user32.lookupFunction<Uint16 Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)>('RegisterClassExW');
  final createWindowEx = user32.lookupFunction<
      Pointer<Void> Function(
          Uint32,
          Pointer<Uint16>,
          Pointer<Uint16>,
          Uint32,
          Int32,
          Int32,
          Int32,
          Int32,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>),
      Pointer<Void> Function(
          int,
          Pointer<Uint16>,
          Pointer<Uint16>,
          int,
          int,
          int,
          int,
          int,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<Void>)>('CreateWindowExW');
  final destroyWindow = user32.lookupFunction<Int32 Function(Pointer<Void>),
      int Function(Pointer<Void>)>('DestroyWindow');
  final getMessage = user32.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Void>, Uint32, Uint32),
      int Function(Pointer<Uint8>, Pointer<Void>, int, int)>('GetMessageW');
  final translateMessage = user32.lookupFunction<Int32 Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)>('TranslateMessage');
  final dispatchMessage = user32.lookupFunction<IntPtr Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)>('DispatchMessageW');
  final registerHotKey = user32.lookupFunction<
      Int32 Function(Pointer<Void>, Int32, Uint32, Uint32),
      int Function(Pointer<Void>, int, int, int)>('RegisterHotKey');
  final unregisterHotKey = user32.lookupFunction<
      Int32 Function(Pointer<Void>, Int32),
      int Function(Pointer<Void>, int)>('UnregisterHotKey');
  final getModuleHandle = kernel32.lookupFunction<
      Pointer<Void> Function(Pointer<Uint16>),
      Pointer<Void> Function(Pointer<Uint16>)>('GetModuleHandleW');
  final getLastError = kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  // DefWindowProcW 地址（窗口过程用系统默认，消息在队列里截获）。
  final getProcAddress = kernel32.lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>),
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>)>('GetProcAddress');
  final nameMem = _Mem(16);
  const procName = 'DefWindowProcW';
  for (var i = 0; i < procName.length; i++) {
    (nameMem.ptr + i).value = procName.codeUnitAt(i);
  }
  (nameMem.ptr + procName.length).value = 0;
  final defWindowProc = getProcAddress(user32.handle, nameMem.ptr);
  nameMem.free();

  final className = _utf16('Cnm13HotkeyWindow');
  final windowTitle = _utf16('cnm13 hotkey');
  Pointer<Void> hwnd = nullptr;
  try {
    final wc = _Mem(80); // WNDCLASSEXW
    wc.u32(0, 80); // cbSize
    wc.ptrAt(8, defWindowProc); // lpfnWndProc
    wc.ptrAt(24, getModuleHandle(nullptr)); // hInstance
    wc.ptrAt(64, className.ptr.cast<Void>()); // lpszClassName
    if (registerClassEx(wc.ptr) == 0) {
      throw StateError('RegisterClassEx 失败，错误码 ${getLastError()}');
    }
    wc.free();
    hwnd = createWindowEx(
      0,
      className.ptr.cast<Uint16>(),
      windowTitle.ptr.cast<Uint16>(),
      0x80000000, // WS_POPUP
      0,
      0,
      0,
      0,
      Pointer<Void>.fromAddress(-3), // HWND_MESSAGE：纯消息窗口
      nullptr,
      getModuleHandle(nullptr),
      nullptr,
    );
    if (hwnd == nullptr) {
      throw StateError('CreateWindowEx 失败，错误码 ${getLastError()}');
    }

    int register(int mods, int key) {
      if (key == 0) return -1;
      final ok = registerHotKey(hwnd, _hotkeyId, mods | _modNoRepeat, key);
      return ok != 0 ? 0 : getLastError();
    }

    var hotkeyOk = true;
    if (enabled) {
      hotkeyOk = register(modifiers, vk) == 0;
      registered = hotkeyOk;
    }
    send.send({'type': 'ready', 'hwnd': hwnd.address, 'hotkeyOk': hotkeyOk});

    final msg = _Mem(48); // MSG
    var running = true;
    while (running) {
      final ret = getMessage(msg.ptr, nullptr, 0, 0);
      if (ret == 0 || ret == -1) break;
      final message = msg.readU32(8);
      final wParam = msg.readPtr(16).address;
      final lParam = msg.readPtr(24).address;
      if (message == _wmHotkey) {
        send.send({'type': 'hotkeyPressed'});
      } else if (message == _hotkeyCommandMsg) {
        if (wParam == 3) {
          running = false; // shutdown
        } else if (wParam == 2) {
          // 更新热键（打包格式见 updateHotkey）。
          final newEnabled = (lParam & 1) != 0;
          final newModifiers = (lParam >> 1) & 0xF;
          final newVk = (lParam >> 5) & 0xFF;
          final requestId = lParam >> 13;
          if (registered) {
            unregisterHotKey(hwnd, _hotkeyId);
            registered = false;
          }
          var ok = true;
          if (newEnabled) {
            ok = register(newModifiers, newVk) == 0;
            registered = ok;
            if (!ok && enabled) {
              // 新热键冲突：恢复旧热键，不让用户两个都丢。
              registered = register(modifiers, vk) == 0;
            }
          }
          if (ok) {
            enabled = newEnabled;
            modifiers = newModifiers;
            vk = newVk;
          }
          send.send({'type': 'hotkeyResult', 'requestId': requestId, 'ok': ok});
        }
      } else {
        translateMessage(msg.ptr);
        dispatchMessage(msg.ptr);
      }
    }
    msg.free();
  } catch (e) {
    send.send({'type': 'ready', 'hwnd': 0, 'hotkeyOk': false});
    trayDiagnosticLog('hotkey isolate failed: $e');
  } finally {
    if (hwnd != nullptr) {
      if (registered) unregisterHotKey(hwnd, _hotkeyId);
      destroyWindow(hwnd);
    }
    className.free();
    windowTitle.free();
  }
}


/// 藏到托盘后把工作集还给系统（任务管理器内存数字明显下降；
/// 窗口恢复时按需重新载入，不丢数据）。
void trimWorkingSet() {
  if (!Platform.isWindows) return;
  try {
    final psapi = DynamicLibrary.open('psapi.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getCurrentProcess = kernel32.lookupFunction<
        Pointer<Void> Function(), Pointer<Void> Function()>(
        'GetCurrentProcess');
    final emptyWorkingSet = psapi.lookupFunction<
        Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'EmptyWorkingSet');
    emptyWorkingSet(getCurrentProcess());
  } catch (_) {}
}

/// 等待第二进程 SetEvent 的 isolate（WaitForSingleObject 阻塞等待，
/// 零轮询零 CPU；事件为自动重置，每次唤醒消费一次）。
void _wakeWaitEntry(Map<String, dynamic> config) {
  final send = config['sendPort'] as SendPort;
  final event = Pointer<Void>.fromAddress(config['event'] as int);
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final wait = kernel32.lookupFunction<
      Uint32 Function(Pointer<Void>, Uint32),
      int Function(Pointer<Void>, int)>('WaitForSingleObject');
  while (true) {
    final r = wait(event, 0xFFFFFFFF); // INFINITE
    if (r != 0) break; // WAIT_OBJECT_0=0，其余异常退出等待
    send.send('wake');
  }
}
