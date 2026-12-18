import 'models.dart';

/// 数据层抽象接口。
///
/// 真实实现是 SidecarMusicRepository：三平台 API 调用都在 Node 边车里
/// （QQ 官方 Agent Gateway / 网易云官方 ncm-cli / 酷狗本地服务），
/// Flutter 只拿统一的 Song / Playlist。边车不可用或平台未登录时
/// 自动回退演示数据，界面永不白屏，状态在「我的」页明示。
abstract interface class MusicRepository {
  /// 发现页歌单，可按平台筛选（null = 全部）。
  Future<List<Playlist>> featuredPlaylists({PlatformSource? source});

  /// 排行榜（以 Playlist 形态返回，id 形如 qq:chart:26），
  /// 点开走 playlistSongs 拉榜单歌曲。网易云无官方排行榜命令，
  /// 该平台返回空并在状态里说明。
  Future<List<Playlist>> charts({PlatformSource? source});

  Playlist? playlistById(String playlistId);

  /// 歌单内歌曲。真实实现应分页/缓存，演示实现直接生成长列表。
  Future<List<Song>> playlistSongs(String playlistId);

  /// 搜索，可按平台筛选。
  Future<List<Song>> search(String query, {PlatformSource? source});
}
