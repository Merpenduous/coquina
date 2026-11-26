// Todd's change (1.0.6): long-press a recipe in the box to add it to the shopping list or to a day.
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

final Recipe _r = Recipe('pancakes', 'Pancakes',
    ingredients: <String>['1 cup flour', '2 eggs', '1 cup milk'].map(IngredientParser.parse).toList());

Future<CloudServices> _box(WidgetTester tester) async {
  phone(tester);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() async {
    await c.data.recipes.save(_r);
    await c.data.pantry.upsert(<PantryItem>[PantryItem('p1', 'Flour')]);
  });
  return c;
}

Future<void> _hold(WidgetTester tester) async {
  await waitForText(tester, 'Pancakes');
  await tester.longPress(find.text('Pancakes'));
  await tester.pumpAndSettle();
}

void main() {
  testScreen('Add to shopping list: pantry items start unticked, then Undo puts the list back', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c);
    await _hold(tester);
    await tester.tap(find.text('Add to shopping list'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'you have these at home', substring: true);
    await waitForText(tester, 'Add 2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2'));
    await waitForText(tester, 'Added 2 items to your list');
    final List<GroceryItem> list = (await tester.runAsync(() => c.data.grocery.all()))!;
    expect(list.map((GroceryItem g) => g.name.toLowerCase()).toSet(), <String>{'eggs', 'milk'});
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).isEmpty, what: 'undone');
  });

  // Todd's change (1.0.16): the date picker and "Which meal?" became one sheet (plan/meal_day_picker.dart; more in
  // test/features/plan/meal_day_picker_test.dart).
  Future<void> openDaySheet(WidgetTester tester) async {
    await tester.tap(find.text('Add to a day'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Add Pancakes to');
    await waitUntil(tester, () => find.text('Nothing planned yet.').evaluate().isNotEmpty, what: 'plan read');
    await tester.pumpAndSettle();
  }

  testScreen('Add to a day: day and meal in one sheet, saved on the plan', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c);
    await _hold(tester);
    await openDaySheet(tester);
    await tester.tap(find.text('Add to today'));
    await waitForText(tester, 'Added to dinner on today');
    final List<PlanEntry> plan = (await tester.runAsync(() => c.data.plan.range(-1 << 40, 1 << 40)))!;
    expect(plan.single.recipeId, 'pancakes');
    expect(plan.single.course, MealSlot.dinner);
  });

  // Todd's change (1.0.16): "After long press add to day, add to grocery list as an option".
  testScreen('Add to a day, then "Add ingredients to grocery list": the same untick sheet, and the items go on',
      (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c);
    await _hold(tester);
    await openDaySheet(tester);
    await tester.tap(find.text('Add to today'));
    await waitForText(tester, 'Added to dinner on today');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add ingredients to grocery list'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'you have these at home', substring: true);
    await waitForText(tester, 'Add 2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2'));
    await waitForText(tester, 'Added 2 items to your list');
    final List<GroceryItem> list = (await tester.runAsync(() => c.data.grocery.all()))!;
    expect(list.map((GroceryItem g) => g.name.toLowerCase()).toSet(), <String>{'eggs', 'milk'});
    expect((await tester.runAsync(() => c.data.plan.range(-1 << 40, 1 << 40)))!.single.recipeId, 'pancakes');
  });

  testScreen('Also add to grocery list (remembered) opens the untick sheet straight after', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    expect(await tester.runAsync(() => c.data.settings.addToDayAlsoList.first), isFalse);
    await pumpApp(tester, c);
    await _hold(tester);
    await openDaySheet(tester);
    await tester.tap(find.text('Also add to grocery list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'you have these at home', substring: true);
    await waitForText(tester, 'Add 2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2'));
    await waitForText(tester, 'Added 2 items to your list');
    expect((await tester.runAsync(() => c.data.plan.range(-1 << 40, 1 << 40)))!.single.recipeId, 'pancakes');
    await waitUntilAsync(tester, () => c.data.settings.addToDayAlsoList.first, what: 'remembered');
  });
}
