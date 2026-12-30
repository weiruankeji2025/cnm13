/**
 * cnm13 鸿蒙端主界面（骨架，未经 DevEco Studio 编译验证）。
 *
 * 视觉与交互对齐 Flutter 版：四主题可切换（A 现代极简/B 深色专业/
 * C 玻璃拟态/D 圆润活泼 + 跟随系统），logo 为 cnm13 专有红色 C 形标志
 * （图标已放入 resources/base/media/app_icon.png，界面内图片资产待接入，
 * 见 harmony/README.md TODO，此处暂用红色圆形占位并标注）。
 *
 * 已补齐的真实逻辑：节点列表（空状态无假节点）、导入订阅
 * （订阅 URL 拉取 / 节点链接 / base64 / Clash / sing-box JSON，
 * 见 core/Subscription.ets）、四模式切换、主题切换、本地持久化
 * （core/Store.ets）。
 *
 * 连接按钮走 core/VpnCore.ets 真实边界：核心未接入时明确报错、
 * 状态保持未连接，**不切换假状态**。VPN Kit + sing-box .so
 * 接入需华为开发者账号与 VPN 权限审核，见 harmony/README.md。
 */
import { common } from '@kit.AbilityKit';
import {
  AppSettings, NodeConfig, ProxyMode, ThemeMode,
  ConnectionState, latencyLevel, LatencyLevel,
} from '../core/NodeModel';
import {
  ImportKind, SUPPORTED_IMPORT_FORMATS, classifyImportInput,
  parseSubscription,
} from '../core/Subscription';
import { fetchSubscription } from '../core/SubscriptionFetch';
import { PersistedState, loadPersistedState, savePersistedState } from '../core/Store';
import { buildTunnelConfig, startTunnel, stopTunnel } from '../core/VpnCore';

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

@Entry
@Component
struct Index {
  // 主题：默认亮色；跟随系统读 EntryAbility 写入的 systemDark。
  @State themeMode: ThemeMode = ThemeMode.Light;
  @StorageProp('systemDark') systemDark: boolean = false;

  @State connectionState: ConnectionState = ConnectionState.Disconnected;
  @State proxyMode: ProxyMode = ProxyMode.BypassCN;
  @State nodes: NodeConfig[] = [];
  @State selectedNodeId: string = '';
  @State subscriptionUrl: string = '';

  @State showImport: boolean = false;
  @State importText: string = '';
  @State busy: boolean = false;
  @State noticeText: string = '';

  // 持久化未读完前不写回，避免默认值覆盖已存数据。
  private loaded: boolean = false;

  aboutToAppear(): void {
    this.loadPersisted();
  }

  private context(): common.UIAbilityContext {
    // TODO(DevEco 核): 新 API 建议 getUIContext().getHostContext()，
    // 以 SDK 声明为准二选一。
    return getContext(this) as common.UIAbilityContext;
  }

  private async loadPersisted(): Promise<void> {
    const state: PersistedState = await loadPersistedState(this.context());
    this.themeMode = state.settings.themeMode;
    this.proxyMode = state.settings.proxyMode;
    this.nodes = state.nodes;
    this.subscriptionUrl = state.subscriptionUrl;
    const savedId: string = state.settings.selectedNodeId ?? '';
    const exists: boolean = this.nodes.some(
      (node: NodeConfig) => node.id === savedId);
    this.selectedNodeId = exists ? savedId
      : (this.nodes.length > 0 ? this.nodes[0].id : '');
    this.loaded = true;
  }

  private persist(): void {
    if (!this.loaded) {
      return;
    }
    const settings: AppSettings = {
      themeMode: this.themeMode,
      proxyMode: this.proxyMode,
      selectedNodeId: this.selectedNodeId,
      tunEnabled: true,
      systemProxyEnabled: false,
      autoReconnect: true,
      language: 'zh-CN',
    };
    const state: PersistedState = {
      settings: settings,
      nodes: this.nodes,
      subscriptionUrl: this.subscriptionUrl,
    };
    savePersistedState(this.context(), state).catch((err: Error) => {
      this.noticeText = '保存失败：' + err.message;
    });
  }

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

