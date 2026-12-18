import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../domain/models.dart';

/// 来源徽标：QQ音乐 / 网易云音乐 / 酷狗音乐。
class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.source});

  final PlatformSource source;

  @override
  Widget build(BuildContext context) {
    final color = platformColor(source.index);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        source.label,
        style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 平台筛选 chips：全部 + 三平台。
class PlatformFilterChips extends StatelessWidget {
  const PlatformFilterChips({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final PlatformSource? selected;
  final ValueChanged<PlatformSource?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        ChoiceChip(
          label: const Text('全部'),
          selected: selected == null,
          onSelected: (_) => onChanged(null),
        ),
        for (final source in PlatformSource.values)
          ChoiceChip(
            label: Text(source.label),
            selected: selected == source,
            onSelected: (_) => onChanged(source),
          ),
      ],
    );
  }
}
