/// Windows 托盘图标 + 全局热键（v0.6.0），Win32 API 原生实现。
///
/// 为什么不用插件：tray_manager/window_manager/hotkey_manager 插件链
/// 新增大量原生依赖且 Windows 构建未在本项目验证过；本项目 CI 的
/// windows/ 脚手架是构建时 flutter create 现生成的，插件注册虽自动，
/// 但 CMake 原生编译风险不可控。这里用 dart:ffi 直调
/// Shell_NotifyIcon / RegisterHotKey / TrackPopupMenu，零新依赖，
/// Windows 构建只多编译一份 Dart 代码。
///
/// 架构：独立 isolate 跑 Win32 消息循环（GetMessage 阻塞在该 isolate，
/// 不卡 UI）。主 isolate → 托盘 isolate 的命令走 PostMessage 打包整数；
/// 托盘 isolate → 主 isolate 的事件走 SendPort。
/// 托盘窗口的窗口过程用系统 DefWindowProc，托盘回调/热键/命令消息
/// 都在 GetMessage 队列里截获处理，不需要 Dart 回调进窗口过程。
///
/// v0.8.2 真机根因（管理员运行 UIPI 拦截）：用户以管理员身份运行
/// cnm13 时，Explorer（中等完整性）PostMessage 的托盘回调
/// （WM_APP+1）被 Windows UIPI 在高完整性窗口处直接丢弃——同进程
/// 的隐藏命令能到、进程活着能连接，但单击/双击/右键全无反应。
/// 这与 tray_manager/nativeapi 的已知问题 #110 症状完全一致，
/// 其修复同样是 ChangeWindowMessageFilterEx 放行回调消息。
/// 本实现照此放行托盘回调/命令/TaskbarCreated 三条消息，
/// 并在诊断日志记录是否管理员运行与放行结果。
///
/// 非 Windows 平台本文件所有入口直接返回不支持，安卓端不受影响。
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/services.dart' show rootBundle;

// Win32 常量（只列用到的）。
const int _wmNull = 0x0000;
const int _wmHotkey = 0x0312;
const int _wmApp = 0x8000;
const int _trayCallbackMsg = _wmApp + 1;
const int _commandMsg = _wmApp + 2;

const int _nimAdd = 0x00000000;
const int _nimModify = 0x00000001;
const int _nimDelete = 0x00000002;
const int _nimSetVersion = 0x00000004;
const int _notifyIconVersion4 = 4;
const int _nifMessage = 0x00000001;
const int _nifIcon = 0x00000002;
const int _nifTip = 0x00000004;
const int _nifInfo = 0x00000010;
const int _niifInfo = 0x00000001;

const int _mfString = 0x00000000;
const int _mfChecked = 0x00000008;
const int _mfPopup = 0x00000010;
const int _mfSeparator = 0x00000800;
const int _tpmRightButton = 0x0002;
const int _tpmReturnCmd = 0x0100;

const int _wsPopup = 0x80000000;
const int _swHide = 0;
const int _swShowNormal = 1;
const int _swShow = 5;
const int _swRestore = 9;
const int _swpNoSize = 0x0001;
const int _swpNoMove = 0x0002;
const int _swpShowWindow = 0x0040;
const int _errorAlreadyExists = 183;
const int _imageIcon = 1;
const int _lrLoadFromFile = 0x00000010;
const int _modNoRepeat = 0x4000;
const int _hotkeyId = 1;
const int _trayIconId = 1;
const int _errorHotkeyAlreadyRegistered = 1409;
const int _msgfltAllow = 1; // MSGFLT_ALLOW：UIPI 放行该消息

// 主 isolate → 托盘 isolate 命令码（PostMessage wParam）。
const int _cmdUpdateState = 1;
const int _cmdUpdateHotkey = 2;
const int _cmdShowWindow = 3;
const int _cmdHideWindow = 4;
const int _cmdShutdown = 5;
const int _cmdToggleWindow = 6;

/// 托盘诊断日志（v0.8.1）：落盘到系统临时目录 cnm13-tray.log。
/// 真机再出「进托盘点不开」时，用户把这个文件发回即可定位是
/// 回调没到、主窗口没找到还是 ShowWindow 没生效。只记事件与
/// 窗口句柄，不记节点/账号等任何用户数据；超 256KB 自动清空重记。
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

/// Windows 单实例（v0.8.1 兜底）：窗口藏进托盘后若托盘图标
/// 点不开，用户再次双击 exe 应把已有窗口叫回来，而不是再开
/// 一个实例。命名互斥体判断已有实例，找到其主窗口恢复前台
/// 后本进程退出。互斥体句柄保持到进程结束（静态持有不关闭）。
abstract final class WindowsSingleInstance {
  static Pointer<Void> _mutex = nullptr;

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
      if (error != _errorAlreadyExists) {
        trayDiagnosticLog('single-instance: 首个实例');
        return true;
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
        showWindow(hwnd, isIconic(hwnd) != 0 ? _swRestore : _swShow);
        setForegroundWindow(hwnd);
        trayDiagnosticLog(
            'single-instance: 已唤醒 hwnd=0x${hwnd.address.toRadixString(16)}');
      } else {
        trayDiagnosticLog('single-instance: 未找到已有主窗口');
      }
      return false;
    } catch (e) {
      trayDiagnosticLog('single-instance: 异常 $e，放行');
      return true;
    }
  }
}

/// 托盘/热键服务（主 isolate 侧）。所有方法失败都不抛异常到 UI，
/// 以返回值/回调告知，托盘不可用时应用照常运行、关窗走正常退出。
class WindowsTrayHotkey {
  WindowsTrayHotkey({
    required this.onAction,
    required this.onHotkey,
    required this.onError,
  });

  /// 托盘菜单动作（连接/断开、切模式、退出；显示/隐藏在托盘侧直接处理）。
  final void Function(core.TrayAction action, int? modeIndex) onAction;

