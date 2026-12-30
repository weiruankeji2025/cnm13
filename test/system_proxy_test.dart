import 'package:cnm13/ui/system_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('残留匹配任意本地端口（v1.0.2）', () {
    test('旧端口残留认出', () {
      expect(isLocalProxyServer('127.0.0.1:2080'), isTrue);
      expect(isLocalProxyServer('127.0.0.1:7890'), isTrue);
      expect(isLocalProxyServer('http=127.0.0.1:10809;socks=127.0.0.1:10808'),
          isTrue);
    });
    test('非本机不误认', () {
      expect(isLocalProxyServer('192.168.1.1:8080'), isFalse);
      expect(isLocalProxyServer('proxy.example.com:8080'), isFalse);
      expect(isLocalProxyServer(null), isFalse);
      expect(isLocalProxyServer(''), isFalse);
    });
    test('PAC 只认自家路径', () {
      expect(isOurPacUrl('http://127.0.0.1:54321/proxy.pac'), isTrue);
      expect(isOurPacUrl('http://127.0.0.1:8080/other.pac'), isFalse);
      expect(isOurPacUrl('http://example.com/proxy.pac'), isFalse);
    });
    test('isOurProxyState', () {
      expect(
          isOurProxyState(
              const SystemProxyState(enable: 1, server: '127.0.0.1:9999')),
          isTrue);
      expect(
          isOurProxyState(
              const SystemProxyState(enable: 0, server: '127.0.0.1:9999')),
          isFalse);
      expect(
          isOurProxyState(const SystemProxyState(
              enable: 0, autoConfigUrl: 'http://127.0.0.1:1/proxy.pac')),
          isTrue);
    });
  });

  group('既有纯函数不回归', () {
    test('parseRegQuery', () {
      final s = parseRegQuery(
          '    ProxyEnable    REG_DWORD    0x1\n'
          '    ProxyServer    REG_SZ    127.0.0.1:2080\n');
      expect(s.enable, 1);
      expect(s.server, '127.0.0.1:2080');
    });
    test('buildProxyOverride 补本地直连且去重', () {
      final o = buildProxyOverride('localhost;example.com');
      expect(o.split(';').where((e) => e == 'localhost').length, 1);
      expect(o, contains('127.*'));
      expect(o, contains('<local>'));
    });
  });
}
