// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 账号登录 + 节点同步 UI（v0.7.0）。
///
/// 零知识：节点/订阅/设置在设备上用主密钥 MK 加密后才上传，
/// 服务器只存密文；登录密码派生 auth_key 验身份、KEK 包裹 MK，
/// 同步口令（密码本身）永不上传。忘记密码且无恢复码 = 数据不可恢复，
/// 注册时强制展示恢复码并要求确认已保存。
///
/// PBKDF2 600k 纯 Dart 派生较慢（秒级），一律走 compute isolate，
/// 界面显示进度不假死。

Future<core.DerivedKeys> _deriveInIsolate(String password, List<int> salt) {
  return compute(
    (Map<String, dynamic> args) => core.deriveKeys(
      args['password'] as String,
      (args['salt'] as List).cast<int>(),
    ),
    {'password': password, 'salt': salt},
  );
}

Future<core.DerivedKeys> _deriveRecoveryInIsolate(List<int> seed) {
  return compute(
    (List<int> s) => core.deriveRecoveryKeys(Uint8List.fromList(s)),
    seed,
  );
}

class AccountSyncController extends ChangeNotifier {
  AccountSyncController({
    required this.accountFilePath,
    required this.state,
    required this.onMerged,
    required this.showMessage,
  });

  final String accountFilePath;
  final core.AppState state;

  /// 同步合并后刷新 UI 节点列表/模式/主题并落盘（不重复触发同步）。
  final VoidCallback onMerged;
  final void Function(String message) showMessage;

  final core.SyncClient client = core.SyncClient();
  core.SyncAccount? account;
  bool syncing = false;
  String? lastError;
  Timer? _debounce;

  /// 同步日志（最近 50 条，落盘 sync-log.txt 可查）。
  final List<String> syncLog = [];

