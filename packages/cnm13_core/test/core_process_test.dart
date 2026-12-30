import 'dart:io';

import 'package:cnm13_core/cnm13_core.dart';
import 'package:test/test.dart';

void main() {
  group('SingBoxProcess', () {
    test('args', () {
      expect(SingBoxProcess.checkArgs('/tmp/c.json'),
          ['check', '-c', '/tmp/c.json']);
      expect(
          SingBoxProcess.runArgs('/tmp/c.json'), ['run', '-c', '/tmp/c.json']);
    });
    test('missing binary version null and check fails gracefully', () async {
      final p = SingBoxProcess(binaryPath: '/nonexistent/sing-box');
      expect(await p.version(), isNull);
      final (ok, msg) =
          await p.writeAndCheck(
          '${Directory.systemTemp.path}${Platform.pathSeparator}cnm13-test-config.json',
          {'log': {}});
      expect(ok, isFalse);
      expect(msg, contains('不可用'));
      expect(p.isRunning, isFalse);
    });
  });
}
