// Twins of the Kotlin TidyUpScreensTest (app/src/test/.../TidyUpScreensTest.kt, 12 tests): the Tidy up screens
// (0.2.11) on a 360 dp phone, through the real router. The AI is scripted; nothing leaves the test. Goldens
// 60-library-tidy-up, 61-tidy-up, 62-organize-pick, 63-organize-review, 64-cleanup-review, 65-duplicates,
// 66-tidy-pantry. Plus the Phase 5 must-do 7 checks (a throw keeps the results already gathered).
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/account/photo_backup_section.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/features/tidy/tidy_parts.dart';
import 'package:coquina/features/tidy/tidy_up_screen.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

/// Kotlin `Script`: answers in order, and a quota the test can change.
class _Script implements AiGateway {
  _Script(this.quota, [List<AiResult> answers = const <AiResult>[]]) : left = List<AiResult>.of(answers);

  AiQuota? quota;
  final List<AiResult> left;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async => left.removeAt(0);

  @override
  Future<AiQuota?> remaining() async => quota;
}

const AiQuota _quota = AiQuota(12, 30, null, false);

Future<CloudServices> _container(WidgetTester tester, {AiGateway? ai, bool signedIn = true}) => testCloud(
      tester,
      auth: FakeAuthService()..setUser(signedIn ? const AuthUser('u1', 'cook@example.com', 'Cook', null) : null),
      aiGateway: ai ?? _Script(_quota),
    );

Future<void> _add(WidgetTester tester, CloudServices c, String id, String title, List<String> lines,
        [Recipe Function(Recipe)? change]) =>
    tester.runAsync(() {
      final Recipe r = Recipe(id, title,
          ingredients: <Ingredient>[for (final String l in lines) IngredientParser.parse(l)],
          steps: const <Step>[Step('Cook it.')]);
      return c.data.recipes.save((change ?? (Recipe x) => x)(r));
    });

Future<void> _show(WidgetTester tester, CloudServices c, String start) async {
  phone(tester);
  await pumpApp(tester, c, start: start);
}

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true);

String _tool(TidyTool t) => Routes.tidyUpTool(t.wire);

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(find.ancestor(of: find.text(label), matching: find.byType(FilledButton))).onPressed != null;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<Recipe> _get(WidgetTester tester, CloudServices c, String id) async =>
    (await tester.runAsync<Recipe?>(() => c.data.recipes.get(id)))!;

