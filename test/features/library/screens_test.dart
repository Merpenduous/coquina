// Twins of the Kotlin ScreensTest (app/src/test/.../ScreensTest.kt). 5a: library_showsSampleRecipes, library_dark,
// library_addSheetOffersFiveWays. 5b: detail_scalesAndShowsStartCooking, detail_dark, detail_simplifyKeepsOriginal,
// cooking_showsStepOne, importFromSharedLink_throughCheck_toSaved, importTwice_warnsDuplicate,
// writeOwn_pasteAll_splitsAndSaves. 5c: plan_showsWeek. 5d: starter_thenPantry, pantry_withItems, grocery_mergesRecipes,
// grocery_empty, groups_placeholder. Like Kotlin's Roborazzi shots, each also records a phone-sized PNG,
// here as a golden under test/goldens/ (generated on Windows only; compare by eye with Outputs/screenshots).
import 'package:coquina/design/components.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/features/add/drafts.dart';
import 'package:coquina/features/plan/plan_controller.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/importer/recipe_importer.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<CloudServices> show(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    String start = Routes.library,
    Future<void> Function(CloudServices c)? before,
    List<Override> overrides = const <Override>[],
  }) async {
    phone(tester);
    final CloudServices cloud = await testCloud(tester, seed: true);
    if (before != null) await tester.runAsync(() => before(cloud));
    await pumpApp(tester, cloud, brightness: brightness, start: start, overrides: overrides);
    return cloud;
  }

  Future<void> waitFor(WidgetTester tester, String text, {bool substring = false}) =>
      waitForText(tester, text, substring: substring, ignoreCase: true);

  testScreen('library_showsSampleRecipes', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Roasted Tomato Basil Soup');
    expect(textOnScreen('Weekend Shakshuka'), findsOneWidget);
    await shot(tester, '01-library-light');
  });

  testScreen('library_dark', (WidgetTester tester) async {
    await show(tester, brightness: Brightness.dark);
    await waitForText(tester, 'Roasted Tomato Basil Soup');
    await shot(tester, '01-library-dark');
  });

  testScreen('library_addSheetOffersFiveWays', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Roasted Tomato Basil Soup');
    await tester.tap(find.bySemanticsLabel('Add a recipe'));
    await waitForText(tester, 'Write my own');
    expect(textOnScreen('Import from a recipe site'), findsOneWidget);
    await tester.pumpAndSettle();
    await shot(tester, '02-add-sheet');
  });

  testScreen('a sample photo draws, not its letter tile', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Roasted Tomato Basil Soup');
    await decodeImages(tester);
    expect(find.bySemanticsLabel('Roasted Tomato Basil Soup, no photo'), findsNothing);
    expect(find.byType(LetterTile), findsNothing);
  });

  testScreen('detail_scalesAndShowsStartCooking', (WidgetTester tester) async {
    await show(tester, start: Routes.detail('sample-tomato-soup'));
    await waitFor(tester, 'Roasted Tomato Basil Soup');
    expect(textOnScreen('Start cooking'), findsOneWidget);
    // 3 lb tomatoes at 4 servings.
    await waitFor(tester, '3 lb ripe tomatoes', substring: true);
    await shot(tester, '04-detail-light');
  });

  testScreen('detail_dark', (WidgetTester tester) async {
    await show(tester, start: Routes.detail('sample-tomato-soup'), brightness: Brightness.dark);
    await waitFor(tester, 'Roasted Tomato Basil Soup');
    await shot(tester, '04-detail-dark');
  });

  testScreen('detail_simplifyKeepsOriginal', (WidgetTester tester) async {
    final CloudServices c = await show(tester, start: Routes.detail('sample-banana-bread'));
    await waitFor(tester, 'Brown Butter Banana Bread');
    await tester.scrollUntilVisible(find.text('Simplify and standardize'), 200,
        scrollable: find.byType(Scrollable).first);
    // Todd's change (1.0.22): scrolled to the very top, the card would sit under the compact bar; bring it clear.
    await tester.drag(find.byKey(const ValueKey<String>('detail-list')), const Offset(0, 160));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simplify and standardize'));
    await waitFor(tester, 'down from 7', substring: true);
    await tester.pumpAndSettle();
    await shot(tester, '05-detail-simplified');
    final Recipe stored = (await tester.runAsync<Recipe?>(() => c.data.recipes.get('sample-banana-bread')))!;
    expect(stored.steps.length, 7);
    expect(stored.simplifiedSteps!.length < 7, isTrue);
  });

  testScreen('cooking_showsStepOne', (WidgetTester tester) async {
    await show(tester, start: Routes.cooking('sample-tomato-soup', servings: 6));
    await waitFor(tester, 'Step 1 of 5', substring: true);
    await shot(tester, '06-cooking');
  });

  testScreen('importFromSharedLink_throughCheck_toSaved', (WidgetTester tester) async {
    final CloudServices c = await show(tester, start: Routes.importLink('https://example.test/oatmeal-cookies'));
    await waitFor(tester, 'Save to My box');
    expect(shown('Sunday Supper Notes', substring: true), isTrue);
    await tester.pumpAndSettle();
    await shot(tester, '03-check-recipe');
    await tester.tap(find.text('Save to My box'));
    await waitFor(tester, 'Start cooking');
    final List<Recipe> all = (await tester.runAsync(() => c.data.recipes.all()))!;
    final Recipe? saved = all.where((Recipe it) => it.title == 'Oatmeal Chocolate Chip Cookies').firstOrNull;
    expect(saved, isNotNull, reason: 'imported recipe saved');
    expect(saved!.sourceUrl, 'https://example.test/oatmeal-cookies');
    expect(saved.ingredients.length, 10);
  });

  testScreen('importTwice_warnsDuplicate', (WidgetTester tester) async {
    await show(
      tester,
      start: Routes.importLink('https://example.test/oatmeal-cookies'),
      before: (CloudServices c) async {
        final ImportResultSuccess r =
            await const FakeImporter().import('https://example.test/oatmeal-cookies') as ImportResultSuccess;
        await c.data.recipes.save(draftToRecipe(r.parsed.draft));
      },
    );
    await waitFor(tester, 'already saved', substring: true);
  });

  testScreen('writeOwn_pasteAll_splitsAndSaves', (WidgetTester tester) async {
    final CloudServices c = await show(tester, start: Routes.writeOwn);
    await waitFor(tester, 'Split it up');
    await tester.enterText(find.byType(EditableText).first, '''
Garlic Butter Noodles
Serves 2
Ingredients
8 oz spaghetti
3 tbsp butter
4 cloves garlic, minced
Salt, to taste
Directions
Boil the spaghetti for 9 minutes, then drain.
Melt the butter, add the garlic and cook for 1 minute.
Toss the noodles in the garlic butter and season with salt.''');
    await tester.pump();
    await tester.tap(find.text('Split it up'));
    await waitFor(tester, 'Save to My box');
    await tester.tap(find.text('Save to My box'));
    await waitFor(tester, 'Start cooking');
    final Recipe saved = (await tester.runAsync(() => c.data.recipes.all()))!
        .firstWhere((Recipe it) => it.title == 'Garlic Butter Noodles');
    expect(saved.ingredients.length, 4);
    expect(saved.steps.length, 3);
    expect(saved.servings, 2);
  });

  testScreen('plan_showsWeek', (WidgetTester tester) async {
    // Kotlin's shot was taken on Tuesday 24 November 2026; the clock is pinned there so the golden keeps its dates.
    final LocalDate monday = startOfWeek(LocalDate.of(2026, 11, 24));
    await show(
      tester,
      start: Routes.plan,
      overrides: <Override>[clockProvider.overrideWithValue(() => DateTime(2026, 11, 24, 12))],
      before: (CloudServices c) => c.data.plan.upsertAll(<PlanEntry>[
        PlanEntry('', monday.toEpochDay(), PlanKind.recipe, 'Roasted Tomato Basil Soup',
            recipeId: 'sample-tomato-soup', makesExtra: true),
        PlanEntry('', monday.toEpochDay() + 1, PlanKind.leftovers, 'Leftover soup + grilled cheese',
            recipeId: 'sample-tomato-soup'),
        PlanEntry('', monday.toEpochDay() + 3, PlanKind.recipe, 'Weekend Shakshuka', recipeId: 'sample-shakshuka'),
      ]),
    );
    await waitFor(tester, 'Weekend Shakshuka');
    await shot(tester, '07-plan');
  });

  testScreen('starter_thenPantry', (WidgetTester tester) async {
    final CloudServices c = await show(tester, start: Routes.starter);
    await waitFor(tester, 'Basil');
    await shot(tester, '08-starter');
    await tester.tap(textOnScreen('Next: pantry staples', substring: true));
    await waitFor(tester, 'Next: fridge', substring: true);
    await tester.tap(textOnScreen('Next: fridge', substring: true));
    await waitFor(tester, 'to my pantry', substring: true);
    await tester.tap(textOnScreen('to my pantry', substring: true));
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).isNotEmpty, what: 'pantry saved');
    expect((await tester.runAsync(() => c.data.pantry.all()))!.any((PantryItem it) => it.name == 'Basil'), isTrue);
  });

  testScreen('pantry_withItems', (WidgetTester tester) async {
    await show(
      tester,
      start: Routes.pantry,
      before: (CloudServices c) => c.data.pantry.upsert(SpiceStarter.toPantryItems(
        <String>['Basil', 'Cumin', 'Kosher salt', 'Black pepper', 'All-purpose flour', 'Eggs', 'Heavy cream', 'Olive oil'],
        1,
      )),
    );
    // Todd's barcode pantry item: sections start folded (the default look), then open.
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('pantry-section-spices')).evaluate().isNotEmpty,
        what: 'folded sections');
    await shot(tester, '09-pantry');
    await openPantrySections(tester);
    await waitFor(tester, 'Cumin');
    await shot(tester, '09b-pantry-open');
  });

  testScreen('grocery_mergesRecipes', (WidgetTester tester) async {
    final CloudServices c = await show(
      tester,
      start: Routes.grocery,
      before: (CloudServices c) async {
        await c.data.grocery.addRecipe((await c.data.recipes.get('sample-tomato-soup'))!);
        await c.data.grocery.addRecipe((await c.data.recipes.get('sample-shakshuka'))!);
      },
    );
    await waitFor(tester, 'Garlic', substring: true);
    await shot(tester, '10-grocery');
    // Garlic appears in both recipes but is one merged line (6 + 3 cloves).
    expect((await tester.runAsync(() => c.data.grocery.all()))!.where((GroceryItem it) => it.key.contains('garlic')).length, 1);
  });

  testScreen('grocery_empty', (WidgetTester tester) async {
    await show(tester, start: Routes.grocery);
    await waitFor(tester, 'Your list is empty');
    await shot(tester, '11-grocery-empty');
  });

  testScreen('groups_placeholder', (WidgetTester tester) async {
    await show(tester, start: Routes.groups);
    // M2-groups: real groups replace the stub boxes; signed out here.
    await waitFor(tester, 'Groups need you to sign in', substring: true);
    await shot(tester, '12-groups');
  });
}
