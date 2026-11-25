// The inverse slots and surfaceDim / surfaceBright that schemeFromTokens derives (decided 2026-11-24; the reasoning
// is on schemeFromTokens in lib/design/colors.dart): the rule itself, its contrast, and that a real Flutter SnackBar
// draws with it.
import 'dart:math' as math;

import 'package:coquina/design/colors.dart';
import 'package:coquina/design/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2 relative luminance and contrast ratio.
double luminance(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final double la = luminance(a), lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  final List<(Brightness, ColorScheme, Map<String, Color>, Map<String, Color>)> cases =
      <(Brightness, ColorScheme, Map<String, Color>, Map<String, Color>)>[
    (Brightness.light, lightColorScheme, lightSchemeTokens, darkSchemeTokens),
    (Brightness.dark, darkColorScheme, darkSchemeTokens, lightSchemeTokens),
  ];

  test('inverse slots are the opposite theme\'s surface, onSurface and primary', () {
    for (final (Brightness b, ColorScheme s, Map<String, Color> _, Map<String, Color> other) in cases) {
      expect(s.inverseSurface, other['surface'], reason: '$b inverseSurface');
      expect(s.onInverseSurface, other['onSurface'], reason: '$b onInverseSurface');
      expect(s.inversePrimary, other['primary'], reason: '$b inversePrimary');
    }
    // The values the comment on schemeFromTokens quotes.
    expect(lightColorScheme.inverseSurface, const Color(0xFF1B1A1A));
    expect(lightColorScheme.inversePrimary, const Color(0xFFFF8A7F));
    expect(darkColorScheme.inverseSurface, const Color(0xFFFFFFFF));
    expect(darkColorScheme.inversePrimary, const Color(0xFFD7382D));
  });

  test('none of them is Compose\'s M3 baseline purple', () {
    const Set<int> baseline = <int>{0xFFD0BCFF, 0xFF322F35, 0xFFF5EFF7, 0xFF6750A4, 0xFFE6E0E9, 0xFFDED8E1, 0xFFFEF7FF,
        0xFF141218, 0xFF3B383E};
    for (final (Brightness b, ColorScheme s, Map<String, Color> _, Map<String, Color> _) in cases) {
      for (final Color c in <Color>[s.inverseSurface, s.onInverseSurface, s.inversePrimary, s.surfaceDim, s.surfaceBright]) {
        expect(baseline.contains(c.toARGB32()), isFalse, reason: '$b ${c.toARGB32().toRadixString(16)}');
      }
    }
  });

  test('snackbar text and actions meet WCAG AA (4.5:1) on the inverse surface', () {
    for (final (Brightness b, ColorScheme s, Map<String, Color> _, Map<String, Color> _) in cases) {
      expect(contrast(s.onInverseSurface, s.inverseSurface), greaterThanOrEqualTo(4.5), reason: '$b text');
      expect(contrast(s.inversePrimary, s.inverseSurface), greaterThanOrEqualTo(4.5), reason: '$b action');
      // And the bar stands apart from the page behind it.
      expect(contrast(s.inverseSurface, s.surface), greaterThanOrEqualTo(3.0), reason: '$b bar vs page');
    }
    expect(contrast(lightColorScheme.inversePrimary, lightColorScheme.inverseSurface), closeTo(7.6, 0.05));
    expect(contrast(darkColorScheme.inversePrimary, darkColorScheme.inverseSurface), closeTo(4.67, 0.05));
  });

  test('surfaceDim / surfaceBright follow Material\'s tones with Coquina\'s neutrals', () {
    expect(lightColorScheme.surfaceBright, lightSchemeTokens['surface']);
    expect(lightColorScheme.surfaceDim, lightSchemeTokens['surfaceContainerHighest']);
    expect(darkColorScheme.surfaceDim, darkSchemeTokens['surface']);
    expect(darkColorScheme.surfaceBright, darkSchemeTokens['surfaceContainerHighest']);
    for (final (Brightness b, ColorScheme s, Map<String, Color> _, Map<String, Color> _) in cases) {
      expect(luminance(s.surfaceDim), lessThan(luminance(s.surfaceBright)), reason: '$b dim is darker than bright');
    }
  });

  for (final Brightness b in Brightness.values) {
    testWidgets('a Flutter SnackBar draws with these slots ($b)', (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: coquinaTheme(b),
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: const Text('Moved to Tuesday'), action: SnackBarAction(label: 'Undo', onPressed: () {})),
              ),
              child: const Text('show'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('show'));
      await tester.pumpAndSettle();

      final ColorScheme s = coquinaTheme(b).colorScheme;
      final Material bar = tester.widget<Material>(
          find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first);
      expect(bar.color, s.inverseSurface);
      Color? textColor(String text) => tester.renderObject<RenderParagraph>(find.text(text)).text.style?.color;
      expect(textColor('Moved to Tuesday'), s.onInverseSurface);
      expect(textColor('Undo'), s.inversePrimary);
    });
  }
}
