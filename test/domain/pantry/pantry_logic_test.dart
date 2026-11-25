// Port of domain/src/test/.../pantry/PantryLogicTest.kt (13 tests).
//
// Kotlin `PantryLevel.valueOf("LOW")` is `PantryLevel.fromWire('LOW')`; `allowMissing = 1` is `allowMissing: 1`.
import 'package:coquina/domain/contracts.dart' show PantryMark;
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

Ingredient _ing(String raw) => IngredientParser.parse(raw);

PantryItem _p(String name, {PantryLevel level = PantryLevel.full, int uses = 0}) =>
    PantryItem(name, name, level: level, usesSinceRestock: uses);

void main() {
  test('matching', () {
    expect(PantryLogic.matches('Salt', 'kosher salt'), isTrue);
    expect(PantryLogic.matches('Kosher salt', 'salt'), isTrue);
    expect(PantryLogic.matches('Black pepper', 'freshly ground black pepper'), isTrue);
    expect(PantryLogic.matches('Eggs', 'large eggs'), isTrue);
    expect(PantryLogic.matches('Butter', 'unsalted butter, softened'), isTrue);
    expect(PantryLogic.matches('All-purpose flour', 'all-purpose flour'), isTrue);
    expect(PantryLogic.matches('Cream', 'heavy cream'), isTrue);
    expect(PantryLogic.matches('Butter', 'peanut butter'), isFalse);
    expect(PantryLogic.matches('Butter', 'buttermilk'), isFalse);
    expect(PantryLogic.matches('Cream', 'cream cheese'), isFalse);
    expect(PantryLogic.matches('Milk', 'coconut milk'), isFalse);
    expect(PantryLogic.matches('Garlic', 'garlic powder'), isFalse);
    expect(PantryLogic.matches('Sugar', 'brown sugar'), isFalse);
    expect(PantryLogic.matches('Salt', 'unsalted butter'), isFalse);
    expect(PantryLogic.matches('Olive oil', 'vegetable oil'), isFalse);
    expect(PantryLogic.matches('', 'salt'), isFalse);
  });

  test('marks', () {
    final List<PantryItem> pantry = <PantryItem>[
      _p('Kosher salt'),
      _p('Butter', level: PantryLevel.low),
      _p('Eggs', level: PantryLevel.out),
      _p('Flour', level: PantryLevel.half),
    ];
    expect(PantryLogic.mark(_ing('2 cups flour'), pantry), PantryMark.haveIt); // 2 bars is still "have it"
    expect(PantryLogic.mark(_ing('1 tsp salt'), pantry), PantryMark.haveIt);
    expect(PantryLogic.mark(_ing('1 cup unsalted butter'), pantry), PantryMark.low);
    expect(PantryLogic.mark(_ing('2 eggs'), pantry), PantryMark.need);
    expect(PantryLogic.mark(_ing('2 cups rice'), pantry), PantryMark.need);
    expect(PantryLogic.mark(_ing('1 cup warm water'), pantry), PantryMark.haveIt);
    expect(PantryLogic.mark(_ing('ice'), <PantryItem>[]), PantryMark.haveIt);
  });

  test('canMake', () {
    final List<PantryItem> pantry = <PantryItem>[
      _p('Flour'),
      _p('Sugar', level: PantryLevel.low),
      _p('Eggs'),
      _p('Butter', level: PantryLevel.out),
    ];
    final Recipe easy = Recipe('1', 'Easy', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 egg'), _ing('½ cup water')]);
    final Recipe almost =
        Recipe('2', 'Almost', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 cup sugar'), _ing('1 cup butter')]);
    final Recipe far = Recipe('3', 'Far', ingredients: <Ingredient>[_ing('1 lb beef'), _ing('1 onion')]);
    const Recipe empty = Recipe('4', 'Empty');
    final List<Recipe> all = <Recipe>[easy, almost, far, empty];
    expect(PantryLogic.canMake(all, pantry), <Recipe>[easy]);
    expect(PantryLogic.canMake(all, pantry, allowMissing: 1), <Recipe>[easy, almost]);
    expect(PantryLogic.canMake(all, pantry, allowMissing: 2), <Recipe>[easy, almost, far]);
  });

  test('probablyLow', () {
    // Only items whose gauge still shows 2-3 bars: LOW (1 red bar) and OUT already say so on the gauge.
    final List<PantryItem> pantry = <PantryItem>[
      _p('A', uses: 3),
      _p('B', uses: 2),
      _p('C', level: PantryLevel.out, uses: 9),
      _p('D', level: PantryLevel.low, uses: 4),
      _p('E', level: PantryLevel.half, uses: 5),
    ];
    expect(PantryLogic.probablyLow(pantry).map((PantryItem it) => it.name).toList(), <String>['A', 'E']);
  });

  test('gaugeStartsFullAndEachTapEmptiesOneBarThenWraps', () {
    expect(PantryLevel.full.bars, 3);
    expect(PantryItem('x', 'X').level, PantryLevel.full); // new items start full
    final List<PantryLevel> seen = <PantryLevel>[PantryLevel.full];
    while (seen.length < 5) {
      seen.add(seen.last.next());
    }
    expect(seen, <PantryLevel>[PantryLevel.full, PantryLevel.half, PantryLevel.low, PantryLevel.out, PantryLevel.full]);
    expect(PantryLevel.values.map((PantryLevel it) => it.bars).toList(), <int>[3, 2, 1, 0]);
    expect(PantryLevel.values.map((PantryLevel it) => PantryLevel.ofBars(it.bars)).toList(), PantryLevel.values);
    expect(PantryLevel.ofBars(7), PantryLevel.full);
    expect(PantryLevel.ofBars(-1), PantryLevel.out);
  });

  test('storedNamesFromOlderBuildsKeepTheirMeaning', () {
    // Room and Firestore store the enum by name: FULL / LOW / OUT written by 0.2.2 must read back unchanged.
    expect(PantryLevel.fromWire('FULL'), PantryLevel.full);
    expect(PantryLevel.fromWire('LOW'), PantryLevel.low);
    expect(PantryLevel.fromWire('OUT'), PantryLevel.out);
    expect(PantryLevel.fromWire('LOW')!.bars, 1); // "running low" = one (now red) bar
  });

  test('drawDownCountsUsesButLeavesManualGaugesAlone', () {
    // 0.2.4: flour, sugar, eggs, butter, milk keep a manual gauge (only herbs/spices/blends/basics/oils drain);
    // each still counts a use, which feeds "probably low".
    final List<PantryItem> pantry = <PantryItem>[
      _p('Flour', uses: 1),
      _p('Sugar', level: PantryLevel.low, uses: 5),
      _p('Rice', uses: 0),
      _p('Eggs', uses: 0),
      _p('Butter', uses: 3),
      _p('Milk', level: PantryLevel.out, uses: 0),
    ];
    final Recipe recipe = Recipe(
      'r',
      'Cake',
      ingredients: <Ingredient>[
        _ing('2 cups flour'),
        _ing('1 cup sugar'),
        _ing('2 eggs'),
        _ing('1 cup water'),
        _ing('1 stick butter'),
        _ing('1 cup milk'),
      ],
    );
    final List<PantryItem> before = pantry.toList();
    final List<PantryItem> changed = PantryLogic.drawDown(recipe, pantry, 999);
    expect(changed.map((PantryItem it) => it.name).toList(), <String>['Flour', 'Sugar', 'Eggs', 'Butter', 'Milk']);
    expect(changed.map((PantryItem it) => it.usesSinceRestock).toList(), <int>[2, 6, 1, 4, 1]);
    expect(
      changed.map((PantryItem it) => it.level).toList(),
      <PantryLevel>[PantryLevel.full, PantryLevel.low, PantryLevel.full, PantryLevel.full, PantryLevel.out],
    );
    expect(changed.every((PantryItem it) => it.updatedAt == 999), isTrue);
    expect(pantry, before);
  });

  test('drawDownNeverRaisesAManuallyLoweredGauge', () {
    final List<PantryItem> changed = PantryLogic.drawDown(
      Recipe('r', 'R', ingredients: <Ingredient>[_ing('1 cup sugar')]),
      <PantryItem>[_p('Sugar', level: PantryLevel.low)],
      1,
    );
    expect(changed.single.level, PantryLevel.low);
    final PantryItem spice = PantryItem('c', 'Cumin', category: PantryCategory.spices, level: PantryLevel.low);
    final PantryItem after = PantryLogic.drawDown(
      Recipe('r', 'R', ingredients: <Ingredient>[_ing('1 tsp cumin')]),
      <PantryItem>[spice],
      1,
    ).single;
    expect(after.fraction < 0.33, isTrue);
    expect(after.level, PantryLevel.low);
  });

  test('probablyLowLeavesDrainingItemsToTheGauge', () {
    final List<PantryItem> pantry = <PantryItem>[
      PantryItem('1', 'Cumin', category: PantryCategory.spices, usesSinceRestock: 9),
      PantryItem('2', 'Flour', category: PantryCategory.baking, usesSinceRestock: 3),
    ];
    expect(PantryLogic.probablyLow(pantry).map((PantryItem it) => it.name).toList(), <String>['Flour']);
  });

  test('canMakeCountsHalfAndLowAsHave', () {
    final List<PantryItem> pantry = <PantryItem>[_p('Flour', level: PantryLevel.half), _p('Eggs', level: PantryLevel.low)];
    final Recipe r = Recipe('1', 'Easy', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 egg')]);
    expect(PantryLogic.canMake(<Recipe>[r], pantry), <Recipe>[r]);
    expect(PantryLogic.canMake(<Recipe>[r], <PantryItem>[_p('Flour', level: PantryLevel.out), _p('Eggs')]), isEmpty);
  });

  test('spiceStarter', () {
    expect(SpiceStarter.herbs.length, 8);
    expect(SpiceStarter.spices.length, 11);
    expect(SpiceStarter.basics, <String>['Kosher salt', 'Black pepper', 'Vanilla']);
    expect(SpiceStarter.staples.length, 14);
    expect(SpiceStarter.fridge.length, 10);
    final Set<String> everything = <String>{
      ...SpiceStarter.herbs,
      ...SpiceStarter.spices,
      ...SpiceStarter.basics,
      ...SpiceStarter.staples,
      ...SpiceStarter.fridge,
    };
    expect(everything.containsAll(SpiceStarter.preselected), isTrue);
    expect(SpiceStarter.preselected.length, inInclusiveRange(12, 20));
    expect(SpiceStarter.categoryOf('Basil'), PantryCategory.herbs);
    expect(SpiceStarter.categoryOf('cumin'), PantryCategory.spices);
    expect(SpiceStarter.categoryOf('Kosher salt'), PantryCategory.basics);
    expect(SpiceStarter.categoryOf('All-purpose flour'), PantryCategory.baking);
    expect(SpiceStarter.categoryOf('Rolled oats'), PantryCategory.baking);
    expect(SpiceStarter.categoryOf('Soy sauce'), PantryCategory.pantry);
    expect(SpiceStarter.categoryOf('Eggs'), PantryCategory.fridge);
    expect(SpiceStarter.categoryOf('Onions'), PantryCategory.produce);
    expect(SpiceStarter.categoryOf('Lemons'), PantryCategory.produce);
    expect(SpiceStarter.categoryOf('Frozen peas'), PantryCategory.freezer);

    final List<PantryItem> items = SpiceStarter.toPantryItems(<String>['Basil', 'Eggs', ' ', 'basil'], 42);
    expect(items.length, 2);
    expect(
      items.every((PantryItem it) => it.level == PantryLevel.full && it.updatedAt == 42 && it.id.kotlinIsNotBlank),
      isTrue,
    );
    expect(items[1].category, PantryCategory.fridge);
  });

  test('starterItemsGetDeterministicIds', () {
    final List<PantryItem> a = SpiceStarter.toPantryItems(<String>['Black pepper', 'Basil'], 1);
    final List<PantryItem> b = SpiceStarter.toPantryItems(<String>[' black  PEPPER ', 'basil'], 2);
    expect(a.map((PantryItem it) => it.id).toList(), <String>['starter-black-pepper', 'starter-basil']);
    expect(b.map((PantryItem it) => it.id).toList(), a.map((PantryItem it) => it.id).toList());
    expect(SpiceStarter.starterId('Red pepper flakes!'), 'starter-red-pepper-flakes');
    expect(SpiceStarter.starterId('Jalapeño'), 'starter-jalapeño');
  });

  /// Review fix: 0.2.4's new "jalapeño pepper"/"cayenne pepper" compounds had stopped these matching (they did in
  /// 0.2.3).
  test('chilePeppersStillMatchTheirShortPantryName', () {
    expect(PantryLogic.matches('Jalapeños', 'jalapeño pepper'), isTrue);
    expect(PantryLogic.matches('Cayenne pepper', 'cayenne'), isTrue);
    expect(PantryLogic.matches('Cayenne', 'ground cayenne pepper'), isTrue);
    expect(PantryLogic.matches('Poblano peppers', 'poblano'), isTrue);
    expect(PantryLogic.matches('Black pepper', 'cayenne pepper'), isFalse);
    expect(PantryLogic.matches('Pepper', 'jalapeño pepper'), isFalse);
    expect(PantryLogic.matches('Cayenne pepper', 'pepper'), isFalse);
    final Recipe recipe = Recipe('r', 'R', ingredients: <Ingredient>[IngredientParser.parse('2 jalapeño peppers, seeded')]);
    expect(PantryLogic.canMake(<Recipe>[recipe], <PantryItem>[PantryItem('j', 'Jalapeños')]).length, 1);
  });
}
