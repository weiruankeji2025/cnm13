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

/// 节点卡片国家代码徽章（v0.5.0 E 卡片网格风）：从节点名识别地区，
/// 识别不了回退协议缩写。纯展示用，不影响连接；订阅名五花八门，
/// 认不准时宁可显示协议也不乱猜国家。
String nodeBadge(String name, String protocol) {
  final n = name.toLowerCase();
  const table = <String, List<String>>{
    'JP': ['日本', '东京', '大阪', 'japan', 'tokyo', 'osaka', '🇯🇵'],
    'HK': ['香港', 'hong kong', 'hongkong', '🇭🇰'],
    'SG': ['新加坡', '狮城', 'singapore', '🇸🇬'],
    'US': [
      '美国',
      '洛杉矶',
      '纽约',
      '硅谷',
      '西雅图',
      '达拉斯',
      '芝加哥',
      'united states',
      'los angeles',
      'new york',
      'seattle',
      '🇺🇸'
    ],
    'TW': ['台湾', '台北', 'taiwan', 'taipei', '🇹🇼'],
    'KR': ['韩国', '首尔', 'korea', 'seoul', '🇰🇷'],
    'DE': ['德国', '法兰克福', 'germany', 'frankfurt', '🇩🇪'],
    'GB': ['英国', '伦敦', 'united kingdom', 'london', '🇬🇧'],
    'FR': ['法国', '巴黎', 'france', 'paris', '🇫🇷'],
    'NL': ['荷兰', '阿姆斯特丹', 'netherlands', 'amsterdam', '🇳🇱'],
    'CA': ['加拿大', '多伦多', '温哥华', 'canada', 'toronto', 'vancouver', '🇨🇦'],
    'AU': ['澳大利亚', '澳洲', '悉尼', 'australia', 'sydney', '🇦🇺'],
    'IN': ['印度', '孟买', 'india', 'mumbai', '🇮🇳'],
    'RU': ['俄罗斯', '莫斯科', 'russia', 'moscow', '🇷🇺'],
    'CN': ['中国', '大陆', 'china', '🇨🇳'],
    'TR': ['土耳其', '伊斯坦布尔', 'turkey', 'istanbul', '🇹🇷'],
    'BR': ['巴西', '圣保罗', 'brazil', '🇧🇷'],
    'CH': ['瑞士', '苏黎世', 'switzerland', 'zurich', '🇨🇭'],
    'SE': ['瑞典', '斯德哥尔摩', 'sweden', 'stockholm', '🇸🇪'],
    'PL': ['波兰', '华沙', 'poland', 'warsaw', '🇵🇱'],
    'IT': ['意大利', '米兰', 'italy', 'milan', '🇮🇹'],
    'ES': ['西班牙', '马德里', 'spain', 'madrid', '🇪🇸'],
    'VN': ['越南', '胡志明', 'vietnam', '🇻🇳'],
    'TH': ['泰国', '曼谷', 'thailand', 'bangkok', '🇹🇭'],
    'MY': ['马来西亚', '吉隆坡', 'malaysia', '🇲🇾'],
    'PH': ['菲律宾', '马尼拉', 'philippines', 'manila', '🇵🇭'],
    'ID': ['印度尼西亚', '印尼', '雅加达', 'indonesia', 'jakarta', '🇮🇩'],
    'AE': ['阿联酋', '迪拜', 'dubai', '🇦🇪'],
    'ZA': ['南非', 'south africa', '🇿🇦'],
    'AR': ['阿根廷', 'argentina', '🇦🇷'],
    'MX': ['墨西哥', 'mexico', '🇲🇽'],
    'NZ': ['新西兰', 'new zealand', '🇳🇿'],
    'FI': ['芬兰', '赫尔辛基', 'finland', 'helsinki', '🇫🇮'],
    'NO': ['挪威', 'norway', '🇳🇴'],
    'DK': ['丹麦', 'denmark', '🇩🇰'],
    'IE': ['爱尔兰', 'ireland', '🇮🇪'],
    'AT': ['奥地利', '维也纳', 'austria', 'vienna', '🇦🇹'],
    'BE': ['比利时', 'belgium', '🇧🇪'],
    'CZ': ['捷克', '布拉格', 'czech', 'prague', '🇨🇿'],
    'HU': ['匈牙利', 'hungary', '🇭🇺'],
    'RO': ['罗马尼亚', 'romania', '🇷🇴'],
    'UA': ['乌克兰', 'ukraine', '🇺🇦'],
    'IL': ['以色列', 'israel', '🇮🇱'],
    'EG': ['埃及', 'egypt', '🇪🇬'],
    'NG': ['尼日利亚', 'nigeria', '🇳🇬'],
    'CL': ['智利', 'chile', '🇨🇱'],
    'CO': ['哥伦比亚', 'colombia', '🇨🇴'],
    'PE': ['秘鲁', 'peru', '🇵🇪'],
  };
  for (final entry in table.entries) {
    for (final key in entry.value) {
      if (n.contains(key)) return entry.key;
    }
  }
  // 名字里带独立两位大写代码（如「JP-01」「[HK]」）也认。
  final m = RegExp(r'(?:^|[\[\(\s\-_|])([A-Z]{2})(?:[\]\)\s\-_|0-9]|$)')
      .firstMatch(name);
  if (m != null && table.containsKey(m.group(1))) return m.group(1)!;
  final p = protocol.trim();
  if (p.isEmpty) return '··';
  return p.length <= 4 ? p.toUpperCase() : p.substring(0, 4).toUpperCase();
}
