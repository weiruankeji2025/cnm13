import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';

/// 持久化跨进程 e2e（v0.3.2）：模拟真实「添加节点→关软件→重开」。
///
/// 用法：
///   dart run tool/persistence_e2e.dart save <state.json 路径>
///   dart run tool/persistence_e2e.dart load <state.json 路径>
/// save 进程先存一次空状态（复刻先切主题让文件已存在），再加假节点
/// 保存后退出；load 进程重新加载并校验节点/订阅/选中/主题都在，
/// 不在则退出码 1。测试用假节点，不含任何真实凭据。
Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln('用法: persistence_e2e.dart save|load <state.json 路径>');
    exit(2);
  }
  final store = AppStateStore(args[1]);
  if (args[0] == 'save') {
    await store.save(AppState(themeMode: AppThemeMode.dark));
    await store.save(AppState(
      nodes: [
        ProxyNode(
          id: 'fake1',
          name: '假节点-e2e',
          protocol: Protocol.vmess,
          server: 'fake.example.com',
          port: 443,
          uuid: '00000000-0000-4000-8000-000000000001',
        ),
      ],
      subscriptionUrls: ['https://sub.example.com/link'],
      selectedNodeId: 'fake1',
      themeMode: AppThemeMode.dark,
    ));
    stdout.writeln('saved: ${args[1]}');
    return;
  }
  final loaded = await store.load();
  final ok = loaded != null &&
      loaded.nodes.single.name == '假节点-e2e' &&
      loaded.subscriptionUrls.single == 'https://sub.example.com/link' &&
      loaded.selectedNodeId == 'fake1' &&
      loaded.themeMode == AppThemeMode.dark;
  stdout.writeln(ok
      ? 'loaded OK: 节点/订阅/选中/主题重启后都在'
      : 'loaded FAIL: ${loaded?.encode()}');
  if (!ok) exit(1);
}
