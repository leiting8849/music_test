import 'package:flutter/foundation.dart';

import '../../domain/models.dart';

/// 播放快照：只在切歌/播放状态变化时更新，不随进度 tick 变化。
/// 这是「进度更新不重建整个界面」的关键拆分。
class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.queue = const [],
    this.index = -1,
    this.isPlaying = false,
    this.resolvedUrl,
    this.isResolving = false,
  });

  final List<Song> queue;
  final int index;
  final bool isPlaying;

  /// lx 解析出的当前播放直链（演示/调试可见）。
  final String? resolvedUrl;

  /// 正在向 lx 边车解析 URL。
  final bool isResolving;

  Song? get currentSong =>
      (index >= 0 && index < queue.length) ? queue[index] : null;

  static const Object _unset = Object();

  PlaybackSnapshot copyWith({
    List<Song>? queue,
    int? index,
    bool? isPlaying,
    // 哨兵默认值：允许显式传 null 清掉旧直链（切歌/预置时必须清，
    // 否则上一首的 URL 会被误当成当前歌曲已解析）。
    Object? resolvedUrl = _unset,
    bool? isResolving,
  }) {
    return PlaybackSnapshot(
      queue: queue ?? this.queue,
      index: index ?? this.index,
      isPlaying: isPlaying ?? this.isPlaying,
      resolvedUrl: identical(resolvedUrl, _unset)
          ? this.resolvedUrl
          : resolvedUrl as String?,
      isResolving: isResolving ?? this.isResolving,
    );
  }
}

/// 播放引擎抽象接口。
///
/// 播放链路：LxPluginHost.resolvePlayUrl(song) 解析直链
///           → PlaybackEngine 播放该流。
/// 骨架用 Mock 实现模拟；后续换 media_kit（libmpv）实现同一接口，
/// UI 层不用改。
abstract interface class PlaybackEngine {
  /// 低频快照（切歌/播放暂停），供 Riverpod 状态管理订阅。
  ValueListenable<PlaybackSnapshot> get snapshotListenable;

  /// 高频进度，单独的 listenable：
  /// 只有进度条/时间/歌词高亮这些小部件订阅它，
  /// tick 时只重绘它们，不重建整个界面。
  ValueListenable<Duration> get positionListenable;

  Future<void> playQueue(List<Song> queue, int index);

  /// 只把队列预置进播放器（暂停态），不解析 URL、不播放。
  /// 启动预载用它：底部播放器一进来就有歌，但绝不假播放；
  /// 用户点播放时 togglePlayPause 再走解析，解析失败保持暂停。
  void presetQueue(List<Song> queue, int index);

  Future<void> togglePlayPause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
  void dispose();
}
