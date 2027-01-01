// ignore_for_file: avoid_print
// 本地 VMess e2e：sing-box A 作 VMess 服务端，cnm13 生成的配置
// 作客户端（mixed 入站 -> VMess 出站 -> A -> 本地 HTTP）。
// 用法：dart tool/e2e_vmess.dart <输出目录>，再配合 e2e_vmess.sh。
import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';

void main(List<String> args) {
  final dir = Directory(args.isEmpty ? '/tmp/cnm13-e2e-vmess' : args[0])
    ..createSync(recursive: true);
  const uuid = '11111111-2222-3333-4444-555555555555';
  // 服务端：VMess TCP 入站（alterId 0 / auto，与常见节点一致）。
  final server = {
    'log': {'level': 'info'},
    'inbounds': [
      {
        'type': 'vmess',
        'tag': 'vmess-in',
        'listen': '127.0.0.1',
        'listen_port': 18081,
        'users': [
          {'name': 'e2e', 'uuid': uuid, 'alterId': 0},
        ],
      },
    ],
    'outbounds': [
      {'type': 'direct', 'tag': 'direct'},
    ],
    'route': {'final': 'direct'},
  };
  // 客户端：走真实解析+配置生成路径（vmess 链接 -> 配置）。
  final link = 'vmess://${base64Encode(utf8.encode(jsonEncode({
        'v': '2',
        'ps': 'local-vmess',
        'add': '127.0.0.1',
        'port': '18081',
        'id': uuid,
        'aid': '0',
        'scy': 'auto',
        'net': 'tcp',
        'type': 'none',
        'host': '',
        'path': '',
        'tls': '',
      })))}';
  final node = parseShareLink(link)!;
  final client = generateSingBoxConfig(
    [node],
    node.id,
    ProxyMode.global,
    options: const ConfigOptions(mixedPort: 12082, clashApiPort: 19092),
  );
  // e2e 目标是本机 HTTP，私网直连规则会绕过 VMess 测不到链路，
  // 仅在 e2e 配置里去掉该规则（生产配置保留）。
  (client['route'] as Map)['rules'] = [];
  File('${dir.path}/server.json').writeAsStringSync(jsonEncode(server));
  File('${dir.path}/client.json').writeAsStringSync(jsonEncode(client));
  // 绕过大陆模式配置只做 sing-box check（远程规则集不在本地下）。
  final bypass = generateSingBoxConfig(
    [node],
    node.id,
    ProxyMode.bypassCn,
    options: const ConfigOptions(mixedPort: 12083, clashApiPort: 19093),
  );
  File('${dir.path}/bypass.json').writeAsStringSync(jsonEncode(bypass));
  print('configs written to ${dir.path}');
}
