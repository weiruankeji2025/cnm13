/**
 * cnm13 鸿蒙端主界面骨架（第一期，未构建验证）。
 *
 * 视觉与交互对齐 Flutter 版：默认亮色、可切换亮/深/跟随系统，
 * logo 红色旋形 C+13（图片资产待放入 resources/base/media，
 * 见 harmony/README.md TODO，此处暂用红色圆形占位并标注）。
 *
 * 注意：连接按钮目前只切换 UI 状态，**不建立真实 VPN 连接**；
 * VPN Kit + sing-box .so 接入在第二期（需华为开发者账号与
 * VPN 权限审核，见 harmony/README.md）。
 */
import {
  NodeConfig, ProtocolType, ProxyMode, ThemeMode,
  ConnectionState, latencyLevel, LatencyLevel,
} from '../core/NodeModel';

/** 主题色板（亮/深两套，accent 为 logo 红）。 */
interface Palette {
  background: string;
  card: string;
  textPrimary: string;
  textSecondary: string;
  accent: string;
  border: string;
}

const LIGHT: Palette = {
  background: '#F6F7F9',
  card: '#FFFFFF',
  textPrimary: '#1A1D21',
  textSecondary: '#6B7280',
  accent: '#D92323',
  border: '#E5E7EB',
};

const DARK: Palette = {
  background: '#121418',
  card: '#1C1F24',
  textPrimary: '#F3F4F6',
  textSecondary: '#9CA3AF',
  accent: '#E5484D',
  border: '#2A2E35',
};

/** 示例节点（仅骨架演示，非真实节点、无内置订阅）。 */
function sampleNodes(): NodeConfig[] {
  const nodes: NodeConfig[] = [
    {
      id: 'sample-0001', name: '示例节点 · 香港 01',
      protocol: ProtocolType.VLESS, server: 'example.com', port: 443,
      latencyMs: 86,
    },
    {
      id: 'sample-0002', name: '示例节点 · 日本 01',
      protocol: ProtocolType.Hysteria2, server: 'example.com', port: 443,
      latencyMs: 212,
    },
    {
      id: 'sample-0003', name: '示例节点 · 美国 01',
      protocol: ProtocolType.Shadowsocks, server: 'example.com', port: 8388,
      latencyMs: -1,
    },
  ];
  return nodes;
}

@Entry
@Component
struct Index {
  // 主题：默认亮色（方案 §7）。TODO(二期): 持久化到 preferences，
  // System 模式读系统深色状态（ConfigurationConstant.ColorMode）。
  @State themeMode: ThemeMode = ThemeMode.Light;
  @State systemDark: boolean = false;

  @State connectionState: ConnectionState = ConnectionState.Disconnected;
  @State proxyMode: ProxyMode = ProxyMode.BypassCN;
  @State nodes: NodeConfig[] = sampleNodes();
  @State selectedNodeId: string = 'sample-0001';

  // 流量占位（接核心后由统计接口刷新）。
  @State upSpeedText: string = '0 B/s';
  @State downSpeedText: string = '0 B/s';

  palette(): Palette {
    if (this.themeMode === ThemeMode.Dark) {
      return DARK;
    }
    if (this.themeMode === ThemeMode.System && this.systemDark) {
      return DARK;
    }
    return LIGHT;
  }

  modeLabel(mode: ProxyMode): string {
    switch (mode) {
      case ProxyMode.Global: return '全局';
      case ProxyMode.BypassCN: return '绕过大陆';
      case ProxyMode.Rule: return '规则';
      case ProxyMode.Direct: return '直连';
      default: return '';
    }
  }

  themeLabel(mode: ThemeMode): string {
    switch (mode) {
      case ThemeMode.Light: return '亮色';
      case ThemeMode.Dark: return '深色';
      case ThemeMode.System: return '跟随系统';
      default: return '';
    }
  }

  latencyText(node: NodeConfig): string {
    if (node.latencyMs === -1) {
      return '未测速';
    }
    if (node.latencyMs < 0) {
      return '超时';
    }
    return node.latencyMs.toString() + ' ms';
  }

  latencyColor(node: NodeConfig): string {
    const level: LatencyLevel = latencyLevel(node.latencyMs);
    if (level === LatencyLevel.Good) {
      return '#16A34A';
    }
    if (level === LatencyLevel.Fair) {
      return '#D97706';
    }
    if (level === LatencyLevel.Bad) {
      return '#DC2626';
    }
    return this.palette().textSecondary;
  }

  toggleConnection(): void {
    // TODO(二期): 调 VPN Kit 申请授权 → 启动 sing-box 核心 →
    // 状态回填。此处仅 UI 状态翻转，不产生真实流量接管。
    if (this.connectionState === ConnectionState.Connected) {
      this.connectionState = ConnectionState.Disconnected;
    } else {
      this.connectionState = ConnectionState.Connected;
    }
  }

