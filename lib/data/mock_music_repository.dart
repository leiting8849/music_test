import '../domain/models.dart';
import '../domain/music_repository.dart';

/// 演示数据仓库：离线、确定性生成，不依赖网络。
///
/// 每个歌单生成 1000 首歌，专门用来验证长列表滚动是否流畅。
class MockMusicRepository implements MusicRepository {
  MockMusicRepository();

  static const int songsPerPlaylist = 1000;

  static const _playlistTitles = <PlatformSource, List<String>>{
    PlatformSource.qq: ['巅峰热歌', '深夜电台', '华语新声', '城市漫步'],
    PlatformSource.netease: ['私人雷达', '云村热评', '民谣小馆', '电子派对'],
    PlatformSource.kugou: ['飙升榜单', 'DJ 热播', '经典老歌', '粤语金曲'],
  };

  static const _titleParts = [
    '星辰', '晚风', '回声', '远方', '夏日', '雨后', '霓虹', '山海',
    '时光', '梦境', '海岸', '晨光', '夜色', '微光', '流年', '归途',
  ];
  static const _titleSuffix = [
    '之歌', '物语', '漫游', '信件', '地图', '回响', '序曲', '终章',
  ];
  static const _artists = [
    '林晚舟', '陈默', '苏青', '陆遥', '沈一白', '顾南乔',
    '江枫', '白鹭', '程野', '温言', '韩松', '叶蓁',
  ];

  late final List<Playlist> _playlists = [
    for (final source in PlatformSource.values)
      for (var i = 0; i < _playlistTitles[source]!.length; i++)
        Playlist(
          id: '${source.name}-pl-$i',
          title: _playlistTitles[source]![i],
          subtitle: '${source.label} · 精选歌单',
          source: source,
          coverSeed: source.index * 10 + i,
          songCount: songsPerPlaylist,
          description: '演示歌单：1000 首本地生成歌曲，用于验证长列表滚动流畅度。',
        ),
  ];

  final Map<String, List<Song>> _songCache = {};

  @override
  Future<List<Playlist>> featuredPlaylists({PlatformSource? source}) async {
    if (source == null) return List.unmodifiable(_playlists);
    return _playlists.where((p) => p.source == source).toList();
  }

  @override
  Future<List<Playlist>> charts({PlatformSource? source}) async {
    // 演示排行榜：借用各平台第一个歌单，标题加「榜」。
    final result = <Playlist>[];
    for (final s in PlatformSource.values) {
      if (source != null && s != source) continue;
      final base = _playlists.firstWhere((p) => p.source == s);
      result.add(Playlist(
        id: base.id,
        title: '${s.label}热歌榜',
        subtitle: '${s.label} · 排行榜（演示）',
        source: s,
        coverSeed: base.coverSeed + 100,
        songCount: songsPerPlaylist,
        description: '演示排行榜，登录平台后显示真实榜单。',
      ));
    }
    return result;
  }

  @override
  Playlist? playlistById(String playlistId) {
    for (final p in _playlists) {
      if (p.id == playlistId) return p;
    }
    return null;
  }

  @override
  Future<List<Song>> playlistSongs(String playlistId) async {
    return _songCache.putIfAbsent(playlistId, () {
      final playlist = playlistById(playlistId);
      if (playlist == null) return const [];
      return List.generate(songsPerPlaylist, (i) {
        // 确定性伪随机：同一首歌每次生成结果一致，方便缓存与测试。
        final seed = playlist.coverSeed * 100003 + i * 97;
        final title =
            '${_titleParts[seed % _titleParts.length]}${_titleSuffix[(seed ~/ 7) % _titleSuffix.length]} ${i + 1}';
        return Song(
          id: '$playlistId-song-$i',
          title: title,
          artist: _artists[(seed ~/ 13) % _artists.length],
          album: '${_titleParts[(seed ~/ 3) % _titleParts.length]}专辑',
          duration: Duration(seconds: 150 + seed % 180),
          source: playlist.source,
          coverSeed: seed,
          platformSongId: '${playlist.source.lxCode}-$seed',
        );
      });
    });
  }

  @override
  Future<List<Song>> search(String query, {PlatformSource? source}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final results = <Song>[];
    // 在每个平台的第一个歌单里搜，足够演示过滤与防抖。
    for (final s in PlatformSource.values) {
      if (source != null && s != source) continue;
      final songs = await playlistSongs('${s.name}-pl-0');
      for (final song in songs) {
        if (song.title.contains(q) || song.artist.contains(q)) {
          results.add(song);
          if (results.length >= 100) return results;
        }
      }
    }
    return results;
  }
}
