// Spacing, radii and the shape scale must match the Kotlin app's Theme.kt, read from the Kotlin tree.
import 'package:coquina/design/spacing.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kotlin_source.dart';

Map<String, double> dpValues(String block, RegExp pattern) => <String, double>{
      for (final RegExpMatch m in pattern.allMatches(block)) m.group(1)!: double.parse(m.group(2)!),
    };

double uniformRadius(BorderRadius r) {
  expect(<Radius>{r.topLeft, r.topRight, r.bottomLeft, r.bottomRight}.length, 1, reason: 'not uniform: $r');
  return r.topLeft.x;
}

void main() {
  final Object skip = kotlinSkip();

  test('Spacing matches Theme.kt', () {
    final String block = kotlinBlock(readKotlinDesignFile('Theme.kt'), 'object Spacing {', closer: '}');
    expect(dpValues(block, RegExp(r'val (\w+) = (\d+(?:\.\d+)?)\.dp')), <String, double>{
      'xxs': Spacing.xxs,
      'xs': Spacing.xs,
      'sm': Spacing.sm,
      'md': Spacing.md,
      'lg': Spacing.lg,
      'xl': Spacing.xl,
      'xxl': Spacing.xxl,
      'fabClearance': Spacing.fabClearance,
    });
  }, skip: skip);

  test('Radii match Theme.kt', () {
    final String block = kotlinBlock(readKotlinDesignFile('Theme.kt'), 'object Radii {', closer: '}');
    expect(dpValues(block, RegExp(r'val (\w+) = RoundedCornerShape\((\d+(?:\.\d+)?)\.dp\)')), <String, double>{
      'card': uniformRadius(Radii.card),
      'note': uniformRadius(Radii.note),
      'chip': uniformRadius(Radii.chip),
      'field': uniformRadius(Radii.field),
      'fab': uniformRadius(Radii.fab),
      'thumb': uniformRadius(Radii.thumb),
    });
    // RoundedCornerShape(50) has no .dp: 50 percent, a stadium.
    expect(block.contains('val pill = RoundedCornerShape(50)'), isTrue);
    expect(Radii.pill, isA<StadiumBorder>());
    final RegExpMatch sheet = RegExp(r'val sheet = RoundedCornerShape\(topStart = (\d+)\.dp, topEnd = (\d+)\.dp\)').firstMatch(block)!;
    expect(Radii.sheet.topLeft.x, double.parse(sheet.group(1)!));
    expect(Radii.sheet.topRight.x, double.parse(sheet.group(2)!));
    expect(Radii.sheet.bottomLeft, Radius.zero);
    expect(Radii.sheet.bottomRight, Radius.zero);
    // Nothing else in the object that this test does not know about.
    expect(RegExp(r'val (\w+) =').allMatches(block).length, 8);
  }, skip: skip);

  test('shape scale matches Theme.kt RecipeShapes', () {
    final String block = kotlinBlock(readKotlinDesignFile('Theme.kt'), 'private val RecipeShapes = Shapes(');
    expect(dpValues(block, RegExp(r'(\w+) = RoundedCornerShape\((\d+(?:\.\d+)?)\.dp\)')), <String, double>{
      'extraSmall': ShapeScale.extraSmall,
      'small': ShapeScale.small,
      'medium': ShapeScale.medium,
      'large': ShapeScale.large,
      'extraLarge': ShapeScale.extraLarge,
    });
  }, skip: skip);
}
