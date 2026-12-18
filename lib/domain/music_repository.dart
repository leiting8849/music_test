import 'models.dart';

/// 数据层抽象接口。
///
/// 接入真实平台时，为 QQ音乐 / 网易云 / 酷狗各写一个适配器实现，
/// 把平台返回的数据映射成统一的 Song / Playlist；
/// 界面层和播放层完全不用改。
abstract interface class MusicRepository {
  /// 发现页歌单，可按平台筛选（null = 全部）。
  Future<List<Playlist>> featuredPlaylists({PlatformSource? source});

  Playlist? playlistById(String playlistId);

  /// 歌单内歌曲。真实实现应分页/缓存，演示实现直接生成长列表。
  Future<List<Song>> playlistSongs(String playlistId);

  /// 搜索，可按平台筛选。
  Future<List<Song>> search(String query, {PlatformSource? source});
}
