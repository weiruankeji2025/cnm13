import 'package:flutter/material.dart';

/// cnm13 品牌色与亮/深主题。
///
/// 默认亮色（白底 + 浅灰蓝页面背景），主色为 logo 红，
/// 已连接/选中模式等“正常状态”用绿色，与效果图一致。
abstract final class AppColors {
  /// logo 红色旋形 C 的主色。
  static const Color brandRed = Color(0xFFE60012);

  /// 已连接、模式选中、延迟良好。
  static const Color connectedGreen = Color(0xFF0A7A55);

  /// 延迟中等（150–399 ms）。
  static const Color latencyAmber = Color(0xFFB25E00);

  /// 延迟高（>= 400 ms）/ 异常。
  static const Color latencyRed = Color(0xFFC62828);
}

abstract final class AppTheme {
  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: AppColors.brandRed,
      onPrimary: Colors.white,
      secondary: AppColors.connectedGreen,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF1A2027),
      surfaceContainerHighest: Color(0xFFE8EEF2),
      outline: Color(0xFFD5DEE6),
      error: AppColors.latencyRed,
    );
    return _base(scheme, scaffold: const Color(0xFFEEF2F5));
  }

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: Color(0xFFFF4D5E),
      onPrimary: Colors.white,
      secondary: Color(0xFF2FBF8F),
      onSecondary: Color(0xFF06231A),
      surface: Color(0xFF1B1F24),
      onSurface: Color(0xFFE8EDF1),
      surfaceContainerHighest: Color(0xFF262C33),
      outline: Color(0xFF39424C),
      error: Color(0xFFFF6B6B),
    );
    return _base(scheme, scaffold: const Color(0xFF121519));
  }

  static ThemeData _base(ColorScheme scheme, {required Color scaffold}) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outline),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: scheme.primary.withValues(alpha: 0.12),
      ),
      dividerTheme: DividerThemeData(color: scheme.outline, thickness: 1),
    );
  }
}
