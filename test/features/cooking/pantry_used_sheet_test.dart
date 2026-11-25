// Twin of the Kotlin PantryUsedSheetTest (app/src/test/.../PantryUsedSheetTest.kt): 0.2.4, "I made this" empties the
// spice rack a bit, shows what it used, offers Undo and "Add to grocery list".
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/cooking/cooking_controller.dart';
import 'package:coquina/features/cooking/cooking_screen.dart';
import 'package:coquina/features/cooking/made_it.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

PantryItem spice(String id, String name, double fraction, [PantryCategory category = PantryCategory.spices]) =>
    PantryItem(id, name, category: category).withFraction(fraction);

void main() {
  setUpAll(loadAppFonts);

  bool shownI(String text) => shown(text, substring: true, ignoreCase: true);

  Future<void> click(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pump();
  }

  testScreen('sheetListsWhatWasUsed_undoAndAddToListCallBack', (WidgetTester tester) async {
    phone(tester);
    final PantryItem cumin = spice('c', 'Cumin', 1.0);
    final PantryItem paprika = spice('p', 'Paprika', 0.05);
    final PantryItem oregano = spice('o', 'Oregano', 0.8, PantryCategory.herbs);
    final PantryUseReport report = PantryUseReport(<PantryUse>[
      PantryUse(cumin, cumin.withFraction(0.92)),
      PantryUse(paprika, paprika.withFraction(0.0)),
      PantryUse(oregano, oregano.withFraction(0.76)),
      PantryUse(
        PantryItem('f', 'Flour', category: PantryCategory.baking),
        PantryItem('f', 'Flour', category: PantryCategory.baking, usesSinceRestock: 1),
      ),
    ]);
    int undo = 0;
    final List<String> added = <String>[];
    int done = 0;
    final CloudServices c = await testCloud(tester);
    await pumpScreen(
      tester,
      c,
      Material(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Align(
            alignment: Alignment.topCenter,
            child: RepaintBoundary(
              key: const ValueKey<String>('sheet-shot'),
              child: PantryUsedContent(
              report: report,
              onUndo: () => undo++,
              onAddToList: (PantryItem it) => added.add(it.name),
              onDone: () => done++,
              ),
            ),
          ),
        ),
      ),
    );
    await waitUntil(tester, () => shownI('Used from your pantry: cumin, paprika, oregano'), what: 'sheet');
    expect(shownI('flour'), isFalse); // manual-gauge items are counted, not listed
    expect(shownI('Out of paprika'), isTrue);
    // Kotlin captured the sheet node only (onNodeWithTag("pantryUsedSheet")); a node golden here comes out at 1x, so
    // this records the screen at 3x with the sheet at its top.
    await shot(tester, '24a-pantry-used-sheet');
    await click(tester, 'Add to grocery list');
    await click(tester, 'Undo');
    await click(tester, 'Done');
    expect(added, <String>['Paprika']);
    expect(undo, 1);
    expect(done, 1);
  });

  testScreen('iMadeThis_drawsDownScaledByServings_thenUndoAndAddToList', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.save(Recipe(
        'r-chili',
        'Chili',
        servings: 2,
        ingredients: <String>['1 tsp ground cumin', '1 tbsp smoked paprika', '1 tsp dried oregano', '1 lb beef']
            .map(IngredientParser.parse)
            .toList(),
        steps: const <Step>[Step('Cook it all.')],
      ));
      await c.data.pantry.upsert(<PantryItem>[
        spice('c', 'Cumin', 1.0),
        spice('p', 'Paprika', 0.3),
        spice('o', 'Oregano', 1.0, PantryCategory.herbs),
      ]);
    });
    Future<Map<String, double>> fractions() async =>
        <String, double>{for (final PantryItem it in await c.data.pantry.all()) it.id: it.fraction};
    final Map<String, double> before = (await tester.runAsync(fractions))!;
    int closed = 0;
    await pumpScreen(tester, c, CookingScreen(recipeId: 'r-chili', servings: 4, onClose: () => closed++));
    await waitUntil(tester, () => shownI('I made this'), what: 'step');
    await click(tester, 'I made this');
    await waitUntil(tester, () => shownI('You made it!'), what: 'made-it page');
    await click(tester, 'Save');

    await waitUntil(tester, () => shownI('Used from your pantry: cumin, paprika, oregano'), what: 'sheet');
    final Map<String, double> after = (await tester.runAsync(fractions))!;
    expect(after['c'], closeTo(0.84, 1e-9)); // 2x servings: 2 tsp x 0.08
    expect(after['p'], closeTo(0.0, 1e-9)); // 6 tsp = 0.48 -> capped 0.34, from 0.3 -> 0
    expect(after['o'], closeTo(0.84, 1e-9));
    expect(closed, 0); // the sheet holds the screen open
    await waitUntil(tester, () => shownI('Out of paprika'), what: 'out row');

    await click(tester, 'Add to grocery list');
    await waitUntilAsync(
      tester,
      () async => (await c.data.grocery.all()).any((GroceryItem it) => it.name == 'Paprika' && it.manual),
      what: 'paprika on the list',
    );
    await click(tester, 'Undo');
    await waitUntilAsync(tester, () async {
      final Map<String, double> now = await fractions();
      return now.length == before.length && before.entries.every((MapEntry<String, double> e) => now[e.key] == e.value);
    }, what: 'undo');
    await waitUntil(tester, () => shownI('Put back in your pantry'), what: 'undone line');
    await click(tester, 'Done');
    await waitUntil(tester, () => closed == 1, what: 'closed');
  });

  testScreen('nothingInThePantryMatched_noSheet_screenCloses', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.save(Recipe(
        'r-toast',
        'Toast',
        ingredients: <Ingredient>[IngredientParser.parse('2 slices bread')],
        steps: const <Step>[Step('Toast it.')],
      ));
      await c.data.pantry.upsert(<PantryItem>[spice('c', 'Cumin', 1.0)]);
    });
    int closed = 0;
    await pumpScreen(tester, c, CookingScreen(recipeId: 'r-toast', servings: 0, onClose: () => closed++));
    await waitUntil(tester, () => shownI('I made this'), what: 'step');
    await click(tester, 'I made this');
    await waitUntil(tester, () => shownI('You made it!'), what: 'made-it page');
    await click(tester, 'Save');
    await waitUntil(tester, () => closed == 1, what: 'closed');
    expect(shownI('Used from your pantry'), isFalse);
    expect((await tester.runAsync(() => c.data.pantry.all()))!.single.fraction, closeTo(1.0, 1e-9));
  });

}