  void _log(String msg) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final line =
        '${t.month}/${t.day} ${two(t.hour)}:${two(t.minute)}:${two(t.second)} $msg';
    syncLog.add(line);
    if (syncLog.length > 50) syncLog.removeRange(0, syncLog.length - 50);
    try {
      final dir = File(accountFilePath).parent;
      dir.createSync(recursive: true);
      File('${dir.path}${Platform.pathSeparator}cnm13-sync-log.txt')
          .writeAsStringSync('$line\n', mode: FileMode.append);
    } catch (_) {}
  }

  /// 一句话同步状态（主页/个人中心/设置共用，用户一眼看清）。
  String get statusText {
    final acc = account;
    if (acc == null) return '未登录，节点只存本机';
    if (syncing) return '正在同步到云端…';
    if (lastError != null) return '同步失败：$lastError';
    if (acc.dirty) return '有本地变更，待同步到云端';
    if (acc.lastSyncMs == null) return '已登录，尚未同步';
    final t = DateTime.fromMillisecondsSinceEpoch(acc.lastSyncMs!);
    String two(int v) => v.toString().padLeft(2, '0');
    return '已同步到云端 ${t.month}/${t.day} ${two(t.hour)}:${two(t.minute)}';
  }

  bool get loggedIn => account != null;

  void refresh() => notifyListeners();

  Future<void> load() async {
    try {
      final file = File(accountFilePath);
      if (await file.exists()) {
        final j = jsonDecode(await file.readAsString());
        if (j is Map) {
          account = core.SyncAccount.fromJson(j.cast<String, dynamic>());
        }
      }
    } catch (_) {
      account = null;
    }
    notifyListeners();
    if (account != null) {
      // 启动后同步一次（离线队列：dirty 或从未同步都尝试，失败静默留痕）。
      unawaited(syncNow(silent: true));
    }
  }

  Future<void> _saveAccount() async {
    final file = File(accountFilePath);
    if (account == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(account!.toJson()), flush: true);
  }

  /// 本地数据变更：标记 dirty，防抖 5 秒后自动同步（离线时留队列）。
  void markDirty() {
    if (account == null) return;
    final wasClean = !account!.dirty;
    account!.dirty = true;
    unawaited(_saveAccount());
    if (wasClean) _log('本地变更，待同步');
    notifyListeners(); // 界面立刻显示「待同步」，不再无声无息
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () {
      unawaited(syncNow(silent: true));
    });
  }

  /// 同步前自动备份本地状态（与账号文件同目录，
  /// cnm13-state-backup-<时间>.json，保留最近 5 份）。
  /// 同步合并出任何意外都能从设置页一键恢复，绝不裸奔合并。
  Future<void> _backupBeforeSync() async {
    if (state.nodes.isEmpty && state.subscriptions.isEmpty) return;
    try {
      final dir = File(accountFilePath).parent;
      await dir.create(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      await File('${dir.path}${Platform.pathSeparator}'
              'cnm13-state-backup-$ts.json')
          .writeAsString(jsonEncode(state.toJson()), flush: true);
      final backups = await _backupFiles();
      for (final old in backups.skip(5)) {
        try {
          await old.delete();
        } catch (_) {}
      }
    } catch (_) {
      // 备份失败不阻塞同步（合并本身已有清零保险）。
    }
  }

  Future<List<File>> _backupFiles() async {
    try {
      final dir = File(accountFilePath).parent;
      if (!await dir.exists()) return [];
      final files = await dir
          .list()
          .where((e) =>
              e is File &&
              e.path
                  .split(Platform.pathSeparator)
                  .last
                  .startsWith('cnm13-state-backup-') &&
              e.path.endsWith('.json'))
          .cast<File>()
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path)); // 新→旧
      return files;
    } catch (_) {
      return [];
    }
  }

  /// 是否有可恢复的同步前备份（设置页按钮显隐）。
  Future<bool> get hasBackup async => (await _backupFiles()).isNotEmpty;

  /// 恢复最近一份同步前备份（节点/订阅/改名/规则），
  /// 恢复后标记待同步，下次同步以本地为准回传云端。
  Future<void> restoreLatestBackup() async {
    final backups = await _backupFiles();
    if (backups.isEmpty) {
      showMessage('没有可恢复的同步前备份');
      return;
    }
    try {
      final j = jsonDecode(await backups.first.readAsString());
      final restored =
          core.AppState.fromJson((j as Map).cast<String, dynamic>());
      state
        ..nodes = restored.nodes
        ..subscriptions = restored.subscriptions
        ..customNodeNames = restored.customNodeNames
        ..customRules = restored.customRules
        ..deletedNodeKeys = {}
        ..deletedSubUrls = {}
        ..syncUpdatedAtMs = DateTime.now().millisecondsSinceEpoch;
      onMerged();
      markDirty();
      showMessage('已恢复同步前备份，共 ${restored.nodes.length} 个节点');
    } catch (e) {
      showMessage('恢复备份失败：$e');
    }
  }

  Future<void> syncNow({bool silent = false}) async {
    final acc = account;
    if (acc == null || syncing) return;
    await _backupBeforeSync();
    final wasDirty = acc.dirty;
    syncing = true;
    lastError = null;
    _log('开始同步（本地 ${state.nodes.length} 个节点）');
    notifyListeners();
    try {
      final report = await core.performSync(
        client: client,
        account: acc,
        state: state,
      );
      await _saveAccount();
      onMerged();
      _log('同步成功：$report');
      // 自动同步也要有可见反馈：加了节点到底同步没，一眼确认。
      if (!silent || wasDirty) {
        showMessage('已同步到云端（${state.nodes.length} 个节点）');
      }
    } on core.SyncApiException catch (e) {
      lastError = e.message;
      _log('同步失败：${e.message}');
      if (e.isUnauthorized) {
        // token 过期/被吊销：清本地会话，要求重新登录，本地数据不动。
        account = null;
        await _saveAccount();
        if (!silent) showMessage('登录已过期，请重新登录后同步');
      } else {
        showMessage('同步失败：${e.message}（本地数据不受影响，联网后自动重试）');
      }
    } catch (e) {
      lastError = '$e';
      _log('同步失败：$e');
      showMessage('同步失败：$e');
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    // 退出只清会话，绝不清本地节点/订阅；待发的防抖自动
    // 同步一并取消，避免退出后还拿旧会话同步。
    _debounce?.cancel();
    final acc = account;
    account = null;
    await _saveAccount();
    notifyListeners();
    if (acc != null) {
      try {
        await client.logout(acc.token);
      } catch (_) {
        // 服务器吊销失败不阻塞本地退出，token 90 天自动过期。
      }
    }
    showMessage('已退出账号，本地节点保留');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}

/// 设置页「账号与同步」卡片。
class AccountSyncCard extends StatelessWidget {
  const AccountSyncCard(
      {super.key, required this.controller, this.onOpenProfile});

  final AccountSyncController controller;

  /// 个人中心入口（v0.8.4）：账号/节点删减/订阅管理。
  final VoidCallback? onOpenProfile;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final acc = controller.account;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('账号与同步',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  acc == null
                      ? '登录后节点/订阅/设置加密同步到云端，多设备共用。'
                          '零知识加密：服务器只存密文，我们也看不到你的节点。'
                      : '已登录 ${acc.email}\n${controller.statusText}',
                  style: const TextStyle(fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 12),
                if (acc == null)
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _showLoginDialog(context),
                          child: const Text('登录'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _showRegisterDialog(context),
                          child: const Text('注册'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: controller.syncing
                              ? null
                              : () => controller.syncNow(),
                          child: Text(controller.syncing ? '同步中…' : '立即同步'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => controller.logout(),
                          child: const Text('退出登录'),
                        ),
                      ),
                    ],
                  ),
                if (onOpenProfile != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onOpenProfile,
                    icon: const Icon(Icons.account_circle_outlined, size: 18),
                    label: const Text('个人中心：删减节点 / 管理订阅'),
                  ),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: const Text('查看同步日志'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('同步日志'),
                        content: SizedBox(
                          width: 420,
                          child: SelectableText(
                            controller.syncLog.isEmpty
                                ? '暂无记录（登录/变更/同步后这里会有）'
                                : controller.syncLog.reversed.join('\n'),
                            style: const TextStyle(fontSize: 12, height: 1.6),
                          ),
                        ),
                        actions: [
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        icon: const Icon(Icons.lock_outline, size: 18),
                        label: const Text('导出加密备份'),
                        onPressed: () => _exportBak(context),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        icon: const Icon(Icons.lock_open_outlined, size: 18),
                        label: const Text('导入加密备份'),
                        onPressed: () => _importBak(context),
                      ),
                    ),
                  ],
                ),
                FutureBuilder<bool>(
                  future: controller.hasBackup,
                  builder: (context, snap) => snap.data == true
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.restore, size: 18),
                            label: const Text('恢复同步前自动备份'),
                            onPressed: controller.restoreLatestBackup,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                const Text(
                  '加密备份 .cnm13bak 用口令加密，可存网盘；'
                  '忘记口令无法恢复。同步口令与登录密码分离派生、永不上传。'
                  '每次同步前自动备份本地节点，退出账号不清本地数据。',
                  style: TextStyle(fontSize: 11, height: 1.4),
                ),
              ],
            ),
          ),
        );
      },
    );
  }


  Future<void> _busy(
      BuildContext context, String label, Future<void> Function() task) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
    try {
      await task();
    } finally {
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _showRegisterDialog(BuildContext context) async {
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final pass2Ctrl = TextEditingController();
    String? error;
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('注册 cnm13 账号'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                      labelText: '邮箱', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: '密码（至少 10 位）',
                      helperText: '密码同时派生加密钥匙，服务器不保存密码',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pass2Ctrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: '再输一遍密码', border: OutlineInputBorder()),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final email = emailCtrl.text.trim();
                if (!email.contains('@') || !email.contains('.')) {
                  setDialogState(() => error = '邮箱格式不对');
                } else if (passCtrl.text.length < 10) {
                  setDialogState(() => error = '密码至少 10 位');
                } else if (passCtrl.text != pass2Ctrl.text) {
                  setDialogState(() => error = '两次密码不一致');
                } else {
                  Navigator.of(dialogContext).pop(true);
                }
              },
              child: const Text('下一步：生成恢复码'),
            ),
          ],
        ),
      ),
    );
    if (go != true || !context.mounted) return;
    final email = emailCtrl.text.trim();
    final password = passCtrl.text;

    // 生成 MK/恢复码，强制确认已保存才能提交注册。
    final masterKey = core.secureRandomBytes(32);
    final recoveryCode = core.generateRecoveryCode();
    var confirmed = false;
    final confirmedGo = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('保存恢复码（必须）'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '这是找回账号数据的唯一凭证。忘记密码且没有恢复码，'
                  '云端节点将无法恢复，我们也帮不了你。'
                  '请抄下来或存进密码管理器，不要截图发给任何人。',
                  style: TextStyle(height: 1.5),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  recoveryCode,
                  style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.6),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('复制恢复码'),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: recoveryCode)),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: confirmed,
                  onChanged: (v) =>
                      setDialogState(() => confirmed = v ?? false),
                  title: const Text('我已保存恢复码，明白丢失将无法恢复数据'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消注册')),
            FilledButton(
              onPressed: confirmed
                  ? () => Navigator.of(dialogContext).pop(true)
                  : null,
              child: const Text('完成注册'),
            ),
          ],
        ),
      ),
    );
    if (confirmedGo != true || !context.mounted) return;

    await _busy(context, '正在加密并注册…', () async {
      try {
        final config = await controller.client.getConfig();
        if (config['open_register'] != true) {
          controller.showMessage('注册暂未开放，请稍后再试');
          return;
        }
        if (config['turnstile_enabled'] == true) {
          controller.showMessage('服务器开启了人机验证，App 内暂无法完成注册，请联系管理员或稍后再试');
          return;
        }
        final salt = core.secureRandomBytes(16);
        final keys = await _deriveInIsolate(password, salt);
        final seed = core.parseRecoveryCode(recoveryCode);
        final recKeys = await _deriveRecoveryInIsolate(seed);
        await controller.client.register(
          email: email,
          authKeyB64: keys.authKeyB64,
          saltB64: core.b64(salt),
          wrappedMk: core.wrapMasterKey(keys.kek, masterKey),
          wrappedMkRecovery: core.wrapMasterKey(recKeys.kek, masterKey),
          recoveryAuthKeyB64: recKeys.authKeyB64,
        );
        controller.showMessage('注册已提交，验证邮件已发到 $email');
      } on core.SyncApiException catch (e) {
        controller.showMessage('注册失败：${e.message}');
        return;
      } catch (e) {
        controller.showMessage('注册失败：$e');
        return;
      }
    });
    if (!context.mounted) return;
    await _showVerifyDialog(context, email);
  }

  Future<void> _showVerifyDialog(BuildContext context, String email) async {
    final codeCtrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('邮箱验证'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('验证码已发到 $email（30 分钟内有效），填入后即可登录。'),
            const SizedBox(height: 12),
            TextField(
              controller: codeCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: '6 位验证码', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('稍后再说')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('验证')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    await _busy(context, '正在验证…', () async {
      try {
        await controller.client.verify(email, codeCtrl.text.trim());
        controller.showMessage('邮箱验证完成，现在登录即可同步');
      } on core.SyncApiException catch (e) {
        controller.showMessage('验证失败：${e.message}');
      }
    });
  }

  Future<void> _showLoginDialog(BuildContext context) async {
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('登录 cnm13 账号'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                    labelText: '邮箱', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: '密码', border: OutlineInputBorder()),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop(false);
                    _showRecoverDialog(context);
                  },
                  child: const Text('忘记密码？用恢复码重置'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('登录并同步')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    final email = emailCtrl.text.trim();
    final password = passCtrl.text;
    await _busy(context, '正在登录（加密派生需要几秒）…', () async {
      try {
        final salt = core.unb64(await controller.client.preloginSalt(email));
        final keys = await _deriveInIsolate(password, salt);
        final r = await controller.client.login(
          email: email,
          authKeyB64: keys.authKeyB64,
          deviceLabel: Platform.operatingSystem,
        );
        final masterKey =
            core.unwrapMasterKey(keys.kek, r['wrapped_mk'] as String);
        controller.account = core.SyncAccount(
          email: email,
          token: r['token'] as String,
          masterKeyB64: core.b64(masterKey),
          baseVersion: (r['version'] as num?)?.toInt() ?? 0,
          dirty: true,
        );
        await controller._saveAccount();
        controller.refresh();
        controller.showMessage('登录成功，正在同步…');
      } on core.SyncApiException catch (e) {
        controller.showMessage('登录失败：${e.message}');
        return;
      } on FormatException {
        controller.showMessage('登录失败：密码不正确或账号数据异常');
        return;
      } catch (e) {
        controller.showMessage('登录失败：$e');
        return;
      }
    });
    if (controller.loggedIn) await controller.syncNow();
  }

  Future<void> _showRecoverDialog(BuildContext context) async {
    final emailCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('用恢复码重置密码'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('没有恢复码将无法恢复云端数据，只能重新注册新账号。'),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                    labelText: '邮箱', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: '恢复码', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: '新密码（至少 10 位）', border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('重置密码')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    if (passCtrl.text.length < 10) {
      controller.showMessage('新密码至少 10 位');
      return;
    }
    final email = emailCtrl.text.trim();
    await _busy(context, '正在用恢复码重置…', () async {
      try {
        final seed = core.parseRecoveryCode(codeCtrl.text);
        final recKeys = await _deriveRecoveryInIsolate(seed);
        final wrappedRecovery =
            await controller.client.fetchRecoveryWrapped(email);
        if (wrappedRecovery == null) {
          controller.showMessage('重置失败：账号不存在或未设置恢复码');
          return;
        }
        final masterKey = core.unwrapMasterKey(recKeys.kek, wrappedRecovery);
        final salt = core.secureRandomBytes(16);
        final keys = await _deriveInIsolate(passCtrl.text, salt);
        await controller.client.recoverReset(
          email: email,
          recoveryAuthKeyB64: recKeys.authKeyB64,
          newAuthKeyB64: keys.authKeyB64,
          newSaltB64: core.b64(salt),
          newWrappedMk: core.wrapMasterKey(keys.kek, masterKey),
        );
        controller.showMessage('密码已重置，其他设备需重新登录。现在用新密码登录。');
      } on FormatException catch (e) {
        controller.showMessage('重置失败：${e.message}');
      } on core.SyncApiException catch (e) {
        controller.showMessage('重置失败：${e.message}');
      } catch (e) {
        controller.showMessage('重置失败：$e');
      }
    });
  }

  Future<String?> _askPassphrase(
      BuildContext context, String title, String hint) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          decoration: InputDecoration(
              labelText: hint, border: const OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
              child: const Text('确定')),
        ],
      ),
    );
  }

  Future<void> _exportBak(BuildContext context) async {
    final pass =
        await _askPassphrase(context, '导出加密备份', '备份口令（至少 8 位，忘口令无法恢复）');
    if (pass == null || !context.mounted) return;
    await _busy(context, '正在加密备份…', () async {
      try {
        final bak = await compute(
          (Map<String, dynamic> args) => core.exportEncryptedBackup(
            core.AppState.fromJson(
                (args['state'] as Map).cast<String, dynamic>()),
            args['pass'] as String,
          ),
          {'state': controller.state.toJson(), 'pass': pass},
        );
        await Clipboard.setData(ClipboardData(text: bak));
        controller.showMessage('加密备份已复制到剪贴板，粘贴存为 .cnm13bak 文件保管（口令别和文件放一起）');
      } on FormatException catch (e) {
        controller.showMessage('导出失败：${e.message}');
      }
    });
  }

  Future<void> _importBak(BuildContext context) async {
    final textCtrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入加密备份'),
        content: TextField(
          controller: textCtrl,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: '粘贴 .cnm13bak 内容',
            helperText: '会覆盖当前节点/订阅/设置，导入前建议先导出当前备份。',
            helperMaxLines: 2,
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(textCtrl.text),
              child: const Text('下一步')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !context.mounted) return;
    final pass = await _askPassphrase(context, '输入备份口令', '备份口令');
    if (pass == null || !context.mounted) return;
    await _busy(context, '正在解密备份…', () async {
      try {
        final restored = await compute(
          (Map<String, dynamic> args) => core
              .importEncryptedBackup(
                  args['text'] as String, args['pass'] as String)
              .toJson(),
          {'text': text, 'pass': pass},
        );
        final state = core.AppState.fromJson(restored);
        controller.state
          ..nodes = state.nodes
          ..subscriptions = state.subscriptions
          ..customNodeNames = state.customNodeNames
          ..settings = state.settings
          ..setThemeStyle(state.themeStyle)
          ..mode = state.mode
          ..groups = state.groups
          ..customRules = state.customRules
          ..deletedNodeKeys = state.deletedNodeKeys
          ..deletedSubUrls = state.deletedSubUrls;
        controller.onMerged();
        controller.markDirty();
        controller.showMessage('加密备份已导入，共 ${state.nodes.length} 个节点');
      } on FormatException catch (e) {
        controller.showMessage('导入失败：${e.message}');
      } catch (e) {
        controller.showMessage('导入失败：备份内容不对（$e）');
      }
    });
  }
}
