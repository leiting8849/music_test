import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/source_badge.dart';

/// 常驻底部悬浮播放器：外壳的一部分，页面切换时不销毁。
/// 点封面/标题展开全屏播放页，封面 Hero 过渡。
///
/// 高度不写死：最小 64 + 进度条 3，大字号时随文字长高不溢出；
/// 窄窗口（<400）只隐藏上一首，下一首始终保留；
/// 副标题里的平台名改用实底 [SourceBadge]，一眼可辨。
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
    final windowWidth = MediaQuery.sizeOf(context).width;
    final narrow = windowWidth < 640;

    return Container(
      margin: EdgeInsets.fromLTRB(narrow ? 12 : 16, 8, narrow ? 12 : 16, 14),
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
          ConstrainedBox(
            // 最小高度 64，大字号时内容把栏撑高，不裁文字。
            constraints: const BoxConstraints(minHeight: 64),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 播放器实际可用宽度（已扣外边距）决定是否藏按钮：
                // <400 时只藏上一首，下一首保留，标题区仍有足够宽度。
                final compact = constraints.maxWidth < 400;
                final coverSize = compact ? 44.0 : 48.0;
                final VoidCallback? openNowPlaying = song == null
                    ? null
                    : () {
                        context.push('/now-playing');
                      };
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      Semantics(
                        button: song != null,
                        label: song == null
                            ? '未在播放'
                            : '打开正在播放：${song.title}',
                        onTap: openNowPlaying,
                        child: ExcludeSemantics(
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: openNowPlaying,
                              child: Hero(
                                tag: 'now-playing-cover',
                                child: CoverArt(
                                  seed: song?.coverSeed ?? 0,
                                  coverUrl: song?.coverUrl,
                                  size: coverSize,
                                  borderRadius: 10,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Semantics(
                          button: song != null,
                          label: song == null
                              ? '未在播放，从歌单里点一首歌开始'
                              : '打开正在播放：${song.title}，${song.artist}',
                          onTap: openNowPlaying,
                          child: ExcludeSemantics(
                            child: Material(
                              type: MaterialType.transparency,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: openNowPlaying,
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        song?.title ?? '未在播放',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium?.copyWith(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      if (song != null && !isResolving)
                                        Row(
                                          children: [
                                            ConstrainedBox(
                                              constraints:
                                                  const BoxConstraints(maxWidth: 130),
                                              child: SourceBadge(source: song.source),
                                            ),
                                            const SizedBox(width: 7),
                                            Flexible(
                                              child: Text(
                                                song.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                  color: echoTextMuted,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      else
                                        Text(
                                          isResolving
                                              ? 'lx 解析播放地址中…'
                                              : '从歌单里点一首歌开始',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall?.copyWith(
                                            color: echoTextMuted,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (!compact)
                        IconButton(
                          icon: const Icon(Icons.skip_previous_rounded),
                          iconSize: 26,
                          color: const Color(0xFF3A3A3C),
                          tooltip: '上一首',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                              minWidth: 40, minHeight: 44),
                          onPressed: song == null ? null : engine.previous,
                        ),
                      IconButton(
                        iconSize: 38,
                        color: echoAccent,
                        tooltip: isPlaying ? '暂停' : '播放',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 44, minHeight: 44),
                        icon: Icon(isPlaying
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_filled_rounded),
                        onPressed: song == null ? null : engine.togglePlayPause,
                      ),
                      // 下一首始终保留（窄窗只藏上一首）。
                      IconButton(
                        icon: const Icon(Icons.skip_next_rounded),
                        iconSize: 26,
                        color: const Color(0xFF3A3A3C),
                        tooltip: '下一首',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 40, minHeight: 44),
                        onPressed: song == null ? null : engine.next,
                      ),
                    ],
                  ),
                );
              },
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
                      echoAccent.withValues(alpha: 0.18),
                  color: echoAccent,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
