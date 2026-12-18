import 'package:echo_music/core/sidecar_rpc.dart';
import 'package:echo_music/data/sidecar_music_repository.dart';
import 'package:echo_music/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRpc implements SidecarRpc {
  _FakeRpc(this.handler);

  final Future<Map<String, dynamic>> Function(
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

Map<String, dynamic> _playlistJson(String id, String source) => {
      'id': id,
      'title': '歌单 $id',
      'subtitle': source,
      'source': source,
      'songCount': 10,
    };

Map<String, dynamic> _songJson(String id, String source) => {
      'id': id,
      'title': '歌曲 $id',
      'artist': '歌手',
      'album': '专辑',
      'durationSeconds': 200,
      'source': source,
      'platformSongId': id,
    };

void main() {
  group('SidecarMusicRepository 部分失败与真实空结果', () {
    test('单平台失败时其他平台真实数据照常，lastErrors 保留', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async => {
              'playlists': [_playlistJson('qq:1', 'qq')],
              'errors': {'netease': '未登录', 'kugou': '未登录'},
            }),
      );
      final playlists = await repo.featuredPlaylists();
      expect(playlists.single.id, 'qq:1');
      expect(repo.usingDemoData, isFalse);
      expect(repo.lastErrors, {'netease': '未登录', 'kugou': '未登录'});
    });

    test('单平台筛选真实返回空且无错误：尊重空结果不用演示冒充', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async {
          expect(params['source'], 'netease');
          return {'playlists': <dynamic>[], 'errors': <String, dynamic>{}};
        }),
      );
      final playlists =
          await repo.featuredPlaylists(source: PlatformSource.netease);
      expect(playlists, isEmpty);
      expect(repo.usingDemoData, isFalse);
    });

    test('单平台筛选返回空且该平台有错误：回退该平台演示数据', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async => {
              'playlists': <dynamic>[],
              'errors': {'netease': '未登录'},
            }),
      );
      final playlists =
          await repo.featuredPlaylists(source: PlatformSource.netease);
      expect(playlists, isNotEmpty);
      expect(
        playlists.every((p) => p.source == PlatformSource.netease),
        isTrue,
      );
      expect(repo.usingDemoData, isTrue);
      expect(repo.lastErrors['netease'], '未登录');
    });

    test('全平台查询返回空：无法区分未配置，保守回退演示', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async =>
            {'playlists': <dynamic>[], 'errors': <String, dynamic>{}}),
      );
      final playlists = await repo.featuredPlaylists();
      expect(playlists, isNotEmpty);
      expect(repo.usingDemoData, isTrue);
    });

    test('charts 真实数据 usingDemoData=false，失败回退=true', () async {
      final realRepo = SidecarMusicRepository(
        _FakeRpc((method, params) async {
          expect(method, 'platform.charts');
          return {
            'charts': [_playlistJson('qq:chart:26', 'qq')],
            'errors': <String, dynamic>{},
          };
        }),
      );
      final charts = await realRepo.charts();
      expect(charts.single.id, 'qq:chart:26');
      expect(realRepo.usingDemoData, isFalse);

      final demoRepo = SidecarMusicRepository(
        _FakeRpc((method, params) async => throw StateError('no sidecar')),
      );
      final demoCharts = await demoRepo.charts();
      expect(demoCharts, isNotEmpty);
      expect(demoRepo.usingDemoData, isTrue);
      expect(demoRepo.lastErrors['sidecar'], contains('no sidecar'));
    });

    test('charts 单平台真实空结果尊重空（如网易云无排行榜）', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async =>
            {'charts': <dynamic>[], 'errors': <String, dynamic>{}}),
      );
      final charts = await repo.charts(source: PlatformSource.netease);
      expect(charts, isEmpty);
      expect(repo.usingDemoData, isFalse);
    });

    test('search 单平台真实空结果尊重空，其他平台错误不影响', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async => {
              'songs': <dynamic>[],
              'errors': {'qq': '未配置'},
            }),
      );
      final songs = await repo.search('不存在', source: PlatformSource.kugou);
      expect(songs, isEmpty);
      expect(repo.usingDemoData, isFalse);
      expect(repo.lastErrors['qq'], '未配置');
    });

    test('search 单平台失败回退演示搜索', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async => {
              'songs': <dynamic>[],
              'errors': {'netease': '未登录'},
            }),
      );
      final songs =
          await repo.search('星辰', source: PlatformSource.netease);
      expect(songs, isNotEmpty);
      expect(songs.every((s) => s.source == PlatformSource.netease), isTrue);
      expect(repo.usingDemoData, isTrue);
    });
  });

  group('SidecarMusicRepository 缓存 TTL 与 clearCache', () {
    test('列表缓存 TTL 内不重拉，clearCache 后重拉', () async {
      var now = DateTime(2026, 12, 18, 12);
      final rpc = _FakeRpc((method, params) async => {
            'playlists': [_playlistJson('qq:1', 'qq')],
            'errors': {'netease': '未登录'},
          });
      final repo = SidecarMusicRepository(rpc, clock: () => now);

      await repo.featuredPlaylists();
      await repo.featuredPlaylists();
      expect(rpc.count('platform.playlists'), 1);

      now = now.add(const Duration(minutes: 4));
      await repo.featuredPlaylists();
      expect(rpc.count('platform.playlists'), 1);

      now = now.add(const Duration(minutes: 2)); // 共 6 分钟，超 TTL
      await repo.featuredPlaylists();
      expect(rpc.count('platform.playlists'), 2);

      repo.clearCache();
      await repo.featuredPlaylists();
      expect(rpc.count('platform.playlists'), 3);
    });

    test('缓存命中恢复当时的 usingDemoData 与 lastErrors', () async {
      final rpc = _FakeRpc((method, params) async {
        if (method == 'platform.playlists') {
          return {
            'playlists': [_playlistJson('qq:1', 'qq')],
            'errors': {'netease': '未登录'},
          };
        }
        return {
          'songs': [_songJson('qq:s1', 'qq')],
          'errors': <String, dynamic>{},
        };
      });
      final repo = SidecarMusicRepository(rpc);

      await repo.featuredPlaylists();
      expect(repo.lastErrors['netease'], '未登录');

      await repo.search('歌'); // 新拉取清掉旧错误
      expect(repo.lastErrors, isEmpty);

      await repo.featuredPlaylists(); // 命中缓存，恢复该数据的错误信息
      expect(rpc.count('platform.playlists'), 1);
      expect(repo.lastErrors['netease'], '未登录');
      expect(repo.usingDemoData, isFalse);
    });

    test('playlistSongs 缓存未命中且 playlistById 为空仍走详情拉取',
        () async {
      var now = DateTime(2026, 12, 18, 12);
      final rpc = _FakeRpc((method, params) async {
        expect(method, 'platform.playlistDetail');
        expect(params['playlistId'], 'qq:deep-link');
        return {
          'playlist': _playlistJson('qq:deep-link', 'qq'),
          'songs': [_songJson('qq:s1', 'qq'), _songJson('qq:s2', 'qq')],
        };
      });
      final repo = SidecarMusicRepository(rpc, clock: () => now);

      expect(repo.playlistById('qq:deep-link'), isNull);
      final songs = await repo.playlistSongs('qq:deep-link');
      expect(songs.length, 2);
      expect(repo.playlistById('qq:deep-link')?.title, '歌单 qq:deep-link');

      await repo.playlistSongs('qq:deep-link'); // TTL 内命中缓存
      expect(rpc.count('platform.playlistDetail'), 1);

      now = now.add(const Duration(minutes: 6)); // 过期重拉
      await repo.playlistSongs('qq:deep-link');
      expect(rpc.count('platform.playlistDetail'), 2);

      repo.clearCache();
      expect(repo.playlistById('qq:deep-link'), isNull);
      await repo.playlistSongs('qq:deep-link');
      expect(rpc.count('platform.playlistDetail'), 3);
    });

    test('真实空歌单尊重空并缓存，错误结果不缓存', () async {
      var fail = false;
      final rpc = _FakeRpc((method, params) async {
        if (fail) return {'songs': <dynamic>[], 'error': '平台超时'};
        return {'songs': <dynamic>[]};
      });
      final repo = SidecarMusicRepository(rpc);

      expect(await repo.playlistSongs('kugou:empty'), isEmpty);
      expect(await repo.playlistSongs('kugou:empty'), isEmpty);
      expect(rpc.count('platform.playlistDetail'), 1);
      expect(repo.lastErrors.containsKey('detail'), isFalse);

      fail = true;
      expect(await repo.playlistSongs('kugou:broken'), isEmpty);
      expect(repo.lastErrors['detail'], '平台超时');
      expect(await repo.playlistSongs('kugou:broken'), isEmpty);
      expect(rpc.count('platform.playlistDetail'), 3); // 错误不缓存，重试
    });
  });
}
