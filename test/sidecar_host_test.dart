import 'package:echo_music/core/lx/sidecar_lx_plugin_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('redactSidecarLogLine', () {
    test('打码 QQ key / Bearer / 键值对密钥', () {
      expect(
        redactSidecarLogLine('saved key qmk-abc123XYZ_- done'),
        'saved key qmk-*** done',
      );
      expect(
        redactSidecarLogLine('Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.x'),
        isNot(contains('eyJhbGci')),
      );
      expect(
        redactSidecarLogLine('apiKey=supersecret cookie=abc; x=1'),
        isNot(contains('supersecret')),
      );
      expect(
        redactSidecarLogLine('privateKey: -----BEGIN-----'),
        isNot(contains('BEGIN')),
      );
    });

    test('普通日志原样保留，过长截断', () {
      expect(redactSidecarLogLine('sidecar ready'), 'sidecar ready');
      final long = redactSidecarLogLine('x' * 1000);
      expect(long.length, lessThan(600));
      expect(long, contains('已截断'));
    });
  });

  group('SidecarLxPluginHost 启动失败与 dispose', () {
    test('进程拉不起来时 healthCheck 报失败且可重试，dispose 不抛', () async {
      final host = SidecarLxPluginHost(
        nodeExecutable: 'echo-nonexistent-node-binary',
        hostScriptPath: 'nonexistent-host.js',
      );
      final first = await host.healthCheck();
      expect(first.ok, isFalse);
      // 启动失败后单飞缓存已清空，第二次调用会重新尝试（仍失败）。
      final second = await host.healthCheck();
      expect(second.ok, isFalse);
      await expectLater(host.dispose(), completes);
      // 重复 dispose 幂等。
      await expectLater(host.dispose(), completes);
    });
  });
}
