import 'package:flutter/material.dart';

/// iOS 风格浅色主题。
/// 丝滑原则：不用全屏模糊（BackdropFilter），阴影克制，
/// 动画只动 transform / opacity。
ThemeData buildEchoTheme() {
  const accent = Color(0xFFFA2D48); // Apple Music 红
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.light,
  ).copyWith(
    primary: accent,
    surface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF2F2F7),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFFF2F2F7),
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: Color(0xFF1C1C1E),
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1C1C1E),
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: Color(0xFF1C1C1E),
      ),
      bodyMedium: TextStyle(fontSize: 14, color: Color(0xFF3A3A3C)),
      bodySmall: TextStyle(fontSize: 12, color: Color(0xFF8E8E93)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: accent.withValues(alpha: 0.12),
      side: const BorderSide(color: Color(0xFFE5E5EA)),
      labelStyle: const TextStyle(fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: accent.withValues(alpha: 0.2),
      trackHeight: 3,
    ),
  );
}

/// 平台品牌色（徽标/筛选）。
Color platformColor(int index) => switch (index) {
      0 => const Color(0xFF31C27C), // QQ音乐绿
      1 => const Color(0xFFEC4141), // 网易云红
      _ => const Color(0xFF2CA2F9), // 酷狗蓝
    };