  /// 全局热键被按下（开关代理）。
  final void Function() onHotkey;

  /// 非致命错误提示（热键冲突等），UI 弹 SnackBar。
  final void Function(String message) onError;

  static bool get supported => Platform.isWindows;

  bool _ready = false;
  bool get ready => _ready;

  /// 启动时热键是否注册成功（冲突时 false，托盘本身仍可用）。
  bool hotkeyOk = false;

  int _trayHwnd = 0;
  Isolate? _isolate;
  ReceivePort? _port;
  int _nextRequestId = 1;
  final Map<int, Completer<bool>> _hotkeyWaiters = {};

  // PostMessageW（主 isolate 侧只用这一个 Win32 调用发命令）。
  static final _postMessage = DynamicLibrary.open('user32.dll').lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, IntPtr, IntPtr),
      int Function(Pointer<Void>, int, int, int)>('PostMessageW');

  void _sendCommand(int cmd, int packed) {
    if (!_ready || _trayHwnd == 0) return;
    _postMessage(
        Pointer<Void>.fromAddress(_trayHwnd), _commandMsg, cmd, packed);
  }

  /// 启动托盘 isolate。成功返回 true；失败（非 Windows/图标/窗口创建
  /// 失败/超时）返回 false 并经 [onError] 说明，应用继续正常运行。
  Future<bool> start({
    required bool connected,
    required int modeIndex,
    required List<String> modeLabels,
    required bool hotkeyEnabled,
    required core.HotkeySpec hotkey,
  }) async {
    if (!supported || _ready) return _ready;
    try {
      final iconPath = await _extractIcon();
      final port = ReceivePort();
      _port = port;
      final readyCompleter = Completer<bool>();
      port.listen((dynamic raw) {
        if (raw is! Map) return;
        final msg = raw.cast<String, dynamic>();
        switch (msg['type']) {
          case 'ready':
            _trayHwnd = (msg['hwnd'] as num).toInt();
            trayDiagnosticLog('main: tray ready hwnd=$_trayHwnd '
                'hotkeyOk=${msg['hotkeyOk']}');
            hotkeyOk = msg['hotkeyOk'] as bool? ?? false;
            _ready = true;
            if (!readyCompleter.isCompleted) readyCompleter.complete(true);
            if (hotkeyEnabled && !hotkeyOk) {
              onError('全局热键 $hotkey 注册失败'
                  '${msg['hotkeyError'] == _errorHotkeyAlreadyRegistered ? '（已被其他程序占用）' : ''}'
                  '，可在设置里换一个');
            }
          case 'initError':
            if (!readyCompleter.isCompleted) readyCompleter.complete(false);
            onError('托盘初始化失败：${msg['message']}（关窗将直接退出）');
          case 'action':
            final action = core.TrayAction.values.asNameMap()[msg['action']];
            if (action != null) {
              onAction(action, (msg['modeIndex'] as num?)?.toInt());
            }
          case 'hotkeyPressed':
            onHotkey();
          case 'hotkeyResult':
            final id = (msg['requestId'] as num).toInt();
            hotkeyOk = msg['ok'] as bool? ?? false;
            _hotkeyWaiters.remove(id)?.complete(hotkeyOk);
          case 'error':
            onError('${msg['message']}');
        }
      });
      _isolate = await Isolate.spawn(
        _trayIsolateEntry,
        <String, dynamic>{
          'sendPort': port.sendPort,
          'iconPath': iconPath,
          'exePath': Platform.resolvedExecutable,
          'connected': connected,
          'modeIndex': modeIndex,
          'modeLabels': modeLabels,
          'hotkeyEnabled': hotkeyEnabled,
          'hotkeyModifiers': hotkey.win32Modifiers,
          'hotkeyVk': hotkey.virtualKey ?? 0,
        },
        debugName: 'cnm13-tray',
      );
      return await readyCompleter.future
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
    } catch (e) {
      onError('托盘启动失败：$e（关窗将直接退出）');
      return false;
    }
  }

  /// 把 assets/logo.ico 解到临时目录供 LoadImageW 读取；
  /// 失败返回空串，托盘侧回退到 exe 图标/系统默认图标。
  Future<String> _extractIcon() async {
    try {
      final data = await rootBundle.load('assets/logo.ico');
      final file = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}cnm13-tray.ico');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return file.path;
    } catch (_) {
      return '';
    }
  }

  /// 同步连接状态/代理模式到托盘菜单与提示文字。
  void updateState({required bool connected, required int modeIndex}) {
    _sendCommand(_cmdUpdateState, (connected ? 1 : 0) | (modeIndex << 8));
  }

  /// 更新/开关全局热键。注册失败（冲突）返回 false，
  /// 托盘侧会尝试恢复旧热键，UI 应回退设置并提示用户换一个。
  Future<bool> updateHotkey(core.HotkeySpec spec,
      {required bool enabled}) async {
    if (!_ready) return false;
    final requestId = _nextRequestId++;
    final completer = Completer<bool>();
    _hotkeyWaiters[requestId] = completer;
    // 打包：bit0=enabled，bit1-4=修饰键掩码，bit5-12=虚拟键码，
    // bit13+=requestId。
    final packed = (enabled ? 1 : 0) |
        (spec.win32Modifiers << 1) |
        ((spec.virtualKey ?? 0) << 5) |
        (requestId << 13);
    _sendCommand(_cmdUpdateHotkey, packed);
    return completer.future.timeout(const Duration(seconds: 3), onTimeout: () {
      _hotkeyWaiters.remove(requestId);
      return false;
    });
  }

  void showWindow() {
    trayDiagnosticLog('main: showWindow ready=$_ready trayHwnd=$_trayHwnd');
    _sendCommand(_cmdShowWindow, 0);
  }

  /// 隐藏主窗口到托盘；[balloon] 时弹一次气泡说明去哪了。
  void hideWindow({bool balloon = false}) {
    trayDiagnosticLog(
        'main: hideWindow balloon=$balloon ready=$_ready trayHwnd=$_trayHwnd');
    _sendCommand(_cmdHideWindow, balloon ? 1 : 0);
  }

  void toggleWindow() => _sendCommand(_cmdToggleWindow, 0);

  /// 移除托盘图标并结束 isolate（退出前调用，避免托盘残留幽灵图标）。
  void shutdown() {
    trayDiagnosticLog('main: shutdown ready=$_ready trayHwnd=$_trayHwnd');
    // 即使 ready 超时未置位，只要拿到托盘窗口句柄就发删除命令，
    // 避免进程退出后留幽灵图标。
    if (_trayHwnd != 0) {
      _postMessage(
          Pointer<Void>.fromAddress(_trayHwnd), _commandMsg, _cmdShutdown, 0);
    }
    _ready = false;
    _port?.close();
    // 给 isolate 一点时间 NIM_DELETE；进程退出时图标也会被系统清理。
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
  }
}

