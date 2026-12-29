import 'dart:convert';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

/// v0.8.5 导入导出往返回归：导出链接再导入必须还原同一批节点；
/// 备份 JSON 往返、base64 订阅文本、剪贴板多行都要通。
void main() {
  final samples = [
    'vless://11111111-2222-3333-4444-555555555555@de.example.com:443'
        '?security=reality&pbk=PUBKEY&sid=abcd&flow=xtls-rprx-vision'
        '&sni=www.microsoft.com&type=tcp#DE-Reality',
    'trojan://secret@hk.example.com:443?sni=hk.example.com#HK-01',
    'ss://${base64.encode(utf8.encode('aes-128-gcm:pw'))}'
        '@b.example.com:8388#SS-01',
    'hysteria2://pw@hy.example.com:443?sni=hy.example.com#HY-01',
  ];

  test('导出全部链接再导入：节点数/服务器/协议一致', () {
    final nodes = parseSubscription(samples.join('\n'));
    expect(nodes.length, samples.length);
    final (text, skipped) =
        exportShareLinks(nodes, displayName: (n) => n.name);
    expect(skipped, 0);
    expect(text.split('\n').length, samples.length);
    final back = parseSubscription(text);
    expect(back.length, nodes.length);
    for (var i = 0; i < nodes.length; i++) {
      expect(back[i].server, nodes[i].server);
      expect(back[i].port, nodes[i].port);
      expect(back[i].protocol, nodes[i].protocol);
    }
  });

  test('base64 订阅文本导入', () {
    final body = base64.encode(utf8.encode(samples.join('\n')));
    expect(parseSubscription(body).length, samples.length);
    expect(classifyImportInput(body), ImportKind.nodes);
  });

  test('剪贴板多行/单链接/订阅 URL 识别', () {
    expect(classifyImportInput(samples.first), ImportKind.nodes);
    expect(classifyImportInput(samples.join('\n')), ImportKind.nodes);
    expect(classifyImportInput('https://example.com/sub?token=x'),
        ImportKind.subscriptionUrl);
    expect(classifyImportInput('随便一句话'), ImportKind.unknown);
    expect(classifyImportInput(''), ImportKind.unknown);
  });

  test('备份 JSON 导出再导入往返', () {
    final state = AppState()
      ..nodes = parseSubscription(samples.join('\n'))
      ..subscriptions = [SubscriptionInfo(url: 'https://example.com/sub')];
    final restored = AppState.importBackup(state.exportBackup());
    expect(restored.nodes.length, samples.length);
    expect(restored.subscriptions.single.url, 'https://example.com/sub');
    expect(restored.nodes.first.server, 'de.example.com');
  });

  test('二维码分享链接可被重新解析（单节点导出）', () {
    final node = parseShareLink(samples[1])!;
    final link = node.toShareLink(displayName: node.name);
    expect(link, isNotNull);
    final back = parseShareLink(link!);
    expect(back?.server, 'hk.example.com');
    expect(back?.protocol, Protocol.trojan);
  });
}
