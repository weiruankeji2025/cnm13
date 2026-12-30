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


/// 单节点真延迟探测（经节点代理请求 generate_204 计时）；
/// 返回 null 或抛错都视为真延迟不可用。
typedef RealLatencyProbe = Future<int?> Function(ProxyNode node);

/// 一次真延迟探测（含回退）的结果。
class LatencyProbeResult {
  const LatencyProbeResult({
    required this.node,
    required this.realMs,
    required this.tcpMs,
    required this.usedFallback,
  });

  final ProxyNode node;

  /// 真延迟毫秒；不可用为 null（不拿 TCP 冒充真延迟）。
  final int? realMs;

  /// 回退 TCP 握手毫秒；未回退或握手也失败为 null。
  final int? tcpMs;

  /// 是否走了 TCP 握手回退（真延迟不可用时为 true）。
  final bool usedFallback;
}

/// 逐个测真延迟，真延迟不可用（返回 null/抛错/未连接无探测通道）
/// 时逐个回退 TCP 握手测延迟：回退结果只写 [ProxyNode.latencyMs]，
/// [ProxyNode.realLatencyMs] 保持 null 如实标「真 —」，不冒充真通。
/// 结果顺序与 [nodes] 一致；[concurrency] 限并发防打满节点。
Future<List<LatencyProbeResult>> probeRealLatencyWithFallback(
  List<ProxyNode> nodes, {
  required RealLatencyProbe realProbe,
  LatencyTester? fallbackTester,
  int concurrency = 4,
}) async {
  final fallback = fallbackTester ?? TcpLatencyTester();
  final results = List<LatencyProbeResult?>.filled(nodes.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < nodes.length) {
      final index = next++;
      final node = nodes[index];
      int? realMs;
      try {
        realMs = await realProbe(node);
      } catch (_) {
        realMs = null;
      }
      if (realMs != null) {
        node.realLatencyMs = realMs;
        results[index] = LatencyProbeResult(
            node: node, realMs: realMs, tcpMs: null, usedFallback: false);
      } else {
        node.realLatencyMs = null;
        int? tcpMs;
        try {
          tcpMs = await fallback.test(node);
        } catch (_) {
          tcpMs = null;
        }
        if (tcpMs != null) node.latencyMs = tcpMs;
        results[index] = LatencyProbeResult(
            node: node, realMs: null, tcpMs: tcpMs, usedFallback: true);
      }
    }
  }

  final workers = concurrency.clamp(1, nodes.isEmpty ? 1 : nodes.length);
  if (nodes.isNotEmpty) {
    await Future.wait(List.generate(workers, (_) => worker()));
  }
  return [for (var i = 0; i < nodes.length; i++) results[i]!];
}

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
  /// [allowReconnect]=false（窗口藏托盘期间）：只记失败不触发重连——
  /// 隐藏期 Dart 定时器/探活易被系统节流拖超时，误判会把好连接
  /// 拆掉（v1.0.0 真机：关窗进托盘后代理失效）。恢复窗口后由
  /// UI reset 并立即复探，真故障在可见状态下仍会触发。
  bool record(bool ok, {int? ms, bool allowReconnect = true}) {
    if (ok) {
      consecutiveFailures = 0;
      lastProbeMs = ms;
      _reconnectTriggered = false;
      return false;
    }
    consecutiveFailures++;
    if (allowReconnect && consecutiveFailures >= 3 && !_reconnectTriggered) {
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
