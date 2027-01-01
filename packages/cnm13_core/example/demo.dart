// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:cnm13_core/cnm13_core.dart';

void main() {
  final nodes = parseSubscription(
      'trojan://demo@hk.example.com:443?sni=hk.example.com#HK-Demo\n'
      'vless://11111111-2222-3333-4444-555555555555@de.example.com:443?security=tls&sni=de.example.com#DE-Demo');
  print('parsed ${nodes.length} nodes: ${nodes.map((n) => n.name).join(', ')}');
  final config = generateSingBoxConfig(nodes, nodes.first.id, ProxyMode.bypassCn);
  print(const JsonEncoder.withIndent('  ').convert(config));
}
