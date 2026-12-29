import 'package:flutter/material.dart';

/// cnm13 品牌色与亮/深主题（v0.5.0 界面改版）。
///
/// 亮色 = 用户选定的 E「卡片网格风」：浅灰绿底、白卡片、墨绿主色，
/// 品牌红只出现在 logo 与危险/断开动作上。
/// 深色 = 用户选定的 H「品牌红黑风」：纯黑底、品牌红主导、粗标题大数字。
/// 默认亮色，可切换 亮色 / 深色 / 跟随系统，选择持久化（见 main.dart）。
abstract final class AppColors {
  /// logo 红色旋形 C 的主色；深色主题的主导色。
  static const Color brandRed = Color(0xFFE60012);

  /// 深色主题里更亮一档的品牌红（黑底上保证对比度）。
  static const Color brandRedBright = Color(0xFFFF2A3C);

  /// E 风主色：墨绿（已连接/选中/添加按钮/延迟良好）。
  static const Color connectedGreen = Color(0xFF0A7A55);

  /// E 风选中态浅绿底（导航选中、当前节点卡描边衬底）。
  static const Color mint = Color(0xFFE1F2EC);

  /// 延迟中等（150–399 ms）。
  static const Color latencyAmber = Color(0xFFD97706);

  /// 延迟高（>= 400 ms）/ 异常。
  static const Color latencyRed = Color(0xFFE60012);
}

abstract final class AppTheme {
  /// E 卡片网格风（默认亮色）。
  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: AppColors.connectedGreen,
      onPrimary: Colors.white,
      secondary: AppColors.brandRed,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF14201B),
      onSurfaceVariant: Color(0xFF68766F),
      surfaceContainerHighest: Color(0xFFEDF3F0),
      outline: Color(0xFFDFE8E3),
      error: AppColors.latencyRed,
    );
    return _base(scheme, scaffold: const Color(0xFFF4F7F5));
  }

  /// H 品牌红黑风（深色）。
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: AppColors.brandRedBright,
      onPrimary: Colors.white,
      secondary: Color(0xFF2FBF8F),
      onSecondary: Color(0xFF06231A),
      surface: Color(0xFF141414),
      onSurface: Color(0xFFF5F5F5),
      onSurfaceVariant: Color(0xFF9A9A9A),
      surfaceContainerHighest: Color(0xFF1E1E1E),
      outline: Color(0xFF2A2A2A),
      error: AppColors.brandRedBright,
    );
    return _base(scheme, scaffold: Colors.black);
  }

  static ThemeData _base(ColorScheme scheme, {required Color scaffold}) {
    final dark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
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
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outline),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? const Color(0xFF0A0A0A) : Colors.white,
        indicatorColor: dark ? AppColors.brandRed : AppColors.mint,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w400,
            color: states.contains(WidgetState.selected)
                ? (dark ? Colors.white : AppColors.connectedGreen)
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outline, thickness: 1),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.connectedGreen
              : scheme.surfaceContainerHighest,
        ),
      ),
    );
  }
}