// ---------------------------------------------------------------------------
// 托盘 isolate：Win32 消息循环。以下代码只在 Windows 上执行。
// ---------------------------------------------------------------------------

/// VirtualAlloc 分配的原生内存块（零初始化），手动按偏移读写结构体，
/// 不引 package:ffi。结构体布局为 x64 Win32 定义。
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
    // MEM_COMMIT|MEM_RESERVE=0x3000, PAGE_READWRITE=0x04，分配即清零。
    final p = _virtualAlloc(nullptr, size, 0x3000, 0x04);
    if (p == nullptr) throw StateError('VirtualAlloc($size) 失败');
    return p.cast<Uint8>();
  }

  void u32(int offset, int value) =>
      (ptr + offset).cast<Uint32>().value = value & 0xFFFFFFFF;
  void i32(int offset, int value) => (ptr + offset).cast<Int32>().value = value;
  int readU32(int offset) => (ptr + offset).cast<Uint32>().value;
  int readI32(int offset) => (ptr + offset).cast<Int32>().value;
  void ptrAt(int offset, Pointer<Void> value) =>
      (ptr + offset).cast<Pointer<Void>>().value = value;
  Pointer<Void> readPtr(int offset) =>
      (ptr + offset).cast<Pointer<Void>>().value;

  /// 在 offset 处写 UTF-16 字符串（含结尾 0），最多 [maxChars] 个字符。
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

/// 分配独立的 UTF-16 字符串内存（调用方 free）。
_Mem _utf16(String text) {
  final mem = _Mem((text.length + 1) * 2);
  mem.str16(0, text, text.length + 1);
  return mem;
}

