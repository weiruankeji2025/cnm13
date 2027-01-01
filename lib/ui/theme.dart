// ignore_for_file: deprecated_member_use
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';

/// cnm13 主题（v1.1.0 M 混搭版，用户 2027-01-01 批准 guo 选的 M 版式）：
/// M 版式（侧栏+深色状态大卡+节点卡网格/安卓大圆钮/节点分组列表）
/// 为全主题共用视觉语言；A minimal = M 混搭·浅色（浅蓝灰底、白卡、
/// 蓝选中、红品牌、绿连接态、大圆角），B proDark = M 混搭·深色
/// （深蓝星空底、深色大卡、蓝/绿点缀）；system 跟随系统即 M 深/浅。
/// 不新增主题枚举：旧版/账号同步的 themeStyle 值原样兼容，
/// C/D 保留原配色但共用 M 版式，四主题切换不坏。
/// C glass 玻璃拟态（蓝紫渐变背景+半透明毛玻璃卡）；
/// D playful 圆润活泼（亮，大圆角柔和彩色）；
/// system 跟随系统（亮=A、深=B）。
/// 统一走 ThemeData + [AppThemeTokens]，页面只读 token 不散落硬编码。
abstract final class AppColors {
  static const Color brandRed = Color(0xFFE60012);
  static const Color brandRedBright = Color(0xFFFF2A3C);
  static const Color connectedGreen = Color(0xFF0A7A55);
  static const Color mint = Color(0xFFE1F2EC);
  static const Color latencyAmber = Color(0xFFD97706);
  static const Color latencyRed = Color(0xFFE60012);
  // M 混搭版三色：蓝（选中/主操作）、绿（已连接/低延迟）、深蓝（状态大卡/安卓主页）。
  static const Color mBlue = Color(0xFF2F5BFF);
  static const Color mGreen = Color(0xFF12C48B);
  static const Color mNavy = Color(0xFF10182E);
  static const Color mAmber = Color(0xFFF59E0B);
}

/// 主题差异化 token：布局密度/圆角/卡片/背景渐变/选中态。
@immutable
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  const AppThemeTokens({
    required this.style,
    required this.cardRadius,
    required this.buttonRadius,
    required this.pagePadding,
    required this.cardPadding,
    required this.sidebarColor,
    required this.sidebarSelectedColor,
    required this.sidebarSelectedForeground,
    required this.accent,
    this.backgroundGradient,
    this.glassCard = false,
    this.dataCardEmphasis = false,
  });

  final core.AppThemeStyle style;
  final double cardRadius;
  final double buttonRadius;
  final double pagePadding;
  final double cardPadding;
  final Color sidebarColor;
  final Color sidebarSelectedColor;
  final Color sidebarSelectedForeground;
  final Color accent;
  final Gradient? backgroundGradient;
  final bool glassCard;
  final bool dataCardEmphasis;

  static AppThemeTokens of(BuildContext context) =>
      Theme.of(context).extension<AppThemeTokens>() ??
      AppTheme.tokensFor(core.AppThemeStyle.minimal);

  @override
  AppThemeTokens copyWith({
    core.AppThemeStyle? style,
    double? cardRadius,
    double? buttonRadius,
    double? pagePadding,
    double? cardPadding,
    Color? sidebarColor,
    Color? sidebarSelectedColor,
    Color? sidebarSelectedForeground,
    Color? accent,
    Gradient? backgroundGradient,
    bool? glassCard,
    bool? dataCardEmphasis,
  }) =>
      AppThemeTokens(
        style: style ?? this.style,
        cardRadius: cardRadius ?? this.cardRadius,
        buttonRadius: buttonRadius ?? this.buttonRadius,
        pagePadding: pagePadding ?? this.pagePadding,
        cardPadding: cardPadding ?? this.cardPadding,
        sidebarColor: sidebarColor ?? this.sidebarColor,
        sidebarSelectedColor: sidebarSelectedColor ?? this.sidebarSelectedColor,
        sidebarSelectedForeground:
            sidebarSelectedForeground ?? this.sidebarSelectedForeground,
        accent: accent ?? this.accent,
        backgroundGradient: backgroundGradient ?? this.backgroundGradient,
        glassCard: glassCard ?? this.glassCard,
        dataCardEmphasis: dataCardEmphasis ?? this.dataCardEmphasis,
      );

  @override
  AppThemeTokens lerp(AppThemeTokens? other, double t) {
    if (other == null) return this;
    double d(double a, double b) => a + (b - a) * t;
    return AppThemeTokens(
      style: t < 0.5 ? style : other.style,
      cardRadius: d(cardRadius, other.cardRadius),
      buttonRadius: d(buttonRadius, other.buttonRadius),
      pagePadding: d(pagePadding, other.pagePadding),
      cardPadding: d(cardPadding, other.cardPadding),
      sidebarColor: Color.lerp(sidebarColor, other.sidebarColor, t)!,
      sidebarSelectedColor:
          Color.lerp(sidebarSelectedColor, other.sidebarSelectedColor, t)!,
      sidebarSelectedForeground: Color.lerp(
          sidebarSelectedForeground, other.sidebarSelectedForeground, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      backgroundGradient: t < 0.5 ? backgroundGradient : other.backgroundGradient,
      glassCard: t < 0.5 ? glassCard : other.glassCard,
      dataCardEmphasis: t < 0.5 ? dataCardEmphasis : other.dataCardEmphasis,
    );
  }
}

