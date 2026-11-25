// Port of core/src/test/.../data/RepositoryTest.kt (11 tests): DAOs + repositories against an in-memory database
// (Kotlin: Robolectric Room.inMemoryDatabaseBuilder via AppContainer.inMemory; here DataContainer.inMemory).
import 'package:coquina/data/data_container.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

void main() {
  late DataContainer c;

  setUp(() => c = DataContainer.inMemory());
  tearDown(() => c.db.close());

  Recipe recipe(String title) => Recipe(
        '',
        title,
        ingredients: const <Ingredient>[Ingredient('2 eggs', name: 'eggs')],
        steps: const <Step>[Step('Crack the eggs.')],
        tags: const <String>['Breakfast'],
      );

  test('saveAssignsIdAndRoundTripsJson', () async {
    final Recipe saved = await c.recipes.save(recipe('Scrambled Eggs'));
    expect(saved.id.trim(), isNotEmpty);
    final Recipe? loaded = await c.recipes.get(saved.id);
    expect(loaded?.title, 'Scrambled Eggs');
    expect(loaded?.tags, <String>['Breakfast']);
    expect((await c.recipes.observeBox().first).length, 1);
  });

  test('softDeleteHidesRecipe', () async {
    final Recipe saved = await c.recipes.save(recipe('Toast'));
    await c.recipes.delete(saved.id);
    expect(await c.recipes.get(saved.id), isNull);
    expect(await c.recipes.count(), 0);
  });

  test('simplifiedStepsNeverOverwriteOriginal', () async {
    final Recipe saved = await c.recipes.save(recipe('Omelette'));
    await c.recipes.setSimplified(saved.id, const <Step>[Step('Do it all at once.')]);
    final Recipe loaded = (await c.recipes.get(saved.id))!;
    expect(loaded.steps.single.text, 'Crack the eggs.');
    expect(loaded.simplifiedSteps?.single.text, 'Do it all at once.');
  });

  test('favoriteAndRating', () async {
    final Recipe saved = await c.recipes.save(recipe('Pancakes'));
    await c.recipes.toggleFavorite(saved.id);
    await c.recipes.setRating(saved.id, 4);
    final Recipe loaded = (await c.recipes.get(saved.id))!;
    expect(loaded.favorite, isTrue);
    expect(loaded.rating, 4);
  });

  test('pantryLevelResetsUsesWhenFull', () async {
    await c.pantry.upsert(<PantryItem>[
      PantryItem('p1', 'Flour', category: PantryCategory.baking, level: PantryLevel.low, usesSinceRestock: 4),
    ]);
    final PantryItem item = (await c.pantry.all()).single;
    await c.pantry.setLevel(item, PantryLevel.full);
    final PantryItem after = (await c.pantry.all()).single;
    expect(after.level, PantryLevel.full);
    expect(after.usesSinceRestock, 0);
  });

  test('halfLevelRoundTripsThroughRoom', () async {
    await c.pantry.upsert(<PantryItem>[
      PantryItem('p2', 'Rice', category: PantryCategory.pantry, level: PantryLevel.half, usesSinceRestock: 2),
    ]);
    expect((await c.pantry.all()).singleWhere((PantryItem it) => it.id == 'p2').level, PantryLevel.half);
    await c.pantry.setLevel((await c.pantry.all()).singleWhere((PantryItem it) => it.id == 'p2'), PantryLevel.out);
    final PantryItem out = (await c.pantry.all()).singleWhere((PantryItem it) => it.id == 'p2');
    expect(out.level, PantryLevel.out);
    expect(out.usesSinceRestock, 2); // only FULL resets the count
  });

  test('addRecipeOnceSkipsASourceAlreadyOnTheList', () async {
    const Recipe soup = Recipe('r1', 'Soup', ingredients: <Ingredient>[Ingredient('2 eggs', name: 'eggs', amount: Amount(2.0))]);
    expect(await c.grocery.addRecipeOnce(soup, 1.0, 'plan:a'), isTrue);
    expect(await c.grocery.addRecipeOnce(soup, 1.0, 'plan:a'), isFalse);
    expect((await c.grocery.all()).single.amount!.min, closeTo(2.0, 1e-9)); // not doubled
    // Still counts as added once it is checked off.
    await c.grocery.setChecked((await c.grocery.all()).single.id, true);
    expect(await c.grocery.addRecipeOnce(soup, 1.0, 'plan:a'), isFalse);
    // A different source, or force, adds again.
    expect(await c.grocery.addRecipeOnce(soup, 1.0, 'plan:b'), isTrue);
    expect(await c.grocery.addRecipeOnce(soup, 1.0, 'plan:a', force: true), isTrue);
  });

  test('groceryRemoveAndSetManual', () async {
    await c.grocery.addItems(const <GroceryItem>[GroceryItem('g1', 'salt', 'Salt'), GroceryItem('g2', 'milk', 'Milk')]);
    await c.grocery.setManual('g1');
    expect((await c.grocery.all()).singleWhere((GroceryItem it) => it.id == 'g1').manual, isTrue);
    await c.grocery.remove('g2');
    expect((await c.grocery.all()).map((GroceryItem it) => it.id).toList(), <String>['g1']);
  });

  test('planRangeAndCopyWeek', () async {
    await c.plan.upsert(const PlanEntry('', 100, PlanKind.note, 'Pizza night'));
    await c.plan.copyWeek(98, 105);
    final List<PlanEntry> next = await c.plan.range(105, 111);
    expect(next.length, 1);
    expect(next.single.epochDay, 107);
    expect((await c.plan.range(98, 104)).singleOrNull, isNotNull);
  });

  /// 0.2.12 fill my week: only empty slots, never a recipe twice in the week; undo leaves changed meals alone.
  test('addWhereFree_andUndo', () async {
    PlanEntry e(String id, int day, String recipe) =>
        PlanEntry(id, day, PlanKind.recipe, recipe, recipeId: recipe, course: MealSlot.dinner);
    await c.plan.upsert(e('mine', 100, 'soup'));
    final List<PlanEntry> saved = await c.plan.addWhereFree(
        <PlanEntry>[e('a', 100, 'stew'), e('b', 101, 'soup'), e('c', 102, 'pie'), e('d', 103, 'pie'), e('e', 104, 'rice')], 100);
    expect(saved.map((PlanEntry it) => it.id).toList(), <String>['c', 'e']);
    expect((await c.plan.range(100, 100)).single.recipeId, 'soup');
    await c.plan.upsert(saved[1].copyWith(makesExtra: true));
    expect(await c.plan.removeIfUnchanged(saved), 1);
    expect((await c.plan.range(0, 200)).map((PlanEntry it) => it.id).toSet(), <String>{'mine', 'e'});
  });

  test('lastCookedIsTheLatestLog', () async {
    final Recipe r = await c.recipes.save(recipe('Eggs'));
    await c.recipes.logCook(CookLog('', r.id, 5));
    await c.recipes.logCook(CookLog('', r.id, 9));
    expect(await c.recipes.lastCooked(), <String, int>{r.id: 9});
  });
}