class _Win32 {
  _Win32() {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final shell32 = DynamicLibrary.open('shell32.dll');
    registerClassEx = user32.lookupFunction<Uint16 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)>('RegisterClassExW');
    createWindowEx = user32.lookupFunction<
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
    destroyWindow = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('DestroyWindow');
    defWindowProcAddr = _getProcAddress(user32, 'DefWindowProcW');
    getMessage = user32.lookupFunction<
        Int32 Function(Pointer<Uint8>, Pointer<Void>, Uint32, Uint32),
        int Function(Pointer<Uint8>, Pointer<Void>, int, int)>('GetMessageW');
    translateMessage = user32.lookupFunction<Int32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)>('TranslateMessage');
    dispatchMessage = user32.lookupFunction<IntPtr Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)>('DispatchMessageW');
    postMessage = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, IntPtr, IntPtr),
        int Function(Pointer<Void>, int, int, int)>('PostMessageW');
    showWindow = user32.lookupFunction<Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)>('ShowWindow');
    isWindowVisible = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('IsWindowVisible');
    isIconic = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('IsIconic');
    setForegroundWindow = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('SetForegroundWindow');
    bringWindowToTop = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('BringWindowToTop');
    findWindow = user32.lookupFunction<
        Pointer<Void> Function(Pointer<Uint16>, Pointer<Uint16>),
        Pointer<Void> Function(
            Pointer<Uint16>, Pointer<Uint16>)>('FindWindowW');
    isWindow = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('IsWindow');
    enumWindows = user32.lookupFunction<
        Int32 Function(
            Pointer<NativeFunction<Int32 Function(Pointer<Void>, IntPtr)>>,
            IntPtr),
        int Function(
            Pointer<NativeFunction<Int32 Function(Pointer<Void>, IntPtr)>>,
            int)>('EnumWindows');
    getClassName = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint16>, Int32),
        int Function(Pointer<Void>, Pointer<Uint16>, int)>('GetClassNameW');
    getWindowText = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint16>, Int32),
        int Function(Pointer<Void>, Pointer<Uint16>, int)>('GetWindowTextW');
    getWindowRect = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>),
        int Function(Pointer<Void>, Pointer<Uint8>)>('GetWindowRect');
    setWindowPos = user32.lookupFunction<
        Int32 Function(
            Pointer<Void>, Pointer<Void>, Int32, Int32, Int32, Int32, Uint32),
        int Function(Pointer<Void>, Pointer<Void>, int, int, int, int,
            int)>('SetWindowPos');
    getWindowThreadProcessId = user32.lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint32>),
        int Function(
            Pointer<Void>, Pointer<Uint32>)>('GetWindowThreadProcessId');
    registerHotKey = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Uint32, Uint32),
        int Function(Pointer<Void>, int, int, int)>('RegisterHotKey');
    unregisterHotKey = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)>('UnregisterHotKey');
    registerWindowMessage = user32.lookupFunction<
        Uint32 Function(Pointer<Uint16>),
        int Function(Pointer<Uint16>)>('RegisterWindowMessageW');
    changeWindowMessageFilterEx = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Uint32, Pointer<Void>),
        int Function(Pointer<Void>, int, int, Pointer<Void>)>(
        'ChangeWindowMessageFilterEx');
    getForegroundWindow = user32.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('GetForegroundWindow');
    attachThreadInput = user32.lookupFunction<
        Int32 Function(Uint32, Uint32, Int32),
        int Function(int, int, int)>('AttachThreadInput');
    getCurrentThreadId = kernel32
        .lookupFunction<Uint32 Function(), int Function()>('GetCurrentThreadId');
    isUserAnAdmin = shell32
        .lookupFunction<Int32 Function(), int Function()>('IsUserAnAdmin');
    getCursorPos = user32.lookupFunction<Int32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)>('GetCursorPos');
    createPopupMenu = user32.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('CreatePopupMenu');
    appendMenu = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, IntPtr, Pointer<Uint16>),
        int Function(Pointer<Void>, int, int, Pointer<Uint16>)>('AppendMenuW');
    trackPopupMenu = user32.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Int32, Int32, Int32,
            Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Void>, int, int, int, int, Pointer<Void>,
            Pointer<Void>)>('TrackPopupMenu');
    destroyMenu = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('DestroyMenu');
    loadImage = user32.lookupFunction<
        Pointer<Void> Function(
            Pointer<Void>, Pointer<Uint16>, Uint32, Int32, Int32, Uint32),
        Pointer<Void> Function(
            Pointer<Void>, Pointer<Uint16>, int, int, int, int)>('LoadImageW');
    loadIcon = user32.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>('LoadIconW');
    destroyIcon = user32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('DestroyIcon');
    getModuleHandle = kernel32.lookupFunction<
        Pointer<Void> Function(Pointer<Uint16>),
        Pointer<Void> Function(Pointer<Uint16>)>('GetModuleHandleW');
    getCurrentProcessId =
        kernel32.lookupFunction<Uint32 Function(), int Function()>(
            'GetCurrentProcessId');
    getLastError = kernel32
        .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
    shellNotifyIcon = shell32.lookupFunction<
        Int32 Function(Uint32, Pointer<Uint8>),
        int Function(int, Pointer<Uint8>)>('Shell_NotifyIconW');
    extractIconEx = shell32.lookupFunction<
        Uint32 Function(Pointer<Uint16>, Int32, Pointer<Pointer<Void>>,
            Pointer<Pointer<Void>>, Uint32),
        int Function(Pointer<Uint16>, int, Pointer<Pointer<Void>>,
            Pointer<Pointer<Void>>, int)>('ExtractIconExW');
  }

  static Pointer<Void> _getProcAddress(DynamicLibrary lib, String name) {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getProcAddress = kernel32.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>),
        Pointer<Void> Function(
            Pointer<Void>, Pointer<Uint8>)>('GetProcAddress');
    final nameMem = _Mem(name.length + 1);
    for (var i = 0; i < name.length; i++) {
      (nameMem.ptr + i).value = name.codeUnitAt(i);
    }
    (nameMem.ptr + name.length).value = 0;
    final addr = getProcAddress(lib.handle, nameMem.ptr);
    nameMem.free();
    return addr;
  }

  late final int Function(Pointer<Uint8>) registerClassEx;
  late final Pointer<Void> Function(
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
      Pointer<Void>) createWindowEx;
  late final int Function(Pointer<Void>) destroyWindow;
  late final Pointer<Void> defWindowProcAddr;
  late final int Function(Pointer<Uint8>, Pointer<Void>, int, int) getMessage;
  late final int Function(Pointer<Uint8>) translateMessage;
  late final int Function(Pointer<Uint8>) dispatchMessage;
  late final int Function(Pointer<Void>, int, int, int) postMessage;
  late final int Function(Pointer<Void>, int) showWindow;
  late final int Function(Pointer<Void>) isWindowVisible;
  late final int Function(Pointer<Void>) isIconic;
  late final int Function(Pointer<Void>) setForegroundWindow;
  late final int Function(Pointer<Void>) bringWindowToTop;
  late final Pointer<Void> Function(Pointer<Uint16>, Pointer<Uint16>)
      findWindow;
  late final int Function(Pointer<Void>) isWindow;
  late final int Function(
          Pointer<NativeFunction<Int32 Function(Pointer<Void>, IntPtr)>>, int)
      enumWindows;
  late final int Function(Pointer<Void>, Pointer<Uint16>, int) getClassName;
  late final int Function(Pointer<Void>, Pointer<Uint16>, int) getWindowText;
  late final int Function(Pointer<Void>, Pointer<Uint8>) getWindowRect;
  late final int Function(Pointer<Void>, Pointer<Void>, int, int, int, int, int)
      setWindowPos;
  late final int Function(Pointer<Void>, Pointer<Uint32>)
      getWindowThreadProcessId;
  late final int Function(Pointer<Void>, int, int, int) registerHotKey;
  late final int Function(Pointer<Void>, int) unregisterHotKey;
  late final int Function(Pointer<Uint16>) registerWindowMessage;
  late final int Function(Pointer<Void>, int, int, Pointer<Void>)
      changeWindowMessageFilterEx;
  late final Pointer<Void> Function() getForegroundWindow;
  late final int Function(int, int, int) attachThreadInput;
  late final int Function() getCurrentThreadId;
  late final int Function() isUserAnAdmin;
  late final int Function(Pointer<Uint8>) getCursorPos;
  late final Pointer<Void> Function() createPopupMenu;
  late final int Function(Pointer<Void>, int, int, Pointer<Uint16>) appendMenu;
  late final int Function(
          Pointer<Void>, int, int, int, int, Pointer<Void>, Pointer<Void>)
      trackPopupMenu;
  late final int Function(Pointer<Void>) destroyMenu;
  late final Pointer<Void> Function(
      Pointer<Void>, Pointer<Uint16>, int, int, int, int) loadImage;
  late final Pointer<Void> Function(Pointer<Void>, Pointer<Void>) loadIcon;
  late final int Function(Pointer<Void>) destroyIcon;
  late final Pointer<Void> Function(Pointer<Uint16>) getModuleHandle;
  late final int Function() getCurrentProcessId;
  late final int Function() getLastError;
  late final int Function(int, Pointer<Uint8>) shellNotifyIcon;
  late final int Function(Pointer<Uint16>, int, Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>, int) extractIconEx;
}