void main() {
  setUpAll(loadAppFonts);

  testScreen('reachableFromRecipes_andShowsEveryOptionWithItsPrice', (WidgetTester tester) async {
    final CloudServices c = await _container(tester);
    await _add(tester, c, 'lost', 'Lost Photo', <String>['1 egg'], (Recipe r) => r.copyWith(photo: '/gone/x.jpg'));
    await _show(tester, c, Routes.library);
    await _wait(tester, 'Lost Photo');
    // A dead photo path is the letter tile, not an empty picture (Kotlin looks in the unmerged tree: the card merges
    // its image's label into its own, so the label is checked on the widget).
    final Finder tile = find.byWidgetPredicate((Widget w) => w is Semantics && w.properties.label == 'Lost Photo, no photo');
    await waitUntil(tester, () => tile.evaluate().isNotEmpty, what: 'the letter tile');
    expect(tile, findsOneWidget);
    await shot(tester, '60-library-tidy-up');
    // 1.0.39: the filter row scrolls sideways (Favorites, Ease, Time and Protein come first).
    await tester.ensureVisible(find.text('Tidy up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tidy up'));
    await tester.pump();
    for (final String it in <String>[
      'Organize recipes',
      '1 advanced feature use for every 20 recipes',
      'Clean up recipes',
      '1 advanced feature use per recipe',
      'Find duplicates',
      'Tidy pantry',
      'Restore missing photos',
      '1 recipe lost its photo',
      '18 of 30 advanced feature uses left',
    ]) {
      await _wait(tester, it);
    }
    await shot(tester, '61-tidy-up');
  });

  testScreen('reachableFromSettings_withTheHonestPhotoLine', (WidgetTester tester) async {
    final CloudServices c = await _container(tester);
    await _show(tester, c, Routes.account);
    await _wait(tester, photosOnThisPhone);
    await _tap(tester, find.text('Tidy up recipes and pantry'));
    await _wait(tester, 'Organize recipes');
  });

  testScreen('organize_priceReviewApplyUndo', (WidgetTester tester) async {
    final _Script ai = _Script(_quota, <AiResult>[
      const AiResultOk(
          '{"recipes":[{"id":"1","courses":["Dinner"],"tags":["Beef"],"cuisine":"Texan"},{"id":"2","courses":["Snacks"],"tags":["Dip"],"cuisine":""}]}',
          17),
    ]);
    final CloudServices c = await _container(tester, ai: ai);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _add(tester, c, 'b', 'Salsa', <String>['2 tomatoes']);
    await _add(tester, c, 'z', 'Done already', <String>['1 egg'],
        (Recipe r) => r.copyWith(courses: const <Course>[Course.lunch], tags: const <String>['Egg']));
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, 'Uses 1 advanced feature use.');
    await _wait(tester, 'Missing details (2)');
    // Todd's change (1.0.34): the one-tap button, enabled once the done-recipes count is in.
    await _wait(tester, 'Organize all new (3)');
    await tester.pumpAndSettle();
    await shot(tester, '62-organize-pick');
    expect(_enabled(tester, 'Suggest for 2 recipes'), isTrue);
    await _tap(tester, find.text('Suggest for 2 recipes'));
    await _wait(tester, 'Nothing has been changed yet.');
    await _wait(tester, 'Dinner · Beef · Texan');
    await shot(tester, '63-organize-review');
    expect((await _get(tester, c, 'a')).tags, isEmpty);
    await _tap(tester, find.text('Salsa'));
    await _tap(tester, find.text('Apply to 1 recipe'));
    await _wait(tester, 'Changed 1 recipe.');
    expect((await _get(tester, c, 'a')).tags, <String>['Beef', 'Texan']);
    expect((await _get(tester, c, 'b')).tags, isEmpty);
    await _tap(tester, find.text('Undo all of it'));
    await _wait(tester, 'Everything is back as it was.');
    expect((await _get(tester, c, 'a')).tags, isEmpty);
  });

  testScreen('cleanUp_acceptOneSkipOne_andQuotaStop', (WidgetTester tester) async {
    AiResult ok(String title) => AiResultOk(
        '{"title":"$title","ingredients":["½ cup flour"],"steps":["Cook it."],"changes":["Fixed capitals."]}', 1);
    final _Script ai = _Script(_quota, <AiResult>[ok('Bread'), ok('Cake'), const AiResultLimitReached('No advanced feature uses left today.', null)]);
    final CloudServices c = await _container(tester, ai: ai);
    for (final String it in <String>['bread', 'cake', 'pie']) {
      await _add(tester, c, it, it, <String>['1/2 c. flor']);
    }
    await _show(tester, c, _tool(TidyTool.cleanUp));
    await _wait(tester, 'Pick some recipes first.');
    await _tap(tester, find.text('Select all'));
    await _wait(tester, 'Uses 3 advanced feature uses.');
    await _tap(tester, find.text('Clean up 3 recipes'));
    await _wait(tester, 'No advanced feature uses left today.');
    await _wait(tester, '½ cup flour');
    await shot(tester, '64-cleanup-review');
    expect(_enabled(tester, 'Save 0 recipes'), isFalse);
    await _tap(tester, find.text('Accept').first);
    await _tap(tester, find.text('Save 1 recipe'));
    await _wait(tester, 'Changed 1 recipe.');
    final List<String> titles = (await tester.runAsync(c.data.recipes.all))!.map((Recipe it) => it.title).toList()..sort();
    expect(titles, <String>['bread', 'cake', 'pie'] /* 1.0.25: a capital alone is put back */);
    expect((await _get(tester, c, 'bread')).ingredients.single.raw, '½ cup flour');
  });

  /// A row that only differs under Replace is not counted while Replace is off.
  testScreen('organize_countsOnlyRowsThatWouldChange', (WidgetTester tester) async {
    final _Script ai = _Script(_quota, <AiResult>[
      const AiResultOk('{"recipes":[{"id":"1","courses":["Dinner"],"tags":["Beef"],"cuisine":""}]}', 17),
    ]);
    final CloudServices c = await _container(tester, ai: ai);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef'],
        (Recipe r) => r.copyWith(courses: const <Course>[Course.dinner], tags: const <String>['Beef', 'Mine']));
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, 'Pick some recipes first.');
    await _wait(tester, 'Chili');
    await _tap(tester, find.text('Chili'));
    await _tap(tester, find.text('Suggest for 1 recipe'));
    await _wait(tester, 'Already organized.');
    expect(_enabled(tester, 'Apply to 0 recipes'), isFalse);
    await _tap(tester, find.text("Replace what's there"));
    expect(_enabled(tester, 'Apply to 1 recipe'), isTrue);
  });

  testScreen('signedOutExplains', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, signedIn: false);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, tidySignIn);
    expect(_enabled(tester, 'Suggest for 1 recipe'), isFalse);
  });

  testScreen('offlineExplainsAndRetries', (WidgetTester tester) async {
    final _Script ai = _Script(null);
    final CloudServices c = await _container(tester, ai: ai);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _show(tester, c, _tool(TidyTool.cleanUp));
    await _wait(tester, tidyOffline);
    ai.quota = _quota;
    await _tap(tester, find.text('Try again'));
    await _wait(tester, 'Pick some recipes first.');
  });

  testScreen('outOfUsesAndTooFewSaySo', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _Script(const AiQuota(29, 30, null, false)));
    for (int it = 1; it <= 21; it++) {
      await _add(tester, c, 'r$it', 'Recipe $it', <String>['1 egg']);
    }
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, 'You have 1 advanced feature use left, so it will stop after that many.');
    await _wait(tester, 'Uses up to 1 advanced feature use.');
  });

  testScreen('noUsesLeftDisablesTheButton', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _Script(const AiQuota(30, 30, null, false)));
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, 'You have no advanced feature uses left for now.');
    expect(_enabled(tester, 'Suggest for 1 recipe'), isFalse);
  });

  testScreen('oldServerSaysNotSwitchedOnYet', (WidgetTester tester) async {
    final CloudServices c =
        await _container(tester, ai: _Script(_quota, <AiResult>[const AiResultError(FunctionsAiGateway.notOnYetMessage)]));
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _show(tester, c, _tool(TidyTool.organize));
    await _wait(tester, 'Uses 1 advanced feature use.');
    await _tap(tester, find.text('Suggest for 1 recipe'));
    await _wait(tester, "This isn't switched on yet.");
    expect((await _get(tester, c, 'a')).tags, isEmpty);
  });

  testScreen('duplicates_mergeUndoAndNotDuplicates_workSignedOut', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _Script(null), signedIn: false);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef', '1 onion']);
    await _add(tester, c, 'b', 'chili', <String>['1 lb beef'], (Recipe r) => r.copyWith(favorite: true));
    await _show(tester, c, _tool(TidyTool.duplicates));
    await _wait(tester, 'Same name');
    await shot(tester, '65-duplicates');
    await _tap(tester, find.text('Merge into the one to keep'));
    await _wait(tester, 'Merged into Chili.');
    await _wait(tester, 'No duplicates found.');
    expect((await tester.runAsync(c.data.recipes.all))!.single.favorite, isTrue);
    await _tap(tester, find.text('Undo all of it'));
    await _wait(tester, 'Same name');
    expect(await tester.runAsync(c.data.recipes.count), 2);
    await _tap(tester, find.text('Not duplicates'));
    await _wait(tester, 'No duplicates found.');
    expect(await tester.runAsync(c.data.recipes.count), 2);
  });

  // Flutter addition (Todd, 2026-11-25): "Merge all" at the top merges every group into its chosen copy; one Undo puts
  // every group back.
  testScreen('duplicates_mergeAll_mergesEveryGroup_andOneUndoRestoresThemAll', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _Script(null), signedIn: false);
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef', '1 onion']);
    await _add(tester, c, 'b', 'chili', <String>['1 lb beef'], (Recipe r) => r.copyWith(favorite: true));
    await _add(tester, c, 'c', 'Banana Bread', <String>['3 bananas', '2 cups flour']);
    await _add(tester, c, 'd', 'banana bread', <String>['3 bananas']);
    await _add(tester, c, 'e', 'Pancakes', <String>['1 cup flour']);
    await _show(tester, c, _tool(TidyTool.duplicates));
    await _wait(tester, 'Merge all (2 groups)');
    expect(tester.getTopLeft(find.byKey(const ValueKey<String>('mergeAllDuplicates'))).dy,
        lessThan(tester.getTopLeft(find.text('Same name').first).dy),
        reason: 'Merge all sits at the top, above the groups');
    await _tap(tester, find.text('Merge all (2 groups)'));
    await _wait(tester, 'Merged 2 groups of duplicates.');
    await _wait(tester, 'No duplicates found.');
    expect(find.byKey(const ValueKey<String>('mergeAllDuplicates')), findsNothing);
    expect(await tester.runAsync(c.data.recipes.count), 3);
    expect((await tester.runAsync(c.data.recipes.all))!.firstWhere((Recipe r) => r.title == 'Chili').favorite, isTrue);
    await _tap(tester, find.text('Undo all of it'));
    await _wait(tester, 'Merge all (2 groups)');
    expect(await tester.runAsync(c.data.recipes.count), 5);
  });

  testScreen('pantry_reviewMergeUndo', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _Script(null), signedIn: false);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[
          PantryItem('a', 'Egg', category: PantryCategory.fridge).withFraction(0.2),
          PantryItem('b', 'Eggs', category: PantryCategory.fridge),
          PantryItem('s', 'Smoked paprika', category: PantryCategory.spices),
          PantryItem('w', 'Sweet paprika', category: PantryCategory.spices),
        ]));
    await _show(tester, c, _tool(TidyTool.pantry));
    await _wait(tester, 'Egg (low) + Eggs (full)');
    await shot(tester, '66-tidy-pantry');
    await _tap(tester, find.text('Merge 1 item'));
    await _wait(tester, 'Merged 1 item.');
    expect((await tester.runAsync(c.data.pantry.all))!.length, 3);
    await _tap(tester, find.text('Undo all of it'));
    await _wait(tester, 'Everything is back as it was.');
    expect((await tester.runAsync(c.data.pantry.all))!.length, 4);
  });

  // ---- Phase 5 must-do 7 ----

  testScreen('must-do 7: a throw part-way keeps what came back and says it stopped', (WidgetTester tester) async {
    AiResult ok(String title) => AiResultOk(
        '{"title":"$title","ingredients":["½ cup flour"],"steps":["Cook it."],"changes":["Fixed capitals."]}', 1);
    final _Script ai = _Script(_quota, <AiResult>[ok('Bread')]); // the second ask throws (nothing left to answer)
    final CloudServices c = await _container(tester, ai: ai);
    for (final String it in <String>['bread', 'cake']) {
      await _add(tester, c, it, it, <String>['1/2 c. flor']);
    }
    await _show(tester, c, _tool(TidyTool.cleanUp));
    await _wait(tester, 'Pick some recipes first.');
    await _tap(tester, find.text('Select all'));
    await _tap(tester, find.text('Clean up 2 recipes'));
    await _wait(tester, 'Stopped early.');
    await _wait(tester, FunctionsAiGateway.genericMessage);
    await _wait(tester, 'What came back so far is below.');
    await _wait(tester, '½ cup flour'); // Bread's answer is still offered
    expect(shown('Save 0 recipes'), isTrue);
  });

  testScreen('must-do 7: a quota read that throws stops the run without losing the screen', (WidgetTester tester) async {
    final CloudServices c = await _container(tester, ai: _ThrowingQuota());
    await _add(tester, c, 'a', 'Chili', <String>['1 lb beef']);
    await _show(tester, c, _tool(TidyTool.organize));
    // readiness() itself throws: the screen says it cannot reach AI help instead of hanging.
    await _wait(tester, tidyOffline);
  });
}

/// remaining() throws an Error (not an Exception), as the İ/ı RecipeNumbers throw would.
class _ThrowingQuota implements AiGateway {
  @override
  Future<AiResult> ask(AiKind kind, String payload) async => throw StateError('no');

  @override
  Future<AiQuota?> remaining() async => throw UnsupportedError('quota');
}
