// ignore_for_file: deprecated_member_use
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';

import 'account_sync.dart';

/// 个人中心（v0.8.4）：账号信息/同步状态 + 节点删减管理 +
/// 订阅查看删除。用户要求「登录了有没有个人中心，可以在
/// 个人中心删减节点」。
///
/// 删除/改名一律走主页回调（与节点页同一条落盘路径）：
/// _persist 写同步墓碑 + markDirty 防抖自动同步，登录状态下
/// 删减会同步到云端、其他设备合并时按新墓碑删除；
/// 未登录只删本地。页面只读 [state] 渲染，变更后靠回调
/// 完成 + 本地 setState 刷新；同步合并后 controller 通知
/// 触发重建，列表自动跟上云端结果。
class PersonalCenterPage extends StatefulWidget {
  const PersonalCenterPage({
    super.key,
    required this.controller,
    required this.state,
    required this.onDeleteNodes,
    required this.onDeleteSubscription,
    required this.onRenameNode,
    required this.onGoSettings,
  });

  final AccountSyncController controller;
  final core.AppState state;

  /// 按 id 批量删节点（含单个），返回实际删除个数。
  final Future<int> Function(Set<String> ids) onDeleteNodes;

  /// 删订阅及其来源节点。
  final Future<void> Function(String url) onDeleteSubscription;

  /// 改名（写自定义名覆盖层），空名返回 false。
  final bool Function(core.ProxyNode node, String newName) onRenameNode;

  /// 未登录时跳设置页登录/注册。
  final VoidCallback onGoSettings;

  @override
  State<PersonalCenterPage> createState() => _PersonalCenterPageState();
}

class _PersonalCenterPageState extends State<PersonalCenterPage> {
  String _query = '';
  final Set<String> _checkedIds = {};
  bool _busy = false;

  core.AppState get _state => widget.state;

  List<core.ProxyNode> get _visible => core.filterNodes(
        _state.nodes,
        _query,
        displayName: _state.displayName,
      );

