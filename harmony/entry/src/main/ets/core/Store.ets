/**
 * cnm13 鸿蒙端本地持久化（preferences）。
 *
 * 存三样：主题/模式/选中节点（AppSettings）、节点列表、订阅地址。
 * 节点含凭据，只存应用沙箱 preferences，不打日志、不外传。
 * 读取失败/无数据返回默认值与空列表（无示例假节点）。
 *
 * 状态：未经 DevEco Studio 编译、未真机验证。preferences API 形状
 * 按 HarmonyOS NEXT ArkData 文档写，接手时以 DevEco SDK 声明为准核。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { AppSettings, NodeConfig, defaultSettings } from './NodeModel';

const STORE_NAME: string = 'cnm13';
const KEY_SETTINGS: string = 'settings';
const KEY_NODES: string = 'nodes';
const KEY_SUBSCRIPTION_URL: string = 'subscriptionUrl';

/** 持久化快照：UI 启动时一次性读入，变更时整包写回。 */
export interface PersistedState {
  settings: AppSettings;
  nodes: NodeConfig[];
  subscriptionUrl: string;
}

async function openStore(context: common.UIAbilityContext):
  Promise<preferences.Preferences> {
  return preferences.getPreferences(context, { name: STORE_NAME });
}

/** 读入持久化状态；任何一步失败都回退默认值，不阻塞 UI 启动。 */
export async function loadPersistedState(
  context: common.UIAbilityContext): Promise<PersistedState> {
  const fallback: PersistedState = {
    settings: defaultSettings(),
    nodes: [],
    subscriptionUrl: '',
  };
  try {
    const store: preferences.Preferences = await openStore(context);
    const settingsText: string =
      await store.get(KEY_SETTINGS, '') as string;
    if (settingsText.length > 0) {
      fallback.settings = JSON.parse(settingsText) as AppSettings;
    }
    const nodesText: string = await store.get(KEY_NODES, '') as string;
    if (nodesText.length > 0) {
      fallback.nodes = JSON.parse(nodesText) as NodeConfig[];
    }
    fallback.subscriptionUrl =
      await store.get(KEY_SUBSCRIPTION_URL, '') as string;
  } catch (e) {
    // 首次启动/数据损坏都走这里：默认值 + 空节点，UI 提示导入。
  }
  return fallback;
}

/** 整包写回并 flush；失败抛错给 UI 提示，不静默丢数据。 */
export async function savePersistedState(
  context: common.UIAbilityContext, state: PersistedState): Promise<void> {
  const store: preferences.Preferences = await openStore(context);
  await store.put(KEY_SETTINGS, JSON.stringify(state.settings));
  await store.put(KEY_NODES, JSON.stringify(state.nodes));
  await store.put(KEY_SUBSCRIPTION_URL, state.subscriptionUrl);
  await store.flush();
}