/// 托盘 isolate 入口：建隐藏窗口 + 托盘图标 + 热键，跑消息循环。
void _trayIsolateEntry(Map<String, dynamic> config) {
  final send = config['sendPort'] as SendPort;
  try {
    _TrayLoop(config, send).run();
  } catch (e) {
    send.send({'type': 'initError', 'message': '$e'});
  }
}

class _TrayLoop {
  _TrayLoop(this.config, this.send)
      : connected = config['connected'] as bool? ?? false,
        modeIndex = config['modeIndex'] as int? ?? 0,
        modeLabels = (config['modeLabels'] as List).cast<String>(),
        hotkeyEnabled = config['hotkeyEnabled'] as bool? ?? false,
        hotkeyModifiers = config['hotkeyModifiers'] as int? ?? 0,
        hotkeyVk = config['hotkeyVk'] as int? ?? 0;

  final Map<String, dynamic> config;
  final SendPort send;
  final _Win32 win = _Win32();

  bool connected;
  int modeIndex;
  final List<String> modeLabels;
  bool hotkeyEnabled;
  int hotkeyModifiers;
  int hotkeyVk;
  bool _hotkeyRegistered = false;

  Pointer<Void> _hwnd = nullptr;
  Pointer<Void> _icon = nullptr;
  bool _ownIcon = false;
  int _taskbarCreatedMsg = 0;

  String get _tooltip => connected ? 'cnm13 · 已连接' : 'cnm13 · 未连接';

  void run() {
    final className = _utf16('Cnm13TrayWindow');
    final windowTitle = _utf16('cnm13 tray');
    final taskbarCreated = _utf16('TaskbarCreated');
    try {
      // WNDCLASSEXW（80 字节）：窗口过程用系统 DefWindowProc，
      // 消息在 GetMessage 队列里截获，不需要 Dart 回调。
      final wc = _Mem(80);
      wc.u32(0, 80); // cbSize
      wc.ptrAt(8, win.defWindowProcAddr); // lpfnWndProc
      wc.ptrAt(24, win.getModuleHandle(nullptr)); // hInstance
      wc.ptrAt(64, className.ptr.cast<Void>()); // lpszClassName
      if (win.registerClassEx(wc.ptr) == 0) {
        throw StateError('RegisterClassEx 失败，错误码 ${win.getLastError()}');
      }
      wc.free();

      _hwnd = win.createWindowEx(
        0,
        className.ptr.cast<Uint16>(),
        windowTitle.ptr.cast<Uint16>(),
        _wsPopup,
        0,
        0,
        0,
        0,
        nullptr,
        nullptr,
        win.getModuleHandle(nullptr),
        nullptr,
      );
      if (_hwnd == nullptr) {
        throw StateError('CreateWindowEx 失败，错误码 ${win.getLastError()}');
      }

      // UIPI 放行（v0.8.2 根因修复）：管理员运行时 Explorer 的
      // 托盘回调消息会被 UIPI 丢弃，必须显式放行回调/命令消息，
      // 否则图标在、进程活、点击全无反应。非管理员运行时放行
      // 无副作用。结果与管理员状态落诊断日志便于真机核对。
      _allowMessageThroughUipi(_trayCallbackMsg, 'trayCallback');
      _allowMessageThroughUipi(_commandMsg, 'command');
      trayDiagnosticLog('tray: isAdmin=${win.isUserAnAdmin() != 0}');

      _icon = _loadIcon();
      if (!_notifyIcon(_nimAdd)) {
        throw StateError('Shell_NotifyIcon 添加失败，错误码 ${win.getLastError()}');
      }
      // NOTIFYICON_VERSION_4：回调事件在 lParam 低 16 位，
      // 单击/键盘选择有 NIN_SELECT/NIN_KEYSELECT，Win11 溢出区
      // 单击即可恢复（旧版只认双击，溢出区里双击传不到应用）。
      _notifyIcon(_nimSetVersion);
      trayDiagnosticLog(
          'tray: init ok hwnd=0x${_hwnd.address.toRadixString(16)} '
          'mainHwnd=0x${_findMainWindow().address.toRadixString(16)}');
      _taskbarCreatedMsg =
          win.registerWindowMessage(taskbarCreated.ptr.cast<Uint16>());
      if (_taskbarCreatedMsg != 0) {
        _allowMessageThroughUipi(_taskbarCreatedMsg, 'taskbarCreated');
      }

      var hotkeyError = 0;
      if (hotkeyEnabled) {
        hotkeyError = _registerHotkey(hotkeyModifiers, hotkeyVk);
        _hotkeyRegistered = hotkeyError == 0;
      }
      send.send({
        'type': 'ready',
        'hwnd': _hwnd.address,
        'hotkeyOk': !hotkeyEnabled || _hotkeyRegistered,
        'hotkeyError': hotkeyError,
      });

      final msg = _Mem(48); // MSG
      var running = true;
      while (running) {
        final ret = win.getMessage(msg.ptr, nullptr, 0, 0);
        if (ret == 0 || ret == -1) break; // WM_QUIT 或错误
        final message = msg.readU32(8);
        final wParam = msg.readPtr(16).address;
        final lParam = msg.readPtr(24).address;
        if (message == _trayCallbackMsg) {
          _onTrayEvent(lParam & 0xFFFF);
        } else if (message == _wmHotkey) {
          send.send({'type': 'hotkeyPressed'});
        } else if (message == _commandMsg) {
          running = _onCommand(wParam, lParam);
        } else if (message == _taskbarCreatedMsg && _taskbarCreatedMsg != 0) {
          // Explorer 重启后托盘图标会丢，重新添加并重设版本。
          trayDiagnosticLog('tray: TaskbarCreated，重新添加图标');
          _notifyIcon(_nimAdd);
          _notifyIcon(_nimSetVersion);
        } else {
          win.translateMessage(msg.ptr);
          win.dispatchMessage(msg.ptr);
        }
      }
      msg.free();
    } finally {
      _cleanup();
      className.free();
      windowTitle.free();
      taskbarCreated.free();
    }
  }

