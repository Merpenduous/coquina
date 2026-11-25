// Dart-only parity sweep: the tidy port against what the real Kotlin tidy code (CleanUp.kt, Organize.kt,
// Duplicates.kt, PantryTidy.kt, compiled read-only with kotlinc 2.4.21, run on JDK 21.0.13) answered for the same
// inputs. tidy_parity.json holds the inputs and Kotlin's answers as data-class toString() texts, so every field
// (doubles included) is compared exactly; "THROWS <class>" means Kotlin threw, and Dart must throw too.
//
// The inputs are the ported tests' lines and recipes, ~1,100 real-world ingredient and step lines, and mutations of
// them (typos, abbreviations, swapped or added words, case, 'ſ'/'ı'/'İ'/Kelvin, NBSP, NFD, HTML, supplementary letters
// beside apostrophes), plus AI answer texts that only kotlinx reads (unquoted literals, raw control characters).
// A recipe spec is {r: Recipe JSON, lines: [...], steps: [...]}, or with gen: [n, line, m, tag] for the long payload
// batches (lines "<i> <line>", tags "<tag><i>"), whose apply results are not recorded (skipApply).
//
// A larger sweep can be run by pointing TIDY_PARITY_FILE at another file written by the same harness. Generator and
// harness (session scratchpad, temporary): ...\scratchpad\tidy\gen.py and TidyHarness.kt.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/domain/tidy/duplicates.dart';
import 'package:coquina/domain/tidy/organize.dart';
import 'package:coquina/domain/tidy/pantry_tidy.dart';
import 'package:test/test.dart';

/// Kotlin's `runCatching { f() }` as the harness printed it.
String run(Object? Function() f) {
  try {
    return kotlinToString(f());
  } on Object {
    return 'THROWS';
  }
}

List<String> strs(Object? v) => <String>[for (final Object? it in v! as List<Object?>) it! as String];

Recipe recipeOf(Object? spec) {
  final Map<String, Object?> o = spec! as Map<String, Object?>;
  Recipe r = Recipe.fromJson(o['r']! as Map<String, Object?>);
  if (o['lines'] != null) r = r.copyWith(ingredients: <Ingredient>[for (final String it in strs(o['lines'])) IngredientParser.parse(it)]);
  if (o['steps'] != null) r = r.copyWith(steps: <Step>[for (final String it in strs(o['steps'])) Step(it)]);
  // A compact long recipe: [line count, line, tag count, tag] -> lines "<i> <line>", tags "<tag><i>".
  if (o['gen'] case <Object?>[final int lines, final String line, final int tags, final String tag]) {
    r = r.copyWith(
      ingredients: <Ingredient>[for (int i = 0; i < lines; i++) IngredientParser.parse('$i $line')],
      tags: <String>[for (int i = 0; i < tags; i++) '$tag$i'],
    );
  }
  return r;
}