  @Builder
  ModeChip(mode: ProxyMode) {
    Text(this.modeLabel(mode))
      .fontSize(14)
      .fontColor(this.proxyMode === mode ? '#FFFFFF' : this.palette().textPrimary)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .backgroundColor(this.proxyMode === mode ? this.palette().accent : this.palette().card)
      .border({ width: 1, color: this.palette().border })
      .borderRadius(16)
      .onClick(() => {
        this.proxyMode = mode;
      })
  }

  @Builder
  ThemeChip(mode: ThemeMode) {
    Text(this.themeLabel(mode))
      .fontSize(13)
      .fontColor(this.themeMode === mode ? '#FFFFFF' : this.palette().textPrimary)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(this.themeMode === mode ? this.palette().accent : this.palette().card)
      .border({ width: 1, color: this.palette().border })
      .borderRadius(14)
      .onClick(() => {
        this.themeMode = mode;
      })
  }

  @Builder
  NodeRow(node: NodeConfig) {
    Row() {
      Column() {
        Text(node.name)
          .fontSize(15)
          .fontColor(this.palette().textPrimary)
        Text(node.protocol + ' · ' + node.server + ':' + node.port.toString())
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.latencyText(node))
        .fontSize(13)
        .fontColor(this.latencyColor(node))

      if (this.selectedNodeId === node.id) {
        Text('已选')
          .fontSize(12)
          .fontColor(this.palette().accent)
          .margin({ left: 10 })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.palette().card)
    .border({ width: 1, color: this.palette().border })
    .borderRadius(12)
    .onClick(() => {
      this.selectedNodeId = node.id;
    })
  }

  build() {
    Column() {
      // ---- 顶栏：logo + 名称 + 主题切换入口 ----
      Row() {
        // TODO: 换真 logo（红色旋形 C+13，cnm13-plan/logo/
        // cnm13-logo-transparent.png 放入 media 后用 Image($r(...))）。
        Text('C13')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .textAlign(TextAlign.Center)
          .width(40)
          .height(40)
          .backgroundColor(this.palette().accent)
          .borderRadius(20)
        Text('cnm13')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .margin({ left: 10 })
          .layoutWeight(1)
        Text('威软科技')
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 8 })

      // ---- 主题切换：亮色 / 深色 / 跟随系统 ----
      Row({ space: 8 }) {
        this.ThemeChip(ThemeMode.Light)
        this.ThemeChip(ThemeMode.Dark)
        this.ThemeChip(ThemeMode.System)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 12 })

      // ---- 连接状态卡 ----
      Column() {
        Text(this.connectionState === ConnectionState.Connected ? '已连接' : '未连接')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
        Text('↑ ' + this.upSpeedText + '   ↓ ' + this.downSpeedText)
          .fontSize(13)
          .fontColor(this.palette().textSecondary)
          .margin({ top: 6 })
        Button(this.connectionState === ConnectionState.Connected ? '断开' : '连接')
          .width(180)
          .height(48)
          .fontSize(17)
          .backgroundColor(this.palette().accent)
          .borderRadius(24)
          .margin({ top: 16 })
          .onClick(() => {
            this.toggleConnection();
          })
        Text('骨架演示：连接按钮仅切换界面状态，未接 VPN 核心')
          .fontSize(11)
          .fontColor(this.palette().textSecondary)
          .margin({ top: 10 })
      }
      .width('100%')
      .padding(20)
      .backgroundColor(this.palette().card)
      .border({ width: 1, color: this.palette().border })
      .borderRadius(16)

      // ---- 四模式 ----
      Row({ space: 8 }) {
        this.ModeChip(ProxyMode.Global)
        this.ModeChip(ProxyMode.BypassCN)
        this.ModeChip(ProxyMode.Rule)
        this.ModeChip(ProxyMode.Direct)
      }
      .width('100%')
      .padding({ top: 16, bottom: 12 })

      // ---- 节点列表（示例） ----
      Row() {
        Text('节点')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Text('导入订阅')
          .fontSize(13)
          .fontColor(this.palette().accent)
          .onClick(() => {
            // TODO(二期): 订阅导入页（粘贴/扫码/文件/cnm13://）。
          })
      }
      .width('100%')
      .padding({ bottom: 10 })

      List({ space: 10 }) {
        ForEach(this.nodes, (node: NodeConfig) => {
          ListItem() {
            this.NodeRow(node)
          }
        }, (node: NodeConfig) => node.id)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .backgroundColor(this.palette().background)
  }
}