  /// ChangeWindowMessageFilterEx 放行一条消息穿过 UIPI：
  /// 管理员（高完整性）运行时，Explorer（中等完整性）投递的
  /// 托盘回调默认被系统丢弃，这是 v0.8.1 真机「进托盘后
  /// 单击/双击/右键全无反应」的根因。失败只落日志不中断托盘。
  void _allowMessageThroughUipi(int message, String name) {
    final ok = win.changeWindowMessageFilterEx(
            _hwnd, message, _msgfltAllow, nullptr) !=
        0;
    trayDiagnosticLog('tray: uipiAllow $name msg=0x'
        '${message.toRadixString(16)} ok=$ok'
        '${ok ? '' : ' err=${win.getLastError()}'}');
  }

  Pointer<Void> _loadIcon() {
    final iconPath = config['iconPath'] as String? ?? '';
    if (iconPath.isNotEmpty) {
      final pathMem = _utf16(iconPath);
      final icon = win.loadImage(nullptr, pathMem.ptr.cast<Uint16>(),
          _imageIcon, 32, 32, _lrLoadFromFile);
      pathMem.free();
      if (icon != nullptr) {
        _ownIcon = true;
        return icon;
      }
    }
    // 回退：从 exe 提取图标（Flutter runner 内置图标）。
    final exePath = config['exePath'] as String? ?? '';
    if (exePath.isNotEmpty) {
      final pathMem = _utf16(exePath);
      final large = _Mem(8);
      final small = _Mem(8);
      final count = win.extractIconEx(
        pathMem.ptr.cast<Uint16>(),
        0,
        large.ptr.cast<Pointer<Void>>(),
        small.ptr.cast<Pointer<Void>>(),
        1,
      );
      final icon =
          small.readPtr(0) != nullptr ? small.readPtr(0) : large.readPtr(0);
      pathMem.free();
      large.free();
      small.free();
      if (count > 0 && icon != nullptr) {
        _ownIcon = true;
        return icon;
      }
    }
    // 最后回退：系统默认应用图标（IDI_APPLICATION=32512）。
    return win.loadIcon(nullptr, Pointer<Void>.fromAddress(32512));
  }

  /// NOTIFYICONDATAW（976 字节）组装并调用 Shell_NotifyIcon。
  bool _notifyIcon(int action, {bool balloon = false}) {
    final data = _Mem(976);
    data.u32(0, 976); // cbSize
    data.ptrAt(8, _hwnd); // hWnd
    data.u32(16, _trayIconId); // uID
    var flags = _nifMessage | _nifIcon | _nifTip;
    if (balloon) flags |= _nifInfo;
    data.u32(20, flags); // uFlags
    data.u32(24, _trayCallbackMsg); // uCallbackMessage
    data.ptrAt(32, _icon); // hIcon
    data.str16(40, _tooltip, 128); // szTip
    if (action == _nimSetVersion) {
      data.u32(816, _notifyIconVersion4); // uVersion（与 uTimeout 同偏移）
    }
    if (balloon) {
      data.str16(304, 'cnm13 已最小化到托盘，单击图标恢复窗口', 256); // szInfo
      data.u32(816, 3000); // uTimeout
      data.str16(820, 'cnm13', 64); // szInfoTitle
      data.u32(948, _niifInfo); // dwInfoFlags
    }
    final ok = win.shellNotifyIcon(action, data.ptr) != 0;
    data.free();
    return ok;
  }

  /// 注册热键，成功返回 0，失败返回 Win32 错误码（1409=被占用）。
  int _registerHotkey(int modifiers, int vk) {
    if (vk == 0) return -1;
    final ok =
        win.registerHotKey(_hwnd, _hotkeyId, modifiers | _modNoRepeat, vk);
    return ok != 0 ? 0 : win.getLastError();
  }

  /// 缓存的主窗口句柄：启动/隐藏时找到后记住，恢复时先验
  /// IsWindow+进程归属再用，避免隐藏后每次现找失败就点不开。
  Pointer<Void> _mainHwnd = nullptr;

  int _ownerPid(Pointer<Void> hwnd) {
    final pidMem = _Mem(4);
    win.getWindowThreadProcessId(hwnd, pidMem.ptr.cast<Uint32>());
    final owner = pidMem.readU32(0);
    pidMem.free();
    return owner;
  }

  bool _isOwnMainCandidate(Pointer<Void> hwnd) =>
      hwnd != nullptr &&
      hwnd != _hwnd &&
      win.isWindow(hwnd) != 0 &&
      _ownerPid(hwnd) == win.getCurrentProcessId();

  String _windowClassName(Pointer<Void> hwnd) {
    final buf = _Mem(512);
    final len = win.getClassName(hwnd, buf.ptr.cast<Uint16>(), 256);
    final text = len <= 0
        ? ''
        : String.fromCharCodes(
            [for (var i = 0; i < len; i++) (buf.ptr.cast<Uint16>() + i).value]);
    buf.free();
    return text;
  }

