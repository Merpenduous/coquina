// Port of domain/src/test/.../pantry/PantrySpeedTest.kt (5 tests).
//
// The 0.2.10 "Coquina isn't responding" report: canMake over a 1000-recipe box took over 5 s of a phone's main thread.
// Measured on the Kotlin dev machine before the fix: 4402 ms, then 4292 ms again.
//
// bigBox_staysFast is a generous benchmark, not a parity test (PORTING.md): it keeps Kotlin's own limits (cold and warm
// under 1000 ms, every ingredient under 1500 ms). The other four count work, not time, and are exact ports. The
// legacy run only feeds the printed line, as in Kotlin; it gets a longer timeout because the 0.2.10 matcher is slow
// on purpose.
import 'package:coquina/domain/bounded_cache.dart';
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/pantry/pantry_index.dart';
import 'package:test/test.dart';

import 'big_box.dart';
import 'legacy_pantry.dart';

void main() {
  final List<Recipe> recipes = BigBox.recipes();
  final List<PantryItem> pantry = BigBox.pantry();
  final Set<String> distinct = <String>{
    for (final Recipe r in recipes)
      for (final Ingredient i in r.ingredients) i.name,
  };

  void forget() {
    GroceryMerger.keys.clear();
    PantryLogic.names.clear();
  }

  int millis(void Function() block) {
    final Stopwatch t = Stopwatch()..start();
    block();
    return t.elapsedMilliseconds;
  }

  test('bigBox_staysFast', () {
    final int old = millis(() => LegacyPantryLogic.canMake(recipes, pantry));
    forget();
    final int cold = millis(() => PantryLogic.canMake(recipes, pantry));
    final int warm = millis(() => PantryLogic.canMake(recipes, pantry));
    forget();
    final int noShortCut = millis(() => PantryLogic.canMake(recipes, pantry, allowMissing: intMaxValue));
    // ignore: avoid_print
    print('canMake 1000 x 12 x ${pantry.length}: old $old ms, new cold $cold ms, warm $warm ms, every ingredient $noShortCut ms');
    // Generous (about 1/4 of the old time); the new one takes tens of ms here.
    expect(cold < 1000, isTrue, reason: 'cold $cold ms');
    expect(warm < 1000, isTrue, reason: 'warm $warm ms');
    expect(noShortCut < 1500, isTrue, reason: 'every ingredient $noShortCut ms');
  }, timeout: const Timeout(Duration(minutes: 5)));

  /// No clock: the work grows with distinct names, never recipes x ingredients x pantry.
  test('work_isLinearInDistinctNames', () {
    forget();
    final int keys0 = GroceryMerger.keys.computeCount;
    final int names0 = PantryLogic.names.computeCount;
    final PantryIndex index = PantryIndex(pantry);
    PantryLogic.canMakeIndexed(recipes, index, intMaxValue, () {}); // no short cut: every ingredient is marked
    final int limit = distinct.length + pantry.length;
    final int keys = GroceryMerger.keys.computeCount - keys0;
    final int names = PantryLogic.names.computeCount - names0;
    expect(distinct.length < recipes.length * 12, isTrue, reason: 'distinct ${distinct.length}');
    expect(keys >= 1 && keys <= limit, isTrue, reason: 'keyOf worked out $keys, limit $limit');
    expect(names >= 1 && names <= limit, isTrue, reason: 'names read $names, limit $limit');
    // The index, not the pantry size, decides how many pairs are compared (a full scan would be 120 a name).
    expect(index.comparisons <= distinct.length * 10, isTrue, reason: '${index.comparisons} comparisons');
    // Asking again about the same names compares nothing.
    final int before = index.comparisons;
    PantryLogic.canMakeIndexed(recipes, index, intMaxValue, () {});
    expect(index.comparisons, before);
  });

  test('stopsAtTheFirstTooManyMissing', () {
    forget();
    final int names0 = PantryLogic.names.computeCount;
    PantryLogic.canMakeIndexed(recipes, PantryIndex(<PantryItem>[]), 0, () {});
    expect(PantryLogic.names.computeCount - names0 < distinct.length ~/ 4, isTrue);
  });

  test('canBeCancelledBetweenRecipes', () {
    int calls = 0;
    try {
      PantryLogic.canMake(recipes, pantry, keepGoing: () {
        if (++calls == 5) throw StateError('stop');
      });
    } on Object catch (_) {
      // Kotlin runCatching
    }
    expect(calls, 5);
  });

  test('rememberedNames_areBounded', () {
    final BoundedCache<String> cache = BoundedCache<String>(10, maxKeyLength: 5);
    for (int i = 0; i < 100; i++) {
      cache.get('k$i', (String it) => it);
    }
    expect(cache.size, 10);
    cache.get('much too long', (_) => 'v');
    expect(cache.size, 10);
    expect(cache.get('k99', (_) => 'worked out again'), 'k99');
    for (int i = 0; i < 20000; i++) {
      GroceryMerger.keyOf('thing $i');
    }
    expect(GroceryMerger.keys.size <= 8192, isTrue);
  });
}
