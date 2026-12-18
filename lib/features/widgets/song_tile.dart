import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models.dart';
import 'cover_art.dart';
import 'source_badge.dart';

/// 歌曲行：固定高度，配合 ListView.builder 的 itemExtent，
/// 长列表滚动时布局计算最省。
class SongTile extends ConsumerWidget {
  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.onDownload,
  });

  final Song song;
  final VoidCallback onTap;
  final VoidCallback? onDownload;

  static const double height = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 只订阅「当前歌曲 id」这一个字段，进度 tick 不会重建列表行。
    final isCurrent = ref.watch(
      playerControllerProvider.select((s) => s.currentSong?.id == song.id),
    );
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              CoverArt(seed: song.coverSeed, size: 44, borderRadius: 8),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isCurrent
                            ? theme.colorScheme.primary
                            : const Color(0xFF1C1C1E),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        SourceBadge(source: song.source),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${song.artist} · ${song.album}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isCurrent)
                Icon(Icons.graphic_eq_rounded,
                    size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text(song.durationLabel, style: theme.textTheme.bodySmall),
              if (onDownload != null)
                IconButton(
                  icon: const Icon(Icons.download_rounded, size: 20),
                  color: const Color(0xFF8E8E93),
                  tooltip: '下载（lx 解析后本地下载）',
                  onPressed: onDownload,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
