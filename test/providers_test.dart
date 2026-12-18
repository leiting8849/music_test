import 'dart:async';

import 'package:echo_music/app/providers.dart';
import 'package:echo_music/core/platform/platform_account.dart';
import 'package:echo_music/core/sidecar_rpc.dart';
import 'package:echo_music/domain/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRpc implements SidecarRpc {
  _FakeRpc(this.handler);

  Future<Map<String, dynamic>> Function(
    String method,
    Map<String, dynamic> params,
  ) handler;

  final Map<String, int> calls = {};

  int count(String method) => calls[method] ?? 0;

  @override
  Future<Map<String, dynamic>> callRpc(
    String method, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 45),
  ]) {
    calls[method] = count(method) + 1;
    return handler(method, params);
  }
}

Map<String, dynamic> _statusPayload({bool qqConfigured = false}) => {
      'platforms': {
        'qq': {'configured': qqConfigured, 'loggedIn': false},
        'netease': {'configured': true, 'loggedIn': false},
        'kugou': {'configured': false, 'loggedIn': false, 'available': true},
      },
    };

void main() {
  group('PlatformStatusController.refresh', () {
    late _FakeRpc rpc;
    late ProviderContainer container;

    setUp(() {
      rpc = _FakeRpc((method, params) async => _statusPayload());
      container = ProviderContainer(
        overrides: [sidecarRpcProvider.overrideWithValue(rpc)],
      );
      addTearDown(container.dispose);
    });

    test('初始状态按平台语义解析', () async {
      final status = await container.read(platformStatusProvider.future);
      expect(status[PlatformSource.qq]?.connected, isFalse);
      // 网易云已保存凭证未扫码：不算 connected，扫码按钮可点。
      expect(status[PlatformSource.netease]?.connected, isFalse);
      expect(status[PlatformSource.netease]?.label, '已保存凭证，待扫码');
      expect(status[PlatformSource.kugou]?.available, isTrue);
      expect(status[PlatformSource.kugou]?.connected, isFalse);
    });

    test('刷新中保留旧数据（不全屏 loading），失败也保留', () async {
      final initial = await container.read(platformStatusProvider.future);

      final gate = Completer<Map<String, dynamic>>();
      rpc.handler = (method, params) => gate.future;
      final refreshFuture =
          container.read(platformStatusProvider.notifier).refresh();

      // 刷新进行中：isLoading 但旧数据还在，UI 不闪烁。
      final during = container.read(platformStatusProvider);
      expect(during.isLoading, isTrue);
      expect(during.hasValue, isTrue);
      expect(during.valueOrNull, same(initial));

      gate.completeError(StateError('边车挂了'));
      await refreshFuture;

      final after = container.read(platformStatusProvider);
      expect(after.isLoading, isFalse);
      expect(after.hasError, isFalse);
      expect(after.valueOrNull, same(initial));
    });

    test('内容未变保留旧实例，内容变化才更新', () async {
      final initial = await container.read(platformStatusProvider.future);

      rpc.handler = (method, params) async => _statusPayload();
      await container.read(platformStatusProvider.notifier).refresh();
      expect(
        container.read(platformStatusProvider).valueOrNull,
        same(initial),
        reason: '内容相同不应换新 Map，避免发现页无谓重拉',
      );

      rpc.handler =
          (method, params) async => _statusPayload(qqConfigured: true);
      await container.read(platformStatusProvider.notifier).refresh();
      final updated = container.read(platformStatusProvider).valueOrNull;
      expect(updated, isNot(same(initial)));
      expect(updated?[PlatformSource.qq]?.connected, isTrue);
    });

    test('刷新时清仓库缓存，下次拉取走边车', () async {
      rpc.handler = (method, params) async {
        if (method == 'platform.playlists') {
          return {
            'playlists': [
              {
                'id': 'qq:1',
                'title': '真实歌单',
                'subtitle': 'QQ音乐',
                'source': 'qq',
                'songCount': 10,
              },
            ],
            'errors': <String, dynamic>{},
          };
        }
        return _statusPayload();
      };
      await container.read(platformStatusProvider.future);

      final repo = container.read(musicRepositoryProvider);
      await repo.featuredPlaylists();
      await repo.featuredPlaylists(); // TTL 内命中缓存
      expect(rpc.count('platform.playlists'), 1);

      await container.read(platformStatusProvider.notifier).refresh();
      await repo.featuredPlaylists(); // 缓存已清，重新拉
      expect(rpc.count('platform.playlists'), 2);
    });

    test('状态值相等：同内容不同实例相等', () {
      const a = PlatformAccountStatus(
        source: PlatformSource.netease,
        configured: true,
      );
      const b = PlatformAccountStatus(
        source: PlatformSource.netease,
        configured: true,
      );
      expect(a, equals(b));
    });
  });
}
