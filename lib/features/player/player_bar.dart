import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../widgets/cover_art.dart';

/// 常驻底部悬浮播放器：外壳的一部分，页面切换时不销毁。
/// 点封面/标题展开全屏播放页，封面 Hero 过渡。
class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(
      playerControllerProvider.select((s) => s.currentSong),
    );
    final isPlaying = ref.watch(
      playerControllerProvider.select((s) => s.isPlaying),
    );
    final isResolving = ref.watch(
      playerControllerProvider.select((s) => s.isResolving),
    );
    final engine = ref.watch(playbackEngineProvider);
    final positionListenable = ref.watch(playbackPositionProvider);
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                GestureDetector(
                  onTap: song == null
                      ? null
                      : () => context.push('/now-playing'),
                  child: Hero(
                    tag: 'now-playing-cover',
                    child: CoverArt(
                      seed: song?.coverSeed ?? 0,
                      size: 48,
                      borderRadius: 10,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: song == null
                        ? null
                        : () => context.push('/now-playing'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song?.title ?? '未在播放',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          isResolving
                              ? 'lx 解析播放地址中…'
                              : (song == null
                                  ? '从歌单里点一首歌开始'
                                  : '${song.artist} · ${song.source.label}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: song == null ? null : engine.previous,
                ),
                IconButton(
                  iconSize: 36,
                  color: theme.colorScheme.primary,
                  icon: Icon(isPlaying
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_filled_rounded),
                  onPressed: song == null ? null : engine.togglePlayPause,
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: song == null ? null : engine.next,
                ),
              ],
            ),
          ),
          // 进度条单独订阅 position listenable：
          // tick 时只有这一小条重绘。
          ClipRRect(
            borderRadius:
                const BorderRadius.vertical(bottom: Radius.circular(18)),
            child: ValueListenableBuilder<Duration>(
              valueListenable: positionListenable,
              builder: (context, position, _) {
                final total = song?.duration ?? Duration.zero;
                final value = total.inMilliseconds == 0
                    ? 0.0
                    : (position.inMilliseconds / total.inMilliseconds)
                        .clamp(0.0, 1.0);
                return LinearProgressIndicator(
                  value: value,
                  minHeight: 3,
                  backgroundColor:
                      theme.colorScheme.primary.withValues(alpha: 0.12),
                  color: theme.colorScheme.primary,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
