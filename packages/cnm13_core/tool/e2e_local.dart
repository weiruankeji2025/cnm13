/// 本机链路实测配置生成器（不含任何真实节点/订阅）。
///
/// 生成三份配置到参数目录：
/// - direct.json：mixed 入站 12080 -> direct 出站
/// - chain.json ：mixed 入站 12081 -> SOCKS 出站(127.0.0.1:12080)，
///   即 cnm13 生成的 SOCKS 节点配置指向上一份 sing-box 的入站，
///   验证「节点出站 + 入站转发」整条链路。
/// - all-protocols.json：每种协议各一个示例节点（example.com 占位），
///   只用于 `sing-box check` 校验生成器与核心版本兼容，不发起连接。
import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';

void writeJson(String path, Map<String, dynamic> config) {
  File(path)
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config));
  stdout.writeln('wrote $path');
}

void main(List<String> args) {
  final dir = args.isEmpty ? '.' : args.first;
  Directory(dir).createSync(recursive: true);

  writeJson(
    '$dir/direct.json',
    generateSingBoxConfig(const [], null, ProxyMode.direct,
        options: const ConfigOptions(mixedPort: 12080, clashApiPort: 19090)),
  );

  final socksNode = parseShareLink('socks://127.0.0.1:12080#local-chain')!;
  writeJson(
    '$dir/chain.json',
    generateSingBoxConfig([socksNode], socksNode.id, ProxyMode.global,
        options: const ConfigOptions(mixedPort: 12081, clashApiPort: 19091)),
  );

  final samples = <String>[
    'vmess://${base64.encode(utf8.encode(jsonEncode({
          'v': '2',
          'ps': 'VM',
          'add': 'vm.example.com',
          'port': '443',
          'id': '11111111-2222-3333-4444-555555555555',
          'aid': '0',
          'net': 'ws',
          'host': 'cdn.example.com',
          'path': '/ws',
          'tls': 'tls',
          'sni': 'vm.example.com'
        })))}',
    'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=tls&sni=de.example.com#VL',
    'ss://${base64.encode(utf8.encode('aes-256-gcm:mypass'))}@sg.example.com:8388#SS',
    'trojan://secret@hk.example.com:443?sni=hk.example.com#TJ',
    'hysteria2://pw@kr.example.com:443?sni=kr.example.com#HY2',
    'tuic://11111111-2222-3333-4444-555555555555:pw@tw.example.com:443?congestion_control=bbr&sni=tw.example.com#TUIC',
    'socks://127.0.0.1:1080#SOCKS',
    'http://127.0.0.1:8080#HTTP',
  ].map(parseShareLink).whereType<ProxyNode>().toList();
  // WireGuard 需合法 base64 密钥，单独构造（占位密钥，仅 check）。
  samples.add(ProxyNode(
    id: 'wg-sample',
    name: 'WG',
    protocol: Protocol.wireguard,
    server: 'wg.example.com',
    port: 51820,
    privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    peerPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    localAddress: '172.16.0.2/32',
  ));
  writeJson(
    '$dir/all-protocols.json',
    generateSingBoxConfig(samples, samples.first.id, ProxyMode.global,
        options: const ConfigOptions(mixedPort: 12082)),
  );
  stdout.writeln('sample nodes: ${samples.length}');
}
