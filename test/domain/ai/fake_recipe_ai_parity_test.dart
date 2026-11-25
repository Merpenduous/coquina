// Parity sweep for fake_recipe_ai.dart against the real Kotlin FakeRecipeAi.kt (not a port of a Kotlin test class).
//
// ai_parity.json was written on 2026-11-24 by a Kotlin harness (AiHarness.kt) compiled with kotlin-compiler-embeddable
// 2.4.21 as a friend module of the domain classes already compiled read-only from Claude/android/domain (so the
// `internal` Simplifier and FakeRecipeAi.isJunk / collapse / tokens could be called), run on JDK 21.0.13
// (java.util.regex) with kotlin-stdlib 2.4.21 and kotlinx-coroutines 1.11.0 (runBlocking for the suspend funs). No
// Gradle. Inputs (generated, deterministic seed):
// - 1,619 step texts through Simplifier.shorten / sentences and FakeRecipeAi.collapse / isJunk / tokens: every step of
//   the Kotlin tests plus ~400 real-world lines aimed at each rule (leading filler, filler words, "(see note)",
//   degrees F/C, bare F, minutes/hours/seconds with and without the abbreviation dot, every step kind, sentence ends,
//   junk lines), each also run in three of: upper case, lower case, 's' -> 'ſ', 'i' -> 'ı', 'i' -> 'İ', 'k' -> the
//   Kelvin sign (what Kotlin's IGNORE_CASE folds), a trailing U+0085 or U+2028, spaces as NBSP, thin space, tab or
//   double space, NFD (combining marks for Java's `\b`), title case;
// - 426 Simplifier.join pairs; 505 recipes through Simplifier.simplify (0-25 steps, sections, details, highlights,
//   blank and junk steps; Kotlin also checked FakeRecipeAi().simplify gives the same); 251 cleanUp recipes; 405
//   suggestTags recipes; 241 substitute names; targetCount for -3..59 and the Int edges.
//
// The same harness also wrote a larger sweep (every text variant, 3,000 recipes, 7.3 MB: not committed). Run any such
// file by pointing the AI_PARITY_FILE environment variable at it.
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

const DeepCollectionEquality _deep = DeepCollectionEquality();
const FakeRecipeAi _ai = FakeRecipeAi();

/// Kotlin threw (the harness wrote `{"error": ...}`): Dart must throw too.
bool _isError(Object? expected) => expected is Map<String, Object?> && expected.containsKey('error');

Object? _guard(Object? Function() f) {
  try {
    return f();
  } on Object catch (e) {
    return <String, Object?>{'error': e.runtimeType.toString()};
  }
}

Future<Object?> _guardAsync(Future<Object?> Function() f) async {
  try {
    return await f();
  } on Object catch (e) {
    return <String, Object?>{'error': e.runtimeType.toString()};
  }
}

String? _str(Object? v) => v as String?;

List<String> _strs(Object? v) => v == null ? const <String>[] : (v as List<Object?>).cast<String>();

/// The harness's `stepJson`.
Map<String, Object?> _stepJson(Step s) => <String, Object?>{
      't': s.text,
      's': s.section,
      'r': s.ingredientRefs,
      'd': s.detail,
      'h': s.highlights,
    };

