// Every text style must match the Kotlin app's Type.kt, re-read from the Kotlin tree: family, weight, size, line
// height and letter spacing, computed with the Kotlin formula and the TEXT_SCALE parsed from Type.kt.
// What a regex cannot safely read (the helpers' defaults and formulas, the .copy() overrides) is pinned verbatim:
// if Kotlin changes them, this test fails and someone has to look.
import 'package:coquina/design/type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kotlin_source.dart';

/// The Kotlin helpers exactly as Type.kt has them. The Dart port mirrors them in lib/design/type.dart:
/// anton defaults line 1.1 and spacing 0.012em; nunito defaults weight Normal, line 1.45, no letter spacing.
const String kotlinScaledSize = 'fun scaledSize(base: Double): Double = Math.round(base * TEXT_SCALE * 2.0) / 2.0';
const String kotlinAntonHelper = '''
private fun anton(size: Int, line: Double = 1.1, spacing: Double = 0.012) = TextStyle(
    fontFamily = Anton, fontWeight = FontWeight.Normal,
    fontSize = scaledSize(size.toDouble()).sp, lineHeight = scaledSize(size * line).sp, letterSpacing = spacing.em,
)''';
const String kotlinNunitoHelper = '''
private fun nunito(size: Double, weight: FontWeight = FontWeight.Normal, line: Double = 1.45) = TextStyle(
    fontFamily = NunitoSans, fontWeight = weight,
    fontSize = scaledSize(size).sp, lineHeight = scaledSize(size * line).sp,
)''';
const double antonDefaultLine = 1.1;
const double antonDefaultSpacingEm = 0.012;
const double nunitoDefaultLine = 1.45;

/// One `name = anton(72, line = 1.0)` / `val CardTitle = nunito(14.5, FontWeight.ExtraBold, line = 1.25)` entry.
class KotlinStyle {
  KotlinStyle(this.name, this.family, this.size, this.weight, this.line);

  final String name;
  final String family;
  final double size;
  final FontWeight weight;
  final double line;
}

const Map<String, FontWeight> weights = <String, FontWeight>{
  'Normal': FontWeight.w400,
  'SemiBold': FontWeight.w600,
  'Bold': FontWeight.w700,
  'ExtraBold': FontWeight.w800,
};

List<KotlinStyle> parseStyles(String source) {
  final RegExp entry = RegExp(
    r'^\s*(?:val )?(\w+) = (anton|nunito)\(([\d.]+)(?:, FontWeight\.(\w+))?(?:, line = ([\d.]+))?\)',
    multiLine: true,
  );
  final List<KotlinStyle> styles = <KotlinStyle>[
    for (final RegExpMatch m in entry.allMatches(source))
      KotlinStyle(
        m.group(1)!,
        m.group(2)!,
        double.parse(m.group(3)!),
        weights[m.group(4) ?? 'Normal']!,
        m.group(5) != null ? double.parse(m.group(5)!) : (m.group(2) == 'anton' ? antonDefaultLine : nunitoDefaultLine),
      ),
  ];
  // Strict: every style call must have parsed (a new argument such as `spacing =` would otherwise be skipped).
  final int calls = RegExp(r'^\s*(?:val )?\w+ = (anton|nunito)\(', multiLine: true).allMatches(source).length;
  expect(styles.length, calls, reason: 'a Type.kt style call has arguments this test does not understand');
  return styles;
}

void main() {
  final Object skip = kotlinSkip();

  test('TEXT_SCALE, scaledSize and the base sizes match Type.kt', () {
    final String source = readKotlinDesignFile('Type.kt');
    expect(RegExp(r'const val TEXT_SCALE = ([\d.]+)').firstMatch(source)!.group(1), '$textScale');
    expect(source.contains(kotlinScaledSize), isTrue, reason: 'scaledSize formula changed in Type.kt');
    final Map<String, double> kotlinBase = <String, double>{
      for (final RegExpMatch m in RegExp(r'"(\w+)" to ([\d.]+)').allMatches(source)) m.group(1)!: double.parse(m.group(2)!),
    };
    expect(baseFontSizes, kotlinBase);
  }, skip: skip);

  test('the Kotlin style helpers and .copy() overrides are unchanged', () {
    final String source = readKotlinDesignFile('Type.kt');
    expect(source.contains(kotlinAntonHelper), isTrue, reason: 'anton() changed in Type.kt: port the change');
    expect(source.contains(kotlinNunitoHelper), isTrue, reason: 'nunito() changed in Type.kt: port the change');
    final List<String> copies = <String>[
      for (final String l in source.split('\n'))
        if (l.contains('.copy(')) l.trim(),
    ];
    expect(copies, <String>['val CategoryLabel = nunito(11.5, FontWeight.Bold, line = 1.2).copy(letterSpacing = 0.02.em)']);
  }, skip: skip);

  test('every style matches Type.kt', () {
    final String source = readKotlinDesignFile('Type.kt');
    final double kotlinScale = double.parse(RegExp(r'const val TEXT_SCALE = ([\d.]+)').firstMatch(source)!.group(1)!);
    double kotlinScaled(double base) => (base * kotlinScale * 2.0).roundToDouble() / 2.0;
    final double categorySpacingEm = double.parse(
      RegExp(r'CategoryLabel = .*\.copy\(letterSpacing = ([\d.]+)\.em\)').firstMatch(source)!.group(1)!,
    );

    final List<KotlinStyle> kotlin = parseStyles(source);
    final Map<String, TextStyle?> dart = <String, TextStyle?>{
      ...textThemeSlots(coquinaTextTheme),
      'CardTitle': cardTitle,
      'CookingBody': cookingBody,
      'CategoryLabel': categoryLabel,
    };
    expect(kotlin.map((KotlinStyle k) => k.name).toSet(), dart.keys.toSet(), reason: 'same set of styles');
    for (final KotlinStyle k in kotlin) {
      final TextStyle d = dart[k.name]!;
      final double size = kotlinScaled(k.size);
      expect(d.fontFamily, k.family == 'anton' ? antonFamily : nunitoSansFamily, reason: k.name);
      expect(d.fontWeight, k.weight, reason: k.name);
      expect(d.fontSize, size, reason: k.name);
      expect(lineHeightOf(d), closeTo(kotlinScaled(k.size * k.line), 1e-9), reason: '${k.name} line height');
      final double em = k.family == 'anton' ? antonDefaultSpacingEm : (k.name == 'CategoryLabel' ? categorySpacingEm : 0.0);
      expect(d.letterSpacing, closeTo(em * size, 1e-9), reason: '${k.name} letter spacing');
    }
  }, skip: skip);
}
