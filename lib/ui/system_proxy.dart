/// Windows 系统代理接管/恢复（v0.2.3 紧急修复）。
///
/// 背景：v0.2.2 只起了本地 mixed 代理 127.0.0.1:2080，TUN 关闭时
/// 浏览器根本不走这个端口，用户看到「已连接」但流量 0、网页超时。
/// 本类在连接成功后写注册表 Internet Settings 让浏览器走本地代理，
/// 断开/退出时恢复用户原设置；原设置同时落盘备份，程序崩溃或被
/// 强杀后下次启动可凭备份恢复，不把用户系统代理留在死端口上。
library;

import 'dart:convert';
import 'dart:io';

class SystemProxyState {
  const SystemProxyState({
    this.enable,
    this.server,
    this.override,
    this.autoConfigUrl,
  });

  final int? enable;
  final String? server;
  final String? override;
  final String? autoConfigUrl;

  Map<String, dynamic> toJson() => {
        'enable': enable,
        'server': server,
        'override': override,
        'autoConfigUrl': autoConfigUrl,
      };

  factory SystemProxyState.fromJson(Map<String, dynamic> j) => SystemProxyState(
        enable: (j['enable'] as num?)?.toInt(),
        server: j['server'] as String?,
        override: j['override'] as String?,
        autoConfigUrl: j['autoConfigUrl'] as String?,
      );
}

/// 解析 `reg query` 输出（纯函数，可单测）。
/// 输出形如：
///     ProxyEnable    REG_DWORD    0x1
///     ProxyServer    REG_SZ    127.0.0.1:2080
SystemProxyState parseRegQuery(String out) {
  int? enable;
  String? server, override, autoConfigUrl;
  for (final line in out.split('\n')) {
    final m = RegExp(
      r'^\s+(ProxyEnable|ProxyServer|ProxyOverride|AutoConfigURL)\s+REG_(?:DWORD|SZ|EXPAND_SZ)\s+(.*\S)\s*$',
    ).firstMatch(line);
    if (m == null) continue;
    final value = m.group(2)!.trim();
    switch (m.group(1)) {
      case 'ProxyEnable':
        enable = value.startsWith('0x')
            ? int.tryParse(value.substring(2), radix: 16)
            : int.tryParse(value);
      case 'ProxyServer':
        server = value;
      case 'ProxyOverride':
        override = value;
      case 'AutoConfigURL':
        autoConfigUrl = value;
    }
  }
  return SystemProxyState(
    enable: enable,
    server: server,
    override: override,
    autoConfigUrl: autoConfigUrl,
  );
}

/// 接管时写入的 ProxyOverride（纯函数，可单测）：保留用户原有条目，
/// 并确保本地地址全部直连——localhost、整个 127.* 回环段、::1 与
/// <local>（无点主机名）。缺 127.* 时浏览器访问 127.0.0.2 等回环
/// 地址会绕进自家代理形成回环/额外延迟。
String buildProxyOverride(String? current) {
  final entries = <String>[];
  final seen = <String>{};
  void add(String e) {
    final v = e.trim();
    if (v.isEmpty) return;
    if (seen.add(v.toLowerCase())) entries.add(v);
  }

  current?.split(';').forEach(add);
  for (final local in const [
    'localhost',
    '127.*',
    '127.0.0.1',
    '::1',
    '<local>',
  ]) {
    add(local);
  }
  return entries.join(';');
}

/// 是否指向本机任意端口的代理服务器（纯函数，可单测）。
/// 残留匹配不能只认当前设置端口：崩溃后用户改了混合端口，
/// 旧端口残留仍须认出并恢复（v1.0.2）。
bool isLocalProxyServer(String? server) {
  if (server == null) return false;
  return RegExp(r'(?:^|[=;\s])127\.0\.0\.1:\d{1,5}(?:$|[;\s])')
      .hasMatch(server.trim());
}

/// 是否自家 PAC（纯函数）：只认本机 /proxy.pac 路径，
/// 不误伤别人托管在 127.0.0.1 的其他 PAC。
bool isOurPacUrl(String? url) {
  if (url == null) return false;
  final u = Uri.tryParse(url.trim());
  return u != null &&
      u.host == '127.0.0.1' &&
      u.path.endsWith('/proxy.pac');
}

/// 当前系统代理是否 cnm13 接管/残留（任意本地端口，纯函数）。
bool isOurProxyState(SystemProxyState s) =>
    (s.enable == 1 && isLocalProxyServer(s.server)) ||
    isOurPacUrl(s.autoConfigUrl);

class WindowsSystemProxy {
  WindowsSystemProxy({required this.backupFile, this.port = 2080});

  final File backupFile;

  /// 混合端口（设置页可改，连接前由 bridge 同步）。
  int port;

  static const _key =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  String get proxyServer => '127.0.0.1:$port';
  bool get supported => Platform.isWindows;

  SystemProxyState? _original;
  bool _active = false;
  bool get active => _active;

