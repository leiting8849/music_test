import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models.dart';
import 'cover_art.dart';
import 'source_badge.dart';

/// 歌曲行：高度由 [SongTile.heightFor] 按系统字号算出，
/// 配合 ListView.builder 的 itemExtent，长列表滚动时布局计算最省，
/// 大字号时行高同步长高不溢出。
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

  /// 标准字号下的行高：64 -> 68，给加大的来源徽标和
  /// 13px 副标题留余量。
  static const double height = 68;

  /// 按系统字号缩放的行高，列表 itemExtent 必须用这个，
  /// 不能写死 [height]：大字号时标题（15px×1.3）+ 间距 +
  /// 徽标/副标题行都会长高，固定 68 会溢出。
  /// 每放大 1 倍字号多给 40px（两行文字的增量约 37px + 余量）。
  static double heightFor(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    if (scale <= 1) return height;
    return height + (scale - 1) * 40;
  }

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
        height: heightFor(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              CoverArt(
                seed: song.coverSeed,
                coverUrl: song.coverUrl,
                size: 46,
                borderRadius: 8,
              ),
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
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color:
                            isCurrent ? echoAccentDark : echoTextPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        // 限宽：大字号时徽标内部 FittedBox 等比缩小，
                        // 不挤爆整行；正常字号不受影响。
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: SourceBadge(source: song.source),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${song.artist} · ${song.album}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: echoTextMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isCurrent) ...[
                const SizedBox(width: 8),
                const Icon(Icons.graphic_eq_rounded,
                    size: 18, color: echoAccentDark),
              ],
              const SizedBox(width: 10),
              Text(
                song.durationLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: echoTextMuted,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (onDownload != null) ...[
                const SizedBox(width: 2),
                IconButton(
                  icon: const Icon(Icons.download_rounded, size: 20),
                  color: echoTextMuted,
                  tooltip: '下载（lx 解析后本地下载）',
                  // 窄窗口时按钮别挤压标题：紧凑尺寸，触控仍有 38px。
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 40),
                  onPressed: onDownload,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
