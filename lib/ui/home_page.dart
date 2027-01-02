// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:math' as math;
import 'dart:io' show Platform, exit;
import 'dart:ui' show AppExitResponse;

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';
import 'dart:convert' show utf8;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'account_sync.dart';
import 'core_bridge.dart';
import 'persistence.dart';
import 'personal_center.dart';
import 'system_proxy.dart';
import 'theme.dart';
import 'tray_hotkey.dart';
import 'tun_admin.dart';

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
  logs('日志', Icons.terminal_outlined),
  perks('薅羊毛', Icons.redeem_outlined),
  profile('个人中心', Icons.account_circle_outlined),
  settings('设置', Icons.settings_outlined);

  const _Section(this.label, this.icon);

  final String label;
  final IconData icon;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.themeStyle,
    required this.onThemeStyleChanged,
    required this.state,
    required this.storage,
    required this.onSave,
    this.bridge,
  });

  final core.AppThemeStyle themeStyle;
  final ValueChanged<core.AppThemeStyle> onThemeStyleChanged;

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
    this.downHistory = const [],
  });

  final Duration duration;
  final TrafficStats? traffic;
  final double downRate;
  final double upRate;

  /// 下载速率历史（真实采样，M 版状态大卡流量曲线用；断开清零）。
  final List<double> downHistory;

  _LiveStats copyWith({
    Duration? duration,
    TrafficStats? traffic,
    double? downRate,
    double? upRate,
    List<double>? downHistory,
  }) =>
      _LiveStats(
        duration: duration ?? this.duration,
        traffic: traffic ?? this.traffic,
        downRate: downRate ?? this.downRate,
        upRate: upRate ?? this.upRate,
        downHistory: downHistory ?? this.downHistory,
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
  String _nodeQuery = '';
  final Set<String> _checkedNodeIds = {};
  bool _multiSelect = false;

  bool get _hasRealNodes => _nodes.isNotEmpty;
  core.AppState get _state => widget.state;

  /// 时长/流量局部刷新源；只有两张状态卡监听它。
  final ValueNotifier<_LiveStats> _live = ValueNotifier(const _LiveStats());
  DateTime? _connectedSince;
  TrafficStats? _prevTraffic;
  final List<double> _downHistory = [];
  DateTime? _prevTrafficAt;
  int _tickCount = 0;
  bool _trafficInFlight = false;
  final core.HealthTracker _health = core.HealthTracker();
  bool _probeInFlight = false;
  int _autoReconnectAttempts = 0;
  late final CoreBridge _bridge = widget.bridge ?? RealCoreBridge();

  /// Windows 托盘/全局热键（v0.6.0）；非 Windows 或初始化失败为 null/
  /// 未就绪，此时关窗走正常退出，绝不藏窗口。
  /// 账号同步（v0.7.0）：登录后节点/订阅/设置零知识加密同步。
  late final AccountSyncController _accountSync = AccountSyncController(
    accountFilePath: widget.storage.path
        .replaceAll(RegExp(r'[^/\\]+$'), 'cnm13-account.json'),
    state: _state,
    onMerged: _refreshFromState,
    showMessage: _showMessage,
  );
  WindowsTrayHotkey? _tray;
  AppLifecycleListener? _lifecycleListener;
  bool _appInBackground = false;
  bool? _batteryIgnored;
  bool _trayBalloonShown = false;
  bool _exiting = false;

  /// 断开/重连失败时清零时长与流量（只通知状态卡，不整页 setState）。
  void _resetLiveStats() {
    _connectedSince = null;
    _downHistory.clear();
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
    _nodes = _withDisplayNames(_state.nodes.map(NodeItem.fromCore).toList());
    _bridge.applySettings(_state.settings);
    final idx = _nodes.indexWhere(
      (n) => n.coreNode?.id == _state.selectedNodeId,
    );
    _selectedNodeIndex = idx < 0 ? 0 : idx;
    final bridge = _bridge;
    if (bridge is RealCoreBridge) {
      bridge.restoreSettings(mode: _mode, tun: _tunEnabled);
    }
    _syncTimer();
    // 关窗拦截：设置开启且托盘就绪时最小化到托盘，否则断开+落盘后退出。
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: _onExitRequested,
      // 后台停 1 秒 tick/探活/流量轮询：Flutter 引擎在后台继续
      // 每秒唤醒+每 20 秒探活，只会招 OEM 后台冻结/杀进程，
      // 探活结果在 Doze 下也不可信。回前台恢复并立即复探。
      onPause: () {
        _appInBackground = true;
        _timer?.cancel();
      },
      onHide: () {
        _appInBackground = true;
        _timer?.cancel();
      },
      onResume: () {
        _appInBackground = false;
        _syncTimer();
        if (_connected) unawaited(_probeHealth());
        unawaited(_refreshBatteryIgnored());
      },
      onShow: () {
        _appInBackground = false;
        _syncTimer();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_accountSync.load());
      unawaited(_initTray());
      _autoUpdateDueSubscriptions();
      unawaited(_restoreAndroidServiceState());
      unawaited(_refreshBatteryIgnored());
      if (_state.settings.checkUpdateOnStart) _checkUpdate(silent: true);
    });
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
    final newNodes = [
      for (final n in _nodes)
        if (n.coreNode != null) n.coreNode!,
    ];
    // 同步墓碑：本次消失的节点记删除时间，防多设备合并复活；
    // 重新出现的节点清墓碑。
    final newKeys = {for (final n in newNodes) n.stableKey};
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final old in _state.nodes) {
      if (!newKeys.contains(old.stableKey)) {
        _state.deletedNodeKeys[old.stableKey] = now;
      }
    }
    _state.deletedNodeKeys.removeWhere((k, _) => newKeys.contains(k));
    _state.nodes = newNodes;
    _state.syncUpdatedAtMs = now;
    unawaited(_saveWithFeedback());
    _accountSync.markDirty();
  }

  /// 同步合并/备份导入后，把状态刷回 UI（节点列表/模式/主题）。
  void _refreshFromState() {
    if (!mounted) return;
    setState(() {
      _mode = ProxyMode.fromCore(_state.mode);
      _nodes = _withDisplayNames(_state.nodes.map(NodeItem.fromCore).toList());
      final idx =
          _nodes.indexWhere((n) => n.coreNode?.id == _state.selectedNodeId);
      _selectedNodeIndex = idx < 0 ? 0 : idx;
    });
    widget.onThemeStyleChanged(_state.themeStyle);
    _bridge.applySettings(_state.settings);
    unawaited(_saveWithFeedback());
  }

  /// 启动 Windows 托盘/全局热键；失败只提示，应用照常运行。
  Future<void> _initTray() async {
    if (!WindowsTrayHotkey.supported) return;
    final tray = WindowsTrayHotkey(
      onAction: _onTrayAction,
      onHotkey: _onHotkeyPressed,
      onError: (message) {
        if (mounted) _showMessage(message);
      },
      // window_manager 拦截关窗后回调：设置开启藏托盘，否则真退出。
      onVisibilityChanged: (visible) {
        if (visible && _connected) {
          // 从托盘恢复：隐藏期探活失败不算数，清零后立即复探，
          // 并复核系统代理（被清掉会探活通但浏览器直连失效）。
          _health.reset();
          unawaited(_bridge.reassertSystemProxy());
          unawaited(_probeHealth());
        }
      },
      onCloseRequested: () {
        if (core.shouldMinimizeToTray(
          closeToTraySetting: _state.settings.closeToTray,
          trayReady: _tray?.ready ?? false,
        )) {
          _tray!.hideWindow(balloon: !_trayBalloonShown);
          _trayBalloonShown = true;
        } else {
          unawaited(_exitApp());
        }
      },
    );
    _tray = tray;
    // 第二进程双击 exe 唤醒：走托盘 showWindow（含状态同步）。
    WindowsSingleInstance.setWakeCallback(tray.showWindow);
    final spec = core.HotkeySpec.tryParse(_state.settings.hotkeySpec) ??
        core.HotkeySpec.defaultSpec;
    await tray.start(
      connected: _connected,
      modeIndex: _mode.index,
      modeLabels: [for (final m in ProxyMode.values) m.label],
      hotkeyEnabled: _state.settings.hotkeyEnabled,
      hotkey: spec,
    );
    if (tray.ready) _syncTray();
  }

  void _syncTray() {
    _tray?.updateState(connected: _connected, modeIndex: _mode.index);
  }

  void _onTrayAction(core.TrayAction action, int? modeIndex) {
    if (!mounted) return;
    switch (action) {
      case core.TrayAction.toggleConnection:
        _toggleFromTrayOrHotkey();
      case core.TrayAction.setMode:
        if (modeIndex != null &&
            modeIndex >= 0 &&
            modeIndex < ProxyMode.values.length) {
          unawaited(_setMode(ProxyMode.values[modeIndex]));
        }
      case core.TrayAction.exit:
        unawaited(_exitApp());
      case core.TrayAction.toggleWindow:
        break; // 显示/隐藏由托盘侧直接处理
    }
  }

  void _onHotkeyPressed() {
    if (mounted) _toggleFromTrayOrHotkey();
  }

  /// 托盘/热键开关代理：没节点时把窗口叫出来说明原因，
  /// 不在后台静默失败。
  void _toggleFromTrayOrHotkey() {
    if (!_connected && _nodes.isEmpty) {
      _tray?.showWindow();
      _showMessage('还没有节点，先导入订阅或添加节点再连接');
      return;
    }
    unawaited(_toggleConnection());
  }

  /// 切换代理模式（主页胶囊与托盘菜单共用同一路径）。
  Future<void> _setMode(ProxyMode mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _bridge.setProxyMode(mode);
      if (mounted) setState(() => _mode = mode);
      _state.mode = mode.coreMode;
      _persist();
      _syncTray();
    } catch (e) {
      if (mounted) _showError(e);
      _syncTray(); // 失败时把托盘菜单打勾同步回真实模式
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 关窗请求：托盘就绪且设置开启 → 藏到托盘继续运行；
  /// 否则断开代理、落盘、移除托盘图标后正常退出。
  Future<AppExitResponse> _onExitRequested() async {
    trayDiagnosticLog('main: exitRequested closeToTray='
        '${_state.settings.closeToTray} trayReady=${_tray?.ready ?? false}');
    if (core.shouldMinimizeToTray(
      closeToTraySetting: _state.settings.closeToTray,
      trayReady: _tray?.ready ?? false,
    )) {
      _tray!.hideWindow(balloon: !_trayBalloonShown);
      _trayBalloonShown = true;
      return AppExitResponse.cancel;
    }
    await _shutdownGracefully();
    return AppExitResponse.exit;
  }

  /// 托盘菜单「退出」：断开+落盘+移除托盘后结束进程。
  Future<void> _exitApp() async {
    if (_exiting) return;
    _exiting = true;
    await _shutdownGracefully();
    exit(0);
  }

  Future<void> _shutdownGracefully() async {
    // 无条件断开+恢复系统代理：界面状态与实际接管不一致时
    // 也不能把死端口留给浏览器（v1.0.2）。
    try {
      await _bridge.disconnect();
    } catch (_) {}
    _connected = false;
    try {
      await widget.onSave();
    } catch (_) {}
    _tray?.shutdown();
    _accountSync.dispose();
  }

  /// 给节点列表套自定义名（改名覆盖层，订阅刷新后也命中）。
  List<NodeItem> _withDisplayNames(List<NodeItem> items) => [
        for (final item in items)
          item.coreNode == null
              ? item
              : item.withName(_state.displayName(item.coreNode!)),
      ];

  void _refreshDisplayNames() {
    _nodes = _withDisplayNames(_nodes);
  }

  /// 安卓服务独立于 Activity 存活：重开界面时若 VPN 服务还在跑，
  /// UI 必须显示已连接（旧版恒 false，用户以为断了去重连，
  /// 反而把好连接拆了重建）。
  Future<void> _restoreAndroidServiceState() async {
    final bridge = _bridge;
    if (!Platform.isAndroid || bridge is! RealCoreBridge) return;
    final running = await bridge.androidServiceRunning();
    if (!mounted || !running || _connected) return;
    setState(() => _connected = true);
    _syncTimer();
    unawaited(_probeHealth());
  }

  Future<void> _refreshBatteryIgnored() async {
    final bridge = _bridge;
    if (!Platform.isAndroid || bridge is! RealCoreBridge) return;
    final ignored = await bridge.isIgnoringBatteryOptimizations();
    if (mounted && ignored != _batteryIgnored) {
      setState(() => _batteryIgnored = ignored);
    }
  }

  /// 到期订阅自动更新（设置了间隔且到期才拉，失败静默下次再试）。
  Future<void> _autoUpdateDueSubscriptions() async {
    for (final sub in _state.subscriptions) {
      if (!sub.dueForUpdate || !mounted) continue;
      try {
        await _refreshSubscription(sub.url, silent: true);
      } catch (_) {}
    }
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    final result = await _bridge.checkUpdate('1.1.10');
    if (!mounted) return;
    if (result == null) {
      if (!silent) _showMessage('已是最新版（或检查更新失败，网络不通时稍后再试）');
      return;
    }
    final (version, url) = result;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('有新版本'),
        content: SelectableText('cnm13 v$version 已发布。\n下载：$url'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (mounted) {
                Navigator.of(context).pop();
                _showMessage('下载链接已复制，粘贴到浏览器打开');
              }
            },
            child: const Text('复制下载链接'),
          ),
        ],
      ),
    );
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
      item.coreNode?.realLatencyMs = item.realLatencyMs;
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
  void _selectNode(int index, {bool reconnect = true}) {
    if (index < 0 || index >= _nodes.length) return;
    final changed = index != _selectedNodeIndex;
    setState(() => _selectedNodeIndex = index);
    _syncSelectionToState();
    _persist();
    // 已连接时切节点必须真重连，旧版只改 UI 标签、核心仍是旧
    // 节点（全链路审查）。调用方随后自行 _applyChange 时传 false。
    if (reconnect && changed && _connected) {
      unawaited(_applyChange('已切换到 ${_nodes[index].name}'));
    }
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
        settings: _state.settings,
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
    // 调用方可能已持有 _busy（刷新订阅/编辑节点/自动选择），
    // 旧版在此直接放弃重连、核心继续用旧配置。bridge 已串行化，
    // 这里照常重连，只管理自己获取的 busy 标记。
    final acquiredBusy = !_busy;
    if (acquiredBusy) setState(() => _busy = true);
    try {
      await _bridge.connect(_selectedNode, request: _buildRequest());
      if (mounted) _showMessage('$message，已重连生效');
    } catch (e) {
      if (!mounted) return;
      _resetLiveStats();
      setState(() => _connected = false);
      _showError(e);
    } finally {
      if (acquiredBusy && mounted) setState(() => _busy = false);
      _syncTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live.dispose();
    _lifecycleListener?.dispose();
    _tray?.shutdown();
    _accountSync.dispose();
    // 安卓 VPN 在独立前台服务里跑（对照 SFA：服务与 Activity
    // 生命周期解耦）。后台 Activity 被系统回收/划掉任务时
    // dispose 误拆 VPN，正是「后台连接不稳定」主因之一；
    // 安卓只由用户点断开或系统撤销时停。桌面端保持原行为。
    if (_connected && !Platform.isAndroid) _bridge.disconnect();
    super.dispose();
  }

  /// 1 秒 tick 只更新 [_live]（两张状态卡局部重建，整页不 setState）；
  /// 流量每 2 秒采一次，且只在主页可见时采，其它栏目不发请求。
  /// 速率按两次采样的真实间隔算，切栏目回来不会把积压流量算成尖峰。
  void _syncTimer() {
    _syncTray(); // 连接/断开/重连后同步托盘菜单与提示文字
    _timer?.cancel();
    if (!_connected || _appInBackground) return;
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
      // 健康探活每 20 秒经代理请求一次，防假连接静默（不分栏目）。
      if (_tickCount == 5 || _tickCount % 20 == 0) unawaited(_probeHealth());
    });
  }

  Future<void> _probeHealth() async {
    if (!_connected || _probeInFlight || _busy) return;
    _probeInFlight = true;
    try {
      final (ok, ms) = await _bridge.probeHealth();
      if (!mounted || !_connected) return;
      // 安卓探活走本地 mixed 代理、绕过 TUN，测的不是用户流量
      // 路径；探活偶发失败就 disconnect+connect 全量拆 VPN，
      // Chrome 全部 socket 立即 ERR_CONNECTION_ABORTED（v1.1.4
      // 真机「刚能打开后一秒就不行」嫌疑之一）。安卓只记状态
      // 提示、绝不自动拆连接，重连由用户手动触发。
      final shouldReconnect = _health.record(ok,
          ms: ms,
          allowReconnect: !Platform.isAndroid &&
              (_tray?.windowVisible ?? true));
      setState(() {});
      if (shouldReconnect) {
        if (_autoReconnectAttempts >= 3) {
          _showMessage('⚠ 探活连续失败且自动重连已达上限，请手动切节点/重连');
          return;
        }
        _autoReconnectAttempts++;
        _showMessage('⚠ 假连接：探活连续失败，自动重连核心…');
        try {
          await _bridge.disconnect();
        } catch (_) {}
        if (!mounted) return;
        try {
          await _bridge.connect(_selectedNode, request: _buildRequest());
          _health.reset();
          // 不因自检通过清零重连计数：自检走 mixed、绿了不代表
          // TUN 路径好，清零会让「失败→拆→自检绿→再失败」无限
          // flap，上限形同虚设。计数只在用户手动连接时清零。
          if (mounted) {
            setState(() => _connected = true);
            _showMessage(_bridge.selfTestOk == false
                ? '自动重连后自检仍未通过，请切节点再试'
                : '自动重连成功，已恢复真连通');
          }
        } catch (e) {
          if (mounted) {
            setState(() => _connected = false);
            _showError(e);
          }
        }
        _syncTimer();
      }
    } finally {
      _probeInFlight = false;
    }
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
      // 累计流量记账（总量+单节点，跨重启累计；每采样差值入账，
      // 持久化走普通保存队列，不每 2 秒强刷时靠退出兜底保存）。
      if (prev != null) {
        final upDelta = t.upTotal - prev.upTotal;
        final downDelta = t.downTotal - prev.downTotal;
        if (upDelta > 0 || downDelta > 0) {
          _state.addTraffic(
            upDelta < 0 ? 0 : upDelta,
            downDelta < 0 ? 0 : downDelta,
            node: _nodes.isEmpty ? null : _selectedNode.coreNode,
          );
        }
      }
      // 流量曲线只画真实采样速率，保留最近 40 个点（约 80 秒）。
      _downHistory.add(downRate);
      if (_downHistory.length > 40) {
        _downHistory.removeRange(0, _downHistory.length - 40);
      }
      final since = _connectedSince;
      _live.value = _LiveStats(
        duration: since == null ? _live.value.duration : now.difference(since),
        traffic: t,
        downRate: downRate,
        upRate: upRate,
        downHistory: List.unmodifiable(_downHistory),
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
        _health.reset();
        setState(() => _connected = false);
        final restoreError = _bridge.proxyRestoreError;
        if (restoreError != null) _showError(CoreException(restoreError));
      } else {
        _autoReconnectAttempts = 0; // 手动连接清零自动重连计数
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
          _nodes = _withDisplayNames(
              [..._nodes.where((n) => n.coreNode?.group != url), ...nodes]);
          var sub = _state.subscriptionByUrl(url);
          if (sub == null) {
            sub = core.SubscriptionInfo(url: url);
            _state.subscriptions.add(sub);
          }
          sub.lastUpdatedMs = DateTime.now().millisecondsSinceEpoch;
          final idx = _nodes.indexWhere((n) => n.coreNode?.group == url);
          _selectedNodeIndex = idx < 0 ? 0 : idx;
        } else {
          if (_nodes.isEmpty) _selectedNodeIndex = 0;
          _nodes = _withDisplayNames([..._nodes, ...nodes]);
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
        _nodes = _withDisplayNames([..._nodes, ...nodes]);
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
      // 宽屏按 E/H 效果图：左侧图标导航栏自带 logo，不再要顶部 AppBar；
      // 窄屏保留紧凑顶栏 + 底部导航（安卓自适应）。
      appBar: isWide
          ? null
          : AppBar(
              titleSpacing: 16,
              title: Row(
                children: [
                  Image.asset('assets/logo.png', width: 32, height: 32, cacheWidth: 96),
                  const SizedBox(width: 10),
                  const Text(
                    'cnm13',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: '个人中心',
                  icon: const Icon(Icons.account_circle_outlined),
                  onPressed: () => setState(() => _section = _Section.profile),
                ),
                PopupMenuButton<core.AppThemeStyle>(
                  tooltip: '主题',
                  icon: const Icon(Icons.palette_outlined),
                  initialValue: widget.themeStyle,
                  onSelected: widget.onThemeStyleChanged,
                  itemBuilder: (_) => [
                    for (final style in core.AppThemeStyle.values)
                      PopupMenuItem(value: style, child: Text(style.label)),
                  ],
                ),
              ],
            ),
      body: AppBackground(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isWide) _buildSidebar(context),
            Expanded(child: _buildSection(context)),
          ],
        ),
      ),
      bottomNavigationBar: isWide ? null : _buildBottomNav(),
    );
  }

  /// 四主题 + 跟随系统选择器（设置页/主页共用）。
  Widget _themeSegmented() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final style in core.AppThemeStyle.values)
          ChoiceChip(
            label: Text(style.label),
            selected: widget.themeStyle == style,
            onSelected: (_) => widget.onThemeStyleChanged(style),
          ),
      ],
    );
  }

  /// M 版左侧栏：logo + cnm13 + 版本、横排导航药丸（选中蓝底白字）、
  /// 底部系统代理开关卡（真实开关：开=自动接管，关=不接管，
  /// PAC 细项仍在设置页；切换走与设置页相同的保存/重连路径）。
  Widget _buildSidebar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppThemeTokens.of(context);
    final proxyMode = _state.settings.systemProxyMode;
    final proxyOn = proxyMode != core.SystemProxyMode.off;
    return SizedBox(
      width: 216,
      child: Material(
        color: tokens.sidebarColor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 20, 18, 6),
              child: Row(
                children: [
                  Image.asset('assets/logo.png',
                      width: 40, height: 40, cacheWidth: 120),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'cnm13',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurface,
                        ),
                      ),
                      Text(
                        'v1.1.10',
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  for (final section in _Section.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: _section == section
                            ? tokens.sidebarSelectedColor
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() => _section = section),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 11),
                            child: Row(
                              children: [
                                Icon(
                                  section.icon,
                                  size: 20,
                                  color: _section == section
                                      ? tokens.sidebarSelectedForeground
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  section.label,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: _section == section
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _section == section
                                        ? tokens.sidebarSelectedForeground
                                        : scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: AnimatedBuilder(
                animation: _accountSync,
                builder: (_, __) => Text(
                  _accountSync.statusText,
                  style: TextStyle(
                      fontSize: 10,
                      height: 1.4,
                      color: _accountSync.lastError != null
                          ? Colors.red
                          : scheme.onSurfaceVariant),
                ),
              ),
            ),
            // 系统代理开关卡（M 图左下）：状态与端口都是真实值。
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('系统代理',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      switch (proxyMode) {
                        core.SystemProxyMode.auto =>
                          '已开启 · ${_state.settings.mixedPort}',
                        core.SystemProxyMode.pac =>
                          'PAC · ${_state.settings.mixedPort}',
                        core.SystemProxyMode.off => '已关闭',
                      },
                      style: TextStyle(
                          fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    Switch(
                      value: proxyOn,
                      onChanged: (v) async {
                        setState(() => _state.settings.systemProxyMode = v
                            ? core.SystemProxyMode.auto
                            : core.SystemProxyMode.off);
                        await _saveSettings(
                            v ? '系统代理已开启（自动接管）' : '系统代理已关闭',
                            reconnect: true);
                      },
                    ),
                  ],
                ),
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
      _Section.logs => _buildLogsPage(context),
      _Section.perks => const _PlaceholderPage(
          title: '薅羊毛',
          message: '暂无数据。\n优惠信息见 weiruan.org 薅羊毛专栏。',
        ),
      _Section.profile => PersonalCenterPage(
          controller: _accountSync,
          state: _state,
          onDeleteNodes: _profileDeleteNodes,
          onDeleteSubscription: _deleteSubscription,
          onRenameNode: _profileRenameNode,
          onGoSettings: () => setState(() => _section = _Section.settings),
        ),
      _Section.settings => _buildSettingsPage(context),
    };
  }

  Widget _pageShell(BuildContext context, String title, List<Widget> children) {
    return ListView(
      padding: EdgeInsets.all(AppThemeTokens.of(context).pagePadding),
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
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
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
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    // 窄屏（安卓）走 M 版大圆钮主页；宽屏走侧栏+深色大卡+节点网格。
    if (!wide) return _buildMobileHome(context);
    // CustomScrollView + SliverGrid.builder：节点再多也只构建可见卡片，
    // 流量/时长仍走 _live 局部刷新，不牵连整页（性能不回退）。
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(AppThemeTokens.of(context).pagePadding, AppThemeTokens.of(context).pagePadding, AppThemeTokens.of(context).pagePadding, 0),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '主页',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _nodes.isEmpty
                                    ? '不内置节点、不卖节点，请自备订阅导入'
                                    : '${_state.subscriptions.length} 个订阅 · '
                                        '${_nodes.length} 个节点',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (wide) ...[
                          _themeSegmented(),
                          const SizedBox(width: 12),
                        ],
                        FilledButton.icon(
                          onPressed: _addNode,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('添加节点'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildConnectionCard(context),
                    const SizedBox(height: 20),
                    _buildNodeHeader(context),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
        ),
        _nodeGridSliver(context),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_state.subscriptionUrls.isNotEmpty) ...[
                      _buildImportedSubscriptions(context),
                      const SizedBox(height: 16),
                    ],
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
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// M 版安卓主页：深蓝星空渐变底、顶部 logo+模式钮、中央大圆环
  /// 电源钮（点按连接/断开，弧环随状态动画）、已连接状态+当前节点+
  /// 真延迟/真实速率、底部白色常用节点卡（收藏优先、其次低延迟，
  /// 点按选中）。下方保留导入/添加/高级入口，功能不丢。
  Widget _buildMobileHome(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 常用节点：收藏在前，其余按真延迟/TCP 延迟升序，未测排后。
    final order = [for (var i = 0; i < _nodes.length; i++) i]..sort((a, b) {
        final na = _nodes[a], nb = _nodes[b];
        final fa = na.coreNode?.favorite == true ? 0 : 1;
        final fb = nb.coreNode?.favorite == true ? 0 : 1;
        if (fa != fb) return fa - fb;
        final la = na.realLatencyMs ?? na.latencyMs ?? 1 << 30;
        final lb = nb.realLatencyMs ?? nb.latencyMs ?? 1 << 30;
        return la.compareTo(lb);
      });
    final common = order.take(8).toList();
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1B2450), Color(0xFF101736), Color(0xFF0B1128)],
            ),
          ),
          child: CustomPaint(
            painter: const _StarryPainter(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
              child: Column(
                children: [
                  Row(
                    children: [
                      Image.asset('assets/logo.png',
                          width: 34, height: 34, cacheWidth: 102),
                      const SizedBox(width: 9),
                      const Text('cnm13',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                      const Spacer(),
                      PopupMenuButton<ProxyMode>(
                        tooltip: '代理模式',
                        initialValue: _mode,
                        onSelected: _setMode,
                        itemBuilder: (_) => [
                          for (final mode in ProxyMode.values)
                            PopupMenuItem(
                                value: mode, child: Text(mode.label)),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 9),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2A3468),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(_mode.label,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  _PowerRing(
                    connected: _connected,
                    busy: _busy,
                    enabled: _nodes.isNotEmpty,
                    onTap: _toggleConnection,
                  ),
                  const SizedBox(height: 18),
                  ValueListenableBuilder<_LiveStats>(
                    valueListenable: _live,
                    builder: (context, live, _) {
                      final node = _nodes.isEmpty ? null : _selectedNode;
                      final ms = node?.realLatencyMs ?? node?.latencyMs;
                      return Column(
                        children: [
                          Text(
                            _busy
                                ? '处理中…'
                                : (_connected ? '已连接' : '未连接'),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: _connected
                                  ? AppColors.mGreen
                                  : const Color(0xFF9AA6C4),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _nodes.isEmpty
                                ? '还没有节点'
                                : (_connected
                                    ? _connectionLabel()
                                    : node!.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                color: Colors.white),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _nodes.isEmpty
                                ? '导入订阅或添加节点后点大圆钮连接'
                                : '${ms != null ? '$ms ms · ' : '延迟未测 · '}'
                                    '↓ ${_fmtBytes(live.downRate)}/s '
                                    '↑ ${_fmtBytes(live.upRate)}/s'
                                    '${_connected ? ' · ${_durationText(live.duration)}' : ''}',
                            style: const TextStyle(
                                fontSize: 13, color: Color(0xFF9AA6C4)),
                          ),
                          if (_connected)
                            Text(_health.label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _health.state == core.HealthState.ok
                                      ? AppColors.mGreen
                                      : const Color(0xFF9AA6C4),
                                )),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 22),
                  // 底部白色常用节点卡（M 图）：横排地区+延迟，点按选中。
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: _nodes.isEmpty
                        ? Column(
                            children: [
                              const Text('还没有节点',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF141A2E))),
                              const SizedBox(height: 6),
                              const Text('cnm13 不内置节点，请自备订阅导入',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF6B7590))),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                children: [
                                  FilledButton(
                                    onPressed:
                                        _busy ? null : _importSubscription,
                                    child: const Text('导入订阅'),
                                  ),
                                  OutlinedButton(
                                    onPressed: _busy ? null : _addNode,
                                    child: const Text('添加节点'),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : SizedBox(
                            height: 116,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: common.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 6),
                              itemBuilder: (context, i) {
                                final index = common[i];
                                final node = _nodes[index];
                                final ms =
                                    node.realLatencyMs ?? node.latencyMs;
                                final selected =
                                    index == _selectedNodeIndex;
                                return InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () => _selectNode(index),
                                  child: Container(
                                    width: 84,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? const Color(0xFFE8ECF8)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(node.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF141A2E))),
                                        const Spacer(),
                                        Text(
                                          ms != null ? '$ms' : '—',
                                          style: TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w800,
                                            color: latencyColor(context, ms),
                                          ),
                                        ),
                                        const Text('ms',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFF6B7590))),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton(
                      onPressed: _importSubscription,
                      child: const Text('导入订阅')),
                  OutlinedButton(
                      onPressed: _addNode, child: const Text('添加节点')),
                  OutlinedButton(
                      onPressed: _nodes.isEmpty ? null : _testAllLatency,
                      child: const Text('测全部延迟')),
                  OutlinedButton(
                      onPressed: () =>
                          setState(() => _section = _Section.nodes),
                      child: const Text('全部节点')),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('TUN', style: TextStyle(fontWeight: FontWeight.w700)),
                  _tunSwitch(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '系统代理 ${switch (_state.settings.systemProxyMode) {
                        core.SystemProxyMode.auto => '自动接管',
                        core.SystemProxyMode.pac => 'PAC',
                        core.SystemProxyMode.off => '不接管',
                      }} · ${_state.settings.mixedPort}',
                      style: TextStyle(
                          fontSize: 13, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_state.subscriptionUrls.isNotEmpty) ...[
                _buildImportedSubscriptions(context),
                const SizedBox(height: 14),
              ],
              _buildAdvancedEntries(context),
              const SizedBox(height: 14),
              _buildPerksEntry(context),
            ],
          ),
        ),
      ],
    );
  }

  /// M 版节点页分组列表（窄屏）：按订阅分组、圆形首字头像、
  /// 协议、右侧延迟彩色、选中打勾高亮；收藏/菜单/多选入口保留。
  Widget _buildNodeGroupedList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_nodes.isEmpty) return _nodeGridSliver(context);
    final visible = _visibleNodes;
    if (visible.isEmpty) return _nodeGridSliver(context);
    final groups = <String, List<(int, NodeItem)>>{};
    for (final item in visible) {
      groups.putIfAbsent(_subscriptionLabel(item.$2), () => []).add(item);
    }
    const avatarColors = [
      Color(0xFFFCE8E9),
      Color(0xFFE3EBFD),
      Color(0xFFFFF1D6),
      Color(0xFFE9E4FD),
      Color(0xFFDFF5EA),
      Color(0xFFFCE4F1),
    ];
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      sliver: SliverList.list(
        children: [
          for (final entry in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Text('${entry.key} · ${entry.value.length} 个',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant)),
            ),
            for (final (index, node) in entry.value)
              Builder(builder: (context) {
                final selected = index == _selectedNodeIndex;
                final ms = node.realLatencyMs ?? node.latencyMs;
                final coreNode = node.coreNode;
                final checked =
                    coreNode != null && _checkedNodeIds.contains(coreNode.id);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.10)
                        : scheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(
                          color: selected
                              ? AppColors.mBlue
                              : scheme.outline,
                          width: selected ? 1.6 : 1),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _multiSelect && coreNode != null
                          ? setState(() => checked
                              ? _checkedNodeIds.remove(coreNode.id)
                              : _checkedNodeIds.add(coreNode.id))
                          : _selectNode(index),
                      onLongPress: () => _renameNode(index),
                      child: Padding(
                        padding:
                            const EdgeInsets.fromLTRB(14, 12, 6, 12),
                        child: Row(
                          children: [
                            if (_multiSelect)
                              Checkbox(
                                value: checked,
                                onChanged: coreNode == null
                                    ? null
                                    : (v) => setState(() => v == true
                                        ? _checkedNodeIds.add(coreNode.id)
                                        : _checkedNodeIds
                                            .remove(coreNode.id)),
                              ),
                            CircleAvatar(
                              radius: 24,
                              backgroundColor: avatarColors[
                                  node.name.hashCode.abs() %
                                      avatarColors.length],
                              child: Text(
                                node.name.isEmpty
                                    ? '?'
                                    : String.fromCharCode(node.name.runes.first),
                                style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF141A2E)),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(node.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800)),
                                      ),
                                      if (selected) ...[
                                        const SizedBox(width: 6),
                                        const Icon(Icons.check,
                                            size: 18,
                                            color: AppColors.mBlue),
                                      ],
                                    ],
                                  ),
                                  Text(
                                    '${node.protocol} · ${node.address}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  ms != null ? '$ms ms' : '未测',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: latencyColor(context, ms),
                                  ),
                                ),
                                Text(
                                  node.realLatencyMs != null
                                      ? '真延迟'
                                      : 'TCP',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                            PopupMenuButton<String>(
                              tooltip: '节点操作',
                              padding: EdgeInsets.zero,
                              onSelected: (action) =>
                                  _nodeAction(action, index),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 'rename', child: Text('改名')),
                                PopupMenuItem(
                                    value: 'select', child: Text('设为当前')),
                                PopupMenuItem(
                                    value: 'latency',
                                    child: Text('测 TCP 延迟')),
                                PopupMenuItem(
                                    value: 'realLatency',
                                    child: Text('测真延迟（需已连接）')),
                                PopupMenuItem(
                                    value: 'copy', child: Text('复制分享链接')),
                                PopupMenuItem(
                                    value: 'qr', child: Text('二维码分享')),
                                PopupMenuItem(
                                    value: 'edit', child: Text('编辑链接')),
                                PopupMenuItem(
                                    value: 'editFields',
                                    child: Text('编辑字段')),
                                PopupMenuItem(
                                    value: 'favorite',
                                    child: Text('收藏/取消收藏')),
                                PopupMenuItem(
                                    value: 'delete', child: Text('删除节点')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }

  Widget _buildConnectionCard(BuildContext context) {
    // 只监听 _live：每秒时长更新只重建这张卡，不牵连整页/节点列表。
    return ValueListenableBuilder<_LiveStats>(
      valueListenable: _live,
      builder: (context, live, _) => _connectionCard(context, live),
    );
  }

  /// M 版深色状态大卡（桌面图）：当前代理组、上下行真实速率、
  /// 当前节点大字、协议·真延迟、绿色流量曲线（真实采样）、
  /// 模式钮（规则/全局/绕过大陆/直连四模式全保留）、连接/断开、
  /// TUN 开关与健康状态。无节点/未连接显示真实空状态，不写死示意数据。
  Widget _connectionCard(BuildContext context, _LiveStats live) {
    final active = _state.activeGroup;
    final groupLabel = _state.chain.enabled
        ? '链式代理'
        : (active != null && active.kind == core.StrategyKind.auto
            ? '当前代理组 · 自动选择'
            : '当前代理组 · 手动选择');
    final node = _nodes.isEmpty ? null : _selectedNode;
    final realMs = node?.realLatencyMs;
    final sub = _nodes.isEmpty
        ? '先导入订阅或添加节点'
        : '${node!.protocol}'
            '${realMs != null ? ' · 真延迟 $realMs ms' : (node.latencyMs != null ? ' · TCP ${node.latencyMs} ms' : ' · 延迟未测')}'
            '${_connected ? ' · 已连接 ${_durationText(live.duration)} · 127.0.0.1:${_state.settings.mixedPort}' : ''}';
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF131C36), AppColors.mNavy, Color(0xFF0C1428)],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(groupLabel,
                    style: const TextStyle(
                        fontSize: 13, color: Color(0xFF9AA6C4))),
              ),
              Text(
                _connected
                    ? '↓ ${_fmtBytes(live.downRate)}/s   ↑ ${_fmtBytes(live.upRate)}/s'
                    : '↓ —   ↑ —',
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _connected
                          ? _connectionLabel()
                          : (_nodes.isEmpty ? '还没有节点' : node!.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(sub,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFF9AA6C4))),
                    if (_connected) ...[
                      const SizedBox(height: 4),
                      Text(
                        _health.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _health.state == core.HealthState.ok
                              ? AppColors.mGreen
                              : (_health.state == core.HealthState.unknown
                                  ? const Color(0xFF9AA6C4)
                                  : AppColors.brandRedBright),
                        ),
                      ),
                    ],
                    if (_bridge.connectionStatus != null && _connected)
                      Text(_bridge.connectionStatus!,
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFF9AA6C4))),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 64,
                  child: CustomPaint(
                    painter: _TrafficSparklinePainter(live.downHistory),
                    child: live.downHistory.length < 2
                        ? const Align(
                            alignment: Alignment.centerRight,
                            child: Text('流量曲线待采样',
                                style: TextStyle(
                                    fontSize: 11, color: Color(0xFF64719A))),
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final mode in const [
                ProxyMode.rule,
                ProxyMode.global,
                ProxyMode.bypassMainland,
                ProxyMode.direct,
              ])
                ChoiceChip(
                  label: Text(mode.label),
                  selected: _mode == mode,
                  showCheckmark: false,
                  selectedColor: AppColors.brandRed,
                  backgroundColor: const Color(0xFF263154),
                  labelStyle: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700),
                  side: BorderSide.none,
                  onSelected: (_) => _setMode(mode),
                ),
              const SizedBox(width: 6),
              const Text('TUN',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700)),
              _tunSwitch(),
              Text(
                '累计 ↓ ${_fmtBytes((live.traffic?.downTotal ?? 0).toDouble())}'
                ' ↑ ${_fmtBytes((live.traffic?.upTotal ?? 0).toDouble())}',
                style:
                    const TextStyle(fontSize: 12, color: Color(0xFF9AA6C4)),
              ),
              FilledButton(
                onPressed:
                    (_busy || _nodes.isEmpty) ? null : _toggleConnection,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      _connected ? AppColors.brandRed : AppColors.mGreen,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 30, vertical: 16),
                ),
                child: Text(_busy ? '处理中…' : (_connected ? '断开' : '连接')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// TUN 开关（大卡/设置共用同一逻辑）：Windows 非管理员先提示提权重启。
  Widget _tunSwitch() {
    return Switch(
      value: _tunEnabled,
      onChanged: (value) async {
        if (value && Platform.isWindows && !await TunAdmin.isElevated()) {
          if (!mounted) return;
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('TUN 需要管理员权限'),
              content: const Text(core.tunElevationPrompt),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('以管理员身份重启')),
              ],
            ),
          );
          if (ok != true) return;
          _state.tunEnabled = true;
          _persist();
          try {
            await _bridge.disconnect();
          } catch (_) {}
          try {
            await TunAdmin.relaunchElevated();
          } catch (e) {
            if (mounted) _showError('提权重启失败：$e');
            return;
          }
          exit(0);
        }
        try {
          await _bridge.setTunEnabled(value);
          if (mounted) setState(() => _tunEnabled = value);
          _state.tunEnabled = value;
          _persist();
        } catch (e) {
          if (mounted) _showError(e);
        }
      },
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

  Widget _buildModeRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final proxyLabel = switch (_state.settings.systemProxyMode) {
      core.SystemProxyMode.auto => '自动接管',
      core.SystemProxyMode.pac => 'PAC',
      core.SystemProxyMode.off => '不接管',
    };
    return Wrap(
      spacing: 14,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<ProxyMode>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: scheme.primary,
            selectedForegroundColor: scheme.onPrimary,
            backgroundColor: scheme.surfaceContainerHighest,
            side: BorderSide(color: scheme.outline),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
          segments: [
            for (final mode in ProxyMode.values)
              ButtonSegment(value: mode, label: Text(mode.label)),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) => _setMode(selection.first),
        ),
        Text(
          '系统代理 $proxyLabel',
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('TUN', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(width: 6),
            _tunSwitch(),
          ],
        ),
      ],
    );
  }

  /// 当前展示的节点（搜索过滤+排序后），保留与 _nodes 的索引映射。
  List<(int, NodeItem)> get _visibleNodes {
    final coreNodes = _coreNodes;
    final filtered = core.filterNodes(coreNodes, _nodeQuery,
        displayName: _state.displayName);
    var sorted = core.sortNodes(filtered, _state.settings.nodeSort,
        displayName: _state.displayName);
    // 收藏置顶（保持组内原排序）。
    sorted = [
      ...sorted.where((n) => n.favorite),
      ...sorted.where((n) => !n.favorite),
    ];
    return [
      for (final n in sorted)
        (
          _nodes.indexWhere((item) => item.coreNode?.id == n.id),
          _nodes.firstWhere((item) => item.coreNode?.id == n.id),
        ),
    ];
  }

  Widget _buildNodeHeader(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _nodes.isEmpty ? '节点 · 暂无' : '节点 · 共 ${_nodes.length} 个',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            OutlinedButton(
              onPressed: _nodes.isEmpty ? null : _testAllLatency,
              child: const Text('测全部 TCP 延迟'),
            ),
            OutlinedButton(
              onPressed: _nodes.isEmpty ? null : _testAllRealLatency,
              child: const Text('测全部真延迟'),
            ),
            OutlinedButton(
              onPressed: _importSubscription,
              child: const Text('导入订阅'),
            ),
            OutlinedButton(
              onPressed: _importFromClipboard,
              child: const Text('剪贴板导入'),
            ),
            OutlinedButton(
              onPressed: _importFromFile,
              child: const Text('文件导入'),
            ),
            OutlinedButton(
              onPressed: _nodes.isEmpty ? null : _exportToFile,
              child: const Text('导出到文件'),
            ),
            FilledButton(onPressed: _addNode, child: const Text('+ 添加节点')),
            OutlinedButton(
              onPressed: _addNodeManually,
              child: const Text('手动填写'),
            ),
          ],
        ),
        if (_nodes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: '搜索节点名/协议/地址',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _nodeQuery = v),
                ),
              ),
              DropdownButton<core.NodeSortMode>(
                value: _state.settings.nodeSort,
                items: const [
                  DropdownMenuItem(
                      value: core.NodeSortMode.defaultOrder,
                      child: Text('默认排序')),
                  DropdownMenuItem(
                      value: core.NodeSortMode.latency, child: Text('按延迟')),
                  DropdownMenuItem(
                      value: core.NodeSortMode.name, child: Text('按名称')),
                  DropdownMenuItem(
                      value: core.NodeSortMode.protocol, child: Text('按协议')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _state.settings.nodeSort = v);
                  _persist();
                },
              ),
              OutlinedButton(
                onPressed: () => setState(() => _multiSelect = !_multiSelect),
                child: Text(_multiSelect ? '退出多选' : '多选'),
              ),
              if (_multiSelect) ...[
                OutlinedButton(
                  onPressed:
                      _checkedNodeIds.isEmpty ? null : _deleteCheckedNodes,
                  child: Text('删除选中 (${_checkedNodeIds.length})'),
                ),
                OutlinedButton(
                  onPressed: _checkedNodeIds.isEmpty
                      ? null
                      : () => _exportNodes(onlyChecked: true),
                  child: const Text('导出选中'),
                ),
              ],
              OutlinedButton(
                onPressed: _dedupeNodes,
                child: const Text('去重'),
              ),
              OutlinedButton(
                onPressed: () => _exportNodes(onlyChecked: false),
                child: const Text('导出全部链接'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _testAllLatency() async {
    _showMessage('正在测全部节点 TCP 延迟…');
    final updated = await _bridge.testAllLatency(_nodes);
    if (mounted) {
      _adoptLatency(_withDisplayNames(updated));
      _persist();
      _showMessage('TCP 延迟测试完成（通不代表能代理，真延迟点「测全部真延迟」）');
    }
  }

  Future<void> _testAllRealLatency() async {
    if (!_connected) {
      _showMessage('真延迟要经节点代理探测，先连接任意节点再测全部真延迟');
      return;
    }
    _showMessage('正在测全部节点真延迟（经代理请求 generate_204）…');
    final updated = await _bridge.testAllRealLatency(_nodes);
    if (!mounted) return;
    _adoptLatency(_withDisplayNames(updated));
    _persist();
    final okCount = updated.where((n) => n.realLatencyMs != null).length;
    _showMessage('真延迟测试完成：$okCount/${updated.length} 个节点真通，'
        '其余真延迟不可用已回退 TCP 握手测延迟（真延迟标「真 —」）');
  }

  /// 剪贴板导入：读剪贴板文本走智能识别（订阅/节点链接/批量）。
  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _showMessage('剪贴板是空的，先复制订阅或节点链接');
      return;
    }
    if (core.classifyImportInput(text) == core.ImportKind.unknown) {
      _showMessage('剪贴板内容识别不了。${core.supportedImportFormats}');
      return;
    }
    await _importText(text);
  }

  Future<void> _importText(String text) async {
    final isSubscription =
        core.classifyImportInput(text) == core.ImportKind.subscriptionUrl;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(text);
      if (!mounted) return;
      setState(() {
        if (isSubscription) {
          final url = text.trim();
          _nodes = _withDisplayNames(
              [..._nodes.where((n) => n.coreNode?.group != url), ...nodes]);
          var sub = _state.subscriptionByUrl(url);
          if (sub == null) {
            sub = core.SubscriptionInfo(url: url);
            _state.subscriptions.add(sub);
          }
          sub.lastUpdatedMs = DateTime.now().millisecondsSinceEpoch;
          final idx = _nodes.indexWhere((n) => n.coreNode?.group == url);
          _selectedNodeIndex = idx < 0 ? 0 : idx;
        } else {
          if (_nodes.isEmpty) _selectedNodeIndex = 0;
          _nodes = _withDisplayNames([..._nodes, ...nodes]);
        }
      });
      _syncSelectionToState();
      _persist();
      _showMessage(isSubscription
          ? '订阅导入成功，共 ${nodes.length} 个节点'
          : '已添加 ${nodes.length} 个节点');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _dedupeNodes() {
    final (kept, removed) = core.dedupeNodes(_coreNodes);
    if (removed == 0) {
      _showMessage('没有重复节点');
      return;
    }
    final keptIds = kept.map((n) => n.id).toSet();
    setState(() {
      _nodes = _nodes.where((n) => keptIds.contains(n.coreNode?.id)).toList();
    });
    _cleanupNodeRefs();
    _syncSelectionToState();
    _applyChange('已去重，删除 $removed 个重复节点');
  }

  Future<void> _exportNodes({required bool onlyChecked}) async {
    final targets = onlyChecked
        ? _coreNodes.where((n) => _checkedNodeIds.contains(n.id)).toList()
        : _coreNodes;
    final (text, skipped) =
        core.exportShareLinks(targets, displayName: _state.displayName);
    if (text.isEmpty) {
      _showMessage('没有可导出的节点链接');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _showMessage(
        '已复制 ${targets.length - skipped} 条节点链接到剪贴板${skipped > 0 ? '（$skipped 个 WireGuard 无分享链接格式已跳过）' : ''}');
  }

  /// 文件导入：选 .txt/.json/.yaml 等文本文件，内容走智能识别
  /// （订阅链接/节点链接/多行/base64/备份 JSON 都认）。
  Future<void> _importFromFile() async {
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(
            label: '节点/订阅/备份文件',
            extensions: ['txt', 'json', 'yaml', 'yml', 'cnm13bak']),
      ]);
      if (file == null || !mounted) return;
      final text = (await file.readAsString()).trim();
      if (text.isEmpty) {
        _showMessage('文件是空的');
        return;
      }
      // 备份 JSON 直接恢复配置，其余走节点导入。
      if (text.startsWith('{') && text.contains('"nodes"')) {
        final restored = core.AppState.importBackup(text);
        setState(() {
          _state.nodes = restored.nodes;
          _state.subscriptions = restored.subscriptions;
          _state.customNodeNames = restored.customNodeNames;
          _nodes =
              _withDisplayNames(_state.nodes.map(NodeItem.fromCore).toList());
          _selectedNodeIndex = 0;
        });
        _syncSelectionToState();
        _persist();
        _showMessage('已从文件恢复备份，共 ${_nodes.length} 个节点');
        return;
      }
      if (core.classifyImportInput(text) == core.ImportKind.unknown) {
        _showMessage('文件内容识别不了。${core.supportedImportFormats}');
        return;
      }
      await _importText(text);
    } catch (e) {
      if (mounted) _showMessage('文件导入失败：$e');
    }
  }

  /// 导出到文件：全部节点分享链接存 .txt（可再导入/发给其他设备）。
  Future<void> _exportToFile() async {
    final (text, skipped) =
        core.exportShareLinks(_coreNodes, displayName: _state.displayName);
    if (text.isEmpty) {
      _showMessage('没有可导出的节点链接');
      return;
    }
    try {
      final location = await getSaveLocation(
        acceptedTypeGroups: const [
          XTypeGroup(label: '节点链接', extensions: ['txt']),
        ],
        suggestedName: 'cnm13-nodes.txt',
      );
      if (location == null || !mounted) return;
      final file = XFile.fromData(utf8.encode(text),
          name: 'cnm13-nodes.txt', mimeType: 'text/plain');
      await file.saveTo(location.path);
      _showMessage(
          '已导出 ${_coreNodes.length - skipped} 条节点链接到 ${location.path}');
    } catch (e) {
      if (mounted) _showMessage('导出文件失败：$e');
    }
  }

  Future<void> _deleteCheckedNodes() async {
    final count = _checkedNodeIds.length;
    for (final n in _coreNodes) {
      if (_checkedNodeIds.contains(n.id)) _state.pruneCustomNameFor(n);
    }
    setState(() {
      _nodes = _nodes
          .where((n) => !_checkedNodeIds.contains(n.coreNode?.id))
          .toList();
      _checkedNodeIds.clear();
      _multiSelect = false;
    });
    final note = _cleanupNodeRefs();
    _syncSelectionToState();
    await _applyChange('已批量删除 $count 个节点${note ?? ''}');
  }

  /// 节点卡片网格（E 风）：SliverGrid.builder 懒加载，
  /// 节点再多也只构建可见卡片；空状态/无匹配走整行卡片。
  Widget _nodeGridSliver(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_nodes.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Card(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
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
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'cnm13 不内置节点、不卖节点。\n请导入你自己的订阅，或粘贴节点分享链接添加。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: scheme.onSurfaceVariant, height: 1.5),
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
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _importFromClipboard,
                            icon: const Icon(Icons.content_paste),
                            label: const Text('剪贴板导入'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final visible = _visibleNodes;
    if (visible.isEmpty) {
      return const SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('没有匹配的节点，换个搜索词试试。'),
            ),
          ),
        ),
      );
    }
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        // 居中限宽 1180，与上下区块对齐；列数随宽度自适应。
        final contentWidth = width > 1180 ? 1180.0 : width;
        final sidePadding = width > 1220 ? (width - 1180) / 2 : 20.0;
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sidePadding),
          sliver: Builder(
            builder: (context) {
              final columns = contentWidth >= 980
                  ? 3
                  : contentWidth >= 620
                      ? 2
                      : 1;
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  mainAxisExtent: 184,
                ),
                itemCount: visible.length,
                itemBuilder: (context, i) =>
                    _buildNodeCard(context, visible[i].$1, scheme),
              );
            },
          ),
        );
      },
    );
  }

  /// 节点所属订阅的展示名（备注优先，无备注显示「订阅」，手动节点为空）。
  String _subscriptionLabel(NodeItem node) {
    final group = node.coreNode?.group;
    if (group == null || group.isEmpty) return '手动添加';
    for (final sub in _state.subscriptions) {
      if (sub.url == group) {
        return sub.remark.trim().isNotEmpty ? sub.remark.trim() : '订阅';
      }
    }
    return '订阅';
  }

  /// 单张节点卡（M 版）：名称/协议·订阅/延迟弧环/使用中绿标，
  /// 收藏/改名/⋮菜单入口全保留，选中蓝边框。
  /// 点选设为当前、长按改名（v0.4.0 入口全保留）。
  Widget _buildNodeCard(BuildContext context, int index, ColorScheme scheme) {
    final node = _nodes[index];
    final selected = index == _selectedNodeIndex;
    final latency = node.latencyMs;
    final coreNode = node.coreNode;
    final checked = coreNode != null && _checkedNodeIds.contains(coreNode.id);
    final tokens = AppThemeTokens.of(context);
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        side: BorderSide(
          color: selected ? AppColors.mBlue : scheme.outline,
          width: selected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _multiSelect && coreNode != null
            ? setState(() => checked
                ? _checkedNodeIds.remove(coreNode.id)
                : _checkedNodeIds.add(coreNode.id))
            : _selectNode(index),
        onLongPress: () => _renameNode(index),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (_multiSelect)
                    SizedBox(
                      width: 32,
                      height: 32,
                      child: Checkbox(
                        value: checked,
                        onChanged: coreNode == null
                            ? null
                            : (v) => setState(() => v == true
                                ? _checkedNodeIds.add(coreNode.id)
                                : _checkedNodeIds.remove(coreNode.id)),
                      ),
                    ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.mBlue : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      core.nodeBadge(node.name, node.protocol),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color:
                            selected ? Colors.white : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(
                      coreNode?.favorite == true
                          ? Icons.star
                          : Icons.star_border,
                      size: 19,
                      color: coreNode?.favorite == true
                          ? const Color(0xFFF5A623)
                          : scheme.onSurfaceVariant,
                    ),
                    tooltip: '收藏/取消收藏',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _nodeAction('favorite', index),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    tooltip: '改名',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _renameNode(index),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '节点操作',
                    padding: EdgeInsets.zero,
                    onSelected: (action) => _nodeAction(action, index),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('改名')),
                      PopupMenuItem(value: 'select', child: Text('设为当前')),
                      PopupMenuItem(value: 'latency', child: Text('测 TCP 延迟')),
                      PopupMenuItem(
                          value: 'realLatency', child: Text('测真延迟（需已连接）')),
                      PopupMenuItem(value: 'copy', child: Text('复制分享链接')),
                      PopupMenuItem(value: 'qr', child: Text('二维码分享')),
                      PopupMenuItem(value: 'edit', child: Text('编辑链接')),
                      PopupMenuItem(value: 'editFields', child: Text('编辑字段')),
                      PopupMenuItem(value: 'favorite', child: Text('收藏/取消收藏')),
                      PopupMenuItem(value: 'delete', child: Text('删除节点')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '${node.protocol} · ${_subscriptionLabel(node)} · ${node.address}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (selected && _connected)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.mint,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          '使用中',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.connectedGreen,
                          ),
                        ),
                      )
                    else
                      Text(
                        selected ? '已选中' : '',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
                        ),
                      ),
                    const Spacer(),
                    _LatencyRing(
                      latencyMs: node.realLatencyMs ?? latency,
                      label: node.realLatencyMs != null
                          ? '真 ms'
                          : (latency != null ? 'TCP ms' : '未测'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _nodeAction(String action, int index) async {
    switch (action) {
      case 'rename':
        await _renameNode(index);
      case 'select':
        _selectNode(index);
        _showMessage('已设为当前节点：${_nodes[index].name}');
      case 'latency':
        _showMessage('正在测 ${_nodes[index].name} 延迟…');
        final updated = await _bridge.testAllLatency([_nodes[index]]);
        if (!mounted) return;
        final ms = updated.single.latencyMs;
        setState(() {
          _nodes[index] = _withDisplayNames(updated).single;
          _nodes[index].coreNode?.latencyMs = ms;
        });
        _persist();
        _showMessage(ms == null
            ? '${_nodes[index].name} 测不通（TCP 连不上服务器端口）'
            : '${_nodes[index].name} 延迟 $ms ms');
      case 'realLatency':
        if (!_connected) {
          _showMessage('真连接延迟要在已连接时测（经核心探测），先连接再测');
          return;
        }
        _showMessage('正在测真延迟（经代理 generate_204）…');
        final ms = await _bridge.testRealLatency(_nodes[index]);
        if (mounted) {
          setState(() {
            _nodes[index] = _nodes[index].withRealLatency(ms);
            _nodes[index].coreNode?.realLatencyMs = ms;
          });
          _persist();
          _showMessage(ms == null
              ? '${_nodes[index].name} 真延迟超时/测不到，节点可能不通（TCP 通不代表能代理）'
              : '${_nodes[index].name} 真延迟 $ms ms');
        }
      case 'copy':
        await _copyNodeLink(index);
      case 'qr':
        await _showNodeQr(index);
      case 'edit':
        await _editNodeLink(index);
      case 'editFields':
        await _editNodeFields(index);
      case 'favorite':
        final n = _nodes[index].coreNode;
        if (n != null) {
          n.favorite = !n.favorite;
          setState(() {});
          _persist();
          _showMessage(n.favorite ? '已收藏 ${_nodes[index].name}' : '已取消收藏');
        }
      case 'delete':
        await _deleteNode(index);
    }
  }

  Future<void> _copyNodeLink(int index) async {
    final node = _nodes[index].coreNode;
    final link = node?.toShareLink(displayName: _nodes[index].name);
    if (link == null) {
      _showMessage('这个协议没有通用分享链接格式（如 WireGuard），复制不了');
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    _showMessage('已复制 ${_nodes[index].name} 的分享链接');
  }

  Future<void> _showNodeQr(int index) async {
    final node = _nodes[index].coreNode;
    final link = node?.toShareLink(displayName: _nodes[index].name);
    if (link == null) {
      _showMessage('这个协议没有通用分享链接格式，生成不了二维码');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(_nodes[index].name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: link, size: 240),
            const SizedBox(height: 10),
            const Text('用手机客户端扫码导入', style: TextStyle(fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 节点改名（手动/订阅都行）：写自定义名覆盖层立即落盘，
  /// 订阅刷新不覆盖；取消不改数据；空名不允许；重名允许并提示。
  Future<void> _renameNode(int index) async {
    if (index < 0 || index >= _nodes.length) return;
    final item = _nodes[index];
    final node = item.coreNode;
    if (node == null) return;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameNodeDialog(
        currentName: item.name,
        originalName: node.name,
        hasCustomName: _state.hasCustomName(node),
      ),
    );
    if (result == null || !mounted) return; // 取消：不改数据
    if (!_state.renameNode(node, result)) {
      _showMessage('名字不能为空');
      return;
    }
    setState(_refreshDisplayNames);
    _persist();
    final duplicate = _nodes.where((n) => n.name == result.trim()).length > 1;
    _showMessage(
        '已改名为「${result.trim()}」，重启和订阅刷新都保留${duplicate ? '（与另一节点重名，靠地址区分）' : ''}');
  }

  /// 编辑节点链接：预填当前分享链接，改后重新解析替换原节点，
  /// 保留 id（选中/策略组/链式引用不断）与自定义名，改为手动节点
  /// （不再被订阅刷新覆盖）。
  Future<void> _editNodeLink(int index) async {
    final item = _nodes[index];
    final node = item.coreNode;
    if (node == null) return;
    final current = node.toShareLink(displayName: item.name) ?? '';
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _EditNodeLinkDialog(initial: current),
    );
    if (text == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final parsed = await _bridge.importSubscription(text);
      if (!mounted) return;
      if (parsed.length != 1 || parsed.single.coreNode == null) {
        _showMessage('编辑链接一次只能放一个节点，解析到 ${parsed.length} 个');
        return;
      }
      final replacement = parsed.single.coreNode!;
      final oldKey = node.stableKey;
      final custom = _state.customNodeNames.remove(oldKey);
      replacement.id = node.id;
      replacement.group = null;
      if (custom != null) {
        _state.customNodeNames[replacement.stableKey] = custom;
      }
      setState(() {
        _nodes[index] = NodeItem.fromCore(replacement,
            displayName: _state.displayName(replacement));
      });
      _syncSelectionToState();
      await _applyChange('节点链接已更新：${_nodes[index].name}');
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addNodeManually() async {
    final node = await showDialog<core.ProxyNode>(
      context: context,
      builder: (_) => const _NodeEditorDialog(),
    );
    if (node == null || !mounted) return;
    setState(() {
      _nodes = _withDisplayNames([..._nodes, NodeItem.fromCore(node)]);
      if (_nodes.length == 1) _selectedNodeIndex = 0;
    });
    _syncSelectionToState();
    _persist();
    _showMessage('已添加节点 ${node.name}');
  }

  Future<void> _editNodeFields(int index) async {
    final item = _nodes[index];
    final node = item.coreNode;
    if (node == null) return;
    final edited = await showDialog<core.ProxyNode>(
      context: context,
      builder: (_) => _NodeEditorDialog(existing: node),
    );
    if (edited == null || !mounted) return;
    final custom = _state.customNodeNames.remove(node.stableKey);
    edited.id = node.id;
    edited.group = null;
    edited.favorite = node.favorite;
    if (custom != null) {
      _state.customNodeNames[edited.stableKey] = custom;
    }
    setState(() {
      _nodes[index] =
          NodeItem.fromCore(edited, displayName: _state.displayName(edited));
    });
    _syncSelectionToState();
    await _applyChange('节点已更新：${_nodes[index].name}');
  }

  Future<void> _deleteNode(int index) async {
    if (index < 0 || index >= _nodes.length) return;
    final name = _nodes[index].name;
    final removed = _nodes[index].coreNode;
    setState(() {
      _nodes = [..._nodes]..removeAt(index);
      if (index < _selectedNodeIndex) _selectedNodeIndex--;
    });
    if (removed != null) _state.pruneCustomNameFor(removed);
    final note = _cleanupNodeRefs();
    _syncSelectionToState();
    await _applyChange('已删除节点 $name${note ?? ''}');
  }

  /// 个人中心批量删节点（v0.8.4）：走核心 deleteNodesByIds
  /// 写同步墓碑，再刷 UI 列表/清理引用/落盘+标记待同步，
  /// 与节点页删除同一条路径，登录时删减同步到其他设备。
  Future<int> _profileDeleteNodes(Set<String> ids) async {
    _state.nodes = _coreNodes;
    final removed = _state.deleteNodesByIds(ids);
    if (removed == 0) return 0;
    setState(() {
      _nodes = _withDisplayNames(_state.nodes.map(NodeItem.fromCore).toList());
    });
    final note = _cleanupNodeRefs();
    _syncSelectionToState();
    await _applyChange('已删除 $removed 个节点${note ?? ''}'
        '${_accountSync.loggedIn ? '，将同步到其他设备' : ''}');
    return removed;
  }

  /// 个人中心改名：自定义名覆盖层，立即落盘+待同步。
  bool _profileRenameNode(core.ProxyNode node, String newName) {
    if (!_state.renameNode(node, newName)) {
      _showMessage('名字不能为空');
      return false;
    }
    setState(_refreshDisplayNames);
    _persist();
    _showMessage('已改名为「${newName.trim()}」，重启和订阅刷新都保留');
    return true;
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
                for (final sub in _state.subscriptions)
                  InputChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(sub.displayName,
                          overflow: TextOverflow.ellipsis),
                    ),
                    onDeleted: () => _deleteSubscription(sub.url),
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
      (_Section.logs, '日志'),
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
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(AppThemeTokens.of(context).pagePadding, AppThemeTokens.of(context).pagePadding, AppThemeTokens.of(context).pagePadding, 0),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      MediaQuery.sizeOf(context).width >= 900
                          ? '节点'
                          : '选择节点',
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 14),
                    _buildNodeHeader(context),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
        ),
        MediaQuery.sizeOf(context).width >= 900
            ? _nodeGridSliver(context)
            : _buildNodeGroupedList(context),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          sliver: SliverToBoxAdapter(
            child: Text(
              '点卡片设为当前；星标收藏、铅笔/长按改名（订阅刷新不覆盖）；'
              '⋮ 菜单有测延迟/真连接延迟/复制链接/二维码/编辑/删除。'
              '节点与订阅保存在本地，重启自动恢复。',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSubscriptionsPage(BuildContext context) {
    final subs = _state.subscriptions;
    return _pageShell(context, '订阅', [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            subs.isEmpty ? '暂无订阅' : '共 ${subs.length} 个订阅',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          FilledButton(
            onPressed: _busy ? null : _importSubscription,
            child: const Text('导入订阅'),
          ),
          OutlinedButton(
            onPressed: _busy || subs.isEmpty ? null : _refreshAllSubscriptions,
            child: const Text('全部更新'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (subs.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '还没有订阅。导入你自己的订阅链接后，节点会保存在本地，重启自动恢复；刷新订阅只替换该订阅的节点，手动添加的节点和节点改名都不受影响。',
            ),
          ),
        )
      else
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < subs.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  title: Text(subs[i].displayName,
                      overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '节点 ${_nodes.where((n) => n.coreNode?.group == subs[i].url).length} 个'
                    '${subs[i].group.isNotEmpty ? ' · 分组 ${subs[i].group}' : ''}'
                    '${subs[i].autoUpdateHours > 0 ? ' · 每 ${subs[i].autoUpdateHours} 小时自动更新' : ''}'
                    '\n${subs[i].url}'
                    '${subs[i].lastUpdatedMs == null ? '' : '\n上次更新 ${DateTime.fromMillisecondsSinceEpoch(subs[i].lastUpdatedMs!).toString().substring(0, 16)}'}',
                    overflow: TextOverflow.ellipsis,
                    maxLines: 3,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.refresh),
                        tooltip: '更新订阅',
                        onPressed: _busy
                            ? null
                            : () => _refreshSubscription(subs[i].url),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: '编辑备注/自动更新',
                        onPressed: () => _editSubscription(subs[i]),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: '删除订阅及其节点',
                        onPressed: () => _deleteSubscription(subs[i].url),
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

  Future<void> _refreshAllSubscriptions() async {
    for (final sub in [..._state.subscriptions]) {
      if (!mounted) return;
      await _refreshSubscription(sub.url, silent: true);
    }
    if (mounted) _showMessage('全部订阅已更新');
  }

  Future<void> _editSubscription(core.SubscriptionInfo sub) async {
    final result = await showDialog<core.SubscriptionInfo>(
      context: context,
      builder: (_) => _EditSubscriptionDialog(sub: sub),
    );
    if (result == null || !mounted) return;
    setState(() {
      sub.remark = result.remark;
      sub.group = result.group;
      sub.autoUpdateHours = result.autoUpdateHours;
    });
    _persist();
    _showMessage('订阅设置已保存');
  }

  Future<void> _refreshSubscription(String url, {bool silent = false}) async {
    if (_busy && !silent) return;
    setState(() => _busy = true);
    try {
      final nodes = await _bridge.importSubscription(url);
      if (!mounted) return;
      setState(() {
        _nodes = _withDisplayNames(
            [..._nodes.where((n) => n.coreNode?.group != url), ...nodes]);
      });
      final sub = _state.subscriptionByUrl(url);
      if (sub != null) {
        sub.lastUpdatedMs = DateTime.now().millisecondsSinceEpoch;
      }
      final note = _cleanupNodeRefs();
      _syncSelectionToState();
      await _applyChange('订阅已更新，共 ${nodes.length} 个节点（改名保留）${note ?? ''}');
    } catch (e) {
      if (mounted && !silent) _showError(e);
      if (silent) rethrow;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSubscription(String url) async {
    for (final n in _coreNodes.where((n) => n.group == url)) {
      _state.pruneCustomNameFor(n);
    }
    setState(() {
      _state.subscriptions.removeWhere((s) => s.url == url);
      _state.deletedSubUrls[url] = DateTime.now().millisecondsSinceEpoch;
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
                      '${fastest == null ? ' · 尚未测延迟' : ' · 当前最快 ${_state.displayName(fastest)} ${fastest.latencyMs} ms'}'
                  : '成员 ${members.length} 个节点 · 当前选中 ${_nodeNameById(group.selectedNodeId) ?? '未选'}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed:
                    _nodes.isEmpty ? null : () => _editGroupMembers(group),
                icon: const Icon(Icons.group_outlined, size: 18),
                label: Text(group.nodeIds.isEmpty
                    ? '成员：全部节点（点此限定）'
                    : '成员：已限定 ${group.nodeIds.length} 个（点此编辑）'),
              ),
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

  Future<void> _editGroupMembers(core.StrategyGroup group) async {
    final selected = <String>{
      if (group.nodeIds.isEmpty)
        ..._coreNodes.map((n) => n.id)
      else
        ...group.nodeIds,
    };
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('${group.name} · 成员'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('全选 = 全部节点（新导入自动进组）；取消勾选则限定成员。',
                      style: TextStyle(fontSize: 12)),
                  for (final item in _nodes)
                    if (item.coreNode != null)
                      CheckboxListTile(
                        dense: true,
                        title: Text(item.name),
                        subtitle: Text('${item.protocol} · ${item.address}'),
                        value: selected.contains(item.coreNode!.id),
                        onChanged: (v) => setLocal(() => v == true
                            ? selected.add(item.coreNode!.id)
                            : selected.remove(item.coreNode!.id)),
                      ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(selected),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      group.nodeIds = result.length >= _coreNodes.length ? [] : result.toList();
    });
    await _applyChange('「${group.name}」成员已更新');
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
      if (idx >= 0) _selectNode(idx, reconnect: false);
      await _applyChange(
          '自动选择：最快 ${_state.displayName(fastest)} ${fastest.latencyMs} ms');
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
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton.icon(
            onPressed: _addRule,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('添加规则'),
          ),
          OutlinedButton(
            onPressed: () => _addRulePreset(core.RuleMatchType.domainSuffix,
                'google.com', core.RuleAction.proxy),
            child: const Text('预设：Google 走代理'),
          ),
          OutlinedButton(
            onPressed: () => _addRulePreset(
                core.RuleMatchType.domainKeyword, 'ads', core.RuleAction.block),
            child: const Text('预设：拦截 ads 域名'),
          ),
          OutlinedButton(
            onPressed: () => _addRulePreset(core.RuleMatchType.ipCidr,
                '192.168.0.0/16', core.RuleAction.direct),
            child: const Text('预设：局域网直连'),
          ),
        ],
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
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_upward, size: 18),
                        tooltip: '上移（优先命中）',
                        onPressed: i == 0
                            ? null
                            : () async {
                                setState(() {
                                  final r = rules.removeAt(i);
                                  rules.insert(i - 1, r);
                                });
                                await _applyChange('规则顺序已调整');
                              },
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_downward, size: 18),
                        tooltip: '下移',
                        onPressed: i == rules.length - 1
                            ? null
                            : () async {
                                setState(() {
                                  final r = rules.removeAt(i);
                                  rules.insert(i + 1, r);
                                });
                                await _applyChange('规则顺序已调整');
                              },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: '删除规则',
                        onPressed: () async {
                          final removed = rules[i];
                          setState(() => rules.removeAt(i));
                          await _applyChange('已删除规则 ${removed.value}');
                        },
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

  Future<void> _addRulePreset(
      core.RuleMatchType type, String value, core.RuleAction action) async {
    if (_state.customRules
        .any((r) => r.matchType == type && r.value == value)) {
      _showMessage('这条预设规则已经有了');
      return;
    }
    setState(() => _state.customRules.add(core.CustomRule(
          id: 'r${DateTime.now().microsecondsSinceEpoch}',
          matchType: type,
          value: value,
          action: action,
        )));
    await _applyChange('已添加预设规则 $value → ${action.label}');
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

  Widget _buildLogsPage(BuildContext context) {
    final logs = _bridge.logs;
    return _pageShell(context, '日志', [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton(
            onPressed: () => setState(() {}),
            child: const Text('刷新'),
          ),
          OutlinedButton(
            onPressed: logs.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(
                        ClipboardData(text: logs.join('\n')));
                    _showMessage('日志已复制');
                  },
            child: const Text('复制日志'),
          ),
          OutlinedButton(
            onPressed: () {
              _bridge.clearLogs();
              setState(() {});
            },
            child: const Text('清空'),
          ),
          OutlinedButton(
            onPressed: _showConfig,
            child: const Text('查看核心配置'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: SelectableText(
            logs.isEmpty
                ? '暂无日志。连接后核心日志会显示在这里（级别可在设置里调，默认 warn 只记警告和错误）。'
                : logs.join('\n'),
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
          ),
        ),
      ),
    ]);
  }

  Future<void> _showConfig() async {
    final config = _bridge.lastConfigJson;
    if (config == null) {
      _showMessage('还没生成过配置，先连接一次再看');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('核心配置 JSON'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: SelectableText(config,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: config));
              _showMessage('配置已复制');
            },
            child: const Text('复制/导出'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _runDiagnose() async {
    _showMessage('正在诊断…');
    final lines = await _bridge.diagnose(connected: _connected);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('一键诊断'),
        content: SelectableText(lines.join('\n')),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: lines.join('\n')));
              _showMessage('诊断报告已复制');
            },
            child: const Text('复制报告'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _runSpeedTest() async {
    if (!_connected) {
      _showMessage('先连接节点再测速（测速走代理流量）');
      return;
    }
    _showMessage('正在测速（经代理下载约 10MB）…');
    try {
      final mbps = await _bridge.speedTestMbps();
      if (mounted) {
        _showMessage(
            '下载速度约 ${mbps.toStringAsFixed(1)} Mbps（${(mbps / 8).toStringAsFixed(1)} MB/s）');
      }
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  /// 设置变更统一落盘+同步 bridge；已连接时提示下次连接/立即重连。
  Future<void> _saveSettings(String message, {bool reconnect = false}) async {
    final error = _state.settings.validate();
    if (error != null) {
      _showMessage(error);
      return;
    }
    _bridge.applySettings(_state.settings);
    if (reconnect && _connected) {
      await _applyChange(message);
    } else {
      _persist();
      _showMessage(_connected ? '$message（下次连接生效）' : message);
    }
  }

  Widget _buildSettingsPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = _state.settings;
    Widget switchTile(String title, String subtitle, bool value,
        ValueChanged<bool> onChanged) {
      return SwitchListTile(
        title: Text(title),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
        value: value,
        onChanged: onChanged,
      );
    }

    return _pageShell(context, '设置', [
      // 账号登录排设置第一项（用户 2027-01-01 拍板，随 v1.1.1）。
      AccountSyncCard(
        controller: _accountSync,
        onOpenProfile: () => setState(() => _section = _Section.profile),
      ),
      if (Platform.isAndroid) ...[
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.battery_saver_outlined),
            title: const Text('后台运行（电池优化）'),
            subtitle: Text(
              _batteryIgnored == true
                  ? '已允许后台运行，锁屏/切后台连接更稳'
                  : '未放行：系统可能在后台冻结或杀掉连接，点此允许',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: _batteryIgnored == true
                ? const Icon(Icons.check_circle_outline)
                : const Icon(Icons.chevron_right),
            onTap: () async {
              final bridge = _bridge;
              if (bridge is RealCoreBridge) {
                await bridge.requestIgnoreBatteryOptimizations();
                await Future<void>.delayed(const Duration(seconds: 1));
                await _refreshBatteryIgnored();
              }
            },
          ),
        ),
      ],
      const SizedBox(height: 12),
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
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('入站与系统代理',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ListTile(
                title: const Text('混合代理端口'),
                subtitle: Text('当前 ${settings.mixedPort}（HTTP/SOCKS 共用）'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  final v =
                      await _editTextSetting('混合代理端口', '${settings.mixedPort}');
                  final port = int.tryParse(v ?? '');
                  if (port == null) return;
                  setState(() => settings.mixedPort = port);
                  await _saveSettings('端口已改为 $port', reconnect: true);
                },
              ),
              switchTile(
                  '允许局域网连接', '同 WiFi 设备可把代理指向本机 IP:端口', settings.allowLan,
                  (v) async {
                setState(() => settings.allowLan = v);
                await _saveSettings(v ? '已允许局域网连接' : '已关闭局域网连接',
                    reconnect: true);
              }),
              switchTile('流量嗅探', '从 TLS/HTTP 还原域名做分流（建议开）', settings.sniff,
                  (v) async {
                setState(() => settings.sniff = v);
                await _saveSettings(v ? '嗅探已开' : '嗅探已关', reconnect: true);
              }),
              switchTile(
                  'UDP 转发', '关掉后 UDP 流量被拦截（游戏/QUIC 受影响）', settings.udpEnabled,
                  (v) async {
                setState(() => settings.udpEnabled = v);
                await _saveSettings(v ? 'UDP 已开' : 'UDP 已关', reconnect: true);
              }),
              ListTile(
                title: const Text('系统代理（Windows）'),
                subtitle: Text(switch (settings.systemProxyMode) {
                  core.SystemProxyMode.auto => '自动接管：浏览器全走代理',
                  core.SystemProxyMode.pac => 'PAC：国内直连、其余走代理',
                  core.SystemProxyMode.off => '不接管：手动指向本地代理',
                }),
                trailing: DropdownButton<core.SystemProxyMode>(
                  value: settings.systemProxyMode,
                  items: const [
                    DropdownMenuItem(
                        value: core.SystemProxyMode.auto, child: Text('自动')),
                    DropdownMenuItem(
                        value: core.SystemProxyMode.pac, child: Text('PAC')),
                    DropdownMenuItem(
                        value: core.SystemProxyMode.off, child: Text('关闭')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => settings.systemProxyMode = v);
                    await _saveSettings('系统代理模式已切换', reconnect: true);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('DNS',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ListTile(
                title: const Text('远程 DNS（经代理，防污染）'),
                subtitle: Text(settings.remoteDnsServer),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  final v = await _editTextSetting(
                      '远程 DNS 服务器', settings.remoteDnsServer);
                  if (v == null || v.trim().isEmpty) return;
                  setState(() => settings.remoteDnsServer = v.trim());
                  await _saveSettings('远程 DNS 已更新', reconnect: true);
                },
              ),
              ListTile(
                title: const Text('本地 DNS（国内域名直连解析）'),
                subtitle: Text(settings.localDnsServer),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  final v = await _editTextSetting(
                      '本地 DNS 服务器', settings.localDnsServer);
                  if (v == null || v.trim().isEmpty) return;
                  setState(() => settings.localDnsServer = v.trim());
                  await _saveSettings('本地 DNS 已更新', reconnect: true);
                },
              ),
              ListTile(
                title: const Text('解析策略'),
                trailing: DropdownButton<String>(
                  value: settings.dnsStrategy,
                  items: const [
                    DropdownMenuItem(
                        value: 'prefer_ipv4', child: Text('优先 IPv4')),
                    DropdownMenuItem(
                        value: 'prefer_ipv6', child: Text('优先 IPv6')),
                    DropdownMenuItem(value: 'ipv4_only', child: Text('仅 IPv4')),
                    DropdownMenuItem(value: 'ipv6_only', child: Text('仅 IPv6')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => settings.dnsStrategy = v);
                    await _saveSettings('DNS 策略已更新', reconnect: true);
                  },
                ),
              ),
              ListTile(
                title: const Text('更新 GeoIP/GeoSite 规则集'),
                subtitle: const Text('清理缓存，下次连接重新下载最新规则集'),
                trailing: const Icon(Icons.refresh),
                onTap: () async {
                  await _bridge.clearRuleCache();
                  _showMessage('规则集缓存已清理，下次连接自动下载最新 Geo 数据');
                },
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('代理核心',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ListTile(
                title: const Text('核心选择'),
                subtitle: Text(settings.coreKind == core.CoreKind.xray
                    ? 'Xray：支持 XHTTP/mKCP/REALITY（Windows）；TUIC/AnyTLS 不支持'
                    : 'sing-box：默认核心，全协议支持；XHTTP/mKCP 需切 Xray'),
                trailing: DropdownButton<core.CoreKind>(
                  value: settings.coreKind,
                  items: const [
                    DropdownMenuItem(
                        value: core.CoreKind.singBox, child: Text('sing-box')),
                    DropdownMenuItem(
                        value: core.CoreKind.xray, child: Text('Xray')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => settings.coreKind = v);
                    await _saveSettings('核心已切换为 ${v.label}', reconnect: true);
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  '安卓只有 sing-box 核心，选 Xray 时安卓连接会提示切回；'
                  '核心选择是设备专属设置，不参与账号同步。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('高级',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              switchTile(
                  'Mux 多路复用', '服务端须支持 sing-box mux，不支持会连不上', settings.multiplex,
                  (v) async {
                setState(() => settings.multiplex = v);
                await _saveSettings(v ? 'Mux 已开' : 'Mux 已关', reconnect: true);
              }),
              switchTile('TCP Fast Open', '省重复连接一个 RTT，个别网络不兼容可关',
                  settings.tcpFastOpen, (v) async {
                setState(() => settings.tcpFastOpen = v);
                await _saveSettings(v ? 'TFO 已开' : 'TFO 已关', reconnect: true);
              }),
              switchTile('TLS Fragment', '分片 ClientHello 抗 SNI 阻断，个别节点不兼容',
                  settings.tlsFragment, (v) async {
                setState(() => settings.tlsFragment = v);
                await _saveSettings(v ? 'Fragment 已开' : 'Fragment 已关',
                    reconnect: true);
              }),
              ListTile(
                title: const Text('日志级别'),
                subtitle: const Text('warn 省资源；排障时调 info/debug'),
                trailing: DropdownButton<String>(
                  value: settings.logLevel,
                  items: const [
                    DropdownMenuItem(value: 'warn', child: Text('warn')),
                    DropdownMenuItem(value: 'info', child: Text('info')),
                    DropdownMenuItem(value: 'debug', child: Text('debug')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => settings.logLevel = v);
                    await _saveSettings('日志级别已更新', reconnect: true);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      if (WindowsTrayHotkey.supported) ...[
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('托盘与热键（Windows）',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                switchTile('关闭窗口最小化到托盘', '关窗后在托盘继续运行，单击托盘图标恢复；关掉则关窗退出',
                    settings.closeToTray, (v) async {
                  setState(() => settings.closeToTray = v);
                  await _saveSettings(v ? '关窗最小化到托盘已开' : '关窗将直接退出');
                }),
                switchTile('全局热键', '在任意窗口按热键开关代理连接', settings.hotkeyEnabled,
                    (v) async {
                  final spec = core.HotkeySpec.tryParse(settings.hotkeySpec) ??
                      core.HotkeySpec.defaultSpec;
                  if (_tray?.ready ?? false) {
                    final ok = await _tray!.updateHotkey(spec, enabled: v);
                    if (!ok) {
                      _showMessage('热键 $spec 注册失败，可能被其他程序占用');
                      return;
                    }
                  }
                  setState(() => settings.hotkeyEnabled = v);
                  await _saveSettings(v ? '全局热键已开（$spec）' : '全局热键已关');
                }),
                ListTile(
                  title: const Text('热键组合'),
                  subtitle:
                      Text('当前 ${settings.hotkeySpec}（点击修改，如 Ctrl+Shift+P）'),
                  trailing: const Icon(Icons.keyboard_outlined),
                  onTap: _editHotkey,
                ),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('通用',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              switchTile(
                  '开机自启（Windows）', '登录 Windows 后自动启动 cnm13', settings.autoStart,
                  (v) async {
                final ok = await WindowsAutoStart.setEnabled(v);
                if (!ok) {
                  _showMessage('开机自启设置失败（仅 Windows 支持）');
                  return;
                }
                setState(() => settings.autoStart = v);
                await _saveSettings(v ? '开机自启已开' : '开机自启已关');
              }),
              switchTile('启动时检查更新', '有新版弹窗提示下载链接', settings.checkUpdateOnStart,
                  (v) async {
                setState(() => settings.checkUpdateOnStart = v);
                await _saveSettings(v ? '检查更新已开' : '检查更新已关');
              }),
              ListTile(
                title: const Text('立即检查更新'),
                subtitle: const Text('当前 v1.1.10'),
                trailing: const Icon(Icons.system_update_outlined),
                onTap: () => _checkUpdate(),
              ),
              ListTile(
                title: const Text('一键诊断'),
                subtitle: const Text('节点连通/系统代理/出口 IP/DNS 自检'),
                trailing: const Icon(Icons.health_and_safety_outlined),
                onTap: _runDiagnose,
              ),
              ListTile(
                title: const Text('一键恢复系统代理'),
                subtitle: const Text('浏览器打不开网页时点此恢复接管前设置'),
                trailing: const Icon(Icons.settings_backup_restore_outlined),
                onTap: () async {
                  try {
                    final msg = await _bridge.restoreSystemProxyNow();
                    _showMessage(msg);
                  } catch (e) {
                    _showMessage('恢复失败：$e');
                  }
                },
              ),
              ListTile(
                title: const Text('下载测速'),
                subtitle: const Text('经代理下载约 10MB 算速度（需已连接）'),
                trailing: const Icon(Icons.speed_outlined),
                onTap: _runSpeedTest,
              ),
              ListTile(
                title: const Text('备份配置'),
                subtitle: const Text('复制完整配置 JSON（节点/订阅/设置/改名）'),
                trailing: const Icon(Icons.backup_outlined),
                onTap: () async {
                  await Clipboard.setData(
                      ClipboardData(text: _state.exportBackup()));
                  _showMessage('配置备份已复制到剪贴板，粘贴保存好（内含节点凭据，别外传）');
                },
              ),
              ListTile(
                title: const Text('恢复配置'),
                subtitle: const Text('粘贴备份 JSON 恢复（覆盖当前配置）'),
                trailing: const Icon(Icons.restore_outlined),
                onTap: _restoreBackup,
              ),
              ListTile(
                title: const Text('累计流量'),
                subtitle: Text(
                    '下载 ${core.formatBytes(_state.totalDownBytes)} · 上传 ${core.formatBytes(_state.totalUpBytes)}（跨重启累计）'),
                trailing: TextButton(
                  onPressed: () {
                    setState(() {
                      _state.totalUpBytes = 0;
                      _state.totalDownBytes = 0;
                      _state.nodeTrafficBytes.clear();
                    });
                    _persist();
                    _showMessage('累计流量已清零');
                  },
                  child: const Text('清零'),
                ),
              ),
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
              _Section.logs,
              _Section.profile,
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
                '节点/订阅/改名/主题/模式/TUN/策略组/链式/分流规则/设置保存在：\n'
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
                'cnm13 v1.1.10 · 威软科技多核心代理客户端\n'
                '核心 sing-box（GPL-3.0）+ Xray-core（MPL-2.0，Windows）\n'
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

  /// 修改全局热键：先校验规格，再向系统注册；冲突则保留旧热键并提示，
  /// 不保存坏规格、不崩溃。
  Future<void> _editHotkey() async {
    final settings = _state.settings;
    final controller = TextEditingController(text: settings.hotkeySpec);
    String? error;
    final spec = await showDialog<core.HotkeySpec>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('全局热键组合'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: '如 Ctrl+Shift+P',
                  errorText: error,
                  helperText: '必须含 Ctrl 或 Alt；主键支持字母/数字/F1-F12 等',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in const [
                    'Ctrl+Shift+P',
                    'Ctrl+Alt+P',
                    'Ctrl+Shift+C',
                    'Alt+F9',
                  ])
                    ActionChip(
                      label: Text(preset),
                      onPressed: () => setDialogState(() {
                        controller.text = preset;
                        error = null;
                      }),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  Navigator.of(dialogContext)
                      .pop(core.HotkeySpec.parse(controller.text));
                } on FormatException catch (e) {
                  setDialogState(() => error = e.message);
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (spec == null || !mounted) return;
    if (settings.hotkeyEnabled && (_tray?.ready ?? false)) {
      final ok = await _tray!.updateHotkey(spec, enabled: true);
      if (!mounted) return;
      if (!ok) {
        _showMessage('热键 $spec 注册失败，可能被其他程序占用，已保留旧热键 '
            '${settings.hotkeySpec}');
        return;
      }
    }
    setState(() => settings.hotkeySpec = spec.toString());
    await _saveSettings('全局热键已改为 $spec');
  }

  Future<String?> _editTextSetting(String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _restoreBackup() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('恢复配置'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: '粘贴备份 JSON',
            helperText: '会覆盖当前节点/订阅/设置，恢复前建议先备份当前配置。',
            helperMaxLines: 2,
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      final restored = core.AppState.importBackup(text);
      setState(() {
        _state.nodes = restored.nodes;
        _state.subscriptions = restored.subscriptions;
        _state.customNodeNames = restored.customNodeNames;
        _state.settings = restored.settings;
        _state.selectedNodeId = restored.selectedNodeId;
        _state.setThemeStyle(restored.themeStyle);
        _state.mode = restored.mode;
        _state.tunEnabled = restored.tunEnabled;
        _state.groups = restored.groups;
        _state.activeGroupId = restored.activeGroupId;
        _state.chain = restored.chain;
        _state.customRules = restored.customRules;
        _state.totalUpBytes = restored.totalUpBytes;
        _state.totalDownBytes = restored.totalDownBytes;
        _state.nodeTrafficBytes = restored.nodeTrafficBytes;
        _mode = ProxyMode.fromCore(_state.mode);
        _tunEnabled = _state.tunEnabled;
        _nodes =
            _withDisplayNames(_state.nodes.map(NodeItem.fromCore).toList());
        final idx =
            _nodes.indexWhere((n) => n.coreNode?.id == _state.selectedNodeId);
        _selectedNodeIndex = idx < 0 ? 0 : idx;
      });
      _bridge.applySettings(_state.settings);
      await _applyChange('配置已恢复，共 ${_nodes.length} 个节点');
    } catch (e) {
      _showMessage('恢复失败：备份内容不对（$e）');
    }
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
            Image.asset('assets/logo.png', width: 64, height: 64, cacheWidth: 192),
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

/// 节点改名弹窗：预填当前展示名，空名校验，取消返回 null 不改数据；
/// 有自定义名时可一键恢复原名（返回原名，覆盖层自动清除）。
class _RenameNodeDialog extends StatefulWidget {
  const _RenameNodeDialog({
    required this.currentName,
    required this.originalName,
    required this.hasCustomName,
  });

  final String currentName;
  final String originalName;
  final bool hasCustomName;

  @override
  State<_RenameNodeDialog> createState() => _RenameNodeDialogState();
}

class _RenameNodeDialogState extends State<_RenameNodeDialog> {
  late final _controller = TextEditingController(text: widget.currentName);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '名字不能为空');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('节点改名'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: '节点名称',
          helperText: '原名：${widget.originalName}。改名重启和订阅刷新都保留。',
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        if (widget.hasCustomName)
          TextButton(
            onPressed: () => Navigator.of(context).pop(widget.originalName),
            child: const Text('恢复原名'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

/// 编辑节点链接弹窗：预填分享链接全文。
class _EditNodeLinkDialog extends StatefulWidget {
  const _EditNodeLinkDialog({required this.initial});
  final String initial;

  @override
  State<_EditNodeLinkDialog> createState() => _EditNodeLinkDialogState();
}

class _EditNodeLinkDialogState extends State<_EditNodeLinkDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (core.classifyImportInput(text) == core.ImportKind.unknown ||
        core.classifyImportInput(text) == core.ImportKind.subscriptionUrl) {
      setState(() => _error = '请放一条节点分享链接（不是订阅链接）。');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑节点链接'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 4,
        decoration: InputDecoration(
          labelText: '节点分享链接',
          helperText: '保存后替换原节点并改为手动节点，订阅刷新不再覆盖它。',
          helperMaxLines: 2,
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

/// 编辑订阅：备注/分组/自动更新间隔。
class _EditSubscriptionDialog extends StatefulWidget {
  const _EditSubscriptionDialog({required this.sub});
  final core.SubscriptionInfo sub;

  @override
  State<_EditSubscriptionDialog> createState() =>
      _EditSubscriptionDialogState();
}

class _EditSubscriptionDialogState extends State<_EditSubscriptionDialog> {
  late final _remark = TextEditingController(text: widget.sub.remark);
  late final _group = TextEditingController(text: widget.sub.group);
  late int _hours = widget.sub.autoUpdateHours;

  @override
  void dispose() {
    _remark.dispose();
    _group.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑订阅'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _remark,
            decoration: const InputDecoration(
              labelText: '备注（显示名）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _group,
            decoration: const InputDecoration(
              labelText: '分组',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _hours,
            decoration: const InputDecoration(
              labelText: '自动更新',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 0, child: Text('不自动更新')),
              DropdownMenuItem(value: 6, child: Text('每 6 小时')),
              DropdownMenuItem(value: 12, child: Text('每 12 小时')),
              DropdownMenuItem(value: 24, child: Text('每 24 小时')),
            ],
            onChanged: (v) => setState(() => _hours = v ?? 0),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(core.SubscriptionInfo(
            url: widget.sub.url,
            remark: _remark.text.trim(),
            group: _group.text.trim(),
            autoUpdateHours: _hours,
            lastUpdatedMs: widget.sub.lastUpdatedMs,
          )),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 手动添加/编辑节点字段表单（对照 v2rayN 逐协议表单的常用字段子集；
/// 冷门字段仍走分享链接导入/编辑链接）。
class _NodeEditorDialog extends StatefulWidget {
  const _NodeEditorDialog({this.existing});
  final core.ProxyNode? existing;

  @override
  State<_NodeEditorDialog> createState() => _NodeEditorDialogState();
}

class _NodeEditorDialogState extends State<_NodeEditorDialog> {
  late core.Protocol _protocol =
      widget.existing?.protocol ?? core.Protocol.vless;
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _server =
      TextEditingController(text: widget.existing?.server ?? '');
  late final _port =
      TextEditingController(text: '${widget.existing?.port ?? 443}');
  late final _uuid = TextEditingController(text: widget.existing?.uuid ?? '');
  late final _password =
      TextEditingController(text: widget.existing?.password ?? '');
  late final _method =
      TextEditingController(text: widget.existing?.method ?? 'aes-256-gcm');
  late final _network =
      TextEditingController(text: widget.existing?.network ?? 'tcp');
  late final _path = TextEditingController(text: widget.existing?.path ?? '');
  late final _host = TextEditingController(text: widget.existing?.host ?? '');
  late final _sni = TextEditingController(text: widget.existing?.sni ?? '');
  late bool _tls = widget.existing?.tls ?? true;
  late bool _insecure = widget.existing?.insecure ?? false;
  String? _error;

  @override
  void dispose() {
    for (final c in [
      _name,
      _server,
      _port,
      _uuid,
      _password,
      _method,
      _network,
      _path,
      _host,
      _sni,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _v(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  void _submit() {
    final port = int.tryParse(_port.text.trim());
    if (_server.text.trim().isEmpty ||
        port == null ||
        port < 1 ||
        port > 65535) {
      setState(() => _error = '服务器和端口（1-65535）必填且要合法');
      return;
    }
    final node = core.ProxyNode(
      id: widget.existing?.id ?? 'n${DateTime.now().microsecondsSinceEpoch}',
      name: _name.text.trim().isEmpty
          ? '${_server.text.trim()}:$port'
          : _name.text.trim(),
      protocol: _protocol,
      server: _server.text.trim(),
      port: port,
      uuid: _v(_uuid),
      password: _v(_password),
      method: _protocol == core.Protocol.shadowsocks ? _v(_method) : null,
      network: _v(_network) ?? 'tcp',
      path: _v(_path),
      host: _v(_host),
      tls: _tls,
      sni: _v(_sni),
      insecure: _insecure,
      flow: widget.existing?.flow,
      alpn: widget.existing?.alpn,
      fingerprint: widget.existing?.fingerprint,
      publicKey: widget.existing?.publicKey,
      shortId: widget.existing?.shortId,
      obfs: widget.existing?.obfs,
      obfsPassword: widget.existing?.obfsPassword,
      congestion: widget.existing?.congestion,
      alterId: widget.existing?.alterId,
      security: widget.existing?.security,
    );
    Navigator.of(context).pop(node);
  }

  Widget _field(String label, TextEditingController c, {bool obscure = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? '手动添加节点' : '编辑节点'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<core.Protocol>(
                initialValue: _protocol,
                decoration: const InputDecoration(
                  labelText: '协议',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final p in core.Protocol.values)
                    if (p != core.Protocol.wireguard)
                      DropdownMenuItem(value: p, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() => _protocol = v ?? _protocol),
              ),
              const SizedBox(height: 10),
              _field('名称（备注）', _name),
              _field('服务器地址', _server),
              _field('端口', _port),
              _field('UUID / 用户名', _uuid),
              _field('密码', _password, obscure: true),
              if (_protocol == core.Protocol.shadowsocks)
                _field('加密方式 method', _method),
              _field('传输 network（tcp/ws/grpc/h2/httpupgrade）', _network),
              _field('路径 path / serviceName', _path),
              _field('Host', _host),
              _field('SNI', _sni),
              SwitchListTile(
                title: const Text('TLS'),
                value: _tls,
                onChanged: (v) => setState(() => _tls = v),
              ),
              SwitchListTile(
                title: const Text('跳过证书验证'),
                value: _insecure,
                onChanged: (v) => setState(() => _insecure = v),
              ),
              if (_error != null)
                Text(_error!,
                    style: const TextStyle(color: AppColors.latencyRed)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

/// M 版延迟弧环：弧长随延迟（0–300ms 映射），绿/黄/红着色，
/// 中央延迟数字；未测显示 — 与灰环。不写死数据。
class _LatencyRing extends StatelessWidget {
  const _LatencyRing({required this.latencyMs, required this.label});

  final int? latencyMs;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ms = latencyMs;
    return SizedBox(
      width: 62,
      height: 62,
      child: CustomPaint(
        painter: _LatencyRingPainter(
          fraction: ms == null ? 0 : (ms / 300).clamp(0.06, 1).toDouble(),
          color: latencyColor(context, ms),
          track: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                ms?.toString() ?? '—',
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w800),
              ),
              Text(label,
                  style: TextStyle(
                      fontSize: 9,
                      color:
                          Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

class _LatencyRingPainter extends CustomPainter {
  const _LatencyRingPainter({
    required this.fraction,
    required this.color,
    required this.track,
  });

  final double fraction;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect.deflate(4), -math.pi / 2, math.pi * 2, false, base);
    if (fraction > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(
          rect.deflate(4), -math.pi / 2, math.pi * 2 * fraction, false, arc);
    }
  }

  @override
  bool shouldRepaint(_LatencyRingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
}

/// M 版流量曲线：真实下载速率历史折线（绿），带淡填充。
class _TrafficSparklinePainter extends CustomPainter {
  const _TrafficSparklinePainter(this.history);

  final List<double> history;

  @override
  void paint(Canvas canvas, Size size) {
    if (history.length < 2) return;
    final maxRate = history.reduce(math.max);
    final scale = maxRate <= 0 ? 1.0 : maxRate;
    final dx = size.width / (history.length - 1);
    final points = [
      for (var i = 0; i < history.length; i++)
        Offset(i * dx,
            size.height - 4 - (history[i] / scale) * (size.height - 12)),
    ];
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      line.lineTo(point.dx, point.dy);
    }
    final fill = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
        fill, Paint()..color = AppColors.mGreen.withValues(alpha: 0.16));
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = AppColors.mGreen,
    );
  }

  @override
  bool shouldRepaint(_TrafficSparklinePainter old) =>
      old.history != history;
}

/// 安卓主页星空点缀（确定性伪随机星点，不随重建闪烁）。
class _StarryPainter extends CustomPainter {
  const _StarryPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.55);
    var seed = 13;
    double next() {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x7fffffff;
    }

    for (var i = 0; i < 90; i++) {
      final x = next() * size.width;
      final y = next() * size.height * 0.72;
      canvas.drawCircle(Offset(x, y), next() * 1.6 + 0.5, paint);
    }
  }

  @override
  bool shouldRepaint(_StarryPainter old) => false;
}

/// M 版安卓大圆环电源钮：已连接绿弧环、未连接灰弧、处理中旋转弧。
class _PowerRing extends StatefulWidget {
  const _PowerRing({
    required this.connected,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final bool connected;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_PowerRing> createState() => _PowerRingState();
}

class _PowerRingState extends State<_PowerRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.busy) _controller.repeat();
  }

  @override
  void didUpdateWidget(_PowerRing old) {
    super.didUpdateWidget(old);
    if (widget.busy && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.busy && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.connected
        ? AppColors.mGreen
        : const Color(0xFF5A6690);
    return Semantics(
      button: true,
      label: widget.connected ? '断开连接' : '连接',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: (widget.busy || !widget.enabled) ? null : widget.onTap,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => SizedBox(
            width: 228,
            height: 228,
            child: CustomPaint(
              painter: _PowerRingPainter(
                color: color,
                sweep: widget.busy
                    ? math.pi * 1.2
                    : (widget.connected ? math.pi * 1.72 : math.pi * 1.45),
                rotation: _controller.value * math.pi * 2,
              ),
              child: Center(
                child: Container(
                  width: 150,
                  height: 150,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFF1E2752),
                  ),
                  child: Icon(
                    Icons.power_settings_new,
                    size: 74,
                    color: widget.enabled
                        ? Colors.white
                        : const Color(0xFF64719A),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PowerRingPainter extends CustomPainter {
  const _PowerRingPainter({
    required this.color,
    required this.sweep,
    required this.rotation,
  });

  final Color color;
  final double sweep;
  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(10);
    canvas.drawArc(
      rect,
      -math.pi / 2 + rotation,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 13
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_PowerRingPainter old) =>
      old.color != color || old.sweep != sweep || old.rotation != rotation;
}
