// Port of domain/src/test/.../grocery/GroceryMergerTest.kt (14 tests).
//
// Kotlin's `fromRecipe(recipe, source = x)` is `fromRecipe(recipe, 1.0, x)` here (the defaults are optional positional
// parameters, as every Kotlin caller passes them positionally). skipPantry and the always-assumed water check run
// through the pantry package (PantryIndex, PantryLogic).
import 'package:collection/collection.dart';
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

Recipe _recipe(String title, List<String> lines) =>
    Recipe(title, title, ingredients: lines.map(IngredientParser.parse).toList());

/// Kotlin `item(key, amount, unit, unitText, from)`: the id is `key + amount + unit` as Kotlin's string template
/// prints them ("flour2.0TBSP", "saltnullnull").
GroceryItem _item(String key, double? amount, {MeasureUnit? unit, String? unitText, String from = 'A'}) => GroceryItem(
      '$key${kotlinToString(amount)}${kotlinToString(unit)}',
      key,
      key.replaceFirstCharUppercase(),
      amount: amount == null ? null : Amount(amount),
      unit: unit,
      unitText: unitText,
      fromRecipes: <String>[from],
    );

void main() {
  test('keyOf', () {
    expect(GroceryMerger.keyOf('Large Eggs'), 'egg');
    expect(GroceryMerger.keyOf('ripe Roma tomatoes'), 'roma tomato');
    expect(GroceryMerger.keyOf('unsalted butter, softened'), 'butter');
    expect(GroceryMerger.keyOf('leaves'), 'leaf');
    expect(GroceryMerger.keyOf('fresh berries'), 'berry');
    expect(GroceryMerger.keyOf('Potatoes (about 2 lb)'), 'potato');
    expect(GroceryMerger.keyOf('medium onions, finely chopped'), 'onion');
    expect(GroceryMerger.keyOf('freshly ground black pepper'), 'black pepper');
    expect(GroceryMerger.keyOf('molasses'), 'molasses');
  });

  test('fromRecipeMakesOneItemPerIngredient', () {
    final List<GroceryItem> items = GroceryMerger.fromRecipe(
      _recipe('Roast Tomato Soup', <String>['3 lb Roma tomatoes', '1 cup water', 'Kosher salt, to taste', '2 large eggs']),
      1.5,
    );
    expect(items.length, 3); // water is never bought
    final GroceryItem tomatoes = items[0];
    expect(tomatoes.key, 'roma tomato');
    expect(tomatoes.name, 'Roma tomatoes');
    expect(tomatoes.amount, const Amount(4.5));
    expect(tomatoes.unit, MeasureUnit.lb);
    expect(tomatoes.category, AisleCategory.produce);
    expect(tomatoes.fromRecipes, <String>['Roast Tomato Soup']);
    expect(items[2].name, 'Eggs');
    expect(items[2].category, AisleCategory.dairyEggs);
    expect(items.map((GroceryItem it) => it.id).toSet().length == 3, isTrue);
  });

  test('mergesCountsAndVolumes', () {
    final List<GroceryItem> existing = GroceryMerger.fromRecipe(_recipe('Cake', <String>['2 eggs', '1 cup milk']));
    final List<GroceryItem> incoming =
        GroceryMerger.fromRecipe(_recipe('Pancakes', <String>['1 large egg', '2 tbsp milk']));
    final List<GroceryItem> merged = GroceryMerger.merge(existing, incoming);
    expect(merged.length, 2);
    final GroceryItem eggs = merged.firstWhere((GroceryItem it) => it.key == 'egg');
    expect(eggs.amount!.min, closeTo(3.0, 1e-9));
    expect(eggs.fromRecipes, <String>['Cake', 'Pancakes']);
    expect(GroceryMerger.display(eggs), 'Eggs, 3');
    final GroceryItem milk = merged.firstWhere((GroceryItem it) => it.key == 'milk');
    expect(milk.unit, MeasureUnit.cup);
    expect(milk.amount!.min, closeTo(1.125, 1e-6));
    expect(GroceryMerger.display(milk), 'Milk, 1⅛ cups');
  });

  test('smallerExistingUnitBecomesLarger', () {
    final List<GroceryItem> merged = GroceryMerger.merge(
      <GroceryItem>[_item('flour', 2.0, unit: MeasureUnit.tbsp)],
      <GroceryItem>[_item('flour', 1.0, unit: MeasureUnit.cup, from: 'B')],
    );
    expect(merged.length, 1);
    expect(merged[0].unit, MeasureUnit.cup);
    expect(merged[0].amount!.min, closeTo(1.125, 1e-6));
  });

  test('incompatibleUnitsStaySeparate', () {
    final List<GroceryItem> merged = GroceryMerger.merge(
      <GroceryItem>[_item('butter', 1.0, unit: MeasureUnit.cup)],
      <GroceryItem>[
        _item('butter', 8.0, unit: MeasureUnit.oz, from: 'B'),
        _item('butter', 2.0, unitText: 'sticks', from: 'C'),
      ],
    );
    expect(merged.length, 3);
  });

  test('sameFreeUnitMerges', () {
    final List<GroceryItem> merged = GroceryMerger.merge(
      <GroceryItem>[_item('garlic', 6.0, unitText: 'cloves')],
      <GroceryItem>[_item('garlic', 1.0, unitText: 'clove', from: 'B')],
    );
    expect(merged.length, 1);
    expect(merged[0].amount!.min, closeTo(7.0, 1e-9));
    expect(GroceryMerger.display(merged[0]), 'Garlic, 7 cloves');
  });

  test('noAmountsJustMergeSources', () {
    final List<GroceryItem> merged = GroceryMerger.merge(
      <GroceryItem>[_item('salt', null, from: 'A')],
      <GroceryItem>[_item('salt', null, from: 'B'), _item('salt', null, from: 'A')],
    );
    expect(merged.length, 1);
    expect(merged[0].fromRecipes, <String>['A', 'B']);
    expect(merged[0].amount, isNull);
  });

  test('keepsCheckedStateAndOrder', () {
    final List<GroceryItem> existing = <GroceryItem>[
      _item('egg', 2.0).copyWith(checked: true),
      _item('milk', 1.0, unit: MeasureUnit.cup),
    ];
    final List<GroceryItem> merged = GroceryMerger.merge(
      existing,
      <GroceryItem>[_item('bread', 1.0, unitText: 'loaf'), _item('egg', 1.0)],
    );
    // A new need never lands in an already-checked (bought) row: it becomes a fresh unchecked item.
    expect(merged.map((GroceryItem it) => it.key).toList(), <String>['egg', 'milk', 'bread', 'egg']);
    expect(merged[0].checked, isTrue);
    expect(merged[0].id, existing[0].id);
    expect(merged[0].amount!.min, closeTo(2.0, 0.0));
    expect(!merged[3].checked, isTrue);
    expect(merged[3].amount!.min, closeTo(1.0, 0.0));
  });

  test('manualAddUnhidesPantryCoveredItem', () {
    final List<GroceryItem> existing = <GroceryItem>[_item('milk', 1.0, unit: MeasureUnit.cup)];
    final List<GroceryItem> merged =
        GroceryMerger.merge(existing, <GroceryItem>[_item('milk', null).copyWith(manual: true)]);
    expect(merged.length, 1);
    expect(merged[0].manual, isTrue);
  });

  test('skipPantry', () {
    final List<GroceryItem> items = <GroceryItem>[
      _item('salt', null), _item('butter', 1.0, unit: MeasureUnit.cup), _item('egg', 2.0),
      _item('flour', 2.0, unit: MeasureUnit.cup), _item('peanut butter', 1.0, unit: MeasureUnit.cup),
      _item('salt', 1.0, unit: MeasureUnit.tsp).copyWith(manual: true, id: 'manual'),
    ];
    final List<PantryItem> pantry = <PantryItem>[
      PantryItem('1', 'Kosher salt', level: PantryLevel.full),
      PantryItem('2', 'Butter', level: PantryLevel.low),
      PantryItem('3', 'Eggs', level: PantryLevel.out),
    ];
    final (List<GroceryItem> toBuy, List<GroceryItem> skipped) = GroceryMerger.skipPantry(items, pantry);
    expect(skipped.map((GroceryItem it) => it.key).toList(), <String>['salt', 'butter']);
    expect(toBuy.map((GroceryItem it) => it.key).toList(), <String>['egg', 'flour', 'peanut butter', 'salt']);
    expect(toBuy[0].pantryNote, 'From your pantry: out');
    expect(toBuy[1].pantryNote, isNull);
    expect(toBuy.last.manual, isTrue);
  });

  test('displayForms', () {
    const GroceryItem tomatoes =
        GroceryItem('t', 'roma tomato', 'Roma tomatoes', amount: Amount(4.5), unit: MeasureUnit.lb);
    expect(GroceryMerger.display(tomatoes), 'Roma tomatoes, 4½ lb');
    expect(GroceryMerger.display(tomatoes, UnitSystem.metric), 'Roma tomatoes, 2.05 kg');
    expect(GroceryMerger.display(const GroceryItem('l', 'lemon', 'Lemons', amount: Amount(3.0))), 'Lemons, 3');
    expect(GroceryMerger.display(const GroceryItem('s', 'salt', 'Salt')), 'Salt');
  });

  test('shareText', () {
    const List<GroceryItem> items = <GroceryItem>[
      GroceryItem('1', 'roma tomato', 'Roma tomatoes',
          amount: Amount(4.5), unit: MeasureUnit.lb, category: AisleCategory.produce),
      GroceryItem('2', 'egg', 'Eggs', amount: Amount(3.0), category: AisleCategory.dairyEggs),
      GroceryItem('3', 'lemon', 'Lemons', amount: Amount(3.0), category: AisleCategory.produce),
      GroceryItem('4', 'milk', 'Milk',
          amount: Amount(1.0), unit: MeasureUnit.cup, category: AisleCategory.dairyEggs, checked: true),
      GroceryItem('5', 'salt', 'Salt', category: AisleCategory.spices),
    ];
    final String text = GroceryMerger.shareText(items);
    expect(
      text,
      'Grocery list\n\nPRODUCE\n- Roma tomatoes, 4½ lb\n- Lemons, 3\n\nDAIRY & EGGS\n- Eggs, 3\n\nSPICES\n- Salt',
    );
    expect(text.contains('Milk'), isFalse);
    expect(GroceryMerger.shareText(const <GroceryItem>[]), 'Grocery list');
  });

  test('sourcesTagItemsAndSurviveAMerge', () {
    final List<GroceryItem> monday = GroceryMerger.fromRecipe(
      _recipe('Soup', <String>['2 eggs', '1 cup milk']),
      1.0,
      GroceryMerger.planSource('p1'),
    );
    expect(
      monday.every((GroceryItem it) => const ListEquality<String>().equals(it.sources, <String>['plan:p1'])),
      isTrue,
    );
    final List<GroceryItem> wednesday =
        GroceryMerger.fromRecipe(_recipe('Cake', <String>['3 eggs']), 1.0, GroceryMerger.planSource('p2'));
    final List<GroceryItem> merged = GroceryMerger.merge(monday, wednesday);
    final GroceryItem eggs = merged.singleWhere((GroceryItem it) => it.key == 'egg');
    expect(eggs.amount!.min, closeTo(5.0, 1e-9));
    expect(eggs.sources, <String>['plan:p1', 'plan:p2']);
    expect(GroceryMerger.hasSource(merged, 'plan:p1'), isTrue);
    expect(GroceryMerger.hasSource(merged, 'plan:p2'), isTrue);
    expect(GroceryMerger.hasSource(merged, GroceryMerger.recipeSource('Soup')), isFalse);
    // No source given: nothing tagged (manual adds and old rows).
    expect(GroceryMerger.fromRecipe(_recipe('X', <String>['1 lemon'])).single.sources.isEmpty, isTrue);
  });

  test('halfFullPantryItemsAreStillSkipped', () {
    final (List<GroceryItem> toBuy, List<GroceryItem> skipped) = GroceryMerger.skipPantry(
      <GroceryItem>[_item('butter', 1.0), _item('flour', 2.0)],
      <PantryItem>[PantryItem('1', 'Butter', level: PantryLevel.half), PantryItem('2', 'Flour', level: PantryLevel.out)],
    );
    expect(skipped.map((GroceryItem it) => it.key).toList(), <String>['butter']);
    expect(toBuy.map((GroceryItem it) => it.key).toList(), <String>['flour']);
  });
}

