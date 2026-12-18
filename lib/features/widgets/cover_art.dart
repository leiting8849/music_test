import 'package:flutter/material.dart';

/// 封面：有真实封面 URL 时显示网络图（Flutter 内置图片缓存 +
/// 按显示尺寸解码，长列表滚动不卡），加载中/失败回退渐变占位；
/// 无 URL（演示数据）直接渐变占位。刻意不用 cached_network_image
/// 等重依赖，Image.network 的内存缓存对桌面端足够。
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    required this.seed,
    this.size = 56,
    this.borderRadius = 10,
    this.coverUrl,
  });

  final int seed;
  final double size;
  final double borderRadius;

  /// 平台 API 返回的真实封面 URL，可空。
  final String? coverUrl;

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

  Widget _placeholder(double side) {
    final colors = _palettes[seed.abs() % _palettes.length];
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
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // size 为 infinity 时（网格里）按父级约束撑满。
          final side = size.isFinite
              ? size
              : (constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 150.0);
          final url = coverUrl?.trim() ?? '';
          if (url.isEmpty) return _placeholder(side);
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: Image.network(
              url,
              width: side,
              height: side,
              fit: BoxFit.cover,
              // URL 变化（切歌/刷新）时保留旧图直到新图就绪，不闪占位。
              gaplessPlayback: true,
              // 按显示尺寸解码，避免原图大图解码拖慢滚动。
              cacheWidth: (side * dpr).round().clamp(44, 600),
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) return child;
                return _placeholder(side);
              },
              errorBuilder: (context, error, stackTrace) =>
                  _placeholder(side),
            ),
          );
        },
      ),
    );
  }
}
