import 'package:echo_music/core/download/download_manager.dart';
import 'package:echo_music/core/lx/mock_lx_plugin_host.dart';
import 'package:echo_music/core/playback/mock_playback_engine.dart';
import 'package:echo_music/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

Song makeSong(String id) => Song(
      id: id,
      title: '歌 $id',
      artist: '歌手',
      album: '专辑',
      duration: const Duration(minutes: 3),
      source: PlatformSource.netease,
      coverSeed: 1,
      platformSongId: 'wy-$id',
    );

void main() {
  group('MockPlaybackEngine', () {
    late MockPlaybackEngine engine;

    setUp(() => engine = MockPlaybackEngine(lxHost: MockLxPluginHost()));
    tearDown(() => engine.dispose());

    test('playQueue 经 lx 解析后开始播放', () async {
      await engine.playQueue([makeSong('1'), makeSong('2')], 0);
      final snapshot = engine.snapshotListenable.value;
      expect(snapshot.currentSong?.id, '1');
      expect(snapshot.isPlaying, isTrue);
      expect(snapshot.resolvedUrl, contains('wy-1'));
    });

    test('togglePlayPause 与 next/previous 切歌', () async {
      await engine.playQueue([makeSong('1'), makeSong('2')], 0);
      await engine.togglePlayPause();
      expect(engine.snapshotListenable.value.isPlaying, isFalse);
      await engine.togglePlayPause();
      expect(engine.snapshotListenable.value.isPlaying, isTrue);

      await engine.next();
      expect(engine.snapshotListenable.value.currentSong?.id, '2');
      await engine.next(); // 循环回第一首
      expect(engine.snapshotListenable.value.currentSong?.id, '1');
      await engine.previous();
      expect(engine.snapshotListenable.value.currentSong?.id, '2');
    });

    test('seek 钳制在歌曲时长内', () async {
      await engine.playQueue([makeSong('1')], 0);
      await engine.seek(const Duration(minutes: 10));
      expect(engine.positionListenable.value, const Duration(minutes: 3));
      await engine.seek(const Duration(seconds: -5));
      expect(engine.positionListenable.value, Duration.zero);
    });
  });

  group('MockLxPluginHost', () {
    test('健康检查、导入、校验、解析播放/下载 URL', () async {
      final host = MockLxPluginHost();
      expect((await host.healthCheck()).ok, isTrue);
      final info = await host.importScript(url: 'https://example.com/s.js');
      expect((await host.validateScript(info.id)).ok, isTrue);
      final play = await host.resolvePlayUrl(makeSong('9'));
      expect(play.url, contains('/play/wy-9'));
      final download = await host.resolveDownloadUrl(makeSong('9'));
      expect(download.url, contains('/download/wy-9'));
      expect(download.quality, AudioQuality.lossless);
    });
  });

  group('MockDownloadManager', () {
    test('enqueue 经 lx 解析后进入下载并可暂停/取消', () async {
      final manager = MockDownloadManager(lxHost: MockLxPluginHost());
      addTearDown(manager.dispose);
      final task = await manager.enqueue(makeSong('7'));
      expect(task.status, DownloadStatus.downloading);
      expect(task.resolvedUrl, contains('/download/wy-7'));
      expect(task.savePath, contains('.flac'));

      await manager.pause(task.id);
      expect(
        manager.tasksListenable.value.first.status,
        DownloadStatus.paused,
      );
      await manager.cancel(task.id);
      expect(manager.tasksListenable.value, isEmpty);
    });
  });
}
