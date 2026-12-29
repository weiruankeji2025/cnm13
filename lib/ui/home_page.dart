import 'dart:async';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';

import 'core_bridge.dart';
import 'persistence.dart';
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

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.state,
    required this.storage,
    required this.onSave,
    this.bridge,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  /// 持久化应用状态（启动时已恢复，变更后经 [onSave] 写回本地 JSON）。
  final core.AppState state;
  final StateStorage storage;
  final Future<void> Function() onSave;

  /// 核心接口注入点；默认真实实现。
  final CoreBridge? bridge;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// 连接时长 + 流量快照。走 [ValueNotifier] 只重建连接/流量两张卡，
/// 不再每秒 setState 整页（节点列表再大也不跟着重建）。
class _LiveStats {
  const _LiveStats({
    this.duration = Duration.zero,
    this.traffic,
    this.downRate = 0,
    this.upRate = 0,
  });

  final Duration duration;
  final TrafficStats? traffic;
  final double downRate;
  final double upRate;

  _LiveStats copyWith({
    Duration? duration,
    TrafficStats? traffic,
    double? downRate,
    double? upRate,
  }) =>
      _LiveStats(
        duration: duration ?? this.duration,
        traffic: traffic ?? this.traffic,
        downRate: downRate ?? this.downRate,
        upRate: upRate ?? this.upRate,
      );
}

class _HomePageState extends State<HomePage> {
  _Section _section = _Section.home;
  bool _connected = false;
  bool _busy = false;
  late ProxyMode _mode;
  late bool _tunEnabled;
  int _selectedNodeIndex = 0;
  Timer? _timer;
  List<NodeItem> _nodes = [];

  bool get _hasRealNodes => _nodes.isNotEmpty;
  core.AppState get _state => widget.state;

  /// 时长/流量局部刷新源；只有两张状态卡监听它。
  final ValueNotifier<_LiveStats> _live = ValueNotifier(const _LiveStats());
  DateTime? _connectedSince;
  TrafficStats? _prevTraffic;
  DateTime? _prevTrafficAt;
  int _tickCount = 0;
  bool _trafficInFlight = false;
  late final CoreBridge _bridge = widget.bridge ?? RealCoreBridge();

  /// 断开/重连失败时清零时长与流量（只通知状态卡，不整页 setState）。
  void _resetLiveStats() {
    _connectedSince = null;
    _prevTraffic = null;
    _prevTrafficAt = null;
    _live.value = const _LiveStats();
  }

  NodeItem get _selectedNode =>
      _nodes[_selectedNodeIndex.clamp(0, _nodes.length - 1)];