extension AppThemeStyleLabel on core.AppThemeStyle {
  String get label => switch (this) {
        core.AppThemeStyle.minimal => 'M 混搭·浅色',
        core.AppThemeStyle.proDark => 'M 混搭·深色',
        core.AppThemeStyle.glass => 'C 玻璃拟态',
        core.AppThemeStyle.playful => 'D 圆润活泼',
        core.AppThemeStyle.system => '跟随系统',
      };
}

abstract final class AppTheme {
  static ThemeData of(core.AppThemeStyle style, {bool systemDark = false}) =>
      switch (style) {
        core.AppThemeStyle.minimal => _minimal(),
        core.AppThemeStyle.proDark => _proDark(),
        core.AppThemeStyle.glass => _glass(),
        core.AppThemeStyle.playful => _playful(),
        core.AppThemeStyle.system => systemDark ? _proDark() : _minimal(),
      };

  static ThemeData light() => _minimal();
  static ThemeData dark() => _proDark();
  static AppThemeTokens tokensFor(core.AppThemeStyle style) =>
      of(style).extension<AppThemeTokens>()!;

  static ThemeData _minimal() {
    // M 混搭·浅色：浅蓝灰渐变底 + 白卡 + 蓝选中 + 大圆角。
    const scheme = ColorScheme.light(
      primary: AppColors.mBlue,
      onPrimary: Colors.white,
      secondary: AppColors.brandRed,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF141A2E),
      onSurfaceVariant: Color(0xFF6B7590),
      surfaceContainerHighest: Color(0xFFE8ECF8),
      outline: Color(0xFFDDE3F2),
      error: AppColors.latencyRed,
    );
    return _base(scheme,
        scaffold: const Color(0xFFEEF1FB),
        tokens: const AppThemeTokens(
          style: core.AppThemeStyle.minimal,
          cardRadius: 20, buttonRadius: 999, pagePadding: 24, cardPadding: 20,
          sidebarColor: Color(0xFFF4F6FD),
          sidebarSelectedColor: AppColors.mBlue,
          sidebarSelectedForeground: Colors.white,
          accent: Color(0xFF0A9A6E),
          backgroundGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE9EDFC), Color(0xFFF6F4FB), Color(0xFFEAF3FF)],
          ),
        ));
  }

  static ThemeData _proDark() {
    // M 混搭·深色：深蓝星空底 + 深色大卡 + 蓝/绿点缀 + 大圆角。
    const scheme = ColorScheme.dark(
      primary: Color(0xFF5B82FF),
      onPrimary: Colors.white,
      secondary: AppColors.mGreen,
      onSecondary: Color(0xFF06231A),
      surface: Color(0xFF161E33),
      onSurface: Color(0xFFF2F5FF),
      onSurfaceVariant: Color(0xFF9AA6C4),
      surfaceContainerHighest: Color(0xFF232E4D),
      outline: Color(0xFF263154),
      error: AppColors.brandRedBright,
    );
    return _base(scheme,
        scaffold: const Color(0xFF0B1122),
        tokens: const AppThemeTokens(
          style: core.AppThemeStyle.proDark,
          cardRadius: 20, buttonRadius: 999, pagePadding: 20, cardPadding: 18,
          sidebarColor: Color(0xFF0E1528),
          sidebarSelectedColor: AppColors.mBlue,
          sidebarSelectedForeground: Colors.white,
          accent: Color(0xFF2EE6A8),
          backgroundGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0B1122), Color(0xFF141C3A), Color(0xFF0E1A2E)],
          ),
          dataCardEmphasis: true,
        ));
  }

  static ThemeData _glass() {
    const scheme = ColorScheme.dark(
      primary: Color(0xFFE0446E),
      onPrimary: Colors.white,
      secondary: Color(0xFF7DD3FC),
      onSecondary: Color(0xFF0C1A2E),
      surface: Color(0x33FFFFFF),
      onSurface: Colors.white,
      onSurfaceVariant: Color(0xFFDDE3FF),
      surfaceContainerHighest: Color(0x40FFFFFF),
      outline: Color(0x59FFFFFF),
      error: Color(0xFFFF8FA3),
    );
    return _base(scheme,
        scaffold: const Color(0xFF3B3BD6),
        tokens: const AppThemeTokens(
          style: core.AppThemeStyle.glass,
          cardRadius: 22, buttonRadius: 999, pagePadding: 24, cardPadding: 20,
          sidebarColor: Color(0x1FFFFFFF),
          sidebarSelectedColor: Color(0x40FFFFFF),
          sidebarSelectedForeground: Colors.white,
          accent: Color(0xFF4ADE80),
          backgroundGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2E3BDB), Color(0xFF6D5BD0), Color(0xFF9A7BC8)],
          ),
          glassCard: true,
        ));
  }

  static ThemeData _playful() {
    const scheme = ColorScheme.light(
      primary: Color(0xFF7C5CD6),
      onPrimary: Colors.white,
      secondary: Color(0xFFF59E0B),
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF2B2440),
      onSurfaceVariant: Color(0xFF7A7396),
      surfaceContainerHighest: Color(0xFFF1ECFD),
      outline: Color(0xFFE6DFF7),
      error: AppColors.latencyRed,
    );
    return _base(scheme,
        scaffold: const Color(0xFFFBF8FF),
        tokens: const AppThemeTokens(
          style: core.AppThemeStyle.playful,
          cardRadius: 26, buttonRadius: 999, pagePadding: 22, cardPadding: 20,
          sidebarColor: Color(0xFFF4EFFF),
          sidebarSelectedColor: Color(0xFF7C5CD6),
          sidebarSelectedForeground: Colors.white,
          accent: Color(0xFF0A9A6E),
        ));
  }

  static ThemeData _base(ColorScheme scheme,
      {required Color scaffold, required AppThemeTokens tokens}) {
    final dark = scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(tokens.cardRadius);
    final btn = BorderRadius.circular(tokens.buttonRadius);
    final inputRadius =
        BorderRadius.circular(tokens.buttonRadius.clamp(8, 20).toDouble());
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      visualDensity: tokens.style == core.AppThemeStyle.minimal
          ? VisualDensity.comfortable
          : VisualDensity.standard,
      extensions: [tokens],
      appBarTheme: AppBarThemeData(
        backgroundColor: tokens.glassCard ? Colors.transparent : scaffold,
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
            borderRadius: radius, side: BorderSide(color: scheme.outline)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor:
            tokens.glassCard ? const Color(0xFF4A4AC8) : scheme.surface,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.glassCard ? const Color(0xFF4A4AC8) : scheme.surface,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: btn),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: btn),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: btn)),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: btn, side: BorderSide(color: scheme.outline)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: scheme.primary,
          selectedForegroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(borderRadius: btn),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surface,
        border: OutlineInputBorder(
            borderRadius: inputRadius,
            borderSide: BorderSide(color: scheme.outline)),
        enabledBorder: OutlineInputBorder(
            borderRadius: inputRadius,
            borderSide: BorderSide(color: scheme.outline)),
        focusedBorder: OutlineInputBorder(
            borderRadius: inputRadius,
            borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      ),
      listTileTheme:
          ListTileThemeData(shape: RoundedRectangleBorder(borderRadius: radius)),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.sidebarColor,
        indicatorColor: tokens.sidebarSelectedColor,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w400,
            color: states.contains(WidgetState.selected)
                ? tokens.sidebarSelectedForeground
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outline, thickness: 1),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: radius),
        backgroundColor: dark ? scheme.surfaceContainerHighest : null,
      ),
    );
  }
}

/// 全屏背景：C 主题铺蓝紫渐变，其余透明（用 scaffold 色）。
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final gradient = AppThemeTokens.of(context).backgroundGradient;
    if (gradient == null) return child;
    return DecoratedBox(
        decoration: BoxDecoration(gradient: gradient), child: child);
  }
}
