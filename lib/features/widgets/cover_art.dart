import 'package:flutter/material.dart';

/// 本地生成的渐变封面：离线可跑、无图片解码开销、滚动不卡。
/// 接入真实数据后换成 CachedNetworkImage 即可，接口不变。
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    required this.seed,
    this.size = 56,
    this.borderRadius = 10,
  });

  final int seed;
  final double size;
  final double borderRadius;

  static const _palettes = <List<Color>>[
    [Color(0xFFFA2D48), Color(0xFFFF7A59)],
    [Color(0xFF5E5CE6), Color(0xFF64D2FF)],
    [Color(0xFF30D158), Color(0xFF0A84FF)],
    [Color(0xFFFF9F0A), Color(0xFFFF375F)],
    [Color(0xFFBF5AF2), Color(0xFF5E5CE6)],
    [Color(0xFF64D2FF), Color(0xFF30D158)],
    [Color(0xFFFFD60A), Color(0xFFFF9F0A)],
    [Color(0xFF0A84FF), Color(0xFFBF5AF2)],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = _palettes[seed.abs() % _palettes.length];
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // size 为 infinity 时（网格里）按父级约束撑满。
          final side = size.isFinite
              ? size
              : (constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 150.0);
          return Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: Icon(
              Icons.music_note_rounded,
              color: Colors.white.withValues(alpha: 0.9),
              size: side * 0.45,
            ),
          );
        },
      ),
    );
  }
}
