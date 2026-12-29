/**
 * cnm13 鸿蒙 VPN 扩展 Ability 骨架（VPN Kit / NetworkKit）。
 *
 * 在 module.json5 的 extensionAbilities 里以 type: "vpn" 声明，
 * 系统在用户授权后拉起本扩展进程建 TUN。职责边界：
 * - 本类只做系统侧的事：生命周期、建 TUN 拿 fd、protect 防回环；
 * - sing-box 核心启停经 core/VpnCore.ets 边界接入，现状未接入。
 *
 * 硬约束（提前说清）：
 * - VPN 权限资格需华为开发者账号实名 + 资质审核，未获批前
 *   本扩展无法被系统拉起、应用无法上架/分发；
 * - sing-box 鸿蒙 .so 未构建，fd 拿到也无核心可交。
 * 所以 setupTun 现在明确抛错，不建半截隧道、不吞流量。
 *
 * 状态：未经 DevEco Studio 编译、未真机验证。VpnExtensionAbility /
 * vpnExtension 的符号名与 VpnConfig 字段按 HarmonyOS NEXT
 * NetworkKit 文档写，接手时以 DevEco SDK 声明逐项核对。
 */
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { VpnExtensionAbility, vpnExtension } from '@kit.NetworkKit';

const TAG: string = 'cnm13-vpn';

/** TUN 虚拟地址，与 ConfigGen tun inbound / 四端一致勿单改。 */
const TUN_ADDRESS: string = '172.19.0.1';
const TUN_PREFIX_LENGTH: number = 30;

export default class Cnm13VpnExtensionAbility extends VpnExtensionAbility {
  private connection: vpnExtension.VpnConnection | undefined = undefined;

  onCreate(want: Want): void {
    hilog.info(0x0000, TAG, 'VpnExtensionAbility onCreate');
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, 'VpnExtensionAbility onDestroy');
    const connection: vpnExtension.VpnConnection | undefined = this.connection;
    this.connection = undefined;
    if (connection !== undefined) {
      // 销毁 TUN 连接；失败只记日志，扩展进程即将退出。
      connection.destroy().catch((err: Error) => {
        hilog.error(0x0000, TAG, 'vpn destroy failed: %{public}s', err.message);
      });
    }
  }

  /**
   * 建 TUN 并返回 fd 交给 sing-box 核心（第二期）。
   * 骨架阶段明确抛错：VPN 权限未获批 + 核心 .so 未构建，
   * 现在调用只会得到这个错误，UI 如实展示。
   *
   * 接核心时的目标实现（字段以 SDK 声明为准核对）：
   *   this.connection = vpnExtension.createVpnConnection(this.context);
   *   const fd: number = await this.connection.setUp({
   *     addresses: [{ address: { address: TUN_ADDRESS, family: 1 },
   *                   prefixLength: TUN_PREFIX_LENGTH }],
   *     mtu: 9000,
   *     dnsAddresses: [TUN_ADDRESS],
   *     routes: [{ destination: { address: '0.0.0.0', family: 1 },
   *                prefixLength: 0 }],
   *   });
   *   // fd 交核心；核心出站 socket 经 connection.protect(fd) 防回环。
   */
  async setupTun(): Promise<number> {
    throw new Error(
      'VPN 扩展尚未接入：缺华为开发者账号 VPN 权限审核与 sing-box 鸿蒙核心');
  }
}
