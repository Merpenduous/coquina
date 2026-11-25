// Parity sweep for lib/domain/pantry against the real Kotlin Pantry.kt, PantryIndex.kt and PantryDraw.kt (not a port
// of a Kotlin test class).
//
// pantry_parity.json was written on 2026-11-24 by a Kotlin harness (PantryHarness.kt, compiled with
// kotlin-compiler-embeddable 2.4.21 as a friend of the domain classes compiled read-only into the session scratchpad,
// so `internal` members were callable) and run on JDK 21.0.13 with kotlin-stdlib 2.4.21. No Gradle. Its `input` holds
// everything the harness was given; the rest is what Kotlin answered:
//   names        2,702 texts (pantry and starter names, BigBox foods, the differential test's odd names, 900 raw lines
//                from the parse corpus and their parsed names, Unicode variants: upper/title case, s->ſ, i->ı/İ,
//                k->Kelvin, NBSP/tab spaces, NFD, full-width, U+0085, a lone surrogate, emoji): isAssumed, nameOf
//                (words and compound indices), PantryMatcher.tokens, starterId, categoryOf, drains (OTHER, PANTRY).
//   matches      PantryLogic.matches for every pair of 357 pantry names x 451 ingredient names (161,007 pairs).
//   scores       PantryMatcher.score for the same pairs (the 948 non-null ones are listed; every other pair is null).
//   pantryRows   5 pantries (12..357 items, random levels/categories/fractions, duplicate ids): PantryIndex.mark,
//                matching, PantryMatcher.bestFor and itemsFor for the 451 names, the index's comparison count,
//                probablyLow, drains, PantryItem.toString.
//   amounts      PantryDraw.teaspoons, amountFor and isFreshFor for 900 parsed lines and 47 hand-built ingredients
//                (NaN, infinities, -0.0, ranges, every unit, free units) against 16 items; the hand-built ones also
//                for 9 factors (NaN, infinity, 0, negative, tiny).
//   draws        160 PantryDraw.draw / PantryLogic.drawDown runs with 4 rate sets, compared through Kotlin's
//                data-class toString (doubles bit-exact).
//   canMake, rates/rack toString, extras, allNames, preselected, variantsOf, toPantryItems.
// Doubles are stored as Kotlin's Double.toString() text and compared with kotlinDoubleToString.
//
// A larger sweep passed too but is not committed (4.8 MB: 16,600 names, every Unicode variant of every name, all
// 11,572 parse-corpus lines, 600 draws). Point the PANTRY_PARITY_FILE environment variable at a file to rerun one.
// Generator, harness and merge script (temporary session scratchpad): scratchpad\pantry\gen.py, PantryHarness.kt,
// merge.py.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/pantry/pantry_index.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

double? _num(Object? v) => v == null ? null : (v is String ? double.parse(v) : (v as num).toDouble());

String? _d(double? v) => v == null ? null : kotlinDoubleToString(v);

String _b(bool v) => v ? '1' : '0';