  @override
  void initState() {
    super.initState();
    _bridge.restoreStaleSystemProxy();
    // 恢复持久化状态：模式/TUN/节点/选中节点。
    _mode = ProxyMode.fromCore(_state.mode);
    _tunEnabled = _state.tunEnabled;
    _nodes = _state.nodes.map(NodeItem.fromCore).toList();
    final idx = _nodes.indexWhere(
      (n) => n.coreNode?.id == _state.selectedNodeId,
    );
    _selectedNodeIndex = idx < 0 ? 0 : idx;
    final bridge = _bridge;
    if (bridge is RealCoreBridge) {
      bridge.restoreSettings(mode: _mode, tun: _tunEnabled);
    }
    _syncTimer();
    if (widget.storage.recoveredFromLegacy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showMessage('已从旧版遗留文件找回节点/设置（此前保存失败未落盘），'
              '现已迁移到正式存储位置。');
        }
      });
    }
  }

  /// 把 UI 节点列表同步回状态并保存到本地 JSON（变更自动保存）。
  void _persist() {
    _state.nodes = [
      for (final n in _nodes)
        if (n.coreNode != null) n.coreNode!,
    ];
    unawaited(_saveWithFeedback());
  }

  Future<void> _saveWithFeedback() async {
    try {
      await widget.onSave();
    } catch (e) {
      // 保存失败必须醒目：停留 8 秒并带路径，方便排查，
      // 不能一闪而过让用户以为已保存（v0.3.1 丢节点教训）。
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('保存失败，重启可能丢失：$e\n路径：${widget.storage.path}'),
              duration: const Duration(seconds: 8),
            ),
          );
      }
    }
  }

  /// 测速结果同步回核心节点（自动选择选优与持久化都读 coreNode.latencyMs）。
  void _adoptLatency(List<NodeItem> updated) {
    for (final item in updated) {
      item.coreNode?.latencyMs = item.latencyMs;
    }
    setState(() => _nodes = updated);
  }

  List<core.ProxyNode> get _coreNodes => [
        for (final n in _nodes)
          if (n.coreNode != null) n.coreNode!,
      ];

  String? _nodeNameById(String? id) {
    for (final n in _nodes) {
      if (n.coreNode?.id == id) return n.name;
    }
    return null;
  }

  /// 选中节点同步到状态（手动组选中与全局选中保持一致）并保存。
  void _selectNode(int index) {
    if (index < 0 || index >= _nodes.length) return;
    setState(() => _selectedNodeIndex = index);
    _syncSelectionToState();
    _persist();
  }

  void _syncSelectionToState() {
    if (_nodes.isEmpty) {
      _state.selectedNodeId = null;
      return;
    }
    _selectedNodeIndex = _selectedNodeIndex.clamp(0, _nodes.length - 1);
    final id = _selectedNode.coreNode?.id;
    _state.selectedNodeId = id;
    _state.groupByKind(core.StrategyKind.manual)?.selectedNodeId = id;
  }

  /// 节点删除后清理策略组/链式里指向已删节点的引用；
  /// 链式引用失效时自动关闭链式并返回提示文案。
  String? _cleanupNodeRefs() {
    final ids = {for (final n in _coreNodes) n.id};
    for (final g in _state.groups) {
      if (!ids.contains(g.selectedNodeId)) g.selectedNodeId = null;
      g.nodeIds.removeWhere((id) => !ids.contains(id));
    }
    final chain = _state.chain;
    var note = '';
    if (!ids.contains(chain.entryNodeId)) chain.entryNodeId = null;
    if (!ids.contains(chain.exitNodeId)) chain.exitNodeId = null;
    if (chain.enabled &&
        (chain.entryNodeId == null || chain.exitNodeId == null)) {
      chain.enabled = false;
      note = '，链式代理因节点被删已自动关闭';
    }
    return note.isEmpty ? null : note;
  }

  ConnectRequest _buildRequest() => ConnectRequest(
        nodes: _nodes,
        selected: _selectedNode,
        groups: _state.groups,
        activeGroupId: _state.activeGroupId,
        chain: _state.chain,
        customRules: _state.customRules,
      );

  /// 当前连接的展示名：链式开启显示两跳路径，自动组显示组名，
  /// 否则显示选中节点名。
  String _connectionLabel() {
    final chain = _state.chain;
    if (chain.enabled) {
      final entry = _nodeNameById(chain.entryNodeId) ?? '?';
      final exit = _nodeNameById(chain.exitNodeId) ?? '?';
      return '链式 $entry → $exit';
    }
    final active = _state.activeGroup;
    if (active != null && active.kind == core.StrategyKind.auto) {
      return '自动选择组';
    }
    return _nodes.isEmpty ? '' : _selectedNode.name;
  }

  /// 设置变更统一入口：先保存；已连接则按新设置重连真实生效，
  /// 校验不过则只保存不重连并明确提示（旧连接保持）。
  Future<void> _applyChange(String message) async {
    _persist();
    if (_nodes.isEmpty) {
      if (_connected) {
        try {
          await _bridge.disconnect();
        } catch (_) {}
        if (mounted) {
          _resetLiveStats();
          setState(() => _connected = false);
          _syncTimer();
        }
      }
      _showMessage(message);
      return;
    }
    if (!_connected) {
      _showMessage(message);
      return;
    }
    final invalid = _state.chain.validate(_coreNodes) ??
        _state.customRules
            .where((r) => r.enabled)
            .map((r) => r.validate())
            .whereType<String>()
            .firstOrNull;
    if (invalid != null) {
      _showMessage('已保存，但未生效：$invalid');
      return;
    }
    if (_busy) {
      _showMessage('$message（处理中，未重连，下次连接生效）');
      return;
    }
    setState(() => _busy = true);
    try {
      await _bridge.connect(_selectedNode, request: _buildRequest());
      if (mounted) _showMessage('$message，已重连生效');
    } catch (e) {
      if (!mounted) return;
      _resetLiveStats();
      setState(() => _connected = false);
      _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      _syncTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live.dispose();
    if (_connected) _bridge.disconnect();
    super.dispose();
  }

  /// 1 秒 tick 只更新 [_live]（两张状态卡局部重建，整页不 setState）；
  /// 流量每 2 秒采一次，且只在主页可见时采，其它栏目不发请求。
  /// 速率按两次采样的真实间隔算，切栏目回来不会把积压流量算成尖峰。
  void _syncTimer() {
    _timer?.cancel();
    if (!_connected) return;
    _connectedSince ??= DateTime.now();
    _tickCount = 0;
    unawaited(_pollTraffic());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_connected) return;
      _tickCount++;
      final since = _connectedSince;
      if (since != null && _section == _Section.home) {
        _live.value = _live.value.copyWith(
          duration: DateTime.now().difference(since),
        );
      }
      if (_tickCount.isEven && _section == _Section.home) {
        unawaited(_pollTraffic());
      }
    });
  }

  Future<void> _pollTraffic() async {
    if (_trafficInFlight || !_connected) return;
    _trafficInFlight = true;
    try {
      final t = await _bridge.traffic();
      if (!mounted || !_connected || t == null) return;
      final now = DateTime.now();
      var downRate = _live.value.downRate;
      var upRate = _live.value.upRate;
      final prev = _prevTraffic;
      final prevAt = _prevTrafficAt;
      if (prev != null && prevAt != null) {
        final seconds = now.difference(prevAt).inMilliseconds / 1000;
        if (seconds > 0) {
          // 重连后核心累计清零会出现负差，钳到 0 不显示负速率。
          downRate = ((t.downTotal - prev.downTotal) / seconds)
              .clamp(0, double.infinity)
              .toDouble();
          upRate = ((t.upTotal - prev.upTotal) / seconds)
              .clamp(0, double.infinity)
              .toDouble();
        }
      }
      _prevTraffic = t;
      _prevTrafficAt = now;
      final since = _connectedSince;
      _live.value = _LiveStats(
        duration: since == null ? _live.value.duration : now.difference(since),
        traffic: t,
        downRate: downRate,
        upRate: upRate,
      );
    } finally {
      _trafficInFlight = false;
    }
  }

  String _durationText(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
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
        _resetLiveStats();
        setState(() => _connected = false);
      } else {
        await _bridge.connect(_selectedNode, request: _buildRequest());
        if (!mounted) return;
        _resetLiveStats();
        _connectedSince = DateTime.now();
        setState(() => _connected = true);
        if (_bridge.selfTestOk == false) {
          _showError(
            CoreException(
              '核心已启动但自检未通过，网页可能打不开。\n\n${_bridge.connectionStatus ?? ''}',
            ),
          );
        } else {
          _showMessage(
            '已连接 ${_connectionLabel()}。${_bridge.connectionStatus ?? ''}',
          );
        }
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      _syncTimer();
    }
  }

  Future<void> _importSubscription() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _ImportSubscriptionDialog(),
    );
    if (text == null || !mounted) return;
    // 智能识别：订阅 URL 拉取替换；节点链接/裸 base64/多行直接添加。
    final isSubscription =
        core.classifyImportInput(text) == core.ImportKind.subscriptionUrl;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(text);
      if (!mounted) return;
      setState(() {
        if (isSubscription) {
          // 只替换该订阅来源的旧节点，手动添加的节点保留。
          final url = text.trim();
          _nodes = [..._nodes.where((n) => n.coreNode?.group != url), ...nodes];
          if (!_state.subscriptionUrls.contains(url)) {
            _state.subscriptionUrls.add(url);
          }
          final idx = _nodes.indexWhere((n) => n.coreNode?.group == url);
          _selectedNodeIndex = idx < 0 ? 0 : idx;
        } else {
          if (_nodes.isEmpty) _selectedNodeIndex = 0;
          _nodes = [..._nodes, ...nodes];
        }
      });
      _syncSelectionToState();
      _persist();
      _showMessage(
        isSubscription
            ? '订阅导入成功，共 ${nodes.length} 个节点'
            : '已添加 ${nodes.length} 个节点',
      );
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addNode() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _AddNodeDialog(),
    );
    if (text == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(text);
      if (!mounted) return;
      setState(() {
        _nodes = [..._nodes, ...nodes];
        if (_nodes.length == nodes.length) _selectedNodeIndex = 0;
      });
      _syncSelectionToState();
      _persist();
      _showMessage('已添加 ${nodes.length} 个节点');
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
    // 用 Material 而非带色 Container，避免 ListTile 水波纹被 ColoredBox 盖住。
    return SizedBox(
      width: 204,
      child: Material(
        color: scheme.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
            for (final section in _Section.values)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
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
                '核心 sing-box（GPL-3.0）\ncnm13 v0.3.2\n主题：默认亮色，可切换',
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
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
      _Section.nodes => _buildNodesPage(context),
      _Section.subscriptions => _buildSubscriptionsPage(context),
      _Section.groups => _buildGroupsPage(context),
      _Section.chain => _buildChainPage(context),
      _Section.rules => _buildRulesPage(context),
      _Section.perks => const _PlaceholderPage(
          title: '薅羊毛',
          message: '暂无数据。\n优惠信息见 weiruan.org 薅羊毛专栏。',
        ),
      _Section.settings => _buildSettingsPage(context),
    };
  }

  Widget _pageShell(BuildContext context, String title, List<Widget> children) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                ...children,
              ],
            ),
          ),
        ),
      ],
    );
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
                if (_state.subscriptionUrls.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _buildImportedSubscriptions(context),
                ],
                const SizedBox(height: 16),
                _buildAdvancedEntries(context),
                const SizedBox(height: 16),
                _buildPerksEntry(context),
                const SizedBox(height: 8),
                Text(
                  _hasRealNodes
                      ? '节点来自订阅解析；连接走 sing-box 核心，流量为核心实时统计。'
                      : 'cnm13 不内置节点、不卖节点，请自备订阅或节点链接导入。',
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
    // 只监听 _live：每秒时长更新只重建这张卡，不牵连整页/节点列表。
    return ValueListenableBuilder<_LiveStats>(
      valueListenable: _live,
      builder: (context, live, _) => _connectionCard(context, live),
    );
  }

  Widget _connectionCard(BuildContext context, _LiveStats live) {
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
                    _connected ? '已连接 · ${_connectionLabel()}' : '未连接',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _connected
                        ? '${_selectedNode.protocol} · 连接时长 ${_durationText(live.duration)}'
                            ' · 本地代理 127.0.0.1:2080'
                            '${_bridge.connectionStatus == null ? '' : '\n${_bridge.connectionStatus}'}'
                        : _nodes.isEmpty
                            ? '先导入订阅或添加节点'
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
              onPressed: (_busy || (!_connected && _nodes.isEmpty))
                  ? null
                  : _toggleConnection,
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
    return ValueListenableBuilder<_LiveStats>(
      valueListenable: _live,
      builder: (context, live, _) => _trafficCard(context, live),
    );
  }

  Widget _trafficCard(BuildContext context, _LiveStats live) {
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
              _connected ? '${_fmtBytes(live.downRate)}/s' : '—',
              _connected
                  ? '下载 · 累计 ${_fmtBytes((live.traffic?.downTotal ?? 0).toDouble())}'
                  : '下载',
            ),
            stat(
              '↑',
              _connected ? '${_fmtBytes(live.upRate)}/s' : '—',
              _connected
                  ? '上传 · 累计 ${_fmtBytes((live.traffic?.upTotal ?? 0).toDouble())}'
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
              _state.mode = mode.coreMode;
              _persist();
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
              _state.tunEnabled = value;
              _persist();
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
          _nodes.isEmpty ? '节点 · 暂无' : '节点 · 共 ${_nodes.length} 个',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        OutlinedButton(
          onPressed: _nodes.isEmpty
              ? null
              : () async {
                  _showMessage('正在测全部节点延迟…');
                  final updated = await _bridge.testAllLatency(_nodes);
                  if (mounted) {
                    _adoptLatency(updated);
                    _persist();
                    _showMessage('延迟测试完成');
                  }
                },
          child: const Text('测全部延迟'),
        ),
        OutlinedButton(
          onPressed: _importSubscription,
          child: const Text('导入订阅'),
        ),
        FilledButton(onPressed: _addNode, child: const Text('+ 添加节点')),
      ],
    );
  }

  Widget _buildNodeList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_nodes.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
          child: Column(
            children: [
              Icon(
                Icons.dns_outlined,
                size: 44,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 14),
              const Text(
                '还没有节点',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'cnm13 不内置节点、不卖节点。\n请导入你自己的订阅，或粘贴节点分享链接添加。',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _importSubscription,
                    icon: const Icon(Icons.rss_feed),
                    label: const Text('导入订阅'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addNode,
                    icon: const Icon(Icons.add_link),
                    label: const Text('添加节点链接'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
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
        onTap: () => _selectNode(index),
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
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w400,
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
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                tooltip: '删除节点',
                onPressed: () => _deleteNode(index),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteNode(int index) async {
    if (index < 0 || index >= _nodes.length) return;
    final name = _nodes[index].name;
    setState(() {
      _nodes = [..._nodes]..removeAt(index);
      if (index < _selectedNodeIndex) _selectedNodeIndex--;
    });
    final note = _cleanupNodeRefs();
    _syncSelectionToState();
    await _applyChange('已删除节点 $name${note ?? ''}');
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
                for (final url in _state.subscriptionUrls)
                  InputChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(url, overflow: TextOverflow.ellipsis),
                    ),
                    onDeleted: () => _deleteSubscription(url),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 主页高级功能入口（手机端底部导航放不下全部栏目，从这里进）。
  Widget _buildAdvancedEntries(BuildContext context) {
    final entries = <(_Section, String)>[
      (_Section.groups, '策略组'),
      (_Section.chain, '链式代理'),
      (_Section.rules, '分流规则'),
      (_Section.subscriptions, '订阅'),
      (_Section.settings, '设置'),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '高级功能',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (section, label) in entries)
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _section = section),
                    icon: Icon(section.icon, size: 18),
                    label: Text(label),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNodesPage(BuildContext context) {
    return _pageShell(context, '节点', [
      _buildNodeHeader(context),
      const SizedBox(height: 10),
      _buildNodeList(context),
      const SizedBox(height: 10),
      Text(
        '点节点设为手动选择；删除节点会同步清理策略组/链式引用。'
        '节点与订阅保存在本地，重启自动恢复。',
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ]);
  }

  Widget _buildSubscriptionsPage(BuildContext context) {
    final urls = _state.subscriptionUrls;
    return _pageShell(context, '订阅', [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            urls.isEmpty ? '暂无订阅' : '共 ${urls.length} 个订阅',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          FilledButton(
            onPressed: _busy ? null : _importSubscription,
            child: const Text('导入订阅'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (urls.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '还没有订阅。导入你自己的订阅链接后，节点会保存在本地，重启自动恢复；刷新订阅只替换该订阅的节点，手动添加的节点不受影响。',
            ),
          ),
        )
      else
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < urls.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  title: Text(urls[i], overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '节点 ${_nodes.where((n) => n.coreNode?.group == urls[i]).length} 个',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.refresh),
                        tooltip: '刷新订阅',
                        onPressed:
                            _busy ? null : () => _refreshSubscription(urls[i]),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: '删除订阅及其节点',
                        onPressed: () => _deleteSubscription(urls[i]),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
    ]);
  }

  Future<void> _refreshSubscription(String url) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(url);
      if (!mounted) return;
      setState(() {
        _nodes = [..._nodes.where((n) => n.coreNode?.group != url), ...nodes];
      });
      final note = _cleanupNodeRefs();
      _syncSelectionToState();
      await _applyChange('订阅已刷新，共 ${nodes.length} 个节点${note ?? ''}');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSubscription(String url) async {
    setState(() {
      _state.subscriptionUrls.remove(url);
      _nodes = _nodes.where((n) => n.coreNode?.group != url).toList();
    });
    final note = _cleanupNodeRefs();
    _syncSelectionToState();
    await _applyChange('已删除订阅及其节点${note ?? ''}');
  }

  Widget _buildGroupsPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _pageShell(context, '策略组', [
      Text(
        '连接时全部节点与策略组一起带进核心配置。自动选择组由核心 urltest '
        '周期测延迟选优；手动选择组用你选中的节点。链式代理开启时优先于策略组。',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      if (_nodes.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('还没有节点，先导入订阅或添加节点，策略组成员为全部节点。'),
          ),
        ),
      for (final group in _state.groups) ...[
        _buildGroupCard(context, group),
        const SizedBox(height: 12),
      ],
    ]);
  }

  Widget _buildGroupCard(BuildContext context, core.StrategyGroup group) {
    final scheme = Theme.of(context).colorScheme;
    final isAuto = group.kind == core.StrategyKind.auto;
    final active = _state.activeGroup?.id == group.id;
    final members = group.members(_coreNodes);
    final fastest = group.pickFastest(_coreNodes);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    group.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Chip(
                  label: Text(isAuto ? 'urltest 自动' : 'selector 手动'),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 8),
                if (active)
                  const Chip(
                    label: Text('使用中'),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: Color(0x1A0A7A55),
                    labelStyle: TextStyle(
                      color: AppColors.connectedGreen,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                else
                  OutlinedButton(
                    onPressed: _nodes.isEmpty
                        ? null
                        : () async {
                            _state.activeGroupId = group.id;
                            await _applyChange('已切换到「${group.name}」');
                          },
                    child: const Text('设为使用'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              isAuto
                  ? '成员 ${members.length} 个节点 · 核心每 ${group.intervalSeconds ~/ 60} 分钟测速选优'
                      '${fastest == null ? ' · 尚未测延迟' : ' · 当前最快 ${fastest.name} ${fastest.latencyMs} ms'}'
                  : '成员 ${members.length} 个节点 · 当前选中 ${_nodeNameById(group.selectedNodeId) ?? '未选'}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            if (isAuto)
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: (_busy || _nodes.isEmpty) ? null : _autoSelect,
                  icon: const Icon(Icons.speed, size: 18),
                  label: const Text('测延迟并选最快'),
                ),
              )
            else
              for (var i = 0; i < _nodes.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _nodes[i].coreNode?.id == group.selectedNodeId
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: _nodes[i].coreNode?.id == group.selectedNodeId
                        ? AppColors.connectedGreen
                        : scheme.onSurfaceVariant,
                  ),
                  title: Text(_nodes[i].name),
                  subtitle: Text(
                    '${_nodes[i].protocol} · ${_nodes[i].address}',
                  ),
                  trailing: Text(
                    _nodes[i].latencyMs == null
                        ? '—'
                        : '${_nodes[i].latencyMs} ms',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: latencyColor(context, _nodes[i].latencyMs),
                    ),
                  ),
                  onTap: () async {
                    _state.activeGroupId = group.id;
                    _selectNode(i);
                    await _applyChange('已切换到 ${_nodes[i].name}');
                  },
                ),
          ],
        ),
      ),
    );
  }

  /// 触发自动选择：真实测全部节点延迟，选最快并切到自动组。
  Future<void> _autoSelect() async {
    if (_busy || _nodes.isEmpty) return;
    setState(() => _busy = true);
    _showMessage('正在测全部节点延迟…');
    try {
      final updated = await _bridge.testAllLatency(_nodes);
      if (!mounted) return;
      _adoptLatency(updated);
      final auto = _state.groupByKind(core.StrategyKind.auto);
      final fastest = auto?.pickFastest(_coreNodes);
      if (auto == null || fastest == null) {
        _persist();
        _showMessage('全部节点测速失败，未切换（请检查网络后重试）');
        return;
      }
      final idx = _nodes.indexWhere((n) => n.coreNode?.id == fastest.id);
      _state.activeGroupId = auto.id;
      if (idx >= 0) _selectNode(idx);
      await _applyChange('自动选择：最快 ${fastest.name} ${fastest.latencyMs} ms');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildChainPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chain = _state.chain;
    final error = chain.validate(_coreNodes);
    return _pageShell(context, '链式代理', [
      Text(
        '两跳链式：流量先经入口节点，再经出口节点出网（sing-box detour 实现）。'
        '开启后优先于策略组。入口/出口暂不支持 WireGuard 节点。',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            SwitchListTile(
              title: const Text('开启链式代理'),
              subtitle: Text(
                chain.enabled
                    ? '${_nodeNameById(chain.entryNodeId) ?? '未选入口'} → '
                        '${_nodeNameById(chain.exitNodeId) ?? '未选出口'}'
                    : '关闭时按策略组/选中节点连接',
              ),
              value: chain.enabled,
              activeTrackColor: AppColors.connectedGreen,
              onChanged: _nodes.length < 2
                  ? null
                  : (value) async {
                      if (value) {
                        final check = core.ChainConfig(
                          enabled: true,
                          entryNodeId: chain.entryNodeId,
                          exitNodeId: chain.exitNodeId,
                        ).validate(_coreNodes);
                        if (check != null) {
                          _showMessage(check);
                          return;
                        }
                      }
                      setState(() => chain.enabled = value);
                      await _applyChange(value ? '链式代理已开启' : '链式代理已关闭');
                    },
            ),
            const Divider(height: 1),
            _nodePicker(
              label: '入口节点（第一跳）',
              selectedId: chain.entryNodeId,
              onPick: (id) async {
                setState(() => chain.entryNodeId = id);
                await _applyChange('入口节点已设为 ${_nodeNameById(id)}');
              },
            ),
            const Divider(height: 1),
            _nodePicker(
              label: '出口节点（第二跳）',
              selectedId: chain.exitNodeId,
              onPick: (id) async {
                setState(() => chain.exitNodeId = id);
                await _applyChange('出口节点已设为 ${_nodeNameById(id)}');
              },
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.swap_vert),
              title: const Text('入口 / 出口互换'),
              enabled: chain.entryNodeId != null && chain.exitNodeId != null,
              onTap: () async {
                setState(() {
                  final tmp = chain.entryNodeId;
                  chain.entryNodeId = chain.exitNodeId;
                  chain.exitNodeId = tmp;
                });
                await _applyChange('入口/出口已互换');
              },
            ),
          ],
        ),
      ),
      if (_nodes.length < 2) ...[
        const SizedBox(height: 10),
        Text(
          '链式代理需要至少 2 个节点，先导入订阅或添加节点。',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
      if (chain.enabled && error != null) ...[
        const SizedBox(height: 10),
        Text(
          error,
          style: const TextStyle(color: AppColors.latencyRed, fontSize: 13),
        ),
      ],
    ]);
  }

  Widget _nodePicker({
    required String label,
    required String? selectedId,
    required ValueChanged<String> onPick,
  }) {
    return ListTile(
      title: Text(label),
      subtitle: Text(_nodeNameById(selectedId) ?? '未选择'),
      trailing: PopupMenuButton<String>(
        icon: const Icon(Icons.arrow_drop_down),
        enabled: _nodes.isNotEmpty,
        onSelected: onPick,
        itemBuilder: (_) => [
          for (final n in _nodes)
            if (n.coreNode != null)
              PopupMenuItem(
                value: n.coreNode!.id,
                child: Text('${n.name} · ${n.protocol}'),
              ),
        ],
      ),
    );
  }

  Widget _buildRulesPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rules = _state.customRules;
    return _pageShell(context, '分流规则', [
      Text(
        '自定义规则排在内置规则（私有 IP 直连、国内直连、广告拦截等）之前优先命中。'
        'IP CIDR 规则对目标 IP 生效。规则保存在本地，重启自动恢复。',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _addRule,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('添加规则'),
        ),
      ),
      const SizedBox(height: 12),
      if (rules.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '暂无自定义规则。例：域名后缀 example.com → 直连；域名关键字 tracker → 拦截；IP CIDR 203.0.113.0/24 → 代理。',
            ),
          ),
        )
      else
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < rules.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  leading: Switch(
                    value: rules[i].enabled,
                    activeTrackColor: AppColors.connectedGreen,
                    onChanged: (value) async {
                      setState(() => rules[i].enabled = value);
                      await _applyChange(value ? '规则已启用' : '规则已停用');
                    },
                  ),
                  title: Text(
                    '${_ruleTypeLabel(rules[i].matchType)}：${rules[i].value}',
                  ),
                  subtitle: Text('动作：${rules[i].action.label}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '删除规则',
                    onPressed: () async {
                      final removed = rules[i];
                      setState(() => rules.removeAt(i));
                      await _applyChange('已删除规则 ${removed.value}');
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
    ]);
  }

  Future<void> _addRule() async {
    final rule = await showDialog<core.CustomRule>(
      context: context,
      builder: (_) => const _AddRuleDialog(),
    );
    if (rule == null || !mounted) return;
    setState(() => _state.customRules.add(rule));
    await _applyChange('已添加规则 ${rule.value} → ${rule.action.label}');
  }

  Widget _buildSettingsPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _pageShell(context, '设置', [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '主题',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              _themeSegmented(),
              const SizedBox(height: 16),
              _buildModeRow(context),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final section in [
              _Section.nodes,
              _Section.subscriptions,
              _Section.groups,
              _Section.chain,
              _Section.rules,
            ])
              ListTile(
                leading: Icon(section.icon),
                title: Text(section.label),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => _section = section),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '本地存储',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                '节点/订阅/主题/模式/TUN/策略组/链式/分流规则保存在：\n'
                '${widget.storage.path}\n'
                '（${widget.storage.note}）',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '关于',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'cnm13 · 威软科技多核心代理客户端\n'
                '核心 sing-box（GPL-3.0）\n'
                '不内置节点、不卖节点，请自备订阅或节点链接。',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _buildPerksEntry(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.redeem_outlined, color: AppColors.brandRed),
        title: const Text('薅羊毛'),
        subtitle: const Text('优惠信息见 weiruan.org 薅羊毛专栏'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => setState(() => _section = _Section.perks),
      ),
    );
  }
}

