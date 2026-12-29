/**
 * cnm13 鸿蒙端核心桥：UI → sing-box 配置 → VPN 扩展。
 *
 * 现状（实话）：sing-box 鸿蒙 .so 未交叉编译、VPN 权限资格未申请
 * （需华为开发者账号实名 + VPN 权限审核，见 harmony/README.md），
 * 所以 startTunnel 明确抛错，UI 如实展示、状态保持未连接，
 * 不切换假状态、不吞流量。与 Dart 侧「未接入明确报错」口径一致。
 *
 * 接核心时要做的（第二期）：
 * 1. sing-box 交叉编译鸿蒙 .so（或 NAPI 封装 libbox），
 *    接口对齐安卓 Cnm13VpnService.kt 的 libbox 契约：
 *    setup / checkConfig / CommandServer / startOrReloadService /
 *    closeService，PlatformInterface 回调由鸿蒙侧实现。
 * 2. 经 VpnExtensionAbility（ets/vpnextension/）用 VPN Kit
 *    createVpnConnection().setUp() 建 TUN 拿 fd，交给核心；
 *    出站 socket 用 protect() 防回环（对应安卓 protect(fd)）。
 * 3. 流量统计走配置里已带的 Clash API（127.0.0.1:9090
 *    /connections），与安卓/桌面同一口径。
 * 4. 本文件 startTunnel/stopTunnel 换成真实实现，签名不变，
 *    UI 层不用改。
 *
 * 状态：未经 DevEco Studio 编译、未真机验证。
 */
import { NodeConfig, ProxyMode } from './NodeModel';
import { generateConfig } from './ConfigGen';

/** 核心未接入错误文案（UI 直接展示）。 */
export const CORE_NOT_READY_MESSAGE: string =
  '鸿蒙核心尚未接入：缺华为开发者账号与 VPN 权限审核、' +
  'sing-box 鸿蒙核心未构建，暂时无法连接。节点与订阅可正常导入管理。';

let running: boolean = false;

/**
 * 按当前节点/模式生成 sing-box 配置（TUN + Clash API）。
 * 与安卓 start(config, nodeName) 的 config 同口径；
 * 生成本身是真实逻辑，连接前 UI 先调它校验节点齐全。
 */
export function buildTunnelConfig(nodes: NodeConfig[],
  selectedNodeId: string, mode: ProxyMode): string {
  return generateConfig(nodes, selectedNodeId, mode, {
    mixedPort: 2080,
    tunEnabled: true,
    clashApiPort: 9090,
    logLevel: 'info',
  });
}

/**
 * 启动隧道。骨架阶段明确抛错（见文件头），不假装连通。
 * configJson/nodeName 参数先行定死签名，接核心时直接用。
 */
export async function startTunnel(configJson: string,
  nodeName: string): Promise<void> {
  if (configJson.length === 0 || nodeName.length === 0) {
    throw new Error('配置或节点为空，无法连接');
  }
  throw new Error(CORE_NOT_READY_MESSAGE);
}

/** 停止隧道。骨架阶段无运行中的核心，幂等成功。 */
export async function stopTunnel(): Promise<void> {
  running = false;
}

/** 核心是否运行中（骨架阶段恒为 false，接核心后由真实状态驱动）。 */
export function isTunnelRunning(): boolean {
  return running;
}
