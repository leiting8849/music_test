/// 统一数据模型：界面层只认 Song / Playlist，
/// 不关心数据来自 QQ音乐、网易云还是酷狗。
library;

enum PlatformSource {
  qq('QQ音乐', 'tx'),
  netease('网易云音乐', 'wy'),
  kugou('酷狗音乐', 'kg');

  const PlatformSource(this.label, this.lxCode);

  /// 界面展示名。
  final String label;

  /// lx 自定义音源脚本里使用的 source 代码（tx/wy/kg 通行约定）。
  final String lxCode;
}

enum AudioQuality {
  standard('标准'),
  high('高品质'),
  lossless('无损');

  const AudioQuality(this.label);
  final String label;
}

class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.source,
    required this.coverSeed,
    this.platformSongId,
    this.coverUrl,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final PlatformSource source;

  /// 演示封面渐变的种子；接入真实数据后换成 coverUrl。
  final int coverSeed;

  /// 平台侧歌曲 id，lx 解析播放/下载 URL 时要用。
  final String? platformSongId;

  /// 真实封面 URL（平台 API 返回）；为空时用渐变占位封面。
  final String? coverUrl;

  String get durationLabel {
    final m = duration.inMinutes;
    final s = duration.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// 边车 platform.* 返回的统一 Song JSON。
  factory Song.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String? ?? 'qq';
    final source = PlatformSource.values.firstWhere(
      (s) => s.name == sourceName,
      orElse: () => PlatformSource.qq,
    );
    final id = json['id'] as String? ?? '';
    return Song(
      id: id,
      title: json['title'] as String? ?? '未知歌曲',
      artist: json['artist'] as String? ?? '',
      album: json['album'] as String? ?? '',
      duration:
          Duration(seconds: (json['durationSeconds'] as num?)?.toInt() ?? 0),
      source: source,
      coverSeed: id.hashCode,
      platformSongId: json['platformSongId'] as String?,
      coverUrl: json['coverUrl'] as String?,
    );
  }

  @override
  bool operator ==(Object other) => other is Song && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class Playlist {
  const Playlist({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.source,
    required this.coverSeed,
    required this.songCount,
    this.description = '',
    this.coverUrl,
  });

  final String id;
  final String title;
  final String subtitle;
  final PlatformSource source;
  final int coverSeed;
  final int songCount;
  final String description;

  /// 真实封面 URL（平台 API 返回）；为空时用渐变占位封面。
  final String? coverUrl;

  /// 边车 platform.* 返回的统一 Playlist JSON（排行榜也用此形态）。
  factory Playlist.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String? ?? 'qq';
    final source = PlatformSource.values.firstWhere(
      (s) => s.name == sourceName,
      orElse: () => PlatformSource.qq,
    );
    final id = json['id'] as String? ?? '';
    return Playlist(
      id: id,
      title: json['title'] as String? ?? '未知歌单',
      subtitle: json['subtitle'] as String? ?? source.label,
      source: source,
      coverSeed: id.hashCode,
      songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      description: json['description'] as String? ?? '',
      coverUrl: json['coverUrl'] as String?,
    );
  }

  @override
  bool operator ==(Object other) => other is Playlist && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
