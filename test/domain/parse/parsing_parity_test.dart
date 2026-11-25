// Parity sweep for parsing.dart against the real Kotlin Parsing.kt (not a port of a Kotlin test class).
//
// parsing_parity.json was written on 2026-11-24 by a Java harness that called IngredientParser.parse,
// IngredientParser.takeInnerParens, TimerDetector.find / parseDurationSeconds, StepLinker.tokens / link and
// PasteSplitter.splitLines / split in the domain classes compiled read-only with kotlinc 2.4.21 (kotlin-stdlib 2.4.21),
// run on JDK 21.0.13 (java.util.regex). Doubles are written with Java's `Double.toString()`, so they read back
// bit-exact. Inputs: every line of the Kotlin parse/grocery tests, ~1,100 real-world ingredient lines, step texts and
// paste lines, each also run in two of these variants: upper case, 's' -> 'ſ', 'i' -> 'ı', 'i' -> 'İ', 'k' -> the Kelvin
// sign (what Kotlin's IGNORE_CASE folds), a trailing U+0085 or U+2028 (Java's `$`), spaces as NBSP, thin space or tab,
// NFD, title case; 183 pasted recipes (the test ones, line-ending and case variants, 160 random); 61 step-link sets.
//
// The same harness also wrote a larger sweep (every variant of every string, 600 random pastes: not committed). Run
// any such file by pointing the PARSING_PARITY_FILE environment variable at it.
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

double? _d(Object? v) => switch (v) {
      null => null,
      final num n => n.toDouble(),
      final String s => double.parse(s),
      _ => throw ArgumentError(v),
    };

List<String> _strs(Object? v) => (v! as List<Object?>).cast<String>();

const ListEquality<Object?> _list = ListEquality<Object?>();
const DeepCollectionEquality _deep = DeepCollectionEquality();

/// Kotlin threw (the harness wrote `{"error": ...}`): Dart must throw too.
bool _isError(Object? expected) => expected is Map<String, Object?> && expected.containsKey('error');

Object? _guard(Object? Function() f) {
  try {
    return f();
  } on Object catch (e) {
    return <String, Object?>{'error': e.runtimeType.toString()};
  }
}

