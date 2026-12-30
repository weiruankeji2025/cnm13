import 'package:cnm13/ui/theme.dart';
import 'package:cnm13_core/cnm13_core.dart' as core;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('四主题亮/深与差异化 token', () {
    final a = AppTheme.of(core.AppThemeStyle.minimal);
    final b = AppTheme.of(core.AppThemeStyle.proDark);
    final c = AppTheme.of(core.AppThemeStyle.glass);
    final d = AppTheme.of(core.AppThemeStyle.playful);
    expect(a.brightness, Brightness.light);
    expect(b.brightness, Brightness.dark);
    expect(c.brightness, Brightness.dark);
    expect(d.brightness, Brightness.light);
    // 圆角/密度区分：A 小圆角大留白、D 大圆角、B 数据卡、C 毛玻璃渐变
    expect(AppTheme.tokensFor(core.AppThemeStyle.minimal).cardRadius,
        lessThan(AppTheme.tokensFor(core.AppThemeStyle.playful).cardRadius));
    expect(AppTheme.tokensFor(core.AppThemeStyle.minimal).pagePadding,
        greaterThan(AppTheme.tokensFor(core.AppThemeStyle.proDark).pagePadding));
    expect(AppTheme.tokensFor(core.AppThemeStyle.proDark).dataCardEmphasis,
        isTrue);
    final glass = AppTheme.tokensFor(core.AppThemeStyle.glass);
    expect(glass.glassCard, isTrue);
    expect(glass.backgroundGradient, isNotNull);
    for (final style in core.AppThemeStyle.values) {
      expect(AppTheme.of(style).extension<AppThemeTokens>(), isNotNull);
    }
  });

  test('跟随系统：亮=A、深=B', () {
    expect(AppTheme.of(core.AppThemeStyle.system).brightness,
        Brightness.light);
    expect(
        AppTheme.of(core.AppThemeStyle.system, systemDark: true).brightness,
        Brightness.dark);
    expect(AppTheme.of(core.AppThemeStyle.system).colorScheme.primary,
        AppTheme.of(core.AppThemeStyle.minimal).colorScheme.primary);
  });

  testWidgets('主题切换即时生效（背景渐变随 C 出现）', (tester) async {
    core.AppThemeStyle style = core.AppThemeStyle.minimal;
    late StateSetter setOuter;
    await tester.pumpWidget(StatefulBuilder(builder: (context, setState) {
      setOuter = setState;
      return MaterialApp(
        theme: AppTheme.of(style),
        home: AppBackground(
          child: Scaffold(
            body: Builder(
              builder: (context) => Text(
                  AppThemeTokens.of(context).style.name,
                  textDirection: TextDirection.ltr),
            ),
          ),
        ),
      );
    }));
    expect(find.text('minimal'), findsOneWidget);
    expect(find.byType(DecoratedBox), findsNothing);
    setOuter(() => style = core.AppThemeStyle.glass);
    await tester.pumpAndSettle();
    expect(find.text('glass'), findsOneWidget);
    expect(find.byType(DecoratedBox), findsOneWidget);
  });
}
