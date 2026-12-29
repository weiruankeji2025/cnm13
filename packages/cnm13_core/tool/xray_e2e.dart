/// Xray 配置生成器真机校验工具（v0.8.0）：
/// 生成覆盖各协议/传输/模式/策略组/链式/自定义规则的配置到指定目录，
/// 再用官方 xray 二进制逐个 `xray run -test` 校验。
/// 用法：dart run tool/xray_e2e.dart /tmp/xray-configs
library;

import 'dart:convert';
import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';

ProxyNode n(String id, Protocol p,
        {String? network,
        bool tls = false,
        String? path,
        String? host,
        String? extra,
        String? seed,
        String? headerType,
        String? obfs}) =>
    ProxyNode(
      id: id,
      name: id,
      protocol: p,
      server: 'example.com',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      password: 'pw',
      method: 'aes-256-gcm',
      network: network,
      path: path,
      host: host,
      tls: tls,
      sni: tls ? 'example.com' : null,
      publicKey:
          network == 'xhttp' ? 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' : null,
      shortId: network == 'xhttp' ? 'abcd' : null,
      fingerprint: 'chrome',
      extra: extra,
      seed: seed,
      headerType: headerType,
      obfs: obfs,
      obfsPassword: obfs == null ? null : 'obfspw',
      privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      peerPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      localAddress: '172.16.0.2/32',
    );

void main(List<String> args) {
  final dir = Directory(args.isEmpty ? '/tmp/xray-configs' : args.first)
    ..createSync(recursive: true);
  final nodes = [
    n('xhttp', Protocol.vless,
        network: 'xhttp',
        tls: true,
        path: '/xh',
        host: 'example.com',
        extra: '{"xPaddingBytes":"100-1000"}'),
    n('kcp', Protocol.vmess, network: 'kcp', seed: 's', headerType: 'srtp'),
    n('ws', Protocol.trojan, network: 'ws', tls: true, path: '/ws'),
    n('grpc', Protocol.vless, network: 'grpc', tls: true, path: 'grpcsvc'),
    n('hy2', Protocol.hysteria2, tls: true, obfs: 'salamander'),
    n('ss', Protocol.shadowsocks, network: null),
    n('socks', Protocol.socks, network: null),
    n('wg', Protocol.wireguard, network: null),
    n('tuic', Protocol.tuic, network: null, tls: true),
  ];
  final cases = <String, Map<String, dynamic>>{
    for (final mode in ProxyMode.values)
      'mode-${mode.name}': generateXrayConfig(nodes, 'xhttp', mode),
    'auto-group': generateXrayConfig(nodes, 'xhttp', ProxyMode.bypassCn,
        groups: defaultStrategyGroups(), activeGroupId: 'auto'),
    'manual-group': generateXrayConfig(nodes, 'ws', ProxyMode.rule,
        groups: defaultStrategyGroups(), activeGroupId: 'manual'),
    'chain': generateXrayConfig(nodes, 'xhttp', ProxyMode.global,
        chain:
            ChainConfig(enabled: true, entryNodeId: 'ws', exitNodeId: 'xhttp')),
    'custom-rules': generateXrayConfig(nodes, 'kcp', ProxyMode.rule,
        customRules: [
          CustomRule(
              id: 'r1',
              matchType: RuleMatchType.domainSuffix,
              value: 'example.org',
              action: RuleAction.direct),
          CustomRule(
              id: 'r2',
              matchType: RuleMatchType.domainKeyword,
              value: 'ads',
              action: RuleAction.block),
          CustomRule(
              id: 'r3',
              matchType: RuleMatchType.ipCidr,
              value: '203.0.113.0/24',
              action: RuleAction.proxy),
        ]),
  };
  for (final e in cases.entries) {
    File('${dir.path}/${e.key}.json')
        .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(e.value));
    stdout.writeln('${dir.path}/${e.key}.json');
  }
}
