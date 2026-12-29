import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

void main() {
  group('nodeBadge 国家徽章（v0.5.0 卡片网格）', () {
    test('中文地区名识别', () {
      expect(nodeBadge('日本东京 01', 'vless'), 'JP');
      expect(nodeBadge('香港 02', 'trojan'), 'HK');
      expect(nodeBadge('新加坡 01', 'hysteria2'), 'SG');
      expect(nodeBadge('美国洛杉矶 03', 'vmess'), 'US');
      expect(nodeBadge('德国法兰克福 01', 'shadowsocks'), 'DE');
    });
    test('英文与城市名识别', () {
      expect(nodeBadge('Tokyo Premium', 'vless'), 'JP');
      expect(nodeBadge('Los Angeles 2', 'trojan'), 'US');
      expect(nodeBadge('Frankfurt DE', 'ss'), 'DE');
    });
    test('国旗 emoji 识别', () {
      expect(nodeBadge('🇯🇵 节点A', 'vless'), 'JP');
      expect(nodeBadge('🇭🇰 IPLC', 'trojan'), 'HK');
    });
    test('独立两位代码识别', () {
      expect(nodeBadge('[HK] 01', 'vless'), 'HK');
      expect(nodeBadge('JP-02', 'vless'), 'JP');
    });
    test('识别不了回退协议缩写，不乱猜国家', () {
      expect(nodeBadge('高速节点 01', 'vless'), 'VLES');
      expect(nodeBadge('Premium Line', 'trojan'), 'TROJ');
      expect(nodeBadge('节点', 'ss'), 'SS');
      expect(nodeBadge('节点', ''), '··');
    });
    test('改名后徽章随展示名走', () {
      // 用户把节点改名为「我的日本线」，徽章应显示 JP。
      expect(nodeBadge('我的日本线', 'vless'), 'JP');
    });
  });
}
