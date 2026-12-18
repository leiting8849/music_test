import 'package:flutter/material.dart';

import '../domain/models.dart';

/// iOS 风格浅色主题。
/// 丝滑原则：不用全屏模糊（BackdropFilter），阴影克制，
/// 动画只动 transform / opacity。
///
/// 对比度原则（v0.2）：正文/小字不再用 #8E8E93 这类浅灰；
/// 品牌色分两档——[PlatformSourceColors.brandColor] 是鲜明的
/// 品牌色（色点/描边等图形元素），
/// [PlatformSourceColors.darkBrandColor] 是加深版，
/// 白字压在它上面、或它压在白/浅底上，对比度都足够（>4.5:1）。

/// 主题红（Apple Music 红）：图标、大字、进度条等图形/大字场景。
const echoAccent = Color(0xFFFA2D48);

/// 加深的主题红：白字填充底、浅底上的红色文字用它，
/// 白字对比度约 5.7:1（[echoAccent] 只有约 3.8:1，不够）。
const echoAccentDark = Color(0xFFC81E3A);

/// 主要文字色。
const echoTextPrimary = Color(0xFF1C1C1E);

/// 次要文字色（艺人、描述等）：比旧的 #3A3A3C 略深。
const echoTextSecondary = Color(0xFF2C2C2E);

/// 小字/辅助文字色：旧值 #8E8E93 太淡，改 #636366
/// （白底对比度约 6:1，#F2F2F7 底上约 5.4:1）。
const echoTextTertiary = Color(0xFF636366);

/// 介于次要与辅助之间的小字色（首数、时长、时间标签等）。
const echoTextMuted = Color(0xFF48484A);

ThemeData buildEchoTheme() {
  const accent = echoAccent;
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.light,
  ).copyWith(
    // primary 会被默认按钮/开关等拿去做白字填充底，
    // 必须用加深红（白字对比度足够）；鲜明红 [echoAccent]
    // 只保留给图标、进度条等图形元素，调用方显式引用。
    primary: echoAccentDark,
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: echoTextPrimary,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF2F2F7),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFFF2F2F7),
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: echoTextPrimary,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: echoTextPrimary,
      ),
    ),
    iconTheme: const IconThemeData(color: Color(0xFF3A3A3C)),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 28,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: echoTextPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        height: 1.3,
        fontWeight: FontWeight.w700,
        color: echoTextPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: echoTextPrimary,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: echoTextPrimary,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 1.4,
        color: echoTextPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.4,
        color: echoTextSecondary,
      ),
      // 旧：12px / #8E8E93，平台名和副标题几乎看不清。
      // 新：13px / #636366 / w500。
      bodySmall: TextStyle(
        fontSize: 13,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: echoTextTertiary,
      ),
      labelMedium: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: echoTextSecondary,
      ),
      labelSmall: TextStyle(
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: echoTextMuted,
      ),
    ),
    // 选中态改实底深红 + 白字，不再是 12% 浅底配默认文字
    // （旧样式选中/未选中几乎分不出来）。
    // 平台筛选已改用自定义高对比 chips（见 source_badge.dart），
    // 这里兜底其他地方的 ChoiceChip/FilterChip。
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: echoAccentDark,
      checkmarkColor: Colors.white,
      side: const BorderSide(color: Color(0xFFC7C7CC), width: 1.2),
      labelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: echoTextPrimary,
      ),
      secondaryLabelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      hintStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: echoTextTertiary,
      ),
      prefixIconColor: echoTextMuted,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: accent.withValues(alpha: 0.25),
      trackHeight: 3,
    ),
  );
}

/// 平台品牌色（按 [PlatformSource] 取）。
extension PlatformSourceColors on PlatformSource {
  /// 鲜明品牌色：色点、描边等图形元素用。
  /// 注意 QQ 绿 #12B76A 上压白字对比度只有约 2.6:1，
  /// 不能直接做白字填充底——那要用 [darkBrandColor]。
  Color get brandColor => switch (this) {
        PlatformSource.qq => const Color(0xFF12B76A), // QQ音乐绿
        PlatformSource.netease => const Color(0xFFD92D20), // 网易云红
        PlatformSource.kugou => const Color(0xFF1570EF), // 酷狗蓝
      };

  /// 加深品牌色：实底徽标/选中 chip 的填充色（白字对比度 >5:1），
  /// 以及白/浅底上的平台名文字色。
  Color get darkBrandColor => switch (this) {
        PlatformSource.qq => const Color(0xFF027A48),
        PlatformSource.netease => const Color(0xFFB42318),
        PlatformSource.kugou => const Color(0xFF175CD3),
      };
}

/// 鲜明品牌色（函数形式，与 [PlatformSourceColors.brandColor] 等价）。
Color brandColor(PlatformSource source) => source.brandColor;

/// 加深品牌色（函数形式，与 [PlatformSourceColors.darkBrandColor] 等价）。
Color darkBrandColor(PlatformSource source) => source.darkBrandColor;

/// 平台品牌色（旧接口，保留兼容）。
///
/// 返回加深版品牌色：无论调用方是拿它做白字填充底，
/// 还是做浅底上的文字色，对比度都足够。
/// 需要鲜明版（色点/描边）请用 [brandColor]。
Color platformColor(int index) => switch (index) {
      0 => PlatformSource.qq.darkBrandColor,
      1 => PlatformSource.netease.darkBrandColor,
      _ => PlatformSource.kugou.darkBrandColor,
    };