  String _windowTitle(Pointer<Void> hwnd) {
    final buf = _Mem(512);
    final len = win.getWindowText(hwnd, buf.ptr.cast<Uint16>(), 256);
    final text = len <= 0
        ? ''
        : String.fromCharCodes(
            [for (var i = 0; i < len; i++) (buf.ptr.cast<Uint16>() + i).value]);
    buf.free();
    return text;
  }

  int _windowArea(Pointer<Void> hwnd) {
    final rect = _Mem(16);
    final ok = win.getWindowRect(hwnd, rect.ptr);
    final area = ok == 0
        ? 0
        : (rect.readI32(8) - rect.readI32(0)).abs() *
            (rect.readI32(12) - rect.readI32(4)).abs();
    rect.free();
    return area;
  }

  /// 枚举本进程全部顶层窗口兜底查找（FindWindow 按类名/标题
  /// 都落空时）：优先 Flutter runner 类名，其次标题 cnm13，
  /// 最后取面积最大的本进程窗口。绝不返回其他进程的窗口。
  Pointer<Void> _enumFindMainWindow() {
    Pointer<Void> byClass = nullptr;
    Pointer<Void> byTitle = nullptr;
    Pointer<Void> largest = nullptr;
    var largestArea = -1;
    final callback =
        NativeCallable<Int32 Function(Pointer<Void>, IntPtr)>.isolateLocal(
      (Pointer<Void> hwnd, int lParam) {
        if (_isOwnMainCandidate(hwnd)) {
          final cls = _windowClassName(hwnd);
          if (cls == 'FLUTTER_RUNNER_WIN32_WINDOW' && byClass == nullptr) {
            byClass = hwnd;
          } else if (_windowTitle(hwnd) == 'cnm13' && byTitle == nullptr) {
            byTitle = hwnd;
          }
          final area = _windowArea(hwnd);
          if (area > largestArea) {
            largestArea = area;
            largest = hwnd;
          }
        }
        return 1;
      },
      exceptionalReturn: 0,
    );
    try {
      win.enumWindows(callback.nativeFunction, 0);
    } finally {
      callback.close();
    }
    final found =
        byClass != nullptr ? byClass : (byTitle != nullptr ? byTitle : largest);
    trayDiagnosticLog(
        'tray: enumFind byClass=0x${byClass.address.toRadixString(16)} '
        'byTitle=0x${byTitle.address.toRadixString(16)} '
        'largest=0x${largest.address.toRadixString(16)}');
    return found;
  }

  /// 找主窗口：缓存句柄（验活）→ FindWindow 类名/标题（验进程）
  /// → EnumWindows 本进程枚举兜底。找到后更新缓存。
  Pointer<Void> _findMainWindow() {
    if (_isOwnMainCandidate(_mainHwnd)) return _mainHwnd;
    _mainHwnd = nullptr;
    Pointer<Void> check(Pointer<Void> hwnd) =>
        _isOwnMainCandidate(hwnd) ? hwnd : nullptr;

    final className = _utf16('FLUTTER_RUNNER_WIN32_WINDOW');
    var hwnd = check(win.findWindow(className.ptr.cast<Uint16>(), nullptr));
    className.free();
    if (hwnd == nullptr) {
      final title = _utf16('cnm13');
      hwnd = check(win.findWindow(nullptr, title.ptr.cast<Uint16>()));
      title.free();
    }
    if (hwnd == nullptr) hwnd = _enumFindMainWindow();
    if (hwnd != nullptr) _mainHwnd = hwnd;
    return hwnd;
  }

  bool _mainWindowVisible() {
    final main = _findMainWindow();
    return main != nullptr && win.isWindowVisible(main) != 0;
  }

  /// 恢复主窗口：ShowWindow + 置顶切换 + 前台化，验可见性，
  /// 没显示出来换 SW_SHOWNORMAL 重试一次，全程落诊断日志。
  bool _showMainWindow() {
    final main = _findMainWindow();
    if (main == nullptr) {
      trayDiagnosticLog('tray: show 失败，主窗口未找到');
      return false;
    }
    final wasVisible = win.isWindowVisible(main) != 0;
    final iconic = win.isIconic(main) != 0;
    win.showWindow(main, iconic ? _swRestore : _swShow);
    // 置顶再取消置顶：绕开前台锁定，确保窗口真的到最前面。
    win.setWindowPos(main, Pointer<Void>.fromAddress(-1), 0, 0, 0, 0,
        _swpNoMove | _swpNoSize | _swpShowWindow);
    win.setWindowPos(main, Pointer<Void>.fromAddress(-2), 0, 0, 0, 0,
        _swpNoMove | _swpNoSize | _swpShowWindow);
    win.bringWindowToTop(main);
    win.setForegroundWindow(main);
    var visible = win.isWindowVisible(main) != 0;
    if (!visible) {
      win.showWindow(main, _swShowNormal);
      win.setForegroundWindow(main);
      visible = win.isWindowVisible(main) != 0;
    }
    trayDiagnosticLog('tray: show hwnd=0x${main.address.toRadixString(16)} '
        'wasVisible=$wasVisible iconic=$iconic visibleAfter=$visible');
    return visible;
  }

  void _hideMainWindow({bool balloon = false}) {
    final main = _findMainWindow();
    if (main == nullptr) {
      trayDiagnosticLog('tray: hide 失败，主窗口未找到');
      return;
    }
    win.showWindow(main, _swHide);
    trayDiagnosticLog('tray: hide hwnd=0x${main.address.toRadixString(16)} '
        'visibleAfter=${win.isWindowVisible(main) != 0} balloon=$balloon');
    if (balloon) _notifyIcon(_nimModify, balloon: true);
  }

  void _toggleMainWindow() {
    if (_mainWindowVisible()) {
      _hideMainWindow();
    } else {
      _showMainWindow();
    }
  }

