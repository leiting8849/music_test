import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../domain/models.dart';
import '../widgets/cover_art.dart';
import '../widgets/source_badge.dart';

/// 全屏播放页：封面从底部播放器 Hero 放大过来，
/// 歌词高亮由播放进度驱动（演示占位歌词）。
class NowPlayingPage extends ConsumerWidget {
  const NowPlayingPage({super.key});

  static const _lyrics = [
    '晚风吹过旧街道',
    '回声落在心跳上',
    '我们把梦唱成歌',
    '星辰为你亮一整夜',
    '远方有光在等候',
    '时光慢慢走过桥',
    '雨后天晴的模样',
    '是你笑起来的样子',
    '山海之间有回响',
    '把思念写进旋律',
    '晨光洒满了窗台',
    '这一曲唱给明天',
  ];

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(
      playerControllerProvider.select((s) => s.currentSong),
    );
    final isPlaying = ref.watch(
      playerControllerProvider.select((s) => s.isPlaying),
    );
    final engine = ref.watch(playbackEngineProvider);
    final positionListenable = ref.watch(playbackPositionProvider);
    final theme = Theme.of(context);

    if (song == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('正在播放')),
        body: const Center(child: Text('未在播放')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          onPressed: () => context.pop(),
        ),
        title: const Text('正在播放'),
        centerTitle: true,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Hero(
                  tag: 'now-playing-cover',
                  child: CoverArt(
                    seed: song.coverSeed,
                    size: 280,
                    borderRadius: 24,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  song.title,
                  style: theme.textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SourceBadge(source: song.source),
                    const SizedBox(width: 8),
                    Text('${song.artist} · ${song.album}',
                        style: theme.textTheme.bodyMedium),
                  ],
                ),
                const SizedBox(height: 24),
                // 歌词区单独订阅进度：高亮行随进度走，
                // 只重绘歌词这一块。
                ValueListenableBuilder<Duration>(
                  valueListenable: positionListenable,
                  builder: (context, position, _) {
                    final ratio = song.duration.inMilliseconds == 0
                        ? 0.0
                        : position.inMilliseconds / song.duration.inMilliseconds;
                    final active =
                        (ratio * _lyrics.length).floor().clamp(0, _lyrics.length - 1);
                    return Column(
                      children: [
                        for (var i = 0; i < _lyrics.length; i++)
                          if ((i - active).abs() <= 2)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 300),
                                style: TextStyle(
                                  fontSize: i == active ? 19 : 15,
                                  fontWeight: i == active
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                  color: i == active
                                      ? theme.colorScheme.primary
                                      : const Color(0xFFAEAEB2),
                                ),
                                child: Text(_lyrics[i]),
                              ),
                            ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),
                // 进度条 + 时间同样只订阅 position。
                ValueListenableBuilder<Duration>(
                  valueListenable: positionListenable,
                  builder: (context, position, _) {
                    return Column(
                      children: [
                        Slider(
                          value: position.inMilliseconds
                              .clamp(0, song.duration.inMilliseconds)
                              .toDouble(),
                          max: song.duration.inMilliseconds.toDouble(),
                          onChanged: (v) => engine.seek(
                            Duration(milliseconds: v.round()),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_fmt(position),
                                  style: theme.textTheme.bodySmall),
                              Text(_fmt(song.duration),
                                  style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      iconSize: 40,
                      icon: const Icon(Icons.skip_previous_rounded),
                      onPressed: engine.previous,
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      iconSize: 72,
                      color: theme.colorScheme.primary,
                      icon: Icon(isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded),
                      onPressed: engine.togglePlayPause,
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      iconSize: 40,
                      icon: const Icon(Icons.skip_next_rounded),
                      onPressed: engine.next,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _DownloadButton(song: song),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DownloadButton extends ConsumerWidget {
  const _DownloadButton({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TextButton.icon(
      icon: const Icon(Icons.download_rounded),
      label: const Text('下载这首（lx 解析后本地下载）'),
      onPressed: () async {
        final manager = ref.read(downloadManagerProvider);
        await manager.enqueue(song);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已加入下载：${song.title}（见「我的」）')),
          );
        }
      },
    );
  }
}
