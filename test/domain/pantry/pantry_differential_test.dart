// Port of domain/src/test/.../pantry/PantryDifferentialTest.kt (7 tests).
//
// The fast matcher answers exactly what the 0.2.10 one did (LegacyPantryLogic in legacy_pantry.dart). The generated
// names use KotlinRandom (XorWowRandom), so they are the inputs the Kotlin test draws. The legacy oracle is slow on
// purpose (it rebuilds keys and scans every pantry item). Here it remembers its keys (LegacyMerger.memo,
// LegacyPantryLogic.memo): both are pure functions, so its answers are unchanged and only the run is shorter. It still
// scans every pantry item for every name, so the heavy tests keep longer timeouts.
//
// Kotlin `assertEquals(Pair, Pair)` compares both halves deeply; a Dart record of lists compares the lists by identity,
// so groceryListPantrySkip checks $1 and $2 separately.
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/pantry/pantry_index.dart';
import 'package:test/test.dart';

import 'big_box.dart';
import 'legacy_pantry.dart';

final List<String> _odd = <String>[
  '', ' ', ',', '()', '!!!', '-', 'pepper', 'jalapeño', 'jalapeño pepper', 'Jalapeños (seeded)', 'pepper jack', 'a', 'the',
  'large', 'Large, fresh', 'butter butter', 'peanut butter cups', 'cream', 'cream cream cheese', 'İstanbul', 'ＳＡＬＴ', 'salt\nand\tpepper',
  'ice', 'Ice Water', 'water, cold', 'cold water (about 2 cups)', 'extra-virgin olive oil', 'oil', 'chili pepper pepper', 'black pepper pepper',
  'tofu 🍲', 'ginger (fresh)', 'lemon-pepper', '${'x' * 500} butter', 'and', 'salt and pepper or lemon pepper & garlic salt',
];

const List<String> _words = <String>[
  'butter', 'peanut', 'almond', 'cream', 'cheese', 'ice', 'milk', 'pepper', 'red', 'bell', 'chili', 'flakes', 'garlic', 'powder', 'salt',
  'lemon', 'jalapeño', 'cayenne', 'tomato', 'paste', 'sauce', 'egg', 'noodles', 'rice', 'vinegar', 'brown', 'sugar', 'fresh', 'ground', 'of', 'tartar',
];

List<String> _names(int n, int seed) {
  final KotlinRandom rnd = KotlinRandom(seed);
  return <String>[
    ..._odd,
    for (int i = 0; i < n; i++)
      if (rnd.nextBoolean())
        BigBox.name(rnd)
      else
        <String>[for (int j = 0, size = 1 + rnd.nextInt(5); j < size; j++) pick(_words, rnd)].join(' '),
  ];
}

List<PantryItem> _pantryOf(List<String> names, int seed) {
  final KotlinRandom rnd = KotlinRandom(seed);
  return <PantryItem>[
    for (int i = 0; i < names.length; i++) PantryItem('p$i', names[i], level: pick(PantryLevel.values, rnd)),
  ];
}

const Timeout _slow = Timeout(Duration(minutes: 10));

