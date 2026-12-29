/**
 * cnm13 鸿蒙入口 Ability（骨架，未构建验证）。
 *
 * 职责：加载主页面；把系统深色状态写入 AppStorage('systemDark')，
 * 供 Index 页「跟随系统」主题读取（启动时读一次 + 配置变化时更新）。
 * VPN 扩展是独立的 VpnExtensionAbility（ets/vpnextension/），
 * 需华为开发者账号 VPN 权限审核，见 harmony/README.md。
 */
import {
  AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want,
} from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const TAG: string = 'cnm13';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, 'EntryAbility onCreate');
    this.publishSystemDark();
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onDestroy');
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    // 系统切换深色/亮色时同步给 UI 的「跟随系统」主题。
    AppStorage.setOrCreate<boolean>('systemDark',
      newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(0x0000, TAG, 'loadContent succeeded');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onBackground');
  }

  private publishSystemDark(): void {
    try {
      const config: Configuration =
        this.context.resourceManager.getConfigurationSync();
      AppStorage.setOrCreate<boolean>('systemDark',
        config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (e) {
      // 读不到系统配置时按亮色处理（默认主题本就是亮色）。
      AppStorage.setOrCreate<boolean>('systemDark', false);
    }
  }
}
