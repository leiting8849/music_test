import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models.dart';
import '../widgets/cover_art.dart';
import '../widgets/source_badge.dart';

/// 全屏播放页：封面从底部播放器 Hero 放大过来，
/// 歌词高亮由播放进度驱动（演示占位歌词）。
///
/// v0.2：小高度窗口可滚动防溢出，封面按窗口高度自适应
/// （clamp 200–300，同时不超窗口宽度），艺人行 Flexible 省略，
/// 非当前歌词行加深到 #636366 / w500。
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
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            onPressed: () => context.pop(),
          ),
          title: const Text(
            '正在播放',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          centerTitle: true,
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.music_off_rounded, size: 38, color: echoTextMuted),
                SizedBox(height: 14),
                Text(
                  '未在播放',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: echoTextPrimary,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  '从歌单里点一首歌开始',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: echoTextMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          onPressed: () => context.pop(),
        ),
        title: const Text(
          '正在播放',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        centerTitle: true,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // 封面尺寸：按可用高度的 38% 算，clamp 200–300；
          // 窄窗口时再受宽度限制（左右各留 32 边距）。
          final byHeight = (constraints.maxHeight * 0.38).clamp(200.0, 300.0);
          final byWidth = constraints.maxWidth - 64;
          final coverSize =
              byHeight > byWidth ? byWidth.clamp(160.0, 300.0) : byHeight;
          // 内容总高超过窗口时可滚动；够高时仍垂直居中。
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Hero(
                          tag: 'now-playing-cover',
                          child: CoverArt(
                            seed: song.coverSeed,
                            coverUrl: song.coverUrl,
                            size: coverSize,
                            borderRadius: 24,
                          ),
                        ),
                        const SizedBox(height: 28),
                        Text(
                          song.title,
                          style: theme.textTheme.headlineMedium,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            ConstrainedBox(
                              constraints:
                                  const BoxConstraints(maxWidth: 180),
                              child: SourceBadge(source: song.source),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${song.artist} · ${song.album}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF3A3A3C),
                                ),
                              ),
                            ),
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
                                : position.inMilliseconds /
                                    song.duration.inMilliseconds;
                            final active = (ratio * _lyrics.length)
                                .floor()
                                .clamp(0, _lyrics.length - 1);
                            return Column(
                              children: [
                                for (var i = 0; i < _lyrics.length; i++)
                                  if ((i - active).abs() <= 2)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 3),
                                      child: AnimatedDefaultTextStyle(
                                        duration:
                                            const Duration(milliseconds: 300),
                                        style: TextStyle(
                                          fontSize: i == active ? 19 : 15.5,
                                          height: 1.35,
                                          fontWeight: i == active
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          // 非当前行旧值 #AEAEB2 太淡，
                                          // 改 #636366；当前行用加深红。
                                          color: i == active
                                              ? echoAccentDark
                                              : echoTextTertiary,
                                        ),
                                        child: Text(
                                          _lyrics[i],
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                        ),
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
                                  // 时长为 0 时给 max 一个最小值，避免断言失败。
                                  max: song.duration.inMilliseconds == 0
                                      ? 1.0
                                      : song.duration.inMilliseconds
                                          .toDouble(),
                                  onChanged: (v) => engine.seek(
                                    Duration(milliseconds: v.round()),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        _fmt(position),
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: echoTextMuted,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                      Text(
                                        _fmt(song.duration),
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: echoTextMuted,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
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
                              color: const Color(0xFF3A3A3C),
                              tooltip: '上一首',
                              icon: const Icon(Icons.skip_previous_rounded),
                              onPressed: engine.previous,
                            ),
                            const SizedBox(width: 16),
                            IconButton(
                              iconSize: 72,
                              color: echoAccent,
                              tooltip: isPlaying ? '暂停' : '播放',
                              icon: Icon(isPlaying
                                  ? Icons.pause_circle_filled_rounded
                                  : Icons.play_circle_filled_rounded),
                              onPressed: engine.togglePlayPause,
                            ),
                            const SizedBox(width: 16),
                            IconButton(
                              iconSize: 40,
                              color: const Color(0xFF3A3A3C),
                              tooltip: '下一首',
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
            ),
          );
        },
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
      style: TextButton.styleFrom(
        foregroundColor: echoAccentDark,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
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
