// Twins of the Kotlin RecipeKeeperWiringTest (app/src/test/.../RecipeKeeperWiringTest.kt), 5 tests:
// recipeKeeperMarkerIsNotALinkButARealSourceIs and aRealSourceLinkOpensWithoutTheRecipeKeeperFragment (5b), and the
// three wiring tests (5c; un-skipped in 5e with the Settings and Welcome screens). Kotlin's picker activity result is
// FakePlatformActions.file (null = cancelled); its sharedZip is PendingShare.zip. SharedZipIntentTest is
// test/features/importfile/shared_zip_intent_test.dart.
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/account/account_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../importfile/import_files.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

/// Kotlin `assertHasClickAction()`: an InkWell with a tap handler above the text.
bool hasClickAction(WidgetTester tester, Finder text) => find
    .ancestor(of: text, matching: find.byWidgetPredicate((Widget w) => w is InkWell && w.onTap != null))
    .evaluate()
    .isNotEmpty;

void main() {
  testScreen('recipeKeeperMarkerIsNotALinkButARealSourceIs', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.save(const Recipe(
        'rk-1',
        'Test Marker Soup',
        sourceUrl: 'recipekeeper:abc-123',
        sourceName: 'Test Kitchen Notebook',
      ));
      await c.data.recipes.save(const Recipe(
        'rk-2',
        'Test Linked Soup',
        sourceUrl: 'https://example.com/soup#recipekeeper=def-456',
        sourceName: 'example.com',
      ));
    });
    await pumpApp(tester, c, start: Routes.detail('rk-1'));
    await waitForText(tester, 'From Test Kitchen Notebook');
    expect(hasClickAction(tester, find.text('From Test Kitchen Notebook')), isFalse);
  });

  testScreen('aRealSourceLinkOpensWithoutTheRecipeKeeperFragment', (WidgetTester tester) async {
    phone(tester);
    final FakePlatformActions platform = FakePlatformActions();
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(const Recipe(
          'rk-2',
          'Test Linked Soup',
          sourceUrl: 'https://example.com/soup#recipekeeper=def-456',
          sourceName: 'example.com',
        )));
    await pumpApp(tester, c, start: Routes.detail('rk-2'), platform: platform);
    await waitForText(tester, 'From example.com');
    expect(hasClickAction(tester, find.text('From example.com')), isTrue);
    await tester.tap(find.text('From example.com'));
    await tester.pump();
    // Kotlin: the next started activity is ACTION_VIEW on https://example.com/soup.
    expect(platform.opened, <String>['https://example.com/soup']);
  });

  testScreen('settingsImportOpensThePickerAndAPickedZipLandsOnThePreview', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'rk-wiring.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));
    final FakePlatformActions platform = FakePlatformActions(file: zip.path);
    final CloudServices c = await testCloud(tester, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.account, platform: platform, filesDir: dir, cacheDir: dir);
    await waitForText(tester, recipeKeeperImportLabel);
    await tester.ensureVisible(find.text(recipeKeeperImportLabel));
    await tester.pump();
    await tester.tap(find.text(recipeKeeperImportLabel));
    await tester.pump();
    // Kotlin: OpenDocument with ZipIntake.PICKER_TYPES (ACTION_OPEN_DOCUMENT + CATEGORY_OPENABLE are Android's).
    expect(platform.filePicks, <List<String>>[zipPickerTypes]);
    await waitForText(tester, 'Test Garden Frittata', substring: true);
    await waitForText(tester, '3 recipes found', substring: true);
  });

  testScreen('cancellingThePickerStaysOnSettings', (WidgetTester tester) async {
    phone(tester);
    final FakePlatformActions platform = FakePlatformActions(); // the picker answers "cancelled"
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c, start: Routes.account, platform: platform);
    await waitForText(tester, recipeKeeperImportLabel);
    await tester.ensureVisible(find.text(recipeKeeperImportLabel));
    await tester.pump();
    await tester.tap(find.text(recipeKeeperImportLabel));
    await tester.pump();
    await tester.pump();
    expect(platform.filePicks.length, 1);
    expect(find.text(recipeKeeperImportLabel), findsOneWidget);
  });

  testScreen('aSharedZipWaitsForFirstRunThenOpensThePreview', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'rk-wiring.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));
    final CloudServices c = await testCloud(tester, firstRunDone: false, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.firstRun, filesDir: dir, cacheDir: dir);
    final PendingShare share =
        ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider);
    share.zip = zip.path;
    await waitForText(tester, 'Coquina', ignoreCase: true);
    await tester.pump();
    // Still on the welcome: importing on top of it would skip first run.
    expect(shown('3 recipes found', substring: true), isFalse);
    expect(share.zip, zip.path);
  });

  // ---- this chunk's half of the skipped wiring tests ----

  testScreen("the + sheet's Recipe Keeper picker asks for a zip and opens the preview", (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'rk-wiring.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));
    final FakePlatformActions platform = FakePlatformActions(file: zip.path);
    final CloudServices c = await testCloud(tester, cacheDir: dir);
    await pumpApp(tester, c, platform: platform, filesDir: dir, cacheDir: dir);
    await waitForDescription(tester, 'Add a recipe');
    await tester.tap(find.bySemanticsLabel('Add a recipe'));
    await waitForText(tester, 'Import from Recipe Keeper (.zip)', substring: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import from Recipe Keeper (.zip)'));
    await waitForText(tester, 'Test Garden Frittata', substring: true);
    await waitForText(tester, '3 recipes found', substring: true);
    expect(platform.filePicks, <List<String>>[zipPickerTypes]);
  });

  testScreen('a shared zip waits for first run, then opens the preview', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'rk-wiring.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));
    final CloudServices c = await testCloud(tester, firstRunDone: false, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.firstRun, filesDir: dir, cacheDir: dir);
    final PendingShare share =
        ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider);
    share.zip = zip.path;
    await waitForText(tester, 'Get started');
    expect(share.zip, zip.path);
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pump();
      await tester.tap(find.text(text));
      await tester.pump();
    }

    await tap('Get started');
    await tap('Skip for now');
    await waitForDescription(tester, 'Close');
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    await waitForText(tester, 'Here are 3 recipes', substring: true, ignoreCase: true);
    expect(share.zip, zip.path);
    await tap('Open my recipe box');
    await waitForText(tester, 'Looks like Recipe Keeper, 3 recipes', substring: true);
    expect(share.zip, isNull);
  });
}
