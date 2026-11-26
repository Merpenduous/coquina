// Todd's change (1.0.4): "Show the recipes you can make with what's in the pantry".
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/pantry/can_make_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

Recipe _r(String id, String title, List<String> lines) =>
    Recipe(id, title, ingredients: lines.map(IngredientParser.parse).toList());

Future<CloudServices> _box(WidgetTester tester) async {
  phone(tester);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() async {
    await c.data.recipes.saveAll(<Recipe>[
      _r('pancakes', 'Pancakes', <String>['1 cup flour', '2 eggs', '1 cup milk']),
      _r('crepes', 'Crepes', <String>['1 cup flour', '2 eggs', '1 cup milk', '2 tbsp butter']),
      _r('stew', 'Beef Stew', <String>['1 lb beef', '2 carrots', '1 onion', '2 potatoes']),
    ]);
    await c.data.pantry.upsert(<PantryItem>[
      PantryItem('p1', 'Flour'),
      PantryItem('p2', 'Eggs'),
      PantryItem('p3', 'Milk', level: PantryLevel.low),
    ]);
  });
  return c;
}

void main() {
  test('the missing line reads naturally', () {
    expect(missingLine(<String>['Butter']), 'Need butter');
    expect(missingLine(<String>['Cumin', 'Lime']), 'Need cumin and lime');
    expect(missingLine(<String>['a', 'b', 'c']), 'Need a, b and c');
  });

  testScreen('the pantry card opens the list: ready first, then one or two short, saying what', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c, start: Routes.pantry);
    await waitForText(tester, 'You can make 1 recipe', substring: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('See them'));
    await waitForText(tester, 'Ready to cook · 1', ignoreCase: true);
    expect(shown('Pancakes'), isTrue);
    expect(shown('Running low on milk'), isTrue);
    await waitForText(tester, 'One or two things short · 1', ignoreCase: true);
    expect(shown('Crepes'), isTrue);
    expect(shown('Need butter'), isTrue);
    expect(shown('Beef Stew'), isFalse); // four things short
  });

  testScreen('Add to list puts what is missing on the grocery list', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c, start: Routes.canMake);
    await waitForText(tester, 'Need butter');
    await tester.tap(find.bySemanticsLabel('Add what Crepes needs to the list'));
    await waitForText(tester, 'Added butter to your list');
    final List<GroceryItem> list = (await tester.runAsync(() => c.data.grocery.all()))!;
    expect(list.map((GroceryItem it) => it.name), <String>['butter']);
  });

  testScreen('tapping a recipe opens it', (WidgetTester tester) async {
    final CloudServices c = await _box(tester);
    await pumpApp(tester, c, start: Routes.canMake);
    await waitForText(tester, 'Pancakes');
    await tester.tap(find.text('Pancakes'));
    await waitForText(tester, 'Start cooking');
  });

  testScreen('with nothing fully covered the pantry still offers the list', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.saveAll(<Recipe>[_r('crepes', 'Crepes', <String>['1 cup flour', '2 tbsp butter'])]);
      await c.data.pantry.upsert(<PantryItem>[PantryItem('p1', 'Flour')]);
    });
    await pumpApp(tester, c, start: Routes.pantry);
    await waitForText(tester, 'What can I make?', substring: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('See'));
    await waitForText(tester, 'One or two things short · 1', ignoreCase: true);
  });

  testScreen('an empty pantry says what to do', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.canMake);
    await waitForText(tester, 'Add what', substring: true);
  });
}
