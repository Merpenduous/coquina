// Every colour token must equal the Kotlin app's Color.kt, read straight from the Kotlin tree, and every token must
// reach the Flutter ColorScheme (or be one of the three Compose slots Flutter dropped).
import 'package:coquina/design/colors.dart';
import 'package:coquina/design/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kotlin_source.dart';

/// Strict: every argument line of a `lightColorScheme(` / `darkColorScheme(` block must be a hex literal or
/// Color.Transparent, so a new Kotlin slot written any other way fails instead of being skipped.
Map<String, int> kotlinSchemeColors(String block) {
  final RegExp line = RegExp(r'^\s*(\w+) = (?:Color\((0x[0-9A-Fa-f]{8})\)|(Color\.Transparent)),?\s*$');
  final Map<String, int> out = <String, int>{};
  for (final String raw in block.split('\n').skip(1)) {
    if (raw.trim().isEmpty) continue;
    final RegExpMatch? m = line.firstMatch(raw);
    if (m == null) throw StateError('Unparsed Color.kt scheme line: "$raw"');
    out[m.group(1)!] = m.group(3) != null ? 0x00000000 : argbLiteral(m.group(2)!);
  }
  return out;
}

/// Extra-colour blocks: colour literals by name; the only other fields allowed are brand, onBrand, tiles, dark.
Map<String, int> kotlinExtraColors(String block) {
  final String body = block.split('\n').skip(1).join('\n');
  final Map<String, int> out = <String, int>{
    for (final RegExpMatch m in RegExp(r'(\w+) = Color\((0x[0-9A-Fa-f]{8})\)').allMatches(body))
      m.group(1)!: argbLiteral(m.group(2)!),
  };
  final Set<String> others = <String>{
    for (final RegExpMatch m in RegExp(r'(\w+) = ').allMatches(body)) m.group(1)!,
  }.difference(out.keys.toSet());
  expect(others, <String>{'brand', 'onBrand', 'tiles', 'dark'}, reason: 'unexpected non-literal field in $block');
  expect(body.contains('brand = Brand') && body.contains('onBrand = OnBrand'), isTrue);
  return out;
}

/// The colours on the `tiles = listOf(...)` line, in order.
List<int> kotlinTiles(String block) {
  final String line = block.split('\n').firstWhere((String l) => l.contains('tiles = listOf('),
      orElse: () => throw StateError('No tiles list'));
  return <int>[
    for (final RegExpMatch m in RegExp(r'Color\((0x[0-9A-Fa-f]{8})\)').allMatches(line)) argbLiteral(m.group(1)!),
  ];
}

Map<String, int> argb(Map<String, Color> tokens) =>
    <String, int>{for (final MapEntry<String, Color> e in tokens.entries) e.key: e.value.toARGB32()};

/// Every ColorScheme slot schemeFromTokens copies straight from a token, by its Compose/Flutter name. The slots it
/// derives (inverse*, surfaceDim, surfaceBright) are pinned in inverse_slots_test.dart.
final Map<String, Color Function(ColorScheme)> schemeSlots = <String, Color Function(ColorScheme)>{
  'primary': (ColorScheme s) => s.primary,
  'onPrimary': (ColorScheme s) => s.onPrimary,
  'primaryContainer': (ColorScheme s) => s.primaryContainer,
  'onPrimaryContainer': (ColorScheme s) => s.onPrimaryContainer,
  'secondary': (ColorScheme s) => s.secondary,
  'onSecondary': (ColorScheme s) => s.onSecondary,
  'secondaryContainer': (ColorScheme s) => s.secondaryContainer,
  'onSecondaryContainer': (ColorScheme s) => s.onSecondaryContainer,
  'tertiary': (ColorScheme s) => s.tertiary,
  'onTertiary': (ColorScheme s) => s.onTertiary,
  'tertiaryContainer': (ColorScheme s) => s.tertiaryContainer,
  'onTertiaryContainer': (ColorScheme s) => s.onTertiaryContainer,
  'error': (ColorScheme s) => s.error,
  'onError': (ColorScheme s) => s.onError,
  'errorContainer': (ColorScheme s) => s.errorContainer,
  'onErrorContainer': (ColorScheme s) => s.onErrorContainer,
  'surface': (ColorScheme s) => s.surface,
  'onSurface': (ColorScheme s) => s.onSurface,
  'onSurfaceVariant': (ColorScheme s) => s.onSurfaceVariant,
  'surfaceTint': (ColorScheme s) => s.surfaceTint,
  'surfaceContainerLowest': (ColorScheme s) => s.surfaceContainerLowest,
  'surfaceContainerLow': (ColorScheme s) => s.surfaceContainerLow,
  'surfaceContainer': (ColorScheme s) => s.surfaceContainer,
  'surfaceContainerHigh': (ColorScheme s) => s.surfaceContainerHigh,
  'surfaceContainerHighest': (ColorScheme s) => s.surfaceContainerHighest,
  'outline': (ColorScheme s) => s.outline,
  'outlineVariant': (ColorScheme s) => s.outlineVariant,
  'scrim': (ColorScheme s) => s.scrim,
};

