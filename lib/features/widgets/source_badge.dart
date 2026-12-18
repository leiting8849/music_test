import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../domain/models.dart';

/// 来源徽标：QQ音乐 / 网易云音乐 / 酷狗音乐。
///
/// v0.2 高对比版：加深品牌色实底 + 白字 + 白点，12px / w700。
/// 旧版是 10px 品牌色字压在 12% 浅底上，三个平台都看不清。
class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.source});

  final PlatformSource source;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: source.darkBrandColor,
        borderRadius: BorderRadius.circular(999),
      ),
      // 大字号/窄空间时整体等比缩小而不是溢出；
      // 空间足够时 FittedBox 不做任何缩放。
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              source.label,
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                fontSize: 12,
                height: 1.15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 平台筛选 chips：全部 + 三平台。
///
/// v0.2 自定义高对比 chips，不再用默认 ChoiceChip 的浅色选中态：
/// - 选中：品牌色（加深版）实底填充 + 白字 + 白点；
///   「全部」选中为深灰实底 + 白字。
/// - 未选中：白底 + 加深品牌色粗字 + 品牌色描边 + 品牌色点。
/// 字号 14 / w700，触控高度 ≥38，Wrap 带 runSpacing 防窄窗挤压。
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
      runSpacing: 8,
      children: [
        _FilterChip(
          label: '全部',
          selected: selected == null,
          fillColor: echoTextPrimary,
          textColor: echoTextPrimary,
          borderColor: const Color(0xFF636366),
          dotColor: echoTextPrimary,
          onTap: () => onChanged(null),
        ),
        for (final source in PlatformSource.values)
          _FilterChip(
            label: source.label,
            selected: selected == source,
            fillColor: source.darkBrandColor,
            textColor: source.darkBrandColor,
            borderColor: source.darkBrandColor,
            dotColor: source.brandColor,
            onTap: () => onChanged(source),
          ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.fillColor,
    required this.textColor,
    required this.borderColor,
    required this.dotColor,
    required this.onTap,
  });

  final String label;
  final bool selected;

  /// 选中时的填充色（加深品牌色 / 深灰），白字压在上面对比足够。
  final Color fillColor;

  /// 未选中时的文字色（加深品牌色，白底上对比足够）。
  final Color textColor;

  /// 未选中时的描边色。
  final Color borderColor;

  /// 未选中时的色点颜色（鲜明品牌色）；选中时色点变白。
  final Color dotColor;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? Colors.white : textColor;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      // 读屏的激活手势也要能触发筛选，不能只靠 InkWell 的手势。
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected ? fillColor : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? fillColor : borderColor,
            width: 1.5,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38, minWidth: 64),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                // 外层 Semantics 已给出 label，避免读屏重复念平台名。
                // FittedBox：极端大字号时 chip 内容等比缩小不溢出。
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: selected ? Colors.white : dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: foreground,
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
      ),
    );
  }
}
