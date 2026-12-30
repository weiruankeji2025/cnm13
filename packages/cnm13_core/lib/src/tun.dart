import 'app_state.dart';

/// TUN 模式决策（纯逻辑，可单测）。
///
/// 借鉴成熟客户端做法：
/// - sing-box 官方：TUN inbound + auto_route（默认路由进 TUN）+
///   strict_route（Windows 加防火墙规则防 DNS 泄漏）+
///   route.auto_detect_interface 防流量回环（config_gen 已带）；
/// - v2rayN/Hiddify：TUN 与系统代理互斥（TUN 已接管全部流量，
///   再设系统代理会让流量绕两圈/回环），开 TUN 需管理员权限，
///   非管理员时明确提示并以管理员身份重启，而不是带病启动核心
///   再让用户面对一堆路由报错。
class TunPlan {
  const TunPlan({
    required this.tunEnabled,
    required this.effectiveSystemProxyMode,
    required this.needsElevation,
    this.blockingError,
  });

  final bool tunEnabled;

  /// 实际生效的系统代理模式：TUN 开时强制 off（互斥），
  /// 用户原设置保留不改，关 TUN 后自动恢复原模式。
  final SystemProxyMode effectiveSystemProxyMode;

  /// Windows 开 TUN 且当前非管理员：需提权重启后才能连接。
  final bool needsElevation;

  /// 非空表示此组合不允许连接，文案可直接展示给用户。
  final String? blockingError;
}

/// 解析 TUN 决策。[isElevated] 仅 Windows 有意义；
/// 移动端走系统 VPN 框架（VpnService/NetworkExtension），
/// TUN 恒开且不需要管理员，[tunEnabled] 入参被忽略。
TunPlan resolveTunPlan({
  required bool tunEnabled,
  required SystemProxyMode systemProxyMode,
  required bool isWindows,
  required bool isMobile,
  required bool isElevated,
  required bool coreIsXray,
}) {
  final tun = isMobile ? true : tunEnabled;
  if (tun && coreIsXray) {
    return TunPlan(
      tunEnabled: tun,
      effectiveSystemProxyMode: SystemProxyMode.off,
      needsElevation: false,
      blockingError: 'Xray 核心暂不支持 TUN 模式，请关 TUN 或切换回 sing-box 核心。',
    );
  }
  return TunPlan(
    tunEnabled: tun,
    // 互斥：TUN 接管全部流量时不再设系统代理。
    effectiveSystemProxyMode:
        tun ? SystemProxyMode.off : systemProxyMode,
    needsElevation: tun && isWindows && !isElevated,
  );
}

/// 非管理员开 TUN 时给用户的明确提示（界面弹窗与连接报错共用）。
const tunElevationPrompt =
    'TUN 模式需要管理员权限（创建虚拟网卡、改系统路由）。\n'
    '确认后 cnm13 会关闭并以管理员身份重新打开，'
    'Windows 会弹出 UAC 授权框，点「是」即可；'
    '取消授权则以普通权限重新打开，TUN 不会生效。';