  private selectedNode(): NodeConfig | undefined {
    for (const node of this.nodes) {
      if (node.id === this.selectedNodeId) {
        return node;
      }
    }
    return undefined;
  }

  /** 连接/断开：走 VpnCore 真实边界，失败如实报错不假装。 */
  private async toggleConnection(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.connectionState === ConnectionState.Connected) {
      await stopTunnel();
      this.connectionState = ConnectionState.Disconnected;
      this.noticeText = '已断开';
      return;
    }
    const node: NodeConfig | undefined = this.selectedNode();
    if (node === undefined) {
      this.noticeText = '还没有可连接的节点，请先导入订阅或添加节点。';
      this.showImport = true;
      return;
    }
    this.busy = true;
    this.connectionState = ConnectionState.Connecting;
    try {
      const configJson: string =
        buildTunnelConfig(this.nodes, node.id, this.proxyMode);
      await startTunnel(configJson, node.name);
      this.connectionState = ConnectionState.Connected;
      this.noticeText = '已连接：' + node.name;
    } catch (e) {
      this.connectionState = ConnectionState.Disconnected;
      this.noticeText = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  /** 合并导入的节点（按协议/地址/端口/名称去重），返回新增数。 */
  private mergeNodes(imported: NodeConfig[]): number {
    const seen: Set<string> = new Set<string>();
    for (const node of this.nodes) {
      seen.add(node.protocol + '|' + node.server + '|' +
        node.port.toString() + '|' + node.name);
    }
    let added: number = 0;
    const merged: NodeConfig[] = this.nodes.slice();
    for (const node of imported) {
      const key: string = node.protocol + '|' + node.server + '|' +
        node.port.toString() + '|' + node.name;
      if (!seen.has(key)) {
        seen.add(key);
        merged.push(node);
        added += 1;
      }
    }
    this.nodes = merged;
    if (this.selectedNodeId.length === 0 && merged.length > 0) {
      this.selectedNodeId = merged[0].id;
    }
    return added;
  }

  /** 导入：订阅 URL 先拉取再解析，其余文本直接解析。 */
  private async doImport(): Promise<void> {
    if (this.busy) {
      return;
    }
    const input: string = this.importText.trim();
    const kind: ImportKind = classifyImportInput(input);
    if (kind === ImportKind.Unknown) {
      this.noticeText = '没识别出可导入的内容。' + SUPPORTED_IMPORT_FORMATS;
      return;
    }
    this.busy = true;
    try {
      let imported: NodeConfig[] = [];
      if (kind === ImportKind.SubscriptionUrl) {
        this.noticeText = '正在拉取订阅…';
        const fetched = await fetchSubscription(input);
        imported = parseSubscription(fetched.body,
          'sub-' + Date.now().toString());
        if (imported.length > 0) {
          this.subscriptionUrl = input;
        }
      } else {
        imported = parseSubscription(input);
      }
      if (imported.length === 0) {
        this.noticeText = '没解析到节点，请确认内容有效。' +
          SUPPORTED_IMPORT_FORMATS;
        return;
      }
      const added: number = this.mergeNodes(imported);
      this.noticeText = added > 0
        ? '导入完成：新增 ' + added.toString() + ' 个节点，共 ' +
          this.nodes.length.toString() + ' 个'
        : '没有新增节点（解析到 ' + imported.length.toString() +
          ' 个，可能已导入过）';
      this.importText = '';
      this.showImport = false;
      this.persist();
    } catch (e) {
      this.noticeText = '导入失败：' + (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  /** 刷新已保存的订阅地址（合并去重，不删手动节点）。 */
  private async refreshSubscription(): Promise<void> {
    if (this.busy || this.subscriptionUrl.length === 0) {
      return;
    }
    this.importText = this.subscriptionUrl;
    await this.doImport();
  }

  private deleteNode(node: NodeConfig): void {
    this.nodes = this.nodes.filter(
      (item: NodeConfig) => item.id !== node.id);
    if (this.selectedNodeId === node.id) {
      this.selectedNodeId =
        this.nodes.length > 0 ? this.nodes[0].id : '';
    }
    this.noticeText = '已删除节点：' + node.name;
    this.persist();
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
        this.persist();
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
        this.persist();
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

      Text('删除')
        .fontSize(12)
        .fontColor(this.palette().textSecondary)
        .margin({ left: 12 })
        .onClick(() => {
          // TODO(DevEco 核): 确认子组件点击不冒泡触发整行选中。
          this.deleteNode(node);
        })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.palette().card)
    .border({ width: 1, color: this.palette().border })
    .borderRadius(12)
    .onClick(() => {
      this.selectedNodeId = node.id;
      this.persist();
    })
  }

  @Builder
  ImportPanel() {
    Column() {
      Text('导入订阅 / 节点')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
        .width('100%')
      Text(SUPPORTED_IMPORT_FORMATS)
        .fontSize(12)
        .fontColor(this.palette().textSecondary)
        .width('100%')
        .margin({ top: 6, bottom: 10 })
      TextArea({
        placeholder: '粘贴订阅链接或节点链接（可多行）',
        text: this.importText,
      })
        .height(110)
        .fontSize(13)
        .backgroundColor(this.palette().background)
        .borderRadius(10)
        .onChange((value: string) => {
          this.importText = value;
        })
      Row({ space: 10 }) {
        Button(this.busy ? '处理中…' : '导入')
          .layoutWeight(1)
          .height(42)
          .fontSize(15)
          .backgroundColor(this.palette().accent)
          .borderRadius(21)
          .enabled(!this.busy)
          .onClick(() => {
            this.doImport();
          })
        Button('取消')
          .width(90)
          .height(42)
          .fontSize(15)
          .fontColor(this.palette().textPrimary)
          .backgroundColor(this.palette().background)
          .borderRadius(21)
          .onClick(() => {
            this.showImport = false;
          })
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.palette().card)
    .border({ width: 1, color: this.palette().border })
    .borderRadius(16)
    .margin({ bottom: 12 })
  }

  build() {
    Column() {
      // ---- 顶栏：logo + 名称 ----
      Row() {
        // TODO: 换真 logo（红色 C 形标志已在 media/app_icon.png，接入后用 Image($r(...)) 替换占位）。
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
        Text(this.connectionState === ConnectionState.Connected ? '已连接'
          : this.connectionState === ConnectionState.Connecting ? '连接中…'
          : '未连接')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
        if (this.selectedNode() !== undefined) {
          Text('当前节点：' + this.selectedNode()?.name)
            .fontSize(13)
            .fontColor(this.palette().textSecondary)
            .margin({ top: 6 })
        }
        Button(this.connectionState === ConnectionState.Connected ? '断开' : '连接')
          .width(180)
          .height(48)
          .fontSize(17)
          .backgroundColor(this.palette().accent)
          .borderRadius(24)
          .enabled(!this.busy)
          .margin({ top: 16 })
          .onClick(() => {
            this.toggleConnection();
          })
        if (this.noticeText.length > 0) {
          Text(this.noticeText)
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .textAlign(TextAlign.Center)
            .margin({ top: 10 })
        }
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

      // ---- 导入面板 ----
      if (this.showImport) {
        this.ImportPanel()
      }

      // ---- 节点列表 ----
      Row() {
        Text('节点（' + this.nodes.length.toString() + '）')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        if (this.subscriptionUrl.length > 0) {
          Text('更新订阅')
            .fontSize(13)
            .fontColor(this.palette().accent)
            .margin({ right: 14 })
            .onClick(() => {
              this.refreshSubscription();
            })
        }
        Text('导入订阅')
          .fontSize(13)
          .fontColor(this.palette().accent)
          .onClick(() => {
            this.showImport = !this.showImport;
          })
      }
      .width('100%')
      .padding({ bottom: 10 })

      if (this.nodes.length === 0) {
        Column() {
          Text('还没有节点')
            .fontSize(15)
            .fontColor(this.palette().textPrimary)
          Text('点「导入订阅」粘贴订阅链接或节点链接开始')
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .margin({ top: 6 })
        }
        .width('100%')
        .padding(24)
        .backgroundColor(this.palette().card)
        .border({ width: 1, color: this.palette().border })
        .borderRadius(12)
      } else {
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
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .backgroundColor(this.palette().background)
  }
}
