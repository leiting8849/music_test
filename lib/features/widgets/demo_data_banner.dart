import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/sidecar_music_repository.dart';
import '../../domain/models.dart';
import '../../domain/music_repository.dart';

/// 演示数据明示横幅：仓库回退到演示数据时才显示，
/// 真实数据时占位为零。发现页（chips 下方）与搜索页
/// （结果上方）共用，避免用户把演示歌单当成真实数据。
///
/// 只读 [SidecarMusicRepository.usingDemoData] /
/// [SidecarMusicRepository.lastErrors] 公开字段，不改数据层。
class DemoDataBanner extends StatelessWidget {
  const DemoDataBanner({super.key, required this.repository});

  final MusicRepository repository;

  String _errorSummary(Map<String, String> errors) {
    final parts = <String>[];
    for (final entry in errors.entries) {
      var label = switch (entry.key) {
        'sidecar' => '边车',
        'detail' => '详情',
        _ => entry.key,
      };
      for (final source in PlatformSource.values) {
        if (source.name == entry.key) label = source.label;
      }
      parts.add('$label：${entry.value}');
    }
    return parts.join('；');
  }

  @override
  Widget build(BuildContext context) {
    final repo = repository;
    if (repo is! SidecarMusicRepository || !repo.usingDemoData) {
      return const SizedBox.shrink();
    }
    final summary = _errorSummary(repo.lastErrors);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: Color(0xFF9A3412),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前为演示数据，登录平台后显示真实数据',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF7C2D12),
                  ),
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    summary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                      color: echoTextMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
