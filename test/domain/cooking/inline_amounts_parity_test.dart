// Parity sweep for inline_amounts.dart against the real Kotlin InlineAmounts.kt (not a port of a Kotlin test class).
//
// inline_amounts_parity.json was written on 2026-11-24 by a Java harness that called InlineAmounts.build,
// InlineStep.mapOffset and InlineStep.toString in the domain classes compiled read-only with kotlinc 2.4.21
// (kotlin-stdlib 2.4.21), run on JDK 21.0.13. Each case parses its ingredient lines with IngredientParser.parse(raw,
// section) (Dart's port is parity-checked separately) and builds with the case's factor, unit system and step section.
//
// Inputs (3,508 cases, 1,539 of which Kotlin changed): every call in InlineAmountsTest.kt; 20 hand-written recipes
// (each step at factor 1, 2 and 0.5 metric); the 61 StepLinker sets of the parse corpus; the steps PasteSplitter
// finds in the 183 pasted recipes of the parse corpus (split by Kotlin); three of these variants of every test and
// recipe step: upper/lower/title case, s->'ſ', i->'ı', i->'İ', k->Kelvin sign, spaces as NBSP or thin space, a
// trailing U+0085, NFD e-acute, 'the'->'your'/'the fresh', spaced commas, no dots, fullwidth a; 18 edge factors (0,
// -1, -0.0, NaN, ±Infinity, 4.9E-324, 1E300, either side of the 1 + 1e-6 plural line, ...) in both unit systems;
// sectioned ingredient lists with every step section; ~200 hand-made edge steps (verbs, parts, conditions, articles,
// parentheses, hyphens, plurals, qualifiers, Unicode names, overlapping edits that make Kotlin throw and return the
// step unchanged, 40 duplicate ingredients); 900 random steps built from templates over real ingredient lists.
//
// mapOffset is compared for every offset from -2 to length + 2 of each changed step; toString for every fourth
// changed case and the first 40 unchanged ones. The harness, generator and a larger sweep (all 16 variants of every
// step, 4,000 random steps, every paste step) live in the session scratchpad (temporary). Run any such file by pointing
// the INLINE_AMOUNTS_PARITY_FILE environment variable at it.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/cooking/inline_amounts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

UnitSystem _system(String wire) => switch (wire) {
      'US' => UnitSystem.us,
      'METRIC' => UnitSystem.metric,
      _ => throw ArgumentError(wire),
    };

List<int> _ints(Object? v) => (v! as List<Object?>).cast<int>();

void main() {
  final String? override = Platform.environment['INLINE_AMOUNTS_PARITY_FILE'];
  final String path = override ?? 'test/domain/cooking/inline_amounts_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final List<Map<String, Object?>> cases = (data['cases']! as List<Object?>).cast<Map<String, Object?>>();
  final List<List<Ingredient>> lineSets = <List<Ingredient>>[
    for (final Object? set in data['lineSets']! as List<Object?>)
      <Ingredient>[
        for (final Object? line in set! as List<Object?>)
          IngredientParser.parse((line! as List<Object?>)[0]! as String, (line as List<Object?>)[1] as String?),
      ],
  ];

  String describe(Map<String, Object?> c) =>
      'step=${jsonEncode(c['step'])} lines=#${c['lines']} factor=${c['factor']} system=${c['system']} '
      'section=${jsonEncode(c['section'])}';

  InlineStep run(Map<String, Object?> c) => InlineAmounts.build(
        c['step']! as String,
        lineSets[c['lines']! as int],
        double.parse(c['factor']! as String),
        _system(c['system']! as String),
        c['section'] as String?,
      );

  /// Runs [mismatch] on every case and lists the first differences in one failure.
  void check(String? Function(Map<String, Object?> c, InlineStep r) mismatch) {
    final List<String> bad = <String>[];
    for (final Map<String, Object?> c in cases) {
      final String? m = mismatch(c, run(c));
      if (m != null) bad.add('${describe(c)}\n    $m');
    }
    expect(bad, isEmpty, reason: '${bad.length} of ${cases.length} differ:\n${bad.take(15).join('\n')}');
  }

  test('the file covers changed and unchanged steps', () {
    expect(data['jvm'], startsWith('21.'));
    final int changed = cases.where((Map<String, Object?> c) => c.containsKey('offsets')).length;
    if (override == null) {
      expect(cases.length, 3508);
      expect(changed, 1539);
    } else {
      expect(changed, greaterThan(0));
      expect(changed, lessThan(cases.length));
    }
  });

  test('text and original match the JVM', () {
    check((Map<String, Object?> c, InlineStep r) {
      final String original = (c['original'] ?? c['step'])! as String;
      if (r.original != original) return 'original ${jsonEncode(r.original)} != ${jsonEncode(original)}';
      if (r.text != c['text']) return 'text ${jsonEncode(r.text)} != ${jsonEncode(c['text'])}';
      return null;
    });
  });

  test('amounts and edits match the JVM', () {
    check((Map<String, Object?> c, InlineStep r) {
      final List<String> amounts = <String>[
        for (final InlineAmount a in r.amounts) '[${a.start},${a.end},${a.ingredientIndex}]',
      ];
      final List<String> wantAmounts = <String>[
        for (final Object? a in c['amounts']! as List<Object?>) '[${_ints(a).join(',')}]',
      ];
      if (amounts.join() != wantAmounts.join()) return 'amounts $amounts != $wantAmounts';
      final List<String> edits = <String>[for (final InlineEdit e in r.edits) jsonEncode(<Object?>[e.start, e.end, e.replacement])];
      final List<String> wantEdits = <String>[for (final Object? e in c['edits']! as List<Object?>) jsonEncode(e)];
      if (edits.join() != wantEdits.join()) return 'edits $edits != $wantEdits';
      return null;
    });
  });

  test('mapOffset matches the JVM for every offset', () {
    check((Map<String, Object?> c, InlineStep r) {
      final int length = (c['step']! as String).length;
      final List<int>? want = c.containsKey('offsets') ? _ints(c['offsets']) : null;
      for (int o = -2; o <= length + 2; o++) {
        // No edits: Kotlin's loop never runs, so every offset maps to itself.
        final int expected = want == null ? o : want[o + 2];
        if (r.mapOffset(o) != expected) return 'mapOffset($o) = ${r.mapOffset(o)}, JVM $expected';
      }
      return null;
    });
  });

  test('toString matches the JVM', () {
    check((Map<String, Object?> c, InlineStep r) {
      final Object? want = c['str'];
      if (want == null) return null;
      return r.toString() == want ? null : 'toString ${jsonEncode(r.toString())} != ${jsonEncode(want)}';
    });
  });
}