/// 导入订阅弹窗：智能识别订阅 URL / 节点链接 / 裸 base64 / 多行链接，
/// 只校验并返回文本，不联网；识别不了才报错并说明支持格式。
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
    final text = _controller.text.trim();
    if (core.classifyImportInput(text) == core.ImportKind.unknown) {
      setState(() => _error = '识别不了这个内容。${core.supportedImportFormats}');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入订阅'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 4,
        decoration: InputDecoration(
          labelText: '订阅链接 / 节点链接',
          hintText: 'https://… 订阅，或 vmess:// vless:// trojan:// ss:// '
              'hysteria2:// tuic:// socks:// 节点链接，可多行批量粘贴，'
              '裸 base64 的 vmess 内容也行',
          helperText: core.supportedImportFormats,
          helperMaxLines: 3,
          errorText: _error,
          errorMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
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

class _AddNodeDialog extends StatefulWidget {
  const _AddNodeDialog();
  @override
  State<_AddNodeDialog> createState() => _AddNodeDialogState();
}

class _AddNodeDialogState extends State<_AddNodeDialog> {
  final _controller = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (core.classifyImportInput(text) == core.ImportKind.unknown) {
      setState(() => _error = '识别不了这个内容。${core.supportedImportFormats}');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('添加节点'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 4,
        decoration: InputDecoration(
          labelText: '节点分享链接',
          hintText: 'vmess://… / vless://… / trojan://… / ss://… / '
              'hysteria2://… / tuic://… / socks://…，'
              '裸 base64 的 vmess 内容也行，可多行批量粘贴',
          helperText: core.supportedImportFormats,
          helperMaxLines: 3,
          errorText: _error,
          errorMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('添加')),
      ],
    );
  }
}

String _ruleTypeLabel(core.RuleMatchType type) => switch (type) {
      core.RuleMatchType.domainSuffix => '域名后缀',
      core.RuleMatchType.domainKeyword => '域名关键字',
      core.RuleMatchType.ipCidr => 'IP CIDR',
    };

/// 添加自定义分流规则弹窗：选匹配类型与动作，核心层校验通过才返回。
class _AddRuleDialog extends StatefulWidget {
  const _AddRuleDialog();

  @override
  State<_AddRuleDialog> createState() => _AddRuleDialogState();
}

class _AddRuleDialogState extends State<_AddRuleDialog> {
  final _controller = TextEditingController();
  core.RuleMatchType _matchType = core.RuleMatchType.domainSuffix;
  core.RuleAction _action = core.RuleAction.direct;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final rule = core.CustomRule(
      id: 'r${DateTime.now().microsecondsSinceEpoch}',
      matchType: _matchType,
      value: _controller.text.trim(),
      action: _action,
    );
    final error = rule.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(rule);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('添加分流规则'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<core.RuleMatchType>(
            showSelectedIcon: false,
            segments: [
              for (final type in core.RuleMatchType.values)
                ButtonSegment(value: type, label: Text(_ruleTypeLabel(type))),
            ],
            selected: {_matchType},
            onSelectionChanged: (selection) =>
                setState(() => _matchType = selection.first),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: _ruleTypeLabel(_matchType),
              hintText: switch (_matchType) {
                core.RuleMatchType.domainSuffix => 'example.com',
                core.RuleMatchType.domainKeyword => 'tracker',
                core.RuleMatchType.ipCidr => '203.0.113.0/24',
              },
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          SegmentedButton<core.RuleAction>(
            showSelectedIcon: false,
            segments: [
              for (final action in core.RuleAction.values)
                ButtonSegment(value: action, label: Text(action.label)),
            ],
            selected: {_action},
            onSelectionChanged: (selection) =>
                setState(() => _action = selection.first),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('添加')),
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