void main() {
  setUpAll(() {
    LegacyMerger.memo = <String, String>{};
    LegacyPantryLogic.memo = <String, List<String>>{};
  });

  test('keysAndMatches_everyPair', () {
    final List<String> a = _names(500, 1);
    final List<String> b = <String>[..._names(400, 2), ...SpiceStarter.allNames];
    for (final String it in <String>[...a, ...b]) {
      expect(GroceryMerger.keyOf(it), LegacyMerger.keyOf(it), reason: it);
      expect(PantryLogic.isAssumed(it), LegacyPantryLogic.isAssumed(it), reason: it);
    }
    int same = 0;
    for (final String x in a) {
      for (final String y in b) {
        final bool old = LegacyPantryLogic.matches(x, y);
        if (old) same++;
        if (old != PantryLogic.matches(x, y)) fail("'$x' vs '$y': expected $old");
      }
    }
    expect(same > 1000, isTrue, reason: 'the sample is meant to contain matches: $same');
  }, timeout: _slow);

  test('marks_manyPantries', () {
    for (int s = 0; s < 8; s++) {
      final List<PantryItem> pantry = <PantryItem>[
        ..._pantryOf(_names(40 + s * 20, 100 + s), s),
        if (s == 0) ...BigBox.pantry(),
      ];
      final PantryIndex index = PantryIndex(pantry);
      for (final String n in _names(300, 200 + s)) {
        final Ingredient ing = Ingredient(n, name: n);
        final Object old = LegacyPantryLogic.mark(ing, pantry);
        expect(PantryLogic.mark(ing, pantry), old, reason: n);
        expect(index.mark(n), old, reason: n);
        expect(index.matching(n), pantry.where((PantryItem it) => LegacyPantryLogic.matches(it.name, n)).toList(), reason: n);
      }
    }
  }, timeout: _slow);

  test('canMake_everyAllowance', () {
    final List<Recipe> recipes = <Recipe>[
      ...BigBox.recipes(count: 200, seed: 5),
      ...BigBox.recipes(count: 200, perRecipe: 3, seed: 6),
      ...BigBox.recipes(count: 1, perRecipe: 0),
    ];
    for (final List<PantryItem> pantry in <List<PantryItem>>[
      <PantryItem>[],
      BigBox.pantry(),
      BigBox.pantry(count: 40, seed: 3),
    ]) {
      for (final int allow in <int>[-1, 0, 1, 2, 5]) {
        expect(
          PantryLogic.canMake(recipes, pantry, allowMissing: allow),
          LegacyPantryLogic.canMake(recipes, pantry, allow),
          reason: 'allow $allow',
        );
      }
    }
  }, timeout: _slow);

  test('canMake_theWholeBigBox', () {
    expect(PantryLogic.canMake(BigBox.recipes(), BigBox.pantry()), LegacyPantryLogic.canMake(BigBox.recipes(), BigBox.pantry()));
  }, timeout: _slow);

  test('groceryListPantrySkip', () {
    final KotlinRandom rnd = KotlinRandom(9);
    final List<PantryItem> pantry = BigBox.pantry();
    final List<String> names = _names(400, 10);
    final List<GroceryItem> items = <GroceryItem>[
      for (int i = 0; i < names.length; i++)
        GroceryItem('g$i', GroceryMerger.keyOf(names[i]), names[i], manual: rnd.nextInt(8) == 0),
    ];
    final (List<GroceryItem>, List<GroceryItem>) old = LegacyMerger.skipPantry(items, pantry);
    final (List<GroceryItem>, List<GroceryItem>) now = GroceryMerger.skipPantry(items, pantry);
    expect(now.$1, old.$1);
    expect(now.$2, old.$2);
  }, timeout: _slow);

  test('drawMatcher', () {
    final List<PantryItem> pantry = _pantryOf(<String>[..._names(60, 20), ...SpiceStarter.allNames], 4);
    for (final String n in _names(300, 21)) {
      expect(PantryMatcher.itemsFor(n, pantry), LegacyPantryMatcher.itemsFor(n, pantry), reason: n);
      for (final PantryItem it in pantry.take(40)) {
        expect(PantryMatcher.score(it.name, n), LegacyPantryMatcher.score(it.name, n));
      }
    }
  }, timeout: _slow);

  /// Answers do not depend on what is already remembered (first ask, second ask, after forgetting).
  test('remembering_changesNothing', () {
    final List<String> sample = _names(200, 30);
    final List<String> first = sample.map(GroceryMerger.keyOf).toList();
    expect(sample.map(GroceryMerger.keyOf).toList(), first);
    GroceryMerger.keys.clear();
    expect(sample.map(GroceryMerger.keyOf).toList(), first);
  });
}