void main() {
  final String path = Platform.environment['AI_PARITY_FILE'] ?? 'test/domain/ai/ai_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<List<Object?>> rows(String key) => (data[key]! as List<Object?>).cast<List<Object?>>();

  /// Compares [actual] with [expected] (both JSON-shaped); a Kotlin error only needs a Dart error.
  void check(List<String> bad, String what, Object? actual, Object? expected) {
    if (_isError(expected) ? _isError(actual) : _deep.equals(actual, expected)) return;
    if (bad.length < 25) bad.add('$what\n    dart:   ${jsonEncode(actual)}\n    kotlin: ${jsonEncode(expected)}');
  }

  test('Simplifier.shorten / sentences and FakeRecipeAi.collapse / isJunk / tokens match Kotlin', () {
    final List<String> bad = <String>[];
    final List<List<Object?>> texts = rows('texts');
    for (final List<Object?> row in texts) {
      final String t = row[0]! as String;
      final String q = jsonEncode(t);
      check(bad, 'shorten($q)', _guard(() => Simplifier.shorten(t)), row[1]);
      check(bad, 'sentences($q)', _guard(() => Simplifier.sentences(t)), row[2]);
      check(bad, 'collapse($q)', _guard(() => FakeRecipeAi.collapse(t)), row[3]);
      check(bad, 'isJunk($q)', _guard(() => FakeRecipeAi.isJunk(t)), row[4]);
      check(bad, 'tokens($q)', _guard(() => FakeRecipeAi.tokens(t)), row[5]);
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(texts.length, greaterThan(1000));
  });

  test('Simplifier.join matches Kotlin', () {
    final List<String> bad = <String>[];
    for (final List<Object?> row in rows('joins')) {
      final String a = row[0]! as String;
      final String b = row[1]! as String;
      check(bad, 'join(${jsonEncode(a)}, ${jsonEncode(b)})', _guard(() => Simplifier.join(a, b)), row[2]);
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('Simplifier.simplify and FakeRecipeAi.simplify match Kotlin', () async {
    final List<String> bad = <String>[];
    int i = 0;
    for (final List<Object?> row in rows('simplify')) {
      final Map<String, Object?> o = row[0]! as Map<String, Object?>;
      final Recipe r = Recipe(
        'r',
        o['title']! as String,
        ingredients: _strs(o['ingredients']).map((String it) => IngredientParser.parse(it)).toList(),
        steps: <Step>[
          for (final Map<String, Object?> s in (o['steps']! as List<Object?>).cast<Map<String, Object?>>())
            Step(
              s['text']! as String,
              section: _str(s['section']),
              detail: _str(s['detail']),
              highlights: _strs(s['highlights']),
            ),
        ],
      );
      final Object? direct = _guard(() => Simplifier.simplify(r).map(_stepJson).toList());
      check(bad, 'simplify #$i ${jsonEncode(o)}', direct, row[1]);
      final Object? viaAi = await _guardAsync(() async => (await _ai.simplify(r)).map(_stepJson).toList());
      check(bad, 'FakeRecipeAi.simplify #$i', viaAi, row[1]);
      i++;
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('FakeRecipeAi.cleanUp matches Kotlin', () async {
    final List<String> bad = <String>[];
    int i = 0;
    for (final List<Object?> row in rows('cleanUp')) {
      final Map<String, Object?> o = row[0]! as Map<String, Object?>;
      final Recipe r = Recipe(
        'c',
        o['title']! as String,
        description: o['description']! as String,
        ingredients: <Ingredient>[
          for (final Map<String, Object?> io in (o['ingredients']! as List<Object?>).cast<Map<String, Object?>>())
            if (io['parse'] case final String p)
              IngredientParser.parse(p)
            else
              Ingredient(
                io['raw']! as String,
                name: io['name']! as String,
                note: _str(io['note']),
                unitText: _str(io['unitText']),
              ),
        ],
        steps: _strs(o['steps']).map((String it) => Step(it)).toList(),
      );
      final Object? actual = await _guardAsync(() async {
        final CleanUpResult res = await _ai.cleanUp(r);
        return <String, Object?>{
          'title': res.recipe.title,
          'description': res.recipe.description,
          'ingredients': res.recipe.ingredients.map((Ingredient it) => it.toString()).toList(),
          'steps': res.recipe.steps.map(_stepJson).toList(),
          'removed': res.removedLines,
          'summary': res.summary,
          'same': res.recipe ==
              r.copyWith(
                title: res.recipe.title,
                description: res.recipe.description,
                ingredients: res.recipe.ingredients,
                steps: res.recipe.steps,
              ),
        };
      });
      check(bad, 'cleanUp #$i ${jsonEncode(o)}', actual, row[1]);
      i++;
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('FakeRecipeAi.suggestTags matches Kotlin', () async {
    final List<String> bad = <String>[];
    for (final List<Object?> row in rows('tags')) {
      final Map<String, Object?> o = row[0]! as Map<String, Object?>;
      final Recipe r = Recipe(
        't',
        o['title']! as String,
        prepMinutes: o['prep'] as int?,
        cookMinutes: o['cook'] as int?,
        totalMinutes: o['total'] as int?,
        ingredients: _strs(o['ingredients']).map((String it) => IngredientParser.parse(it)).toList(),
        steps: _strs(o['steps']).map((String it) => Step(it)).toList(),
        tags: _strs(o['tags']),
      );
      check(bad, 'suggestTags ${jsonEncode(o)}', await _guardAsync(() => _ai.suggestTags(r)), row[1]);
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('FakeRecipeAi.substitute matches Kotlin', () async {
    final List<String> bad = <String>[];
    int found = 0;
    for (final List<Object?> row in rows('subs')) {
      final String name = row[0]! as String;
      check(bad, 'substitute(${jsonEncode(name)})', await _guardAsync(() => _ai.substitute(name)), row[1]);
      if (row[1] != null) found++;
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(found, greaterThan(50)); // the sweep reaches the substitutes, not only nulls
  });

  test('Simplifier.targetCount and the constants match Kotlin', () {
    for (final List<Object?> row in rows('targets')) {
      expect(Simplifier.targetCount(row[0]! as int), row[1], reason: 'targetCount(${row[0]})');
    }
    expect(<int>[Simplifier.maxChars, Simplifier.maxSentences], data['constants']);
  });
}
