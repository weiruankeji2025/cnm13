import 'dart:io';
import 'node.dart';

enum LatencyLevel { good, medium, bad, unknown }

LatencyLevel latencyLevel(int? ms) {
  if (ms == null) return LatencyLevel.unknown;
  if (ms < 150) return LatencyLevel.good;
  if (ms < 400) return LatencyLevel.medium;
  return LatencyLevel.bad;
}

abstract class LatencyTester {
  Future<int?> test(ProxyNode node,
      {Duration timeout = const Duration(seconds: 5)});
}

/// TCP connect latency (real implementation; UDP protocols approximate via TCP port).
class TcpLatencyTester implements LatencyTester {
  @override
  Future<int?> test(ProxyNode node,
      {Duration timeout = const Duration(seconds: 5)}) async {
    final sw = Stopwatch()..start();
    try {
      final socket =
          await Socket.connect(node.server, node.port, timeout: timeout);
      sw.stop();
      socket.destroy();
      return sw.elapsedMilliseconds;
    } catch (_) {
      return null;
    }
  }
}

Future<void> testAll(LatencyTester tester, List<ProxyNode> nodes,
    {int concurrency = 8}) async {
  var i = 0;
  Future<void> worker() async {
    while (i < nodes.length) {
      final n = nodes[i++];
      n.latencyMs = await tester.test(n);
    }
  }

  await Future.wait(List.generate(
      concurrency.clamp(1, nodes.isEmpty ? 1 : nodes.length), (_) => worker()));
}

/// 真延迟探测目标（借鉴 v2rayN 真连接延迟）：经节点代理请求
/// generate_204 计时，任一通即成功；与 TCP 直连延迟区分。
const realLatencyTargets = [
  'https://www.gstatic.com/generate_204',
  'https://cp.cloudflare.com/generate_204',
];

/// 连接健康状态（周期经代理探活判定，防「假连接」静默）。
enum HealthState { unknown, ok, degraded, down }

/// 健康监测判定器（纯逻辑可单测）：连续失败 2 次=不稳定，
/// 3 次=假连接（触发自动重连，每轮故障只触发一次）；
/// 任一次成功清零并恢复真连通。
class HealthTracker {
  int consecutiveFailures = 0;
  int? lastProbeMs;
  bool _reconnectTriggered = false;
  HealthState get state => consecutiveFailures == 0
      ? (lastProbeMs == null ? HealthState.unknown : HealthState.ok)
      : consecutiveFailures < 3
          ? HealthState.degraded
          : HealthState.down;

  /// 记录一次探活结果；返回 true 表示应立即自动重连核心。
  bool record(bool ok, {int? ms}) {
    if (ok) {
      consecutiveFailures = 0;
      lastProbeMs = ms;
      _reconnectTriggered = false;
      return false;
    }
    consecutiveFailures++;
    if (consecutiveFailures >= 3 && !_reconnectTriggered) {
      _reconnectTriggered = true;
      return true;
    }
    return false;
  }

  void reset() {
    consecutiveFailures = 0;
    lastProbeMs = null;
    _reconnectTriggered = false;
  }

  String get label => switch (state) {
        HealthState.unknown => '探活中…',
        HealthState.ok => '真连通${lastProbeMs == null ? '' : ' · 探活 $lastProbeMs ms'}',
        HealthState.degraded => '⚠ 连接不稳定（探活失败 $consecutiveFailures 次）',
        HealthState.down => '⚠ 假连接：经代理探活连续失败，正在自动重连/请切节点',
      };
}
