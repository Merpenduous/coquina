// Twins of the Kotlin ImportRecipeKeeperScreenTest (app/src/test/.../ui/importfile/ImportRecipeKeeperScreenTest.kt), 5
// tests, same names, inputs and expectations.
import 'dart:io';

import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/importfile/recipe_keeper_screen.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_mapper.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/harness.dart';
import 'import_files.dart';

void main() {
  late Directory dir;
  late ValueNotifier<String?> currentUri;
  int? doneCount;
  bool closed = false;

  final List<int> frittataPhoto = Files.jpegOf(0xE0A030);

  setUp(() {
    dir = scratchDir();
    currentUri = ValueNotifier<String?>(null);
    doneCount = null;
    closed = false;
  });

  tearDown(() {
    currentUri.dispose();
    deleteQuietly(dir);
  });

  File writeZip([String name = 'recipekeeper-test.zip']) {
    final File out = File(p.join(dir.path, name));
    out.writeAsBytesSync(Files.zip(<(String, List<int>)>[
      ('recipes.html', Files.recipeKeeperHtml()),
      ('images/${Files.frittataId}_0.jpg', frittataPhoto),
      ('images/${Files.frittataId}_1.jpg', Files.jpegOf(0x40A040)),
      ('images/${Files.chiliId}_0.jpg', Files.jpegOf(0xA03020)),
    ]));
    return out;
  }

  Future<CloudServices> container(WidgetTester tester) async {
    phone(tester);
    return testCloud(tester, cacheDir: dir);
  }

  /// Changing [currentUri] swaps in a new screen (a new controller), like opening the file again.
  Future<void> launch(WidgetTester tester, CloudServices c, String? uri) async {
    currentUri.value = uri;
    await pumpScreen(
      tester,
      c,
      ValueListenableBuilder<String?>(
        valueListenable: currentUri,
        builder: (BuildContext context, String? u, _) => ImportRecipeKeeperScreen(
          key: ValueKey<String>('recipekeeper-${u ?? ''}'),
          zipUri: u,
          onClose: () => closed = true,
          onDone: (int n) => doneCount = n,
        ),
      ),
      filesDir: dir,
      cacheDir: dir,
    );
  }

  Future<void> waitFor(WidgetTester tester, String text) =>
      waitForText(tester, text, substring: true).timeout(const Duration(seconds: 15));

  bool enabled(String text) {
    final Finder button =
        find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton));
    return (button.evaluate().first.widget as ButtonStyleButton).onPressed != null;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.pump();
    await tester.tap(find.text(text).first);
    await tester.pump();
  }

  testScreen('previewFlagsDuplicatesAndImportsThePickedRecipes', (WidgetTester tester) async {
    final CloudServices c = await container(tester);
    await tester.runAsync(() => c.data.recipes.save(const Recipe('mine-1', 'Test Lemon Squares')));
    await launch(tester, c, Uri.file(writeZip().path).toString());

    await waitFor(tester, 'Test Garden Frittata');
    await waitFor(tester, 'Test Weeknight Chili');
    await waitFor(tester, 'You have one with this name');
    await waitFor(tester, '3 recipes found · 1 already in your box');
    // Duplicate starts unchecked, so 2 of 3 are picked.
    expect(find.text('Test Lemon Squares'), findsOneWidget);
    expect(enabled('Import 2 recipes'), isTrue);

    // Untick and re-tick a row.
    await tap(tester, 'Test Weeknight Chili');
    expect(enabled('Import 1 recipe'), isTrue);
    await tap(tester, 'Test Weeknight Chili');
    await tap(tester, 'Import 2 recipes');

    await waitFor(tester, 'Imported 2 recipes');
    await waitFor(tester, '2 photos copied · 1 left out');
    await tap(tester, 'Done');
    expect(doneCount, 2);

    final List<Recipe> all = (await tester.runAsync(c.data.recipes.all))!;
    expect(all.length, 3);
    final Recipe frittata = all.singleWhere((Recipe it) => it.title == 'Test Garden Frittata');
    expect(frittata.favorite, isTrue);
    expect(frittata.rating, 4);
    expect(frittata.tags, <String>['Vegetarian', 'Quick Eats']);
    expect(frittata.courses, <Course>[Course.breakfast]);
    expect(RecipeKeeperMapper.recipeIdOf(frittata), Files.frittataId);
    expect(frittata.ingredients[3].section, 'For the topping');
    final File photo = File(frittata.photo!);
    expect(photo.parent.resolveSymbolicLinksSync(), Directory(p.join(dir.path, 'recipe-photos')).resolveSymbolicLinksSync());
    expect(photo.path.endsWith('.jpg'), isTrue);
    expect(photo.readAsBytesSync(), frittataPhoto);
    final Recipe chili = all.singleWhere((Recipe it) => it.title == 'Test Weeknight Chili');
    expect(chili.notes.contains('Calories 410'), isTrue);
    // The user's own Lemon Squares are untouched and no second copy was made.
    final Recipe lemon = all.singleWhere((Recipe it) => it.title == 'Test Lemon Squares');
    expect(lemon.id, 'mine-1');
    expect(lemon.sourceUrl, isNull);
  });

  testScreen('reimportFlagsEverythingAsAlreadyImported', (WidgetTester tester) async {
    final CloudServices c = await container(tester);
    await launch(tester, c, Uri.file(writeZip().path).toString());
    await waitFor(tester, 'Import 3 recipes');
    await tap(tester, 'Import 3 recipes');
    await waitFor(tester, 'Imported 3 recipes');

    // Same export again (a fresh copy of the file, so a fresh screen): all three match by Recipe Keeper id and start
    // unticked, so the import button is off.
    currentUri.value = Uri.file(writeZip('recipekeeper-again.zip').path).toString();
    await tester.pump();
    await waitFor(tester, '3 recipes found · 3 already in your box');
    expect(textOnScreen('Already imported').evaluate().length, 3);
    expect(enabled('Import 0 recipes'), isFalse);
    expect(await tester.runAsync(c.data.recipes.count), 3);
  });

  testScreen('restoresLostPhotosOntoExistingRecipes_noDuplicates_realPhotosKept', (WidgetTester tester) async {
    final CloudServices c = await container(tester);
    await launch(tester, c, Uri.file(writeZip().path).toString());
    await waitFor(tester, 'Import 3 recipes');
    await tap(tester, 'Import 3 recipes');
    await waitFor(tester, 'Imported 3 recipes');
    // A reinstall: the files are gone, the synced rows (with their dead paths) are back. One has a web photo now.
    Directory(p.join(dir.path, 'recipe-photos')).deleteSync(recursive: true);
    final Recipe chili =
        (await tester.runAsync(c.data.recipes.all))!.singleWhere((Recipe it) => it.title == 'Test Weeknight Chili');
    await tester.runAsync(() => c.data.recipes.save(chili.copyWith(photo: 'https://site.example/chili.jpg')));
    final Recipe before =
        (await tester.runAsync(c.data.recipes.all))!.singleWhere((Recipe it) => it.title == 'Test Garden Frittata');

    currentUri.value = Uri.file(writeZip('recipekeeper-restore.zip').path).toString();
    await tester.pump();
    await waitFor(tester, 'Restore photos for 1 recipe');
    await tap(tester, 'Restore photos for 1 recipe');
    await waitFor(tester, '1 photo restored.');
    final Recipe after =
        (await tester.runAsync(c.data.recipes.all))!.singleWhere((Recipe it) => it.title == 'Test Garden Frittata');
    expect(File(after.photo!).readAsBytesSync(), frittataPhoto);
    expect(after.copyWith(photo: before.photo), before);
    expect(await tester.runAsync(c.data.recipes.count), 3);
    expect((await tester.runAsync(() => c.data.recipes.get(chili.id)))!.photo, 'https://site.example/chili.jpg');
    expect(textOnScreen('Restore photos for', substring: true).evaluate().length, 0);
  });

  testScreen('noFileShowsAMessageAndCloses', (WidgetTester tester) async {
    final CloudServices c = await container(tester);
    await launch(tester, c, null);
    await waitFor(tester, 'No file was picked');
    await tester.tap(find.text('Close'));
    await tester.pump();
    expect(closed, isTrue);
  });

  testScreen('notAZipShowsTheImporterMessage', (WidgetTester tester) async {
    final CloudServices c = await container(tester);
    final File junk = File(p.join(dir.path, 'junk.zip'))..writeAsStringSync('not a zip at all');
    await launch(tester, c, Uri.file(junk.path).toString());
    await waitFor(tester, "isn't a zip we can open");
  });
}
