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
