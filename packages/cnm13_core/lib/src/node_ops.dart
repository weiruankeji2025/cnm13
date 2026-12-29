import 'app_state.dart';
import 'node.dart';

/// 节点列表操作（v0.4.0 对照 v2rayN）：搜索过滤/排序/去重/批量导出。
/// 纯函数，UI 与单测共用；展示名经 AppState.displayName（自定义名优先）。

/// 搜索过滤：匹配展示名/原名/协议/服务器地址/来源订阅备注，大小写不敏感。
List<ProxyNode> filterNodes(
  List<ProxyNode> nodes,
  String query, {
  required String Function(ProxyNode) displayName,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return [...nodes];
  return [
    for (final n in nodes)
      if (displayName(n).toLowerCase().contains(q) ||
          n.name.toLowerCase().contains(q) ||
          n.protocol.name.contains(q) ||
          n.server.toLowerCase().contains(q) ||
          (n.group ?? '').toLowerCase().contains(q))
        n,
  ];
}

/// 排序（不改原列表）：延迟升序未测排最后；名称按展示名；协议分组。
List<ProxyNode> sortNodes(
  List<ProxyNode> nodes,
  NodeSortMode mode, {
  required String Function(ProxyNode) displayName,
}) {
  final list = [...nodes];
  switch (mode) {
    case NodeSortMode.defaultOrder:
      break;
    case NodeSortMode.latency:
      list.sort(
          (a, b) => (a.latencyMs ?? 1 << 30).compareTo(b.latencyMs ?? 1 << 30));
    case NodeSortMode.name:
      list.sort((a, b) => displayName(a).compareTo(displayName(b)));
    case NodeSortMode.protocol:
      list.sort((a, b) {
        final c = a.protocol.name.compareTo(b.protocol.name);
        return c != 0 ? c : displayName(a).compareTo(displayName(b));
      });
  }
  return list;
}

/// 去重：stableKey 相同视为同一节点（连接参数全同），保留第一个。
/// 返回 (保留列表, 删除个数)。
(List<ProxyNode>, int) dedupeNodes(List<ProxyNode> nodes) {
  final seen = <String>{};
  final kept = <ProxyNode>[];
  var removed = 0;
  for (final n in nodes) {
    if (seen.add(n.stableKey)) {
      kept.add(n);
    } else {
      removed++;
    }
  }
  return (kept, removed);
}

/// 批量导出分享链接（每行一条，展示名作备注名）；
/// 无分享链接格式的协议（WireGuard）跳过并计数。
(String, int) exportShareLinks(
  List<ProxyNode> nodes, {
  required String Function(ProxyNode) displayName,
}) {
  final lines = <String>[];
  var skipped = 0;
  for (final n in nodes) {
    final link = n.toShareLink(displayName: displayName(n));
    if (link == null) {
      skipped++;
    } else {
      lines.add(link);
    }
  }
  return (lines.join('\n'), skipped);
}

/// 生成 PAC 脚本（系统代理 PAC 模式）：局域网/国内常用域名直连，
/// 其余走本地混合代理。纯文本生成，UI 层负责本地 HTTP 托管与注册表。
String generatePacScript({required int mixedPort}) => '''
function FindProxyForURL(url, host) {
  host = host.toLowerCase();
  if (isPlainHostName(host) ||
      shExpMatch(host, "*.local") ||
      isInNet(host, "10.0.0.0", "255.0.0.0") ||
      isInNet(host, "172.16.0.0", "255.240.0.0") ||
      isInNet(host, "192.168.0.0", "255.255.0.0") ||
      isInNet(host, "127.0.0.0", "255.0.0.0")) {
    return "DIRECT";
  }
  var directSuffixes = [".cn", ".com.cn", ".net.cn", ".org.cn", ".gov.cn",
    "baidu.com", "qq.com", "taobao.com", "tmall.com", "jd.com",
    "bilibili.com", "zhihu.com", "weibo.com", "163.com", "126.com",
    "aliyun.com", "tencent.com", "bytedance.com", "douyin.com"];
  for (var i = 0; i < directSuffixes.length; i++) {
    var s = directSuffixes[i];
    if (host === s || host.endsWith(s.startsWith(".") ? s : "." + s)) {
      return "DIRECT";
    }
  }
  return "PROXY 127.0.0.1:$mixedPort; DIRECT";
}
''';

/// 流量字节数人话格式化。
String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[i]}';
}
