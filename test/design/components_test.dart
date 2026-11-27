// lib/design components: Phase 5 must-dos 1 and 4 (text metrics, strike-through colour), the Fable-pass 48dp touch
// targets and avatar contrast, and the small helpers ported from Components.kt.
import 'dart:math' as math;

import 'package:coquina/design/colors.dart';
import 'package:coquina/design/components.dart';
import 'package:coquina/design/theme.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/library/library_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/support/harness.dart';

double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final double la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Widget _themed(Widget child, {Brightness b = Brightness.light}) => MaterialApp(
      theme: coquinaTheme(b),
      builder: (BuildContext context, Widget? c) => withCoquinaTextBehavior(c!),
      home: Material(child: Center(child: child)),
    );

void main() {
  setUpAll(loadAppFonts);

  testWidgets('must-do 1: a one-line text box is the font\'s own height (Compose Trim.Both), not the line height',
      (WidgetTester tester) async {
    await tester.pumpWidget(_themed(Builder(
      builder: (BuildContext context) => Text('Soup', style: Theme.of(context).textTheme.bodyLarge),
    )));
    final double h = tester.getSize(find.text('Soup')).height;
    // bodyLarge: 18 px font, 26 px line height (16 x 1.45 x 1.12). Trimmed, one line is ascent + descent only.
    expect(h, lessThan(26));
    expect(h, greaterThan(18));
    expect(DefaultTextHeightBehavior.of(tester.element(find.text('Soup'))), coquinaTextHeightBehavior);
  });

  testWidgets('must-do 4: a struck-through line takes the text colour, not onSurface', (WidgetTester tester) async {
    for (final Brightness b in Brightness.values) {
      final ThemeData t = coquinaTheme(b);
      for (final TextStyle? s in <TextStyle?>[t.textTheme.bodyLarge, t.textTheme.bodyMedium, t.textTheme.labelLarge]) {
        expect(s?.decorationColor, isNull, reason: '$b');
      }
    }
  });

  testWidgets('Fable-pass fix: chips, pills, stars and segments have 48dp touch targets, same visual size',
      (WidgetTester tester) async {
    int chip = 0, pill = 0, star = 0, seg = -1;
    await tester.pumpWidget(_themed(Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TagChip(key: const Key('chip'), text: 'Vegetarian', selected: false, onPressed: () => chip++),
        TogglePill(key: const Key('pill'), text: 'Basil', selected: true, onPressed: () => pill++),
        FaceRating(key: const Key('stars'), rating: 2, size: 16, onRate: (int i) => star = i),
        SizedBox(
          width: 300,
          child: Segmented(key: const Key('seg'), options: const <String>['My box', 'Family'], selected: 0, onSelect: (int i) => seg = i),
        ),
      ],
    )));
    for (final String k in <String>['chip', 'pill', 'stars', 'seg']) {
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(48), reason: k);
    }
    // Same visual size as Kotlin: the chip is 32 high, the pill 36, a star circle 28.
    expect(
      tester.getSize(find.descendant(of: find.byKey(const Key('chip')), matching: find.byType(Material))).height,
      moreOrLessEquals(32, epsilon: 4),
    );
    expect(
      tester.getSize(find.descendant(of: find.byKey(const Key('pill')), matching: find.byType(Material))).height,
      moreOrLessEquals(36, epsilon: 4),
    );
    // A tap in the margin above the visual still counts.
    final Rect c = tester.getRect(find.byKey(const Key('chip')));
    await tester.tapAt(Offset(c.center.dx, c.top + 2));
    final Rect p = tester.getRect(find.byKey(const Key('pill')));
    await tester.tapAt(Offset(p.center.dx, p.top + 2));
    final Rect s = tester.getRect(find.byKey(const Key('stars')));
    await tester.tapAt(Offset(s.left + 40, s.top + 2)); // the second star's column
    final Rect g = tester.getRect(find.byKey(const Key('seg')));
    await tester.tapAt(Offset(g.right - 20, g.top + 2));
    expect((chip, pill, star, seg), (1, 1, 2, 1));
  });

  test('Fable-pass fix: the signed-in initial on the avatar meets WCAG AA (4.5:1)', () {
    final Color circle = Color.alphaBlend(Colors.black.withValues(alpha: 0.20), brandColor);
    expect(_contrast(onBrandColor, circle), greaterThanOrEqualTo(4.5));
  });

  test('Fable-pass fix: one formatMinutes for both screens, outputs as in Kotlin', () {
    expect(formatMinutes(55), '55 min');
    expect(formatMinutes(60), '1 hr');
    expect(formatMinutes(75), '1 hr 15');
    expect(formatMinutes(45, minuteUnit: true), '45 min');
    expect(formatMinutes(75, minuteUnit: true), '1 hr 15 min');
    expect(formatMinutes(120, minuteUnit: true), '2 hr');
  });

  test('metaLine: "55 min · Serves 4", the yield when there is one, nothing for no time and no amount', () {
    expect(metaLine(const Recipe('a', 'A', totalMinutes: 55, servings: 4)), '55 min · Serves 4');
    expect(metaLine(const Recipe('a', 'A', totalMinutes: 30, servings: 4, yieldText: 'Makes 12')), '30 min · Makes 12');
    expect(metaLine(const Recipe('a', 'A', yieldText: '  ', servings: 2)), 'Serves 2');
    expect(metaLine(const Recipe('a', 'A')), '');
  });

  test('LetterTile initial: first letter or digit, upper-cased; R when there is none', () {
    expect(LetterTile.initialOf('  banana bread'), 'B');
    expect(LetterTile.initialOf('"7-layer dip"'), '7');
    expect(LetterTile.initialOf('...'), 'R');
  });

  testWidgets('tileTintFor is Kotlin abs(hashCode) % 4 over the theme tiles', (WidgetTester tester) async {
    await tester.pumpWidget(_themed(const SizedBox()));
    final BuildContext context = tester.element(find.byType(SizedBox).last);
    expect(tileTintFor(context, 'Soup'), CoquinaColors.light.tiles[javaStringHash('Soup').abs() % 4]);
  });
}
