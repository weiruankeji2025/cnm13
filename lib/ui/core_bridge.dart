/// UI 与核心逻辑之间的接口层（第一期占位）。
///
/// 核心逻辑在 `packages/cnm13_core/` 并行开发中，API 尚未定型，
/// 因此 UI 只依赖本文件定义的抽象接口 + 本地示例实现，
/// 不直接 import 未定型的核心包，保证 UI 骨架可独立编译/迭代。
///
/// TODO(core): 核心 API 定型后，在此新增一个真实实现
/// （例如 `Cnm13CoreBridge implements CoreBridge`），
/// 把连接/断开、模式、TUN、延迟测试、订阅拉取与解析、
/// 实时流量统计接到 cnm13_core / sing-box，并替换
/// [SampleCoreBridge] 的注入点（见 home_page.dart）。
library;

/// 代理模式（与效果图四模式一致）。
enum ProxyMode {
  global('全局'),
  bypassMainland('绕过大陆'),
  rule('规则'),
  direct('直连');

  const ProxyMode(this.label);

  final String label;
}

/// 节点（第一期为 UI 示例数据模型）。
///
/// TODO(core): 与核心的节点模型对齐后，此类应改为核心模型
/// 或在此做一层字段映射，不要在 UI 里散落协议细节。
class NodeItem {
  const NodeItem({
    required this.name,
    required this.protocol,
    required this.address,
    this.latencyMs,
  });

  final String name;
  final String protocol;

  /// 形如 `jp1.example.com:443` 的示例地址。
  final String address;

  /// 延迟（毫秒）；null 表示未测/超时未知。
  final int? latencyMs;
}

/// UI 需要核心提供的能力清单。
abstract interface class CoreBridge {
  /// 连接到 [node]，成功返回 true。
  Future<bool> connect(NodeItem node);

  /// 断开当前连接。
  Future<void> disconnect();

  /// 切换代理模式。
  Future<void> setProxyMode(ProxyMode mode);

  /// 开关 TUN 模式（各平台权限/驱动要求不同，见各平台 README）。
  Future<void> setTunEnabled(bool enabled);

  /// 测试全部节点延迟，返回更新了 latencyMs 的节点列表。
  Future<List<NodeItem>> testAllLatency(List<NodeItem> nodes);

  /// 导入订阅链接；第一期只做本地暂存，不发起网络请求。
  Future<void> importSubscription(String url);
}

/// 本地示例实现：不联网、不启动任何代理核心。
///
/// 所有方法只模拟成功返回，UI 上的时长/流量均为占位展示，
/// 不得据此宣称真实连接可用。
class SampleCoreBridge implements CoreBridge {
  const SampleCoreBridge();

  @override
  Future<bool> connect(NodeItem node) async => true;

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> setProxyMode(ProxyMode mode) async {}

  @override
  Future<void> setTunEnabled(bool enabled) async {}

  @override
  Future<List<NodeItem>> testAllLatency(List<NodeItem> nodes) async => nodes;

  @override
  Future<void> importSubscription(String url) async {}
}