  void _onTrayEvent(int event) {
    final action = core.trayClickActionForEvent(event);
    trayDiagnosticLog(
        'tray: event=0x${event.toRadixString(16)} action=${action.name}');
    switch (action) {
      case core.TrayClickAction.showWindow:
        _showMainWindow();
      case core.TrayClickAction.showMenu:
        _showMenu();
      case core.TrayClickAction.ignore:
        break;
    }
  }

  void _showMenu() {
    final entries = core.buildTrayMenu(
      connected: connected,
      windowVisible: _mainWindowVisible(),
      modeIndex: modeIndex,
      modeLabels: modeLabels,
    );
    final menu = win.createPopupMenu();
    if (menu == nullptr) return;
    final labelMems = <_Mem>[];
    void append(Pointer<Void> parent, core.TrayMenuEntry entry) {
      if (entry.separator) {
        win.appendMenu(parent, _mfSeparator, 0, nullptr);
        return;
      }
      final label = _utf16(entry.label);
      labelMems.add(label);
      if (entry.isSubmenu) {
        final sub = win.createPopupMenu();
        for (final child in entry.children) {
          append(sub, child);
        }
        win.appendMenu(parent, _mfPopup, sub.address, label.ptr.cast<Uint16>());
      } else {
        win.appendMenu(
          parent,
          _mfString | (entry.checked ? _mfChecked : 0),
          entry.id,
          label.ptr.cast<Uint16>(),
        );
      }
    }

    for (final entry in entries) {
      append(menu, entry);
    }
    final point = _Mem(8);
    win.getCursorPos(point.ptr);
    final x = point.readI32(0);
    final y = point.readI32(4);
    point.free();
    // 标准托盘菜单手法：先把托盘窗口设为前台，菜单点外部才能正常关闭；
    // TrackPopupMenu 返回后补发 WM_NULL。托盘窗口是隐藏的 0x0 窗口，
    // 直接 SetForegroundWindow 可能被前台锁定拒绝、菜单一闪即关，
    // 故先 AttachThreadInput 到当前前台线程借前台权，菜单关闭后解除。
    final foreground = win.getForegroundWindow();
    var foregroundThread = 0;
    if (foreground != nullptr) {
      final pidMem = _Mem(4);
      foregroundThread =
          win.getWindowThreadProcessId(foreground, pidMem.ptr.cast<Uint32>());
      pidMem.free();
    }
    final currentThread = win.getCurrentThreadId();
    final attached = foregroundThread != 0 &&
        foregroundThread != currentThread &&
        win.attachThreadInput(currentThread, foregroundThread, 1) != 0;
    win.setForegroundWindow(_hwnd);
    final cmd = win.trackPopupMenu(
        menu, _tpmReturnCmd | _tpmRightButton, x, y, 0, _hwnd, nullptr);
    if (attached) {
      win.attachThreadInput(currentThread, foregroundThread, 0);
    }
    win.postMessage(_hwnd, _wmNull, 0, 0);
    win.destroyMenu(menu);
    for (final mem in labelMems) {
      mem.free();
    }
    trayDiagnosticLog('tray: menu cmd=$cmd');
    if (cmd == 0) return;
    final resolved = core.trayActionForId(cmd, modeCount: modeLabels.length);
    if (resolved == null) return;
    final (action, mode) = resolved;
    if (action == core.TrayAction.toggleWindow) {
      _toggleMainWindow();
    } else {
      if (action == core.TrayAction.setMode && mode != null) {
        modeIndex = mode; // 主 isolate 应用后还会 updateState 同步
      }
      send.send({
        'type': 'action',
        'action': action.name,
        'modeIndex': mode,
      });
    }
  }

  /// 处理主 isolate 命令，返回 false 表示结束消息循环。
  bool _onCommand(int cmd, int packed) {
    switch (cmd) {
      case _cmdUpdateState:
        connected = (packed & 1) != 0;
        modeIndex = (packed >> 8) & 0xFF;
        _notifyIcon(_nimModify);
      case _cmdUpdateHotkey:
        _updateHotkey(packed);
      case _cmdShowWindow:
        _showMainWindow();
      case _cmdHideWindow:
        _hideMainWindow(balloon: packed != 0);
      case _cmdToggleWindow:
        _toggleMainWindow();
      case _cmdShutdown:
        return false;
    }
    return true;
  }

  void _updateHotkey(int packed) {
    final enabled = (packed & 1) != 0;
    final modifiers = (packed >> 1) & 0xF;
    final vk = (packed >> 5) & 0xFF;
    final requestId = packed >> 13;
    if (_hotkeyRegistered) {
      win.unregisterHotKey(_hwnd, _hotkeyId);
      _hotkeyRegistered = false;
    }
    var ok = true;
    var error = 0;
    if (enabled) {
      error = _registerHotkey(modifiers, vk);
      ok = error == 0;
      _hotkeyRegistered = ok;
      if (!ok && hotkeyEnabled) {
        // 新热键冲突：恢复旧热键，不让用户两个都丢。
        final restoreError = _registerHotkey(hotkeyModifiers, hotkeyVk);
        _hotkeyRegistered = restoreError == 0;
      }
    }
    if (ok) {
      hotkeyEnabled = enabled;
      hotkeyModifiers = modifiers;
      hotkeyVk = vk;
    }
    send.send({
      'type': 'hotkeyResult',
      'requestId': requestId,
      'ok': ok,
      'error': error,
    });
  }

  void _cleanup() {
    trayDiagnosticLog('tray: cleanup');
    if (_hwnd != nullptr) {
      _notifyIcon(_nimDelete);
      if (_hotkeyRegistered) {
        win.unregisterHotKey(_hwnd, _hotkeyId);
        _hotkeyRegistered = false;
      }
      win.destroyWindow(_hwnd);
      _hwnd = nullptr;
    }
    if (_ownIcon && _icon != nullptr) {
      win.destroyIcon(_icon);
      _icon = nullptr;
    }
  }
}