/// Compose slots Flutter's ColorScheme no longer has (background/onBackground equal surface/onSurface here;
/// surfaceVariant lives on CoquinaColors).
const Set<String> droppedSlots = <String>{'background', 'onBackground', 'surfaceVariant'};

void main() {
  final Object skip = kotlinSkip();

  test('Brand and OnBrand match Color.kt', () {
    final String source = readKotlinDesignFile('Color.kt');
    int top(String name) => argbLiteral(RegExp('val $name = Color\\((0x[0-9A-Fa-f]{8})\\)').firstMatch(source)!.group(1)!);
    expect(brandColor.toARGB32(), top('Brand'));
    expect(onBrandColor.toARGB32(), top('OnBrand'));
  }, skip: skip);

  test('light scheme tokens match Color.kt LightScheme exactly', () {
    final String source = readKotlinDesignFile('Color.kt');
    expect(argb(lightSchemeTokens), kotlinSchemeColors(kotlinBlock(source, 'internal val LightScheme')));
  }, skip: skip);

  test('dark scheme tokens match Color.kt DarkScheme exactly', () {
    final String source = readKotlinDesignFile('Color.kt');
    expect(argb(darkSchemeTokens), kotlinSchemeColors(kotlinBlock(source, 'internal val DarkScheme')));
  }, skip: skip);

  void expectExtras(CoquinaColors c, String block) {
    final Map<String, int> dart = <String, int>{
      'amber': c.amber.toARGB32(),
      'amberContainer': c.amberContainer.toARGB32(),
      'red': c.red.toARGB32(),
      'redContainer': c.redContainer.toARGB32(),
      'gaugeGreen': c.gaugeGreen.toARGB32(),
      'gaugeOrange': c.gaugeOrange.toARGB32(),
      'gaugeRed': c.gaugeRed.toARGB32(),
    };
    expect(dart, kotlinExtraColors(block));
    expect(c.tiles.map((Color t) => t.toARGB32()).toList(), kotlinTiles(block));
    expect(c.brand, brandColor);
    expect(c.onBrand, onBrandColor);
    expect(block.contains('dark = ${c.dark}'), isTrue);
  }

  test('light extra colours match Color.kt LightExtra', () {
    expectExtras(CoquinaColors.light, kotlinBlock(readKotlinDesignFile('Color.kt'), 'internal val LightExtra'));
    expect(CoquinaColors.light.surfaceVariant, lightSchemeTokens['surfaceVariant']);
  }, skip: skip);

  test('dark extra colours match Color.kt DarkExtra', () {
    expectExtras(CoquinaColors.darkColors, kotlinBlock(readKotlinDesignFile('Color.kt'), 'internal val DarkExtra'));
    expect(CoquinaColors.darkColors.surfaceVariant, darkSchemeTokens['surfaceVariant']);
  }, skip: skip);

  test('every token reaches the Flutter ColorScheme (or is a dropped Compose slot)', () {
    for (final (Brightness b, Map<String, Color> t) in <(Brightness, Map<String, Color>)>[
      (Brightness.light, lightSchemeTokens),
      (Brightness.dark, darkSchemeTokens),
    ]) {
      final ThemeData theme = coquinaTheme(b);
      final ColorScheme s = theme.colorScheme;
      expect(s.brightness, b);
      expect(t.keys.toSet(), schemeSlots.keys.toSet().union(droppedSlots), reason: 'token set vs consumed slots');
      for (final MapEntry<String, Color Function(ColorScheme)> slot in schemeSlots.entries) {
        expect(slot.value(s), t[slot.key], reason: '$b ${slot.key}');
      }
      expect(t['background'], t['surface']);
      expect(t['onBackground'], t['onSurface']);
      expect(theme.scaffoldBackgroundColor, t['surface']);
    }
  });
}
