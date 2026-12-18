import 'package:echo_music/data/mock_music_repository.dart';
import 'package:echo_music/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MockMusicRepository repo;

  setUp(() => repo = MockMusicRepository());

  test('featuredPlaylists 全部与按平台筛选', () async {
    final all = await repo.featuredPlaylists();
    expect(all.length, 12);
    for (final source in PlatformSource.values) {
      final filtered = await repo.featuredPlaylists(source: source);
      expect(filtered.length, 4);
      expect(filtered.every((p) => p.source == source), isTrue);
    }
  });

  test('歌单长列表 1000 首且确定性生成', () async {
    final songs = await repo.playlistSongs('qq-pl-0');
    expect(songs.length, MockMusicRepository.songsPerPlaylist);
    final again = await repo.playlistSongs('qq-pl-0');
    expect(again.first.title, songs.first.title);
    expect(songs.every((s) => s.source == PlatformSource.qq), isTrue);
  });

  test('search 按歌名/歌手过滤并支持平台筛选', () async {
    final byTitle = await repo.search('星辰');
    expect(byTitle, isNotEmpty);
    expect(byTitle.every((s) => s.title.contains('星辰')), isTrue);

    final qqOnly = await repo.search('星辰', source: PlatformSource.qq);
    expect(qqOnly.every((s) => s.source == PlatformSource.qq), isTrue);

    expect(await repo.search(''), isEmpty);
    expect(await repo.search('不存在的关键词xyz'), isEmpty);
  });
}
