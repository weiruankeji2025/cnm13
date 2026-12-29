import 'dart:async';

import 'package:flutter/material.dart';

import 'core_bridge.dart';
import 'theme.dart';

/// 延迟着色：绿 <150ms，黄 150–399ms，红 >=400ms，未测为灰。
Color latencyColor(BuildContext context, int? latencyMs) {
  if (latencyMs == null) {
    return Theme.of(context).colorScheme.onSurfaceVariant;
  }
  if (latencyMs < 150) return AppColors.connectedGreen;
  if (latencyMs < 400) return AppColors.latencyAmber;
  return AppColors.latencyRed;
}

enum _Section {
  home('主页', Icons.home_outlined),
  nodes('节点', Icons.dns_outlined),
  subscriptions('订阅', Icons.rss_feed_outlined),
  groups('策略组', Icons.account_tree_outlined),
  chain('链式代理', Icons.link_outlined),
  rules('分流规则', Icons.rule_outlined),
  perks('薅羊毛', Icons.redeem_outlined),
  settings('设置', Icons.settings_outlined);

  const _Section(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// 第一期示例节点（与效果图一致，另加一台高延迟演示红色着色）。
/// TODO(core): 改为订阅解析/核心返回的真实节点列表。
const List<NodeItem> _sampleNodes = [
  NodeItem(
    name: '[JP] 日本东京 01',
    protocol: 'VLESS',
    address: 'jp1.example.com:443',
    latencyMs: 68,
  ),
  NodeItem(
    name: '[HK] 香港 02',
    protocol: 'Trojan',
    address: 'hk2.example.com:443',
    latencyMs: 42,
  ),
  NodeItem(
    name: '[SG] 新加坡 01',
    protocol: 'Hysteria2',
    address: 'sg1.example.com:8443',
    latencyMs: 96,
  ),
  NodeItem(
    name: '[US] 美国洛杉矶 03',
    protocol: 'VMess',
    address: 'us3.example.com:443',
    latencyMs: 168,
  ),
  NodeItem(
    name: '[DE] 德国法兰克福 01',
    protocol: 'Shadowsocks',
    address: 'de1.example.com:8388',
    latencyMs: 215,
  ),
  NodeItem(
    name: '[GB] 英国伦敦 01',
    protocol: 'WireGuard',
    address: 'gb1.example.com:51820',
    latencyMs: 452,
  ),
  NodeItem(
    name: '自动选择（最低延迟）',
    protocol: '策略组',
    address: '6 个成员',
    latencyMs: 42,
  ),
];

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.bridge,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  /// 核心接口注入点；核心 API 定型后换成真实实现。
  final CoreBridge? bridge;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  _Section _section = _Section.home;
  bool _connected = false;
  bool _busy = false;
  ProxyMode _mode = ProxyMode.bypassMainland;
  bool _tunEnabled = false;
  int _selectedNodeIndex = 0;
  Duration _connectedFor = Duration.zero;
  Timer? _timer;
  List<NodeItem> _nodes = List.of(_sampleNodes);
  bool _hasRealNodes = false;
  TrafficStats? _traffic;
  TrafficStats? _prevTraffic;
  double _downRate = 0;
  double _upRate = 0;
  late final CoreBridge _bridge = widget.bridge ?? RealCoreBridge();

  /// 本地暂存的订阅链接（第一期不联网拉取、不持久化）。
  /// TODO(core): 接入订阅拉取/解析与本地存储后替换。
  final List<String> _importedSubscriptions = [];

  NodeItem get _selectedNode =>
      _nodes[_selectedNodeIndex.clamp(0, _nodes.length - 1)];

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _syncTimer() {
    _timer?.cancel();
    if (!_connected) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      setState(() => _connectedFor += const Duration(seconds: 1));
      final t = await _bridge.traffic();
      if (!mounted || t == null) return;
      setState(() {
        if (_prevTraffic != null) {
          _downRate = (t.downTotal - _prevTraffic!.downTotal).toDouble();
          _upRate = (t.upTotal - _prevTraffic!.upTotal).toDouble();
        }
        _prevTraffic = t;
        _traffic = t;
      });
    });
  }

  String get _durationText {
    final h = _connectedFor.inHours.toString().padLeft(2, '0');
    final m = (_connectedFor.inMinutes % 60).toString().padLeft(2, '0');
    final s = (_connectedFor.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showError(Object e) {
    final msg = e is CoreException ? e.message : '操作失败：$e';
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('连接失败'),
        content: SelectableText(msg),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleConnection() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_connected) {
        await _bridge.disconnect();
        if (!mounted) return;
        setState(() {
          _connected = false;
          _connectedFor = Duration.zero;
          _traffic = null;
          _prevTraffic = null;
          _downRate = 0;
          _upRate = 0;
        });
      } else {
        await _bridge.connect(_selectedNode);
        if (!mounted) return;
        setState(() {
          _connected = true;
          _connectedFor = Duration.zero;
        });
        _showMessage('已连接 ${_selectedNode.name}，本地代理 127.0.0.1:2080');
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      _syncTimer();
    }
  }

  Future<void> _importSubscription() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _ImportSubscriptionDialog(),
    );
    if (url == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(url);
      if (!mounted) return;
      setState(() {
        _nodes = nodes;
        _hasRealNodes = true;
        _selectedNodeIndex = 0;
        _importedSubscriptions.add(url);
      });
      _showMessage('订阅导入成功，共 ${nodes.length} 个节点');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 900;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Image.asset('assets/logo.png', width: 34, height: 34),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'cnm13',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                ),
                Text(
                  '威软科技 · 多核心代理客户端',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (isWide) ...[
            const Text('主题'),
            const SizedBox(width: 8),
            _themeSegmented(),
            const SizedBox(width: 16),
          ],
        ],
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isWide) _buildSidebar(context),
          Expanded(
            child: Column(
              children: [
                if (!isWide)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Row(
                      children: [
                        const Text('主题'),
                        const SizedBox(width: 10),
                        Expanded(child: _themeSegmented()),
                      ],
                    ),
                  ),
                Expanded(child: _buildSection(context)),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: isWide ? null : _buildBottomNav(),
    );
  }

  Widget _themeSegmented() {
    return SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: AppColors.brandRed,
        selectedForegroundColor: Colors.white,
      ),
      segments: const [
        ButtonSegment(value: ThemeMode.light, label: Text('亮色')),
        ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
        ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
      ],
      selected: {widget.themeMode},
      onSelectionChanged: (selection) =>
          widget.onThemeModeChanged(selection.first),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 204,
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          for (final section in _Section.values)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: ListTile(
                dense: true,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                selected: _section == section,
                selectedTileColor: scheme.primary.withValues(alpha: 0.10),
                selectedColor: scheme.primary,
                leading: Icon(section.icon, size: 20),
                title: Text(section.label),
                onTap: () => setState(() => _section = section),
              ),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '核心 sing-box（GPL-3.0）\ncnm13 v0.2.0\n主题：默认亮色，可切换',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNav() {
    const sections = [
      _Section.home,
      _Section.nodes,
      _Section.subscriptions,
      _Section.perks,
      _Section.settings,
    ];
    final index = sections.indexOf(_section);
    return NavigationBar(
      selectedIndex: index < 0 ? 0 : index,
      onDestinationSelected: (i) => setState(() => _section = sections[i]),
      destinations: [
        for (final section in sections)
          NavigationDestination(icon: Icon(section.icon), label: section.label),
      ],
    );
  }

  Widget _buildSection(BuildContext context) {
    return switch (_section) {
      _Section.home => _buildHome(context),
      _Section.perks => const _PlaceholderPage(
        title: '薅羊毛',
        message:
            '入口占位：后续接入免费节点/优惠信息聚合。\n'
            '第一期不抓取、不展示任何真实优惠数据。',
      ),
      _ => _PlaceholderPage(
        title: _section.label,
        message:
            '第一期 UI 骨架占位页。\n'
            '节点、订阅与模式切换请先在「主页」体验示例流程，'
            '真实功能待核心 API 定型后接入。',
      ),
    };
  }

  Widget _buildHome(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cards = [
                      Expanded(child: _buildConnectionCard(context)),
                      const SizedBox(width: 14, height: 14),
                      Expanded(child: _buildTrafficCard(context)),
                    ];
                    return constraints.maxWidth >= 760
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: cards,
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildConnectionCard(context),
                              const SizedBox(height: 14),
                              _buildTrafficCard(context),
                            ],
                          );
                  },
                ),
                const SizedBox(height: 16),
                _buildModeRow(context),
                const SizedBox(height: 20),
                _buildNodeHeader(context),
                const SizedBox(height: 10),
                _buildNodeList(context),
                if (_importedSubscriptions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _buildImportedSubscriptions(context),
                ],
                const SizedBox(height: 16),
                _buildPerksEntry(context),
                const SizedBox(height: 8),
                Text(
                  _hasRealNodes
                      ? '节点来自订阅解析；连接走 sing-box 核心，流量为核心实时统计。'
                      : '当前为示例节点（不可连接），点「导入订阅」获取真实节点。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildConnectionCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _connected
                    ? AppColors.connectedGreen
                    : scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _connected ? '已连接 · ${_selectedNode.name}' : '未连接',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _connected
                        ? '${_selectedNode.protocol} · 连接时长 $_durationText'
                              ' · 本地代理 127.0.0.1:2080'
                        : '选择节点后点「连接」',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: _busy ? null : _toggleConnection,
              style: _connected
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: AppColors.connectedGreen,
                    ),
              child: Text(_busy ? '处理中…' : (_connected ? '断开' : '连接')),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtBytes(double b) {
    if (b < 1024) return '${b.toStringAsFixed(0)} B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / 1024 / 1024).toStringAsFixed(2)} MB';
    }
    return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  Widget _buildTrafficCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget stat(String arrow, String rate, String total) {
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$arrow $rate',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: AppColors.connectedGreen,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              total,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            stat(
              '↓',
              _connected ? '${_fmtBytes(_downRate)}/s' : '—',
              _connected
                  ? '下载 · 累计 ${_fmtBytes((_traffic?.downTotal ?? 0).toDouble())}'
                  : '下载',
            ),
            stat(
              '↑',
              _connected ? '${_fmtBytes(_upRate)}/s' : '—',
              _connected
                  ? '上传 · 累计 ${_fmtBytes((_traffic?.upTotal ?? 0).toDouble())}'
                  : '上传',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeRow(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('代理模式'),
        SegmentedButton<ProxyMode>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: AppColors.connectedGreen,
            selectedForegroundColor: Colors.white,
          ),
          segments: [
            for (final mode in ProxyMode.values)
              ButtonSegment(value: mode, label: Text(mode.label)),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) async {
            final mode = selection.first;
            try {
              await _bridge.setProxyMode(mode);
              if (mounted) setState(() => _mode = mode);
            } catch (e) {
              if (mounted) _showError(e);
            }
          },
        ),
        const SizedBox(width: 12),
        const Text('TUN 模式'),
        Switch(
          value: _tunEnabled,
          activeThumbColor: Colors.white,
          activeTrackColor: AppColors.connectedGreen,
          onChanged: (value) async {
            try {
              await _bridge.setTunEnabled(value);
              if (mounted) setState(() => _tunEnabled = value);
            } catch (e) {
              if (mounted) _showError(e);
            }
          },
        ),
      ],
    );
  }

  Widget _buildNodeHeader(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          _hasRealNodes ? '节点 · 订阅共 ${_nodes.length} 个' : '节点 · 示例（导入订阅后替换）',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        OutlinedButton(
          onPressed: () async {
            _showMessage('正在测全部节点延迟…');
            final updated = await _bridge.testAllLatency(_nodes);
            if (mounted) {
              setState(() => _nodes = updated);
              _showMessage('延迟测试完成');
            }
          },
          child: const Text('测全部延迟'),
        ),
        OutlinedButton(
          onPressed: _importSubscription,
          child: const Text('导入订阅'),
        ),
        FilledButton(
          onPressed: _importSubscription,
          child: const Text('+ 添加节点'),
        ),
      ],
    );
  }

  Widget _buildNodeList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < _nodes.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _buildNodeTile(context, i, scheme),
          ],
        ],
      ),
    );
  }

  Widget _buildNodeTile(BuildContext context, int index, ColorScheme scheme) {
    final node = _nodes[index];
    final selected = index == _selectedNodeIndex;
    final latency = node.latencyMs;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.07)
          : Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selectedNodeIndex = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.name,
                      style: TextStyle(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${node.protocol} · ${node.address}',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (MediaQuery.sizeOf(context).width >= 640)
                Chip(
                  label: Text(node.protocol),
                  visualDensity: VisualDensity.compact,
                  side: BorderSide.none,
                  backgroundColor: AppColors.connectedGreen.withValues(
                    alpha: 0.12,
                  ),
                  labelStyle: const TextStyle(
                    fontSize: 12,
                    color: AppColors.connectedGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(width: 16),
              SizedBox(
                width: 76,
                child: Text(
                  latency == null ? '—' : '$latency ms',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: latencyColor(context, latency),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 64,
                child: Text(
                  selected && _connected ? '● 使用中' : '—',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected && _connected
                        ? AppColors.connectedGreen
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImportedSubscriptions(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('已导入订阅', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final url in _importedSubscriptions)
                  InputChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(url, overflow: TextOverflow.ellipsis),
                    ),
                    onDeleted: () =>
                        setState(() => _importedSubscriptions.remove(url)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPerksEntry(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.redeem_outlined, color: AppColors.brandRed),
        title: const Text('薅羊毛'),
        subtitle: const Text('免费节点 / 优惠信息入口（占位，未接入数据）'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => setState(() => _section = _Section.perks),
      ),
    );
  }
}

/// 导入订阅弹窗：只校验并返回链接，不联网。
class _ImportSubscriptionDialog extends StatefulWidget {
  const _ImportSubscriptionDialog();

  @override
  State<_ImportSubscriptionDialog> createState() =>
      _ImportSubscriptionDialogState();
}

class _ImportSubscriptionDialogState extends State<_ImportSubscriptionDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _controller.text.trim();
    final uri = Uri.tryParse(url);
    final valid =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!valid) {
      setState(() => _error = '请输入有效的 http/https 订阅链接');
      return;
    }
    Navigator.of(context).pop(url);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入订阅'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: '订阅链接',
          hintText: 'https://example.com/subscribe?token=…',
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('导入')),
      ],
    );
  }
}

class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/logo.png', width: 64, height: 64),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
