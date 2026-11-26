// Todd's change (1.0.6): long-press a recipe in the box to add it to the shopping list or to a day.
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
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

  testScreen('Add to a day: date then meal, saved on the plan', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c);
    await _hold(tester);
    await tester.tap(find.text('Add to a day'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Dinner')));
    await waitForText(tester, 'Added to dinner on today');
    final List<PlanEntry> plan = (await tester.runAsync(() => c.data.plan.range(-1 << 40, 1 << 40)))!;
    expect(plan.single.recipeId, 'pancakes');
    expect(plan.single.course, MealSlot.dinner);
  });
}