void main() {
  final String path = Platform.environment['PANTRY_PARITY_FILE'] ?? 'test/domain/pantry/pantry_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final Map<String, Object?> input = data['input']! as Map<String, Object?>;
  List<Object?> list(Map<String, Object?> m, String key) => m[key]! as List<Object?>;

  final List<List<PantryItem>> pantries = <List<PantryItem>>[
    for (final Object? p in list(input, 'pantries'))
      <PantryItem>[
        for (final Map<String, Object?> o in (p! as List<Object?>).cast<Map<String, Object?>>())
          PantryItem(
            o['id']! as String,
            o['name']! as String,
            category: PantryCategory.fromWire(o['category']! as String)!,
            level: PantryLevel.fromWire(o['level']! as String)!,
            usesSinceRestock: o['uses']! as int,
            fraction: _num(o['fraction']),
          ),
      ],
  ];
  String? idx(List<PantryItem> pantry, PantryItem? x) {
    if (x == null) return null;
    for (int i = 0; i < pantry.length; i++) {
      if (identical(pantry[i], x)) return '$i';
    }
    return 'missing';
  }

  List<String> idxs(List<PantryItem> pantry, List<PantryItem> xs) => <String>[for (final PantryItem x in xs) idx(pantry, x)!];
  List<String> strs(Object? v) => <String>[for (final Object? e in v! as List<Object?>) '$e'];

  void report(String what, List<String> bad, int total) {
    expect(total, greaterThan(0));
    expect(bad.take(20).toList(), isEmpty, reason: '$what: ${bad.length} of $total differ from Kotlin');
  }

  test('names: isAssumed, nameOf, PantryMatcher.tokens, starterId, categoryOf, drains', () {
    final List<String> bad = <String>[];
    final List<Object?> rows = list(data, 'names');
    for (final List<Object?> r in rows.cast<List<Object?>>()) {
      final String s = r[0]! as String;
      final PantryLogicName n = PantryLogic.nameOf(s);
      final List<Object?> got = <Object?>[
        s,
        PantryLogic.isAssumed(s) ? 1 : 0,
        n.words.join(' '),
        (n.compounds.toList()..sort()).join(','),
        PantryMatcher.tokens(s).join(' '),
        SpiceStarter.starterId(s),
        SpiceStarter.categoryOf(s).wire,
        PantryDraw.drains(PantryItem('x', s)) ? 1 : 0,
        PantryDraw.drains(PantryItem('x', s, category: PantryCategory.pantry)) ? 1 : 0,
      ];
      final List<Object?> want = <Object?>[...r.take(3), (r[3]! as List<Object?>).join(','), ...r.skip(4)];
      for (int i = 1; i < want.length; i++) {
        if (got[i] != want[i]) bad.add('${jsonEncode(s)} field $i: Dart ${jsonEncode(got[i])}, Kotlin ${jsonEncode(want[i])}');
      }
    }
    report('names', bad, rows.length);
  });

  final List<String> ingNames = strs(data['ingredientNames']);
  final List<String> pantryNames = strs(data['pantryNames']);

  test('PantryLogic.matches, every pair', () {
    final List<String> bad = <String>[];
    final List<String> matrix = strs(data['matches']);
    expect(matrix.length, pantryNames.length);
    for (int p = 0; p < pantryNames.length; p++) {
      for (int i = 0; i < ingNames.length; i++) {
        final String got = _b(PantryLogic.matches(pantryNames[p], ingNames[i]));
        if (got != matrix[p][i]) bad.add('${jsonEncode(pantryNames[p])} vs ${jsonEncode(ingNames[i])}: Kotlin ${matrix[p][i]}');
      }
    }
    report('matches', bad, pantryNames.length * ingNames.length);
  });

  test('PantryMatcher.score, every pair', () {
    final Map<int, int> want = <int, int>{
      for (final List<Object?> s in list(data, 'scores').cast<List<Object?>>())
        (s[0]! as int) * ingNames.length + (s[1]! as int): s[2]! as int,
    };
    expect(want, isNotEmpty);
    final List<String> bad = <String>[];
    for (int p = 0; p < pantryNames.length; p++) {
      for (int i = 0; i < ingNames.length; i++) {
        final int? got = PantryMatcher.score(pantryNames[p], ingNames[i]);
        final int? w = want[p * ingNames.length + i];
        if (got != w) bad.add('${jsonEncode(pantryNames[p])} vs ${jsonEncode(ingNames[i])}: Dart $got, Kotlin $w');
      }
    }
    report('scores', bad, pantryNames.length * ingNames.length);
  });

  test('PantryIndex, bestFor, itemsFor, probablyLow, drains per pantry', () {
    final List<String> bad = <String>[];
    final List<Map<String, Object?>> all = list(data, 'pantryRows').cast<Map<String, Object?>>();
    expect(all.length, pantries.length);
    int total = 0;
    for (int k = 0; k < pantries.length; k++) {
      final List<PantryItem> pantry = pantries[k];
      final Map<String, Object?> want = all[k];
      final PantryIndex index = PantryIndex(pantry);
      final List<List<Object?>> rows = list(want, 'rows').cast<List<Object?>>();
      for (int i = 0; i < ingNames.length; i++) {
        final String n = ingNames[i];
        final String got = jsonEncode(<Object?>[
          index.mark(n).wire,
          idxs(pantry, index.matching(n)),
          idx(pantry, PantryMatcher.bestFor(n, pantry)),
          idxs(pantry, PantryMatcher.itemsFor(n, pantry)),
        ]);
        final String w = jsonEncode(<Object?>[
          rows[i][0],
          strs(rows[i][1]),
          rows[i][2]?.toString(),
          strs(rows[i][3]),
        ]);
        total++;
        if (got != w) bad.add('pantry $k ${jsonEncode(n)}: Dart $got, Kotlin $w');
      }
      if (index.comparisons != want['comparisons']) {
        bad.add('pantry $k comparisons: Dart ${index.comparisons}, Kotlin ${want['comparisons']}');
      }
      if (jsonEncode(idxs(pantry, PantryLogic.probablyLow(pantry))) != jsonEncode(strs(want['probablyLow']))) {
        bad.add('pantry $k probablyLow');
      }
      if (pantry.map((PantryItem it) => _b(PantryDraw.drains(it))).join() != want['drains']) bad.add('pantry $k drains');
      if (jsonEncode(pantry.map((PantryItem it) => it.toString()).toList()) != jsonEncode(want['toStrings'])) {
        bad.add('pantry $k PantryItem.toString');
      }
    }
    report('pantryRows', bad, total);
  });

  final List<PantryItem> items = <PantryItem>[
    for (final List<Object?> a in list(input, 'items').cast<List<Object?>>())
      PantryItem((a[0]! as String).kotlinLowercase(), a[0]! as String, category: PantryCategory.fromWire(a[1]! as String)!),
  ];
  final List<Ingredient> hand = <Ingredient>[
    for (final List<Object?> a in list(input, 'hand').cast<List<Object?>>())
      Ingredient(
        a[0]! as String,
        amount: a[1] == null ? null : Amount(_num(a[1])!, _num(a[2])),
        unit: a[3] == null ? null : MeasureUnit.fromWire(a[3]! as String)!,
        unitText: a[4] as String?,
        name: a[5]! as String,
      ),
  ];
  final List<double> factors = <double>[for (final Object? f in list(input, 'factors')) _num(f)!];

  test('PantryDraw.teaspoons, amountFor, isFreshFor', () {
    final List<String> bad = <String>[];
    final List<Ingredient> ings = <Ingredient>[...strs(input['lines']).map(IngredientParser.parse), ...hand];
    final List<List<Object?>> rows = list(data, 'amounts').cast<List<Object?>>();
    expect(rows.length, ings.length);
    for (int k = 0; k < ings.length; k++) {
      final Ingredient ing = ings[k];
      final String got = jsonEncode(<Object?>[
        _d(PantryDraw.teaspoons(ing, 1.0, PantryDrawRates.defaultRates)),
        <String?>[for (final PantryItem it in items) _d(PantryDraw.amountFor(it, ing))],
        items.map((PantryItem it) => _b(PantryDraw.isFreshFor(it, ing))).join(),
      ]);
      final String w = jsonEncode(rows[k]);
      if (got != w) bad.add('${ing.raw}: Dart $got, Kotlin $w');
    }
    report('amounts', bad, rows.length);
  });

  test('PantryDraw.teaspoons and amountFor with odd factors', () {
    final List<String> bad = <String>[];
    final List<List<Object?>> rows = list(data, 'handFactors').cast<List<Object?>>();
    expect(rows.length, hand.length);
    for (int k = 0; k < hand.length; k++) {
      final String got = jsonEncode(<Object?>[
        for (final double f in factors)
          <String?>[
            _d(PantryDraw.teaspoons(hand[k], f, PantryDrawRates.defaultRates)),
            for (final PantryItem it in items) _d(PantryDraw.amountFor(it, hand[k], factor: f)),
          ],
      ]);
      final String w = jsonEncode(rows[k]);
      if (got != w) bad.add('${hand[k].raw}: Dart $got, Kotlin $w');
    }
    report('handFactors', bad, rows.length);
  });

  PantryDrawRates rates(String? name) => switch (name) {
        null => PantryDrawRates.defaultRates,
        'fast' => const PantryDrawRates(spicePerTsp: 0.2, staplePerTsp: 0.05),
        'cats' => const PantryDrawRates(drainedCategories: <PantryCategory>{PantryCategory.fridge, PantryCategory.baking}),
        'cap' => const PantryDrawRates(capPerMake: 0.9, minKnown: 0.0, minUnknown: 0.5),
        _ => throw ArgumentError(name),
      };

  test('PantryDraw.draw and PantryLogic.drawDown', () {
    final List<String> bad = <String>[];
    final List<Map<String, Object?>> specs = list(input, 'draws').cast<Map<String, Object?>>();
    final List<Map<String, Object?>> rows = list(data, 'draws').cast<Map<String, Object?>>();
    expect(rows.length, specs.length);
    for (int k = 0; k < specs.length; k++) {
      final Map<String, Object?> s = specs[k];
      // Todd's change (1.0.2): a recipe holding a line the parser now reads as sized containers ("1 x 400g tin ...")
      // is skipped; Kotlin read it as an item named "x 400g tin ...".
      if (strs(s['lines']).any(IngredientParser.changedFromKotlin)) continue;
      final Recipe recipe = Recipe('r', 'R', ingredients: strs(s['lines']).map(IngredientParser.parse).toList());
      final List<PantryItem> pantry = pantries[s['pantry']! as int];
      final double f = _num(s['factor'])!;
      final List<PantryUse> uses = PantryDraw.draw(recipe, pantry, 1700000000123, factor: f, rates: rates(s['rates'] as String?));
      final String got = jsonEncode(<String, Object?>{
        'uses': uses.map((PantryUse it) => it.toString()).toList(),
        'flags': uses.map((PantryUse it) => _b(it.drained) + _b(it.nowOut)).join(),
        'drawDown': PantryLogic.drawDown(recipe, pantry, 42, factor: f).map((PantryItem it) => it.toString()).toList(),
      });
      final String w = jsonEncode(rows[k]);
      if (got != w) bad.add('draw $k: Dart $got\nKotlin $w');
    }
    report('draws', bad, rows.length);
  });

  test('PantryLogic.canMake', () {
    final List<String> bad = <String>[];
    final List<Map<String, Object?>> specs = list(input, 'canMake').cast<Map<String, Object?>>();
    final List<Object?> rows = list(data, 'canMake');
    for (int k = 0; k < specs.length; k++) {
      final List<Object?> recs = specs[k]['recipes']! as List<Object?>;
      final List<Recipe> recipes = <Recipe>[
        for (int j = 0; j < recs.length; j++)
          Recipe('r$j', 'R$j', ingredients: strs(recs[j]).map(IngredientParser.parse).toList()),
      ];
      final List<Recipe> got = PantryLogic.canMake(
        recipes,
        pantries[specs[k]['pantry']! as int],
        allowMissing: specs[k]['allow']! as int,
      );
      if (jsonEncode(got.map((Recipe it) => it.id).toList()) != jsonEncode(rows[k])) bad.add('canMake $k');
    }
    report('canMake', bad, specs.length);
  });

  test('starter lists, variants, toPantryItems and toStrings', () {
    expect(<String>[for (final String? r in <String?>[null, 'fast', 'cats', 'cap']) rates(r).toString()], strs(data['rates']));
    expect(SpiceStarter.rackSections.map((RackSection it) => it.toString()).toList(), strs(data['rack']));
    expect(SpiceStarter.rackSections.map((RackSection it) => it.extras).toList(), data['extras']);
    expect(SpiceStarter.allNames, strs(data['allNames']));
    expect(SpiceStarter.preselected.toList(), strs(data['preselected']));
    for (final List<Object?> v in list(data, 'variants').cast<List<Object?>>()) {
      expect(SpiceStarter.variantsOf(v[0]! as String), strs(v[1]), reason: jsonEncode(v[0]));
    }
    final List<String> names = list(data, 'names').take(400).map((Object? r) => (r! as List<Object?>)[0]! as String).toList();
    expect(SpiceStarter.toPantryItems(names, 77).map((PantryItem it) => it.toString()).toList(), strs(data['toPantryItems']));
  });
}
