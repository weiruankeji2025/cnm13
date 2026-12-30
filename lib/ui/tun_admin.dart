import 'dart:io';

/// Windows 管理员提权（TUN 模式用）。
///
/// 借鉴 v2rayN/Hiddify：开 TUN 前先查当前进程是否管理员，
/// 不是就明确提示并以管理员身份重启，不带病启动核心。
///
/// 重启难点：单实例互斥体在旧进程退出前一直占用，提权新实例
/// 若立即启动会被当成第二进程只唤醒旧窗口然后退出。所以用
/// 一个延迟 helper：旧进程先退出（调用方负责断开连接/恢复
/// 系统代理后 exit），helper 等 2 秒互斥体释放后再
/// Start-Process -Verb RunAs 拉起提权实例；用户取消 UAC 时
/// helper 回退以普通权限拉起，应用不会凭空消失。
abstract final class TunAdmin {
  static bool? _cachedElevated;

  /// 当前进程是否管理员。非 Windows 返回 true（不拦）。
  /// 用 WindowsPrincipal 查内置管理员角色，不靠试写系统目录猜。
  static Future<bool> isElevated() async {
    if (!Platform.isWindows) return true;
    if (_cachedElevated != null) return _cachedElevated!;
    try {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'$p=[Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent();'
            r'if($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){"yes"}else{"no"}',
      ]).timeout(const Duration(seconds: 10));
      _cachedElevated = (r.stdout as String).trim() == 'yes';
    } catch (_) {
      // 查不到就按非管理员处理：宁可多提示一次提权，
      // 也不要非管理员硬启 TUN 留残留路由。
      _cachedElevated = false;
    }
    return _cachedElevated!;
  }

  /// 生成延迟提权重启的 PowerShell 脚本文本（纯函数，可单测）。
  /// [exePath] 里的单引号按 PowerShell 规则双写转义。
  static String elevationHelperScript(String exePath) {
    final q = exePath.replaceAll("'", "''");
    return "Start-Sleep -Seconds 2; "
        "try { Start-Process -FilePath '$q' -Verb RunAs } "
        "catch { Start-Process -FilePath '$q' }";
  }

  /// 启动延迟提权 helper（分离进程）。调用方随后应立即退出
  /// 当前进程，让单实例互斥体释放。启动失败抛错，调用方不要退出。
  static Future<void> relaunchElevated() async {
    final exe = Platform.resolvedExecutable;
    await Process.start(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        elevationHelperScript(exe),
      ],
      mode: ProcessStartMode.detached,
    );
  }
}
