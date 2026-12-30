import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

ProxyNode _node(String id) => ProxyNode(
      id: id,
      name: '节点 $id',
      protocol: Protocol.vless,
      server: '$id.example.com',
      port: 443,
      uuid: '00000000-0000-0000-0000-000000000001',
      tls: true,
      sni: '$id.example.com',
    );

/// 假 TCP 握手：记录被测节点，按表返回毫秒（缺省 42）。
class _FakeTcpTester implements LatencyTester {
  _FakeTcpTester([this.table = const {}]);

  final Map<String, int?> table;
  final List<String> tested = [];

  @override
  Future<int?> test(ProxyNode node,
      {Duration timeout = const Duration(seconds: 5)}) async {
    tested.add(node.id);
    return table.containsKey(node.id) ? table[node.id] : 42;
  }
}

void main() {
  group('真延迟探测与回退', () {
    test('真延迟可用时不回退，只写 realLatencyMs', () async {
      final nodes = [_node('a'), _node('b')];
      final tcp = _FakeTcpTester();
      final results = await probeRealLatencyWithFallback(
        nodes,
        realProbe: (n) async => n.id == 'a' ? 120 : 230,
        fallbackTester: tcp,
      );
      expect(results.map((r) => r.realMs), [120, 230]);
      expect(results.every((r) => !r.usedFallback), isTrue);
      expect(tcp.tested, isEmpty);
      expect(nodes[0].realLatencyMs, 120);
      expect(nodes[0].latencyMs, isNull);
    });

    test('真延迟部分不可用时只回退那些节点', () async {
      final nodes = [_node('a'), _node('b'), _node('c')];
      final tcp = _FakeTcpTester({'b': 88});
      final results = await probeRealLatencyWithFallback(
        nodes,
        realProbe: (n) async => n.id == 'b' ? null : 150,
        fallbackTester: tcp,
      );
      expect(tcp.tested, ['b']);
      expect(results[1].usedFallback, isTrue);
      expect(results[1].realMs, isNull);
      expect(results[1].tcpMs, 88);
      expect(nodes[1].realLatencyMs, isNull);
      expect(nodes[1].latencyMs, 88);
      expect(results[0].usedFallback, isFalse);
    });

    test('真延迟不可用时逐个回退握手', () async {
      // 未连接/核心无 delay 接口：真探测逐个返回 null 或抛错，
      // 每个节点都应回退 TCP 握手，不能整批放弃。
      final nodes = [_node('a'), _node('b'), _node('c')];
      final tcp = _FakeTcpTester({'a': 51, 'b': 62, 'c': null});
      final results = await probeRealLatencyWithFallback(
        nodes,
        realProbe: (n) async {
          if (n.id == 'b') throw StateError('no delay api');
          return null;
        },
        fallbackTester: tcp,
        concurrency: 2,
      );
      expect(results.length, 3);
      expect(results.every((r) => r.usedFallback), isTrue);
      expect(tcp.tested.toSet(), {'a', 'b', 'c'});
      expect(results.map((r) => r.tcpMs), [51, 62, null]);
      expect(nodes.map((n) => n.latencyMs), [51, 62, null]);
      // 回退结果不冒充真延迟。
      expect(nodes.every((n) => n.realLatencyMs == null), isTrue);
    });

    test('空列表不探测不回退', () async {
      final tcp = _FakeTcpTester();
      final results = await probeRealLatencyWithFallback(
        const [],
        realProbe: (n) async => 1,
        fallbackTester: tcp,
      );
      expect(results, isEmpty);
      expect(tcp.tested, isEmpty);
    });
  });
}