  String _fmtTime(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.month}月${t.day}日 ${two(t.hour)}:${two(t.minute)}';
  }

  Future<bool> _confirm(String title, String body, String okLabel) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(okLabel),
          ),
        ],
      ),
    );
    return go == true;
  }

  String get _syncHint => widget.controller.loggedIn
      ? '删除会同步到云端，其他设备同步后也会删掉。'
      : '当前未登录，只删本机；登录同步后删除会传到其他设备。';

  Future<void> _deleteNodes(Set<String> ids, String label) async {
    if (ids.isEmpty || _busy) return;
    final ok = await _confirm(
      '删除$label？',
      '共 ${ids.length} 个节点，删除后不可恢复。$_syncHint',
      '删除',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onDeleteNodes(ids);
      if (!mounted) return;
      setState(() => _checkedIds.removeAll(ids));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(core.ProxyNode node) async {
    final ctrl = TextEditingController(text: _state.displayName(node));
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('节点改名'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '新名字',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
            ),
            const SizedBox(height: 8),
            Text(
              '原名：${node.name}\n改回原名即恢复；订阅刷新不覆盖改名。',
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    if (widget.onRenameNode(node, result)) {
      setState(() {});
    }
  }

  Future<void> _deleteSubscription(core.SubscriptionInfo sub) async {
    final count = _state.nodes.where((n) => n.group == sub.url).length;
    final ok = await _confirm(
      '删除订阅？',
      '「${sub.displayName}」及其 $count 个节点将一并删除，不可恢复。$_syncHint',
      '删除订阅',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onDeleteSubscription(sub.url);
      if (!mounted) return;
      setState(() {
        final alive = {for (final n in _state.nodes) n.id};
        _checkedIds.removeWhere((id) => !alive.contains(id));
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        // 同步合并/删除后勾选可能指向已不存在的节点，清掉。
        final alive = {for (final n in _state.nodes) n.id};
        _checkedIds.removeWhere((id) => !alive.contains(id));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '个人中心',
                      style:
                          TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 14),
                    _buildAccountCard(context),
                    const SizedBox(height: 12),
                    _buildNodesCard(context),
                    const SizedBox(height: 12),
                    _buildSubscriptionsCard(context),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAccountCard(BuildContext context) {
    final acc = widget.controller.account;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: scheme.primaryContainer,
                  child: Text(
                    acc == null || acc.email.isEmpty
                        ? '?'
                        : acc.email[0].toUpperCase(),
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        acc?.email ?? '未登录',
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        acc == null
                            ? '登录后节点/订阅加密同步，多设备共用；'
                                '下面删减的节点登录后会同步删除。'
                            : '${acc.lastSyncMs == null ? '尚未同步' : '最近同步 ${_fmtTime(acc.lastSyncMs!)}'}'
                                '${acc.dirty ? ' · 有待同步的本地变更' : ''}'
                                '${widget.controller.syncing ? ' · 同步中…' : ''}'
                                '${widget.controller.lastError != null ? '\n上次同步失败：${widget.controller.lastError}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                Chip(
                  avatar: const Icon(Icons.dns_outlined, size: 18),
                  label: Text('节点 ${_state.nodes.length} 个'),
                ),
                Chip(
                  avatar: const Icon(Icons.rss_feed_outlined, size: 18),
                  label: Text('订阅 ${_state.subscriptions.length} 个'),
                ),
                Chip(
                  avatar: const Icon(Icons.star_outline, size: 18),
                  label: Text(
                      '收藏 ${_state.nodes.where((n) => n.favorite).length} 个'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (acc == null)
              FilledButton.icon(
                onPressed: widget.onGoSettings,
                icon: const Icon(Icons.login, size: 18),
                label: const Text('去设置登录 / 注册'),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: widget.controller.syncing
                          ? null
                          : () => widget.controller.syncNow(),
                      icon: const Icon(Icons.sync, size: 18),
                      label: Text(widget.controller.syncing ? '同步中…' : '立即同步'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => widget.controller.logout(),
                      icon: const Icon(Icons.logout, size: 18),
                      label: const Text('退出登录'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNodesCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _visible;
    final allVisibleChecked =
        visible.isNotEmpty && visible.every((n) => _checkedIds.contains(n.id));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '节点管理 · 共 ${_state.nodes.length} 个',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
                if (_checkedIds.isNotEmpty)
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _deleteNodes(
                            {..._checkedIds}, '选中的 ${_checkedIds.length} 个节点'),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text('批量删除 (${_checkedIds.length})'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: '搜索节点名/协议/地址',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            if (visible.isNotEmpty)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: allVisibleChecked,
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _checkedIds.addAll(visible.map((n) => n.id));
                  } else {
                    _checkedIds.removeAll(visible.map((n) => n.id));
                  }
                }),
                title: Text(_query.trim().isEmpty
                    ? '全选全部 ${visible.length} 个'
                    : '全选筛选结果 ${visible.length} 个'),
              ),
            if (_state.nodes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '还没有节点。导入订阅或添加节点后，这里可以搜索、改名和删减。',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '没有匹配的节点，换个搜索词试试。',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _buildNodeTile(context, visible[i]),
              ],
            const SizedBox(height: 8),
            Text(
              '勾选后可批量删除；单个删除/改名用行尾按钮。$_syncHint'
              '删光全部节点也会如实同步，不会被恢复。',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNodeTile(BuildContext context, core.ProxyNode node) {
    final scheme = Theme.of(context).colorScheme;
    final sub =
        node.group == null ? null : _state.subscriptionByUrl(node.group!);
    final source = node.group == null ? '手动添加' : (sub?.displayName ?? '订阅节点');
    final selected = _state.selectedNodeId == node.id;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Checkbox(
        value: _checkedIds.contains(node.id),
        onChanged: (v) => setState(() {
          if (v == true) {
            _checkedIds.add(node.id);
          } else {
            _checkedIds.remove(node.id);
          }
        }),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              _state.displayName(node),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (node.favorite) ...[
            const SizedBox(width: 4),
            Icon(Icons.star, size: 16, color: scheme.primary),
          ],
          if (selected) ...[
            const SizedBox(width: 6),
            const Chip(
              label: Text('使用中', style: TextStyle(fontSize: 11)),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
      subtitle: Text(
        '${node.protocol.name} · ${node.server}:${node.port} · $source'
        '${node.latencyMs != null ? ' · ${node.latencyMs}ms' : ''}',
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '改名',
            onPressed: _busy ? null : () => _rename(node),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除节点',
            onPressed: _busy
                ? null
                : () =>
                    _deleteNodes({node.id}, '节点「${_state.displayName(node)}」'),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionsCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subs = _state.subscriptions;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '我的订阅 · 共 ${subs.length} 个',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (subs.isEmpty)
              Text(
                '暂无订阅。',
                style: TextStyle(color: scheme.onSurfaceVariant),
              )
            else
              for (var i = 0; i < subs.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.rss_feed_outlined),
                  title: Text(
                    subs[i].displayName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '节点 ${_state.nodes.where((n) => n.group == subs[i].url).length} 个'
                    '${subs[i].lastUpdatedMs == null ? '' : ' · 上次更新 ${_fmtTime(subs[i].lastUpdatedMs!)}'}'
                    '\n${subs[i].url}',
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '删除订阅及其节点',
                    onPressed:
                        _busy ? null : () => _deleteSubscription(subs[i]),
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}
