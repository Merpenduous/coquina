// Twins of the Library / shell tests in the Kotlin FablePassTest (app/src/test/.../FablePassTest.kt):
// library_hasNoDeadBell_andTheAddSheetOffersRecipeKeeper, with the tab switch of inviteWhileSignedOut_... checked
// by an extra test (the twin itself runs since 5d, below).
// 5b: timerWithNotificationsRefused_ringsInApp, checkScreen_closingAnUnsavedRecipeAsksFirst,
// editRecipe_unchangedClosesWithoutAsking, editRecipe_savesUnderTheSameId_keepsFavourite_andTagsCanBeAdded, plus
// tests for 5b's Fable-pass fixes (edit can change / remove the photo; shared text with no link opens Write my own;
// Import reads the clipboard only on a tap) and must-do 6 (the "Add again" snackbar action in inversePrimary).
// 5d: the pantry gauge, spice rack, invite, grocery and Shop the list tests (inviteWhileSignedOut_... now runs), plus
// tests for the pantry's Fable-pass fixes (rename / re-categorise, the duplicate warning) and Undo on remove.
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/design/components.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/recipe_photos.dart';
import 'package:coquina/features/add/check_screen.dart';
import 'package:coquina/features/add/drafts.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/pantry/pantry_controller.dart';
import 'package:coquina/features/pantry/pantry_screen.dart';
import 'package:coquina/features/pantry/starter_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  // 5d: real fonts, so the pantry's "Add to grocery list" snackbar measures as on a phone (Ahem's square glyphs made
  // its action row overflow).
  setUpAll(loadAppFonts);

  testScreen('library_hasNoDeadBell_andTheAddSheetOffersRecipeKeeper', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitForDescription(tester, 'Add a recipe');
    expect(described('Notifications'), isFalse);
    await tester.tap(find.bySemanticsLabel('Add a recipe'));
    // Todd's change (1.0.5): one import for every app (Kotlin: "Import from Recipe Keeper (.zip)").
    await waitForText(tester, 'Import from another app', substring: true);
  });

  testScreen('an invite switches to Groups once, and other tabs still work', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    expect(c.groups.offerJoinLink('coquina://join/ABCD2345'), isTrue);
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'GROUPS');
    await tester.tap(find.text('Recipes'));
    await waitForText(tester, 'RECIPES');
    await tester.pump(const Duration(milliseconds: 100));
    expect(shown('GROUPS'), isFalse, reason: 'the same code does not switch twice');
    await tester.tap(find.text('Groups'));
    await waitForText(tester, 'GROUPS');
  });

  // ------------------------------------------------------------------------------------------- 5b

  test('timerWithNotificationsRefused_ringsInApp', () {
    // Kotlin: Robolectric starts with POST_NOTIFICATIONS not granted.
    final RecordingTimerAlarms alarms = RecordingTimerAlarms(notificationsAllowed: false);
    final TimerManager timers = testTimers(alarms: alarms);
    expect(timers.canNotify(), isFalse);
    final CountingRinger ringer = timers.ringer as CountingRinger;
    final int before = ringer.rings;
    final TimerStart start = timers.start('Simmer', 1);
    timers.onAlarm(start.timer.id, 'Simmer');
    expect(ringer.rings, before + 1);
    timers.cancelAll();
  });

  testScreen('checkScreen_closingAnUnsavedRecipeAsksFirst', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final String key = DraftStore.put(PendingRecipe(
      Recipe('', "Grandma's stew", ingredients: <Ingredient>[IngredientParser.parse('1 onion')]),
      DraftOrigin.written,
    ));
    int closed = 0;
    await pumpScreen(
      tester,
      c,
      CheckScreen(draftKey: key, onClose: () => closed++, onSaved: (_) {}, onOpenExisting: (_) {}),
    );
    await waitForText(tester, 'CHECK THE RECIPE');
    await tester.tap(find.bySemanticsLabel('Close'));
    await waitForText(tester, 'Discard this recipe?');
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(closed, 0);
    expect(DraftStore.get(key), isNotNull, reason: 'the draft is still there');
    await tester.binding.handlePopRoute();
    await waitForText(tester, 'Discard this recipe?');
    await tester.tap(find.text('Discard'));
    await waitUntil(tester, () => closed == 1, what: 'closed');
  });

  Future<Recipe> saveSoup(WidgetTester tester, CloudServices c) async =>
      (await tester.runAsync(() => c.data.recipes.save(Recipe(
            '',
            'Tomato soup',
            favorite: true,
            rating: 4,
            ingredients: <Ingredient>[IngredientParser.parse('2 cups tomatoes')],
            steps: const <Step>[Step('Simmer 20 minutes.')],
            tags: const <String>['Soup'],
          ))))!;

  testScreen('editRecipe_unchangedClosesWithoutAsking', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final Recipe saved = await saveSoup(tester, c);
    final String key = DraftStore.put(PendingRecipe(saved, DraftOrigin.written, editingId: saved.id));
    int closed = 0;
    await pumpScreen(
      tester,
      c,
      CheckScreen(draftKey: key, onClose: () => closed++, onSaved: (_) {}, onOpenExisting: (_) {}),
    );
    await waitForText(tester, 'EDIT THE RECIPE');
    // Unchanged edit closes without asking.
    await tester.tap(find.bySemanticsLabel('Close'));
    await waitUntil(tester, () => closed == 1, what: 'closed');
    expect(shown('Discard your changes?', substring: true, ignoreCase: true), isFalse);
  });

  testScreen('editRecipe_savesUnderTheSameId_keepsFavourite_andTagsCanBeAdded', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final Recipe saved = await saveSoup(tester, c);
    final String key = DraftStore.put(PendingRecipe(saved, DraftOrigin.written, editingId: saved.id));
    String? savedId;
    await pumpScreen(
      tester,
      c,
      CheckScreen(draftKey: key, onClose: () {}, onSaved: (String id) => savedId = id, onOpenExisting: (_) {}),
    );
    await waitForText(tester, 'EDIT THE RECIPE');
    final Finder tagField = find.widgetWithText(TextField, 'Add a tag');
    await tester.ensureVisible(tagField);
    await tester.pumpAndSettle();
    await tester.enterText(tagField, 'Weeknight');
    await tester.pump();
    // The field scrolls itself into view while typing; the scroll view ignores taps until that settles.
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    // Kotlin waited for the text "Weeknight"; here the typed text is also on screen until Add clears the field, so
    // wait for the chip itself.
    await waitUntil(tester, () => find.widgetWithText(TagChip, 'Weeknight').evaluate().isNotEmpty, what: 'tag chip');
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await waitUntil(tester, () => savedId != null, what: 'saved');
    expect(savedId, saved.id);
    final List<Recipe> after = (await tester.runAsync(() => c.data.recipes.all()))!;
    expect(after.length, 1, reason: 'edited in place, not duplicated');
    final Recipe r = after.single;
    expect(r.favorite, isTrue);
    expect(r.rating, 4);
    expect(r.createdAt, saved.createdAt);
    expect(r.tags, <String>['Soup', 'Weeknight']);
  });

  testScreen('Fable-pass fix: editing a recipe can change its photo, then remove it', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('coquina-edit-photo')))!;
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // best effort
      }
    });
    final File picked = writeTestPhoto(dir, 'picked.jpg');
    final FakePlatformActions platform = FakePlatformActions(photo: picked.path);
    final CloudServices c = await testCloud(tester);
    final Recipe saved = await saveSoup(tester, c);
    String key = DraftStore.put(PendingRecipe(saved, DraftOrigin.written, editingId: saved.id));
    int saves = 0;
    Future<void> open() => pumpScreen(
          tester,
          c,
          CheckScreen(draftKey: key, onClose: () {}, onSaved: (_) => saves++, onOpenExisting: (_) {}),
          platform: platform,
          filesDir: dir,
        );
    await open();
    await waitForText(tester, 'EDIT THE RECIPE');
    await tester.tap(find.text('Add a photo'));
    await waitForText(tester, 'Change photo');
    expect(shown('Remove photo'), isTrue);
    await tester.tap(find.text('Save changes'));
    await waitUntil(tester, () => saves == 1, what: 'saved');
    Recipe r = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(saved.id)))!;
    expect(r.photo, isNotNull);
    expect(RecipePhotos.usable(r.photo), isNotNull, reason: 'copied into recipe-photos and readable');
    expect(RecipePhotos.fileOf(r.photo)!.path.contains('recipe-photos'), isTrue);

    key = DraftStore.put(PendingRecipe(r, DraftOrigin.written, editingId: r.id));
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    await waitForText(tester, 'Remove photo');
    await tester.tap(find.text('Remove photo'));
    await waitForText(tester, 'Add a photo');
    await tester.tap(find.text('Save changes'));
    await waitUntil(tester, () => saves == 2, what: 'saved again');
    r = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(saved.id)))!;
    expect(r.photo, isNull);
    expect(r.photoRef, isNull);
    expect(r.favorite, isTrue, reason: 'everything else kept');
  });

  testScreen('Fable-pass fix: shared text with no link opens Write my own with the text', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitForDescription(tester, 'Add a recipe');
    PendingShare share() => ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider);
    share().receiveText('Grandma soup\n2 carrots\nBoil it.');
    await waitForText(tester, 'WRITE MY OWN');
    expect(share().text, isNull);
    expect(shown('Grandma soup\n2 carrots\nBoil it.'), isTrue, reason: 'pasted into Paste it all');
    // A link in shared text still goes to the importer.
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpApp(tester, c, start: Routes.library);
    await waitForDescription(tester, 'Add a recipe');
    share().receiveText('Look at this https://example.test/oatmeal-cookies yum');
    await waitForText(tester, 'Save to My box');
  });

  testScreen('Fable-pass fix: Import reads the clipboard only when Paste is tapped', (WidgetTester tester) async {
    phone(tester);
    final FakePlatformActions platform = FakePlatformActions(clipboard: 'see https://example.test/oatmeal-cookies');
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c, start: Routes.importLink(), platform: platform);
    await waitForText(tester, 'IMPORT A RECIPE');
    await tester.pump(const Duration(milliseconds: 200));
    expect(platform.clipboardReads, 0, reason: 'no read on open (Kotlin read it every time)');
    await tester.tap(find.text('Paste a copied link'));
    await waitForText(tester, 'Save to My box');
    expect(platform.clipboardReads, 1);
  });

  testScreen('must-do 6: the "Add again" snackbar action draws in inversePrimary', (WidgetTester tester) async {
    phone(tester, height: 2000);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.detail('sample-tomato-soup'));
    await waitForText(tester, 'Add to shopping list');
    await tester.ensureVisible(find.text('Add to shopping list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to shopping list'));
    await waitForText(tester, 'to your list', substring: true);
    await tester.tap(find.text('Add to shopping list'));
    await waitForText(tester, 'Already on your list. Add again?');
    await tester.pumpAndSettle();
    final SnackBarAction action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    final BuildContext ctx = tester.element(find.byType(SnackBarAction));
    expect(action.label, 'Add again');
    expect(action.textColor, Theme.of(ctx).colorScheme.inversePrimary);
  });

  // ------------------------------------------------------------------------------------------- 5d: A. pantry gauge

  Future<void> tapText(WidgetTester tester, String text) async {
    final Finder f = textOnScreen(text).first;
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
  }

  Future<void> tapLabel(WidgetTester tester, String label) async {
    final Finder f = find.bySemanticsLabel(label).first;
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
  }

  testScreen('pantryGauge_startsFull_eachTapEmptiesABar_outOffersTheList_thenWraps', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-flour', 'Flour', category: PantryCategory.baking)]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await openPantrySections(tester);
    // Kotlin onAllNodesWithContentDescription(substring = true): the row's merged label holds the gauge's.
    bool gauge(String l) => find.bySemanticsLabel(RegExp(RegExp.escape(l))).evaluate().isNotEmpty;
    await waitUntil(tester, () => gauge('Level: full'), what: 'Level: full');
    Future<PantryLevel> level() async => (await c.data.pantry.all()).single.level;

    await tapText(tester, 'Flour');
    await waitUntilAsync(tester, () async => await level() == PantryLevel.half, what: 'half');
    await waitUntil(tester, () => gauge('Level: half'), what: 'Level: half');
    await tapText(tester, 'Flour');
    await waitUntilAsync(tester, () async => await level() == PantryLevel.low, what: 'low');
    await tapText(tester, 'Flour');
    await waitUntilAsync(tester, () async => await level() == PantryLevel.out, what: 'out');
    await waitForText(tester, 'Flour is out', substring: true);
    await tester.pumpAndSettle(); // the snackbar slides in before its action takes a tap
    await tapText(tester, 'Add to grocery list');
    await waitUntilAsync(tester,
        () async => (await c.data.grocery.all()).any((GroceryItem it) => it.name == 'Flour' && it.manual),
        what: 'flour on the list');

    await tapText(tester, 'Flour');
    await waitUntilAsync(tester, () async => await level() == PantryLevel.full, what: 'full');
    expect((await tester.runAsync(() => c.data.pantry.all()))!.single.usesSinceRestock, 0);
  });

  testScreen('pantry_removeHasUndo_andTheStarterIsReachableFromTheTopBar', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    int starterOpened = 0;
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-salt', 'Salt', category: PantryCategory.basics)]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () => starterOpened++));
    await openPantrySections(tester);
    await waitForText(tester, 'Salt');
    await tester.tap(find.bySemanticsLabel('Quick-add staples'));
    expect(starterOpened, 1);
  });

  testScreen('remove offers Undo, and Undo puts the item back', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-salt', 'Salt', category: PantryCategory.basics)]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await openPantrySections(tester);
    await waitForText(tester, 'Salt');
    await tester.longPress(textOnScreen('Salt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await waitForText(tester, 'Removed Salt.');
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).isEmpty, what: 'removed');
    // Must-do 6: the snackbar's action draws in inversePrimary.
    final SnackBarAction action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    expect(action.textColor, Theme.of(tester.element(find.byType(SnackBarAction))).colorScheme.inversePrimary);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).any((PantryItem it) => it.name == 'Salt'), what: 'back');
  });

  testScreen('Fable-pass fix: the hold menu renames and re-categorises an item', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[
          PantryItem('p-salt', 'Salt', category: PantryCategory.other, level: PantryLevel.low, note: 'Blue tin'),
        ]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await openPantrySections(tester);
    await waitForText(tester, 'Salt');
    await tester.longPress(textOnScreen('Salt'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Change category'), findsOneWidget);
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Sea salt');
    await tester.pump();
    await tester.tap(find.text('Category: Other'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Basics').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await waitUntilAsync(tester, () async {
      final PantryItem p = (await c.data.pantry.all()).single;
      return p.id == 'p-salt' && p.name == 'Sea salt' && p.category == PantryCategory.basics;
    }, what: 'renamed and moved');
    final PantryItem p = (await tester.runAsync(() => c.data.pantry.all()))!.single;
    expect(p.level, PantryLevel.low, reason: 'the level stays');
    expect(p.note, 'Blue tin', reason: 'the note stays');
    await waitForText(tester, 'BASICS', substring: true);
  });

  testScreen('Fable-pass fix: adding a name already in the pantry warns first', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-egg', 'Eggs', category: PantryCategory.fridge)]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await openPantrySections(tester);
    await waitForText(tester, 'Eggs');
    await tester.tap(find.bySemanticsLabel('Add to the pantry'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'egg');
    await tester.pump();
    // OTHER says nothing about the place, so it matches the fridge's Eggs (PantryTidy's rule).
    expect(find.text('You already have Eggs in Fridge.'), findsOneWidget);
    expect(find.text('Add anyway'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'Brown sugar');
    await tester.pump();
    expect(find.text('You already have Eggs in Fridge.'), findsNothing);
    expect(find.text('Add'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).length == 2, what: 'added');
  });

  test('Fable-pass fix: the duplicate check keeps fresh, fridge and freezer apart and ignores the item edited', () {
    final List<PantryItem> pantry = <PantryItem>[
      PantryItem('a', 'Ginger', category: PantryCategory.spices),
      PantryItem('b', 'Smoked paprika', category: PantryCategory.spices),
    ];
    expect(pantryDuplicateOf(pantry, 'ginger', PantryCategory.spices)?.id, 'a');
    expect(pantryDuplicateOf(pantry, 'Ginger', PantryCategory.produce), isNull, reason: 'fresh ginger is another thing');
    expect(pantryDuplicateOf(pantry, 'Paprika (smoked)', PantryCategory.spices)?.id, 'b');
    expect(pantryDuplicateOf(pantry, 'Sweet paprika', PantryCategory.spices), isNull);
    expect(pantryDuplicateOf(pantry, 'Ginger', PantryCategory.spices, exceptId: 'a'), isNull);
    expect(pantryDuplicateOf(pantry, '  ', PantryCategory.spices), isNull);
  });

  // ------------------------------------------------------------------------------------------- 5d: B. spice rack

  testScreen('spiceRack_moreOptionsCollapsedByDefault_expands_tickedExtraSavesWithStarterId', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, starterDone: false);
    int done = 0;
    await pumpScreen(tester, c, StarterScreen(onDone: () => done++));
    await waitForText(tester, 'Basil');
    expect(shown('Tarragon'), isFalse, reason: 'collapsed by default');
    expect(shown('Ras el hanout'), isFalse);

    await tapLabel(tester, 'More herbs options');
    await waitForText(tester, 'Tarragon');
    expect(described('Fewer herbs options'), isTrue);
    await tapText(tester, 'Tarragon');
    await waitForText(tester, '1 more herbs picked');
    expect(described('Fewer herbs options'), isFalse, reason: 'a ticked extra keeps the section open');

    await tapLabel(tester, 'More spices options');
    await waitForText(tester, 'Hot paprika');
    await waitForText(tester, 'Chipotle powder');
    await tapText(tester, 'Hot paprika');

    await tester.tap(textOnScreen('Next: pantry staples', substring: true));
    await tester.pump();
    await tester.tap(textOnScreen('Next: fridge', substring: true));
    await tester.pump();
    await tester.tap(textOnScreen('to my pantry', substring: true));
    await waitUntil(tester, () => done == 1, what: 'starter saved');
    final Map<String, PantryItem> ids = <String, PantryItem>{
      for (final PantryItem p in (await tester.runAsync(() => c.data.pantry.all()))!) p.id: p,
    };
    expect(ids['starter-tarragon']?.category, PantryCategory.herbs);
    expect(ids['starter-hot-paprika']?.category, PantryCategory.spices);
    expect(ids.values.every((PantryItem it) => it.level == PantryLevel.full), isTrue);
  });

  testScreen('spiceRack_alreadyOwnedExtrasShowTickedAndKeepTheSectionOpen', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[
          PantryItem('mine-sumac', 'Sumac', category: PantryCategory.spices),
          PantryItem('mine-baharat', 'baharat', category: PantryCategory.spices),
        ]));
    await pumpScreen(tester, c, StarterScreen(onDone: () {}));
    await waitForText(tester, 'Sumac', substring: true, ignoreCase: true);
    await waitForText(tester, 'Baharat', substring: true, ignoreCase: true);
    await waitForText(tester, '1 more spices picked', substring: true, ignoreCase: true);
    await waitForText(tester, '1 more blends picked', substring: true, ignoreCase: true);
    expect(shown('Tarragon', substring: true, ignoreCase: true), isFalse, reason: 'Herbs has nothing owned: still collapsed');
  });

  testScreen('spiceRack_closingWithChangedPicksAsksFirst_andDoesNotHideTheWelcomeCardForGood', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, starterDone: false);
    int done = 0;
    await pumpScreen(tester, c, StarterScreen(onDone: () => done++));
    await waitForText(tester, 'Thyme');
    await tapText(tester, 'Thyme');
    await tester.tap(find.bySemanticsLabel('Close'));
    await waitForText(tester, 'Discard your picks?');
    await tester.tap(find.text('Keep picking'));
    await tester.pumpAndSettle();
    expect(done, 0);
    await tester.tap(find.bySemanticsLabel('Close'));
    await waitForText(tester, 'Discard your picks?');
    await tester.tap(find.text('Discard'));
    await waitUntil(tester, () => done == 1, what: 'closed');
    expect(await tester.runAsync(() => c.data.settings.starterDone.first), isFalse,
        reason: 'closing no longer dismisses the starter card for good');
    expect((await tester.runAsync(() => c.data.pantry.all()))!, isEmpty);
  });

  // ------------------------------------------------------------------------------------------- 5d: P1 fixes

  testScreen('inviteWhileSignedOut_switchesToGroupsOnce_showsTheCode_andOtherTabsStillWork', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    expect(c.groups.offerJoinLink('coquina://join/ABCD2345'), isTrue);
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Sign in to join', substring: true, ignoreCase: true);
    await tester.tap(find.text('Recipes'));
    await tester.pump();
    await waitForDescription(tester, 'Add a recipe');
    await tester.tap(find.text('Groups'));
    await waitForText(tester, 'Sign in to join', substring: true, ignoreCase: true);
    await tester.tap(find.text('Dismiss'));
    await waitUntil(tester, () => c.groups.pendingJoinCode.value == null, what: 'dismissed');
  });

  // ------------------------------------------------------------------------------------------- 5d: grocery

  testScreen('grocery_skippedItemCanBeAddedAnyway_andRowsCanBeRemoved', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.pantry.upsert(<PantryItem>[
        PantryItem('p-butter', 'Butter', category: PantryCategory.fridge, level: PantryLevel.low),
      ]);
      await c.data.grocery.addRecipe(Recipe('r', 'Cake',
          ingredients: <Ingredient>[IngredientParser.parse('1 cup butter'), IngredientParser.parse('2 lemons')]));
    });
    await pumpScreen(tester, c, const GroceryScreen());
    await waitForText(tester, 'Skipped 1 thing', substring: true, ignoreCase: true);
    await tester.tap(textOnScreen('Skipped 1 thing', substring: true));
    await waitForText(tester, 'Add anyway');
    await tester.tap(find.text('Add anyway'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).singleWhere((GroceryItem it) => it.key == 'butter').manual,
        what: 'butter manual');

    // Todd's change (1.0.8): the row's menu opens on a long press (Kotlin: the ⋮ button "More for Lemons").
    await tester.longPress(textOnScreen('Lemons', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from the list'));
    await waitUntilAsync(tester, () async => !(await c.data.grocery.all()).any((GroceryItem it) => it.key == 'lemon'),
        what: 'lemons removed');
  });

  // Todd's change (1.0.13): Shop the list's one-item screen is gone; an item not in a Kroger or Meijer store searches the
  // store picked in settings from its row menu, which is what "Open in ..." did there.
  testScreen('shopTheList_opensTheStorePickedOnTheList', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await tester.runAsync(() => c.data.grocery.addItems(const <GroceryItem>[
          GroceryItem('tom', 'roma tomato', 'Roma tomatoes', category: AisleCategory.produce, manual: true),
        ]));
    await pumpScreen(tester, c, const GroceryScreen(), platform: platform);
    await waitForText(tester, 'Roma tomatoes', substring: true);
    await waitForText(tester, 'Shop the list', substring: true, ignoreCase: true);
    // Kroger is the default store.
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Kroger'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, KrogerSearch.url('roma tomatoes'));

    await tester.runAsync(() => c.data.settings.setStorePreference(GroceryStorePreference.meijer));
    await tester.pump();
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Meijer'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, MeijerSearch.url('roma tomatoes'));
  });
}
