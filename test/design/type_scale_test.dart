// Port of the Kotlin TypeScaleTest (core/src/test/.../designsystem/TypeScaleTest.kt):
// 0.2.8 "make the text a little bigger everywhere": every size is the mockup size x 1.12, to the nearest half.
import 'package:coquina/design/type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final Map<String, TextStyle?> slots = textThemeSlots(coquinaTextTheme);

  void expectScaled(String name, double base, double actual) {
    final double want = base * 1.12;
    expect((actual - want).abs() <= 0.25 + 1e-6, isTrue, reason: '$name: $actual is not ~$want');
    expect((actual * 2.0) % 1.0, closeTo(0.0, 1e-6), reason: '$name: $actual is not on a half');
  }

  test('factor is 1.12', () => expect(textScale, 1.12));

  test('every slot is 112% of the mockup', () {
    expect(slots.keys.toList(), baseFontSizes.keys.toList());
    for (final MapEntry<String, TextStyle?> e in slots.entries) {
      final TextStyle style = e.value!;
      expectScaled(e.key, baseFontSizes[e.key]!, style.fontSize!);
      // Line height grows with the size: still at least the size.
      expect(lineHeightOf(style) >= style.fontSize! - 1e-9, isTrue, reason: '${e.key} line height');
    }
  });

  test('spot values before and after', () {
    final TextTheme t = coquinaTextTheme;
    expect(t.headlineLarge!.fontSize, 29); // tab title 26 -> 29
    expect(t.headlineSmall!.fontSize, 23.5); // sub-screen title 21 -> 23.5
    expect(t.bodyLarge!.fontSize, 18); // body 16 -> 18
    expect(t.bodyMedium!.fontSize, 15.5); // 14 -> 15.5
    expect(t.labelLarge!.fontSize, 15.5); // buttons 14 -> 15.5
    expect(t.labelSmall!.fontSize, 12.5); // 11 -> 12.5
    expect(lineHeightOf(t.bodyLarge!), closeTo(26, 1e-9)); // 23.2 -> 26
  });

  test('one-off sizes use the same factor', () {
    expect(scaledSize(9.5), 10.5); // meal-train calendar labels
    expect(scaledSize(11), 12.5); // bottom nav labels
    expect(scaledSize(13), 14.5); // toggle pills
    expectScaled('cardTitle', 14.5, cardTitle.fontSize!);
    expectScaled('cookingBody', 22, cookingBody.fontSize!);
    expectScaled('categoryLabel', 11.5, categoryLabel.fontSize!);
  });

  test('Anton for display/headline/title, Nunito Sans for body/label', () {
    for (final MapEntry<String, TextStyle?> e in slots.entries) {
      final bool anton = e.key.startsWith('display') || e.key.startsWith('headline') || e.key.startsWith('title');
      expect(e.value!.fontFamily, anton ? antonFamily : nunitoSansFamily, reason: e.key);
    }
  });
}