void main() {
  final String path = Platform.environment['PARSING_PARITY_FILE'] ?? 'test/domain/parse/parsing_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<Map<String, Object?>> rows(String key) => (data[key]! as List<Object?>).cast<Map<String, Object?>>();

  /// Runs [mismatch] on every row and lists the first few differences in one failure.
  void check(String key, String? Function(Map<String, Object?> row) mismatch) {
    final List<Map<String, Object?>> all = rows(key);
    expect(all, isNotEmpty);
    final List<String> bad = <String>[];
    for (final Map<String, Object?> row in all) {
      final String? m = mismatch(row);
      if (m != null) bad.add(m);
    }
    expect(bad.take(25).toList(), isEmpty, reason: '$key: ${bad.length} of ${all.length} differ from Kotlin');
  }

  /// Compares one function's answer for a string row; [actual] returns plain JSON-shaped values.
  void checkStrings(String field, Object? Function(String s) actual, [bool Function(Object?, Object?)? same]) {
    check('strings', (Map<String, Object?> row) {
      final String s = row['s']! as String;
      final Object? expected = row[field];
      final Object? got = _guard(() => actual(s));
      if (_isError(expected) ? _isError(got) : !_isError(got) && (same ?? _deep.equals)(expected, got)) return null;
      return '$field(${jsonEncode(s)}): Kotlin ${jsonEncode(expected)}, Dart ${jsonEncode(got)}';
    });
  }

  test('IngredientParser.parse matches Kotlin', () {
    checkStrings('parse', (String s) {
      // Todd's change (1.0.2): "1 15-oz can beans" / "1 x 400g tin tomatoes" count containers now, so Kotlin's answer
      // for those lines is no longer the spec (ingredient_parser_test.dart pins the new one). They are still checked
      // against Kotlin through the old path, so the rest of the parse cannot drift.
      final Ingredient i =
          IngredientParser.changedFromKotlin(s) ? IngredientParser.parseAsKotlin(s) : IngredientParser.parse(s);
      final Amount? a = i.amount;
      return <String, Object?>{
        'raw': i.raw,
        'amount': a == null ? null : <Object?>[a.min, a.max],
        'unit': i.unit?.wire,
        'unitText': i.unitText,
        'name': i.name,
        'note': i.note,
        'section': i.section,
      };
    }, (Object? expected, Object? got) {
      final Map<String, Object?> e = expected! as Map<String, Object?>;
      final Map<String, Object?> g = got! as Map<String, Object?>;
      final List<Object?>? ea = e['amount'] as List<Object?>?;
      final List<Object?>? ga = g['amount'] as List<Object?>?;
      final bool amountSame = ea == null
          ? ga == null
          : ga != null && kotlinDoubleEquals(_d(ea[0]), _d(ga[0])) && kotlinDoubleEquals(_d(ea[1]), _d(ga[1]));
      return amountSame &&
          <String>['raw', 'unit', 'unitText', 'name', 'note', 'section'].every((String k) => e[k] == g[k]);
    });
  });

  test('IngredientParser.takeInnerParens matches Kotlin', () {
    checkStrings('parens', (String s) {
      final List<String> notes = <String>[];
      final String out = IngredientParser.takeInnerParens(s, notes);
      return <Object?>[out, notes];
    });
  });

  test('TimerDetector.find matches Kotlin', () {
    checkStrings('timers', (String s) => <Object?>[
          for (final DetectedTimer t in TimerDetector.find(s)) <Object?>[t.label, t.seconds, t.start, t.endExclusive],
        ]);
  });

  test('TimerDetector.parseDurationSeconds matches Kotlin', () {
    checkStrings('duration', TimerDetector.parseDurationSeconds);
  });

  test('StepLinker.tokens matches Kotlin', () {
    checkStrings('tokens', StepLinker.tokens);
  });

  test('PasteSplitter.splitLines matches Kotlin', () {
    checkStrings('splitLines', PasteSplitter.splitLines);
  });

  test('PasteSplitter.split matches Kotlin', () {
    check('pastes', (Map<String, Object?> row) {
      final String text = row['text']! as String;
      final Object? expected = row['draft'];
      final Object? got = _guard(() {
        final RecipeDraft d = PasteSplitter.split(text);
        return <String, Object?>{
          'title': d.title,
          'description': d.description,
          'servings': d.servings,
          'yieldText': d.yieldText,
          'prepMinutes': d.prepMinutes,
          'cookMinutes': d.cookMinutes,
          'totalMinutes': d.totalMinutes,
          'ingredients': d.ingredients,
          'steps': d.steps,
        };
      });
      if (_isError(expected) ? _isError(got) : _deep.equals(expected, got)) return null;
      return 'split(${jsonEncode(text)}): Kotlin ${jsonEncode(expected)}, Dart ${jsonEncode(got)}';
    });
  });

  test('StepLinker.link matches Kotlin', () {
    check('links', (Map<String, Object?> row) {
      final List<Ingredient> ings = _strs(row['ingredients']).map(IngredientParser.parse).toList();
      final List<Step> steps = _strs(row['steps']).map(Step.new).toList();
      final Object? expected = row['refs'];
      final Object? got =
          _guard(() => StepLinker.link(ings, steps).map((Step it) => it.ingredientRefs).toList());
      if (_isError(expected) ? _isError(got) : _deep.equals(expected, got)) return null;
      return 'link(${jsonEncode(row['ingredients'])}, ${jsonEncode(row['steps'])}): '
          'Kotlin ${jsonEncode(expected)}, Dart ${jsonEncode(got)}';
    });
  });

  test('the sweep covers the cases it claims', () {
    final List<Map<String, Object?>> strings = rows('strings');
    expect(strings.length, greaterThan(3000));
    expect(strings.where((Map<String, Object?> r) => _list.equals(r['timers'] as List<Object?>?, const <Object?>[])).length,
        lessThan(strings.length - 500),
        reason: 'hundreds of strings hold timers');
    expect(rows('pastes').length, greaterThan(150));
    expect(rows('links').length, greaterThan(50));
  });
}