void main() {
  final String path = Platform.environment['TIDY_PARITY_FILE'] ?? 'test/domain/tidy/tidy_parity.json';
  final Map<String, Object?> kotlin = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<Object?> section(String name) => kotlin[name]! as List<Object?>;

  /// Kotlin's answer vs Dart's: equal, or both threw.
  bool same(Object? expected, String actual) {
    final String e = expected! as String;
    return e.startsWith('THROWS') ? actual == 'THROWS' : e == actual;
  }

  void check(List<String> problems) {
    expect(problems.take(15).toList(), isEmpty, reason: '${problems.length} differences');
  }

  String show(Object? v) => jsonEncode(v);

  test('withoutNumbering and PantryTidy.keyOf of every text', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('texts')) {
      final List<Object?> r = row! as List<Object?>;
      final String t = r[0]! as String;
      for (int i = 0; i < 3; i++) {
        final String got = run(() => CleanUpLogic.withoutNumbering(t, i));
        if (!same(r[1 + i], got)) problems.add('withoutNumbering(${show(t)}, $i): Kotlin ${show(r[1 + i])}, Dart ${show(got)}');
      }
      final String key = run(() => PantryTidy.keyOf(t));
      if (!same(r[4], key)) problems.add('keyOf(${show(t)}): Kotlin ${show(r[4])}, Dart ${show(key)}');
    }
    expect(section('texts'), isNotEmpty);
    check(problems);
  });

  test('sameFood of every pair', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('foodPairs')) {
      final List<Object?> r = row! as List<Object?>;
      final String got = run(() => CleanUpLogic.sameFood(r[0]! as String, r[1]! as String));
      if (!same(r[2], got)) problems.add('sameFood(${show(r[0])}, ${show(r[1])}): Kotlin ${r[2]}, Dart $got');
    }
    check(problems);
  });

  test('sameStep of every pair', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('stepPairs')) {
      final List<Object?> r = row! as List<Object?>;
      final Set<String> foods = strs(r[2]).toSet();
      final String got = run(() => CleanUpLogic.sameStep(r[0]! as String, r[1]! as String, foods));
      if (!same(r[3], got)) problems.add('sameStep(${show(r[0])}, ${show(r[1])}, $foods): Kotlin ${r[3]}, Dart $got');
    }
    check(problems);
  });

  test('CleanUpLogic check, diff, apply, sameText and payload', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('clean')) {
      final Map<String, Object?> o = row! as Map<String, Object?>;
      final Recipe recipe = recipeOf(o['recipe']);
      final List<Object?> c = o['cleaned']! as List<Object?>;
      final CleanedText cleaned = CleanedText(c[0]! as String, strs(c[1]), strs(c[2]), strs(c[3]));
      Recipe? applied;
      try {
        applied = CleanUpLogic.apply(recipe, cleaned);
      } on Object {
        applied = null;
      }
      final Map<String, String> got = <String, String>{
        'check': run(() => CleanUpLogic.check(recipe, cleaned)),
        'diff': run(() => CleanUpLogic.diff(recipe, cleaned)),
        'apply': run(() => CleanUpLogic.apply(recipe, cleaned)),
        'sameText': run(() => applied == null ? null : CleanUpLogic.sameText(recipe, applied)),
        'payload': run(() => CleanUpLogic.payload(recipe)),
        'hasText': run(() => CleanUpLogic.hasText(recipe)),
        'tooLong': run(() => CleanUpLogic.tooLong(recipe)),
      };
      got.forEach((String k, String v) {
        if (!same(o[k], v)) problems.add('$k(${show(o['recipe'])}, ${show(c)}):\n  Kotlin ${o[k]}\n  Dart   $v');
      });
    }
    check(problems);
  });

  test('CleanUpLogic.parse and OrganizeLogic.parse of answer texts, strict and not', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('answers')) {
      final Map<String, Object?> o = row! as Map<String, Object?>;
      final Recipe recipe = recipeOf(o['recipe']);
      final String text = o['text']! as String;
      final String parsed = run(() => CleanUpLogic.parse(recipe, text));
      if (!same(o['parse'], parsed)) problems.add('parse(${show(text)}):\n  Kotlin ${o['parse']}\n  Dart   $parsed');
      final String organized = run(() => OrganizeLogic.parse(<Recipe>[recipe], text));
      if (!same(o['organize'], organized)) {
        problems.add('organize(${show(text)}):\n  Kotlin ${o['organize']}\n  Dart   $organized');
      }
    }
    check(problems);
  });

  test('OrganizeLogic payload, parse, apply and allTags', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('organize')) {
      final Map<String, Object?> o = row! as Map<String, Object?>;
      final List<Recipe> batch = <Recipe>[for (final Object? it in o['batch']! as List<Object?>) recipeOf(it)];
      final String text = o['text']! as String;
      final String payload = run(() => OrganizeLogic.payload(batch));
      if (!same(o['payload'], payload)) problems.add('payload #${batch.length}:\n  Kotlin ${o['payload']}\n  Dart   $payload');
      final String parsed = run(() => OrganizeLogic.parse(batch, text));
      if (!same(o['parse'], parsed)) problems.add('parse(${show(text)}):\n  Kotlin ${o['parse']}\n  Dart   $parsed');
      final String needs = run(() => <bool>[for (final Recipe it in batch) OrganizeLogic.needsOrganizing(it)]);
      if (!same(o['needs'], needs)) problems.add('needsOrganizing: Kotlin ${o['needs']}, Dart $needs');
      final List<String> applied = <String>[];
      final List<String> allTags = <String>[];
      AiAnswer<List<OrganizeSuggestion>>? answer;
      try {
        answer = OrganizeLogic.parse(batch, text);
      } on Object {
        answer = null;
      }
      if (answer case AiAnswerOk<List<OrganizeSuggestion>>(value: final List<OrganizeSuggestion> value)
          when o['skipApply'] != true) {
        for (int i = 0; i < value.length; i++) {
          allTags.add(kotlinToString(value[i].allTags));
          applied.add(run(() => OrganizeLogic.apply(batch[i], value[i], false)));
          applied.add(run(() => OrganizeLogic.apply(batch[i], value[i], true)));
        }
      }
      final List<String> kApplied = strs(o['applied']);
      final List<String> kTags = strs(o['allTags']);
      if (kApplied.length != applied.length || kTags.length != allTags.length) {
        problems.add('apply count for ${show(text)}: Kotlin ${kApplied.length}, Dart ${applied.length}');
        continue;
      }
      for (int i = 0; i < applied.length; i++) {
        if (!same(kApplied[i], applied[i])) problems.add('apply #$i:\n  Kotlin ${kApplied[i]}\n  Dart   ${applied[i]}');
      }
      for (int i = 0; i < allTags.length; i++) {
        if (kTags[i] != allTags[i]) problems.add('allTags #$i: Kotlin ${kTags[i]}, Dart ${allTags[i]}');
      }
    }
    check(problems);
  });

  test('OrganizeLogic.mergeTags and usesFor', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('mergeTags')) {
      final List<Object?> r = row! as List<Object?>;
      final String got = run(() => OrganizeLogic.mergeTags(strs(r[0]), strs(r[1])));
      if (!same(r[2], got)) problems.add('mergeTags(${show(r[0])}, ${show(r[1])}): Kotlin ${r[2]}, Dart $got');
    }
    for (final Object? row in section('usesFor')) {
      final List<Object?> r = row! as List<Object?>;
      final String got = run(() => OrganizeLogic.usesFor(r[0]! as int));
      if (!same(r[1], got)) problems.add('usesFor(${r[0]}): Kotlin ${r[1]}, Dart $got');
    }
    check(problems);
  });

  test('DuplicateFinder groups, merge, sameContent and pairKey', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('boxes')) {
      final Map<String, Object?> o = row! as Map<String, Object?>;
      final List<Recipe> box = <Recipe>[for (final Object? it in o['recipes']! as List<Object?>) recipeOf(it)];
      final Set<String> notDup = strs(o['notDuplicates']).toSet();
      List<DuplicateGroup> groups;
      try {
        groups = DuplicateFinder.groups(box, notDuplicates: notDup);
      } on Object {
        groups = const <DuplicateGroup>[];
      }
      final Map<String, String> got = <String, String>{
        'groups': run(() => DuplicateFinder.groups(box, notDuplicates: notDup)),
        'keys': run(() => <String>[for (final DuplicateGroup g in groups) g.key]),
        'merge': run(() => DuplicateFinder.merge(box[0], box.sublist(1))),
        'sameContent': run(() => <bool>[
              DuplicateFinder.sameContent(box[0], box[1]),
              DuplicateFinder.sameContent(box[0], box[0].copyWith(updatedAt: 5, photoRef: 'z')),
              DuplicateFinder.sameContent(box[0], box[0].copyWith(notes: '${box[0].notes}!')),
            ]),
        'pairKey': DuplicateFinder.pairKey(box[1].id, box[0].id),
      };
      got.forEach((String k, String v) {
        if (!same(o[k], v)) problems.add('$k(${show(o['recipes'])}):\n  Kotlin ${o[k]}\n  Dart   $v');
      });
      final List<String> kMerges = strs(o['groupMerges']);
      final List<String> merges = <String>[
        for (final DuplicateGroup g in groups) run(() => DuplicateFinder.merge(g.recipes[0], g.recipes.sublist(1))),
      ];
      if (kMerges.length != merges.length) {
        problems.add('group count: Kotlin ${kMerges.length}, Dart ${merges.length}');
      } else {
        for (int i = 0; i < merges.length; i++) {
          if (!same(kMerges[i], merges[i])) problems.add('group merge #$i:\n  Kotlin ${kMerges[i]}\n  Dart   ${merges[i]}');
        }
      }
    }
    check(problems);
  });

  test('PantryTidy.merges', () {
    final List<String> problems = <String>[];
    for (final Object? row in section('pantries')) {
      final Map<String, Object?> o = row! as Map<String, Object?>;
      final List<PantryItem> items = <PantryItem>[
        for (final Object? it in o['items']! as List<Object?>) PantryItem.fromJson(it! as Map<String, Object?>),
      ];
      List<PantryMerge> merges;
      try {
        merges = PantryTidy.merges(items);
      } on Object {
        merges = const <PantryMerge>[];
      }
      final String got = run(() => PantryTidy.merges(items));
      if (!same(o['merges'], got)) problems.add('merges(${show(o['items'])}):\n  Kotlin ${o['merges']}\n  Dart   $got');
      final String extra = run(() => <Object?>[
            for (final PantryMerge m in merges) <Object?>[m.key, <String>[for (final PantryItem r in m.removed) r.id]],
          ]);
      if (!same(o['extra'], extra)) problems.add('key/removed: Kotlin ${o['extra']}, Dart $extra');
    }
    check(problems);
  });
}
