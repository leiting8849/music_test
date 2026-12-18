import 'package:echo_music/core/platform/platform_account.dart';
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

  @override
  Future<Map<String, dynamic>> callRpc(
    String method, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 45),
  ]) =>
      handler(method, params);
}

void main() {
  group('Song/Playlist fromJson', () {
    test('边车统一 JSON 映射含封面与平台 id', () {
      final song = Song.fromJson({
        'id': 'qq:abc',
        'title': '星辰之歌',
        'artist': '林晚舟',
        'album': '星辰专辑',
        'durationSeconds': 185,
        'source': 'qq',
        'coverUrl': 'https://example.com/c.jpg',
        'platformSongId': 'abc',
      });
      expect(song.source, PlatformSource.qq);
      expect(song.source.lxCode, 'tx');
      expect(song.durationLabel, '3:05');
      expect(song.coverUrl, contains('example.com'));

      final playlist = Playlist.fromJson({
        'id': 'kugou:chart:8888',
        'title': '酷狗飙升榜',
        'subtitle': '酷狗音乐 · 排行榜',
        'source': 'kugou',
        'songCount': 100,
      });
      expect(playlist.source, PlatformSource.kugou);
      expect(playlist.songCount, 100);
    });
  });

  group('SidecarMusicRepository', () {
    test('边车不可用时回退演示数据，不白屏', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async => throw StateError('no sidecar')),
      );
      final playlists = await repo.featuredPlaylists();
      expect(playlists, isNotEmpty);
      expect(repo.usingDemoData, isTrue);
      final songs = await repo.search('星辰');
      expect(songs, isNotEmpty);
    });

    test('真实数据优先，单平台错误被记录', () async {
      final repo = SidecarMusicRepository(
        _FakeRpc((method, params) async {
          if (method == 'platform.playlists') {
            return {
              'playlists': [
                {
                  'id': 'qq:123',
                  'title': '真实歌单',
                  'subtitle': 'QQ音乐',
                  'source': 'qq',
                  'songCount': 30,
                },
              ],
              'errors': {'netease': '未登录'},
            };
          }
          return {};
        }),
      );
      final playlists = await repo.featuredPlaylists();
      expect(playlists.single.title, '真实歌单');
      expect(repo.usingDemoData, isFalse);
      expect(repo.lastErrors['netease'], '未登录');
      expect(repo.playlistById('qq:123')?.title, '真实歌单');
    });
  });

  group('PlatformAccountStatus connected 语义', () {
    test('QQ configured 即 connected', () {
      const status = PlatformAccountStatus(
        source: PlatformSource.qq,
        configured: true,
      );
      expect(status.connected, isTrue);
      expect(status.label, '已连接');
      const empty = PlatformAccountStatus(source: PlatformSource.qq);
      expect(empty.connected, isFalse);
      expect(empty.label, '未登录');
    });

    test('网易云 configured 未扫码不算 connected，按钮可点去扫码', () {
      const status = PlatformAccountStatus(
        source: PlatformSource.netease,
        configured: true,
        loggedIn: false,
      );
      expect(status.connected, isFalse);
      expect(status.label, '已保存凭证，待扫码');
      const loggedIn = PlatformAccountStatus(
        source: PlatformSource.netease,
        configured: true,
        loggedIn: true,
      );
      expect(loggedIn.connected, isTrue);
      expect(loggedIn.label, '已登录');
    });

    test('酷狗 available / configured 未扫码都不算 connected', () {
      const available = PlatformAccountStatus(
        source: PlatformSource.kugou,
        available: true,
        loggedIn: false,
      );
      expect(available.connected, isFalse);
      expect(available.label, '未登录');
      const configured = PlatformAccountStatus(
        source: PlatformSource.kugou,
        configured: true,
        available: true,
        loggedIn: false,
      );
      expect(configured.connected, isFalse);
      const loggedIn = PlatformAccountStatus(
        source: PlatformSource.kugou,
        available: true,
        loggedIn: true,
      );
      expect(loggedIn.connected, isTrue);
      expect(loggedIn.label, '已登录');
    });

    test('值相等按全部字段（含 available）', () {
      const a = PlatformAccountStatus(
        source: PlatformSource.kugou,
        available: true,
      );
      const b = PlatformAccountStatus(
        source: PlatformSource.kugou,
        available: true,
      );
      const c = PlatformAccountStatus(source: PlatformSource.kugou);
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(equals(c)));
    });
  });

  group('PlatformAccountService', () {
    test('status 解析三平台（含 available）且不含密钥', () async {
      final service = PlatformAccountService(
        _FakeRpc((method, params) async {
          expect(method, 'platform.status');
          return {
            'platforms': {
              'qq': {'configured': true, 'loggedIn': true},
              'netease': {'configured': true, 'loggedIn': false},
              'kugou': {
                'configured': false,
                'loggedIn': false,
                'available': true,
              },
            },
          };
        }),
      );
      final status = await service.status();
      expect(status[PlatformSource.qq]?.label, '已登录');
      expect(status[PlatformSource.qq]?.connected, isTrue);
      expect(status[PlatformSource.netease]?.label, '已保存凭证，待扫码');
      expect(status[PlatformSource.netease]?.connected, isFalse);
      expect(status[PlatformSource.kugou]?.available, isTrue);
      expect(status[PlatformSource.kugou]?.connected, isFalse);
      expect(status[PlatformSource.kugou]?.label, '未登录');
    });

    test('saveCredentials 返回边车 warning，无警告返回 null', () async {
      Map<String, dynamic>? seenParams;
      final warningService = PlatformAccountService(
        _FakeRpc((method, params) async {
          expect(method, 'platform.saveCredentials');
          seenParams = params;
          return {'warning': 'Key 校验未通过，请确认后重试'};
        }),
      );
      final warning = await warningService.saveCredentials(
        PlatformSource.qq,
        apiKey: '  qmk-test  ',
      );
      expect(warning, 'Key 校验未通过，请确认后重试');
      expect(seenParams?['apiKey'], 'qmk-test');

      final okService = PlatformAccountService(
        _FakeRpc((method, params) async => <String, dynamic>{}),
      );
      expect(
        await okService.saveCredentials(PlatformSource.qq, apiKey: 'x'),
        isNull,
      );

      final blankService = PlatformAccountService(
        _FakeRpc((method, params) async => {'warning': '  '}),
      );
      expect(
        await blankService.saveCredentials(PlatformSource.qq, apiKey: 'x'),
        isNull,
      );
    });

    test('loginCancel 传 source/sessionId，失败吞掉不抛', () async {
      String? seenMethod;
      Map<String, dynamic>? seenParams;
      final service = PlatformAccountService(
        _FakeRpc((method, params) async {
          seenMethod = method;
          seenParams = params;
          return <String, dynamic>{};
        }),
      );
      await service.loginCancel(PlatformSource.netease, 'sess-1');
      expect(seenMethod, 'platform.loginCancel');
      expect(seenParams, {'source': 'netease', 'sessionId': 'sess-1'});

      // 边车未实现 loginCancel（旧版本）时也不能打扰用户。
      final legacyService = PlatformAccountService(
        _FakeRpc((method, params) async => throw StateError('unknown')),
      );
      await expectLater(
        legacyService.loginCancel(PlatformSource.kugou, null),
        completes,
      );
    });
  });
}