  Future<ProcessResult> _reg(List<String> args) =>
      Process.run('reg', args).timeout(const Duration(seconds: 10));

  Future<SystemProxyState> _read() async {
    final r = await _reg(['query', _key]);
    if (r.exitCode != 0) {
      throw StateError('读取系统代理注册表失败：${r.stderr}');
    }
    return parseRegQuery('${r.stdout}');
  }

  Future<void> _writeValue(String name, String type, String value) async {
    final r = await _reg([
      'add',
      _key,
      '/v',
      name,
      '/t',
      type,
      '/d',
      value,
      '/f',
    ]);
    if (r.exitCode != 0) {
      throw StateError('写系统代理 $name 失败：${r.stderr}');
    }
  }

  Future<void> _deleteValue(String name) async {
    // 值不存在时 reg 返回非 0，恢复场景下不算失败。
    await _reg(['delete', _key, '/v', name, '/f']);
  }

  /// 通知 WinInet 设置已变更，让已打开的浏览器尽快拾取新代理。
  /// 失败不致命：新开的浏览器仍会读注册表。
  Future<void> _notify() async {
    try {
      const script =
          "Add-Type -Namespace Cnm13 -Name WinInet -MemberDefinition "
          "'[DllImport(\"wininet.dll\")] public static extern bool "
          "InternetSetOption(int h, int o, int b, int l);'; "
          '[Cnm13.WinInet]::InternetSetOption(0, 39, 0, 0); '
          '[Cnm13.WinInet]::InternetSetOption(0, 37, 0, 0)';
      await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(seconds: 8));
    } catch (_) {
      // 忽略：注册表已写，通知只是加速生效。
    }
  }

  bool _isOurs(SystemProxyState s) => isOurProxyState(s);

  /// 上次崩溃/强杀遗留：备份还在且系统代理正指向我们时恢复原设置。
  /// 返回 true 表示做过恢复。
  Future<bool> restoreStale() async {
    if (!supported || _active) return false;
    if (!backupFile.existsSync()) return false;
    try {
      final current = await _read();
      if (!_isOurs(current)) {
        // 用户已自己改掉代理，备份作废，不要覆盖用户新设置。
        backupFile.deleteSync();
        return false;
      }
      SystemProxyState saved;
      try {
        saved = SystemProxyState.fromJson(
          jsonDecode(backupFile.readAsStringSync()) as Map<String, dynamic>,
        );
      } catch (_) {
        // 备份损坏但代理仍指向死端口：宁可关掉代理恢复上网，
        // 也不能静默留残留（原设置已不可考，明示走 forceRestore）。
        saved = const SystemProxyState(enable: 0);
      }
      await _apply(saved);
      backupFile.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 接管系统代理。已接管时重复调用不覆盖原始备份。
  Future<void> enable() async {
    if (!supported) return;
    if (_active) return;
    await restoreStale();
    final current = await _read();
    _original = current;
    // 先落盘备份再改注册表：中途崩溃也能恢复。
    backupFile.parent.createSync(recursive: true);
    backupFile.writeAsStringSync(jsonEncode(current.toJson()));
    // 保留用户原 ProxyOverride 并补本地地址直连，避免回环。
    final override = buildProxyOverride(current.override);
    try {
      await _writeValue('ProxyServer', 'REG_SZ', proxyServer);
      await _writeValue('ProxyOverride', 'REG_SZ', override);
      // 固定代理与 PAC 并存语义含糊：接管期删 PAC（已备份，恢复写回）。
      await _deleteValue('AutoConfigURL');
      await _writeValue('ProxyEnable', 'REG_DWORD', '1');
    } catch (e) {
      // 事务化：任一步失败立即回滚原设置，不留半接管残留。
      try {
        await _apply(current);
      } catch (_) {}
      _original = null;
      if (backupFile.existsSync()) backupFile.deleteSync();
      rethrow;
    }
    _active = true;
    await _notify();
  }

  Future<void> _apply(SystemProxyState s) async {
    if (s.server == null) {
      await _deleteValue('ProxyServer');
    } else {
      await _writeValue('ProxyServer', 'REG_SZ', s.server!);
    }
    if (s.override == null) {
      await _deleteValue('ProxyOverride');
    } else {
      await _writeValue('ProxyOverride', 'REG_SZ', s.override!);
    }
    if (s.autoConfigUrl == null) {
      await _deleteValue('AutoConfigURL');
    } else {
      await _writeValue('AutoConfigURL', 'REG_SZ', s.autoConfigUrl!);
    }
    await _writeValue('ProxyEnable', 'REG_DWORD', '${s.enable ?? 0}');
    await _notify();
  }

  /// PAC 模式接管：写 AutoConfigURL 并关固定代理，备份/恢复同 enable()。
  Future<void> enablePac(String pacUrl) async {
    if (!supported) return;
    if (_active) return;
    await restoreStale();
    final current = await _read();
    _original = current;
    backupFile.parent.createSync(recursive: true);
    backupFile.writeAsStringSync(jsonEncode(current.toJson()));
    try {
      await _writeValue('AutoConfigURL', 'REG_SZ', pacUrl);
      await _writeValue('ProxyEnable', 'REG_DWORD', '0');
    } catch (e) {
      try {
        await _apply(current);
      } catch (_) {}
      _original = null;
      if (backupFile.existsSync()) backupFile.deleteSync();
      rethrow;
    }
    _active = true;
    await _notify();
  }

  /// 已接管时复核注册表仍指向我们；被外部程序/系统清掉则补写
  /// （不覆盖原始备份）。窗口从托盘恢复时调用，防「探活通但
  /// 浏览器直连」——本地代理活着、系统代理没了的假失效。
  Future<void> verifyAndRepair() async {
    if (!supported || !_active) return;
    try {
      final current = await _read();
      if (_isOurs(current)) return;
      // 原始备份保持不变，只补写接管值。
      if (isOurPacUrl(current.autoConfigUrl)) return;
      final override = buildProxyOverride(current.override);
      await _writeValue('ProxyServer', 'REG_SZ', proxyServer);
      await _writeValue('ProxyOverride', 'REG_SZ', override);
      await _writeValue('ProxyEnable', 'REG_DWORD', '1');
      await _notify();
    } catch (_) {}
  }

  /// 恢复用户原设置（v1.0.2 无条件保障）：
  /// 已接管、或未接管但备份还在（半接管/状态不一致）都恢复；
  /// 无备份且未接管才无操作，不乱动用户代理。
  /// 恢复失败抛错且保留备份，供界面明示+重试，绝不静默吞。
  Future<bool> restore() async {
    if (!supported) return false;
    if (!_active && _original == null && !backupFile.existsSync()) {
      return false;
    }
    SystemProxyState original;
    if (_original != null) {
      original = _original!;
    } else {
      try {
        original = SystemProxyState.fromJson(
          jsonDecode(backupFile.readAsStringSync()) as Map<String, dynamic>,
        );
      } catch (_) {
        // 备份损坏：当前若仍指向本机死端口则关代理保上网。
        final current = await _read();
        if (!_isOurs(current)) {
          if (backupFile.existsSync()) backupFile.deleteSync();
          return false;
        }
        original = const SystemProxyState(enable: 0);
      }
    }
    await _apply(original); // 失败抛错，备份保留
    _active = false;
    _original = null;
    if (backupFile.existsSync()) backupFile.deleteSync();
    return true;
  }

  /// 设置页「一键恢复系统代理」：无论当前状态，
  /// 有备份按备份恢复；无备份但指向本机端口则关闭代理。
  /// 返回给用户看的结果说明；失败抛错明示。
  Future<String> forceRestore() async {
    if (!supported) return '当前平台无需恢复系统代理';
    if (_active || _original != null || backupFile.existsSync()) {
      await restore();
      return '已恢复接管前的系统代理设置';
    }
    final current = await _read();
    if (_isOurs(current)) {
      await _apply(const SystemProxyState(enable: 0));
      return '已关闭指向本机端口的残留系统代理';
    }
    return '系统代理未被 cnm13 接管，无需恢复';
  }
}

/// PAC 本地托管（v0.4.0）：Windows AutoConfigURL 指向
/// http://127.0.0.1:<port>/proxy.pac，脚本内容由核心层 generatePacScript 生成。
class PacServer {
  HttpServer? _server;
  int? get port => _server?.port;
  String? get url =>
      _server == null ? null : 'http://127.0.0.1:${_server!.port}/proxy.pac';

  Future<String> start(String script) async {
    await stop();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen((req) {
      req.response
        ..headers.contentType =
            ContentType('application', 'x-ns-proxy-autoconfig')
        ..write(script)
        ..close();
    });
    return url!;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}

/// Windows 开机自启（HKCU Run 键，v0.4.0 对照 v2rayN）。
/// 纯 reg 命令实现，不引插件；非 Windows 返回 false 不假装。
class WindowsAutoStart {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _valueName = 'cnm13';

  static bool get supported => Platform.isWindows;

  static Future<bool> setEnabled(bool enabled) async {
    if (!supported) return false;
    final ProcessResult r;
    if (enabled) {
      final exe = Platform.resolvedExecutable;
      r = await Process.run('reg', [
        'add',
        _runKey,
        '/v',
        _valueName,
        '/t',
        'REG_SZ',
        '/d',
        '"$exe"',
        '/f',
      ]).timeout(const Duration(seconds: 10));
    } else {
      r = await Process.run('reg', [
        'delete',
        _runKey,
        '/v',
        _valueName,
        '/f',
      ]).timeout(const Duration(seconds: 10));
      // 值不存在时 delete 返回非 0，关闭场景不算失败。
      return true;
    }
    return r.exitCode == 0;
  }
}
