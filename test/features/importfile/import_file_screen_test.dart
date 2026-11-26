// Twins of the Kotlin ImportFileScreenTest (app/src/test/.../ui/importfile/ImportFileScreenTest.kt), 28 tests, same
// names, inputs and expectations. None skipped since Phase 6 (fileIntentsAreRecognised_... and manifestOffersFiles...
// run against IntakePolicy and the Flutter manifest; see their comments). pickerOpensAnything checks the
// mime types asked for (Kotlin also checked ACTION_OPEN_DOCUMENT + CATEGORY_OPENABLE, which are Android's). Records
// the 80..87 goldens as Kotlin records its Roborazzi shots.
import 'dart:io';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/intake.dart';
import 'package:coquina/features/importfile/import_file_controller.dart';
import 'package:coquina/features/importfile/import_file_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/importfile/file_imports.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/android_intents.dart';
import '../support/fakes.dart';
import '../support/goldens.dart';
import '../support/harness.dart';
import 'import_files.dart';

void main() {
  setUpAll(loadAppFonts);

  late Directory dir;
  late CloudServices c;
  late int closed;
  late int? done;
  late int tidy;
  late ValueNotifier<String?> uri;
  late FakePlatformActions platform;
  final List<ImportFileController> vms = <ImportFileController>[];

  setUp(() {
    dir = scratchDir();
    closed = 0;
    done = null;
    tidy = 0;
    uri = ValueNotifier<String?>(null);
    platform = FakePlatformActions();
  });

  tearDown(() {
    for (final ImportFileController m in vms) {
      m.dispose();
    }
    vms.clear();
    uri.dispose();
    deleteQuietly(dir);
  });

  Future<void> start(WidgetTester tester, {double textScale = 1}) async {
    phone(tester, textScale: textScale);
    c = await testCloud(tester, cacheDir: dir);
  }

  String file(List<int> bytes, String name) => fileUri(dir, bytes, name);

  Future<void> show(WidgetTester tester, String? u) async {
    uri.value = u;
    await pumpScreen(
      tester,
      c,
      ValueListenableBuilder<String?>(
        valueListenable: uri,
        builder: (BuildContext context, String? now, _) => ImportFileScreen(
          key: ValueKey<String>('import-file-${now ?? ''}'),
          uri: now,
          onClose: () => closed++,
          onDone: (int n) => done = n,
          onOpenTidy: () => tidy++,
        ),
      ),
      platform: platform,
      filesDir: dir,
      cacheDir: dir,
    );
  }

  Future<void> see(WidgetTester tester, String text, {bool ignoreCase = false}) =>
      waitForText(tester, text, substring: true, ignoreCase: ignoreCase);

  bool shownSub(String text) => shown(text, substring: true);

  Future<void> tap(WidgetTester tester, String text) async {
    final Finder f = find.text(text).first;
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
    await tester.pump();
  }

  bool enabled(String text) {
    final Finder button = find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton));
    return (button.evaluate().first.widget as ButtonStyleButton).onPressed != null;
  }

  Future<List<Recipe>> box(WidgetTester tester) async => (await tester.runAsync(c.data.recipes.all))!;

  List<FileSystemEntity> copies() {
    final Directory d = Directory(p.join(dir.path, FileImports.cacheDirName));
    return d.existsSync() ? d.listSync() : const <FileSystemEntity>[];
  }

  Future<void> setUri(WidgetTester tester, String? u) async {
    uri.value = u;
    await tester.pump();
  }

  testScreen('start_listsWhatItReads_andWhatIsUntested', (WidgetTester tester) async {
    await start(tester);
    await show(tester, null);
    await see(tester, 'Choose a file');
    await see(tester, 'Paprika');
    expect(textOnScreen(ImportFormat.untested).evaluate().length, 4);
    await shot(tester, '80-import-start');
  });

  testScreen('paprika_headline_duplicates_nothingBeforeConfirming_thenImportAndUndo', (WidgetTester tester) async {
    await start(tester);
    await tester.runAsync(() => c.data.recipes.save(const Recipe('mine', 'Test Scones')));
    // The name says nothing about what it is.
    await show(tester, file(Files.paprika(<String>['Test Scones', 'Test Bread', 'Test Bread', 'Test Buns']), 'backup.dat'));
    await see(tester, 'Looks like Paprika, 4 recipes');
    expect(shownSub(ImportFormat.untested), isFalse);
    await see(tester, 'You have one with this name');
    await see(tester, 'Twice in this file');
    await see(tester, '1 already in your box · 1 twice in this file · 4 photos');
    expect(enabled('Import 2 recipes'), isTrue);
    await shot(tester, '81-import-preview');
    expect((await box(tester)).length, 1);
    final Directory photos = Directory(p.join(dir.path, 'recipe-photos'));
    expect(!photos.existsSync() || photos.listSync().isEmpty, isTrue);

    // Select none / all new never ticks a duplicate; a tap does.
    await tap(tester, 'Select none');
    expect(enabled('Import 0 recipes'), isFalse);
    await tap(tester, 'Select all new');
    expect(enabled('Import 2 recipes'), isTrue);
    await tap(tester, 'Import 2 recipes');
    await see(tester, 'Imported 2 recipes');
    await see(tester, '2 photos copied · 2 left out');
    await shot(tester, '82-import-done');
    expect((await box(tester)).map((Recipe it) => it.title).toList()..sort(), <String>['Test Bread', 'Test Buns', 'Test Scones']);
    expect((await box(tester)).firstWhere((Recipe it) => it.title == 'Test Buns').rating, 4);
    await waitUntil(tester, () => copies().isEmpty, what: 'copies gone', timeout: const Duration(seconds: 5));

    await tap(tester, 'Undo this import');
    await see(tester, '2 recipes were taken out again.');
    expect((await box(tester)).map((Recipe it) => it.id).toList(), <String>['mine']);
    await tap(tester, 'Done');
    expect(done, 0);
  });

  testScreen('anUnpickedRecipeStaysOut_andLookShowsWhatIsInside', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.paprika(<String>['Test Bread', 'Test Buns']), 'x.paprikarecipes'));
    await see(tester, 'Test Buns');
    await tester.tap(find.text('Look').first);
    await tester.pump();
    await see(tester, '2 cups flour');
    await tap(tester, 'Test Buns');
    await tap(tester, 'Import 1 recipe');
    await see(tester, 'Imported 1 recipe');
    await tap(tester, 'Done');
    expect(done, 1);
    expect((await box(tester)).map((Recipe it) => it.title).toList(), <String>['Test Bread']);
    expect(c.fileImports.run.value, isNull);
  });

  testScreen('importedAgain_everythingIsFlagged', (WidgetTester tester) async {
    await start(tester);
    final List<int> bytes = Files.paprika(<String>['Test Bread', 'Test Buns']);
    await show(tester, file(bytes, 'a.zip'));
    await see(tester, 'Import 2 recipes');
    await tap(tester, 'Import 2 recipes');
    await see(tester, 'Imported 2 recipes');
    await tap(tester, 'Done');
    await setUri(tester, file(bytes, 'b.zip'));
    await see(tester, '2 already in your box');
    expect(textOnScreen('Already imported').evaluate().length, 2);
    expect(enabled('Import 0 recipes'), isFalse);
  });

  testScreen('copyMeThat_isNotRecipeKeeper_andSaysItIsUntested', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.copyMeThat, 'recipes.zip'));
    await see(tester, 'Looks like Copy Me That, 1 recipe');
    await see(tester, 'Not tested with a real export yet.');
    await see(tester, 'Test Curry');
    await shot(tester, '83-import-untested');
  });

  testScreen('plainText_isNotSure_shownInFull_tidyOnlyAfterwards', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.plain, 'porridge.txt'));
    await see(tester, 'Not sure what this is');
    await see(tester, 'Check each recipe before you import it.');
    await see(tester, '1 cup oats'); // open without asking
    expect(shownSub('Tidy with advanced features'), isFalse);
    await shot(tester, '84-import-not-sure');
    await tap(tester, 'Import 1 recipe');
    await see(tester, 'Tidy with advanced features');
    await tap(tester, 'Tidy with advanced features');
    expect(tidy, 1);
    expect((await box(tester)).single.title, 'Test Porridge');
  });

  testScreen('aGuessedPageCanBeTreatedAsPlainText_andBack', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.page, 'pie.html'));
    await see(tester, 'Not sure what this is');
    await tap(tester, 'Treat it as plain text');
    await see(tester, 'plain text');
    await see(tester, 'Read as plain text, 1 recipe');
    await see(tester, 'Check each recipe before you import it.');
    await tap(tester, 'Work it out again');
    await see(tester, 'Treat it as plain text');
    expect(await box(tester), isEmpty);
  });

  testScreen('refusalsGiveAReason', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(<int>[...'SQLite format 3\u0000'.codeUnits, ...List<int>.filled(200, 0)], 'app.db'));
    await see(tester, "That's an app's own database.");
    expect(textOnScreen('Read it as plain text').evaluate(), isEmpty);
    await shot(tester, '85-import-refused');
    final List<int> jet = <int>[0, 1, 0, 0, ...'Standard Jet DB'.codeUnits, ...List<int>.filled(300, 0)];
    final List<int> noise = List<int>.generate(300, (int it) => (it * 7) & 0xFF);
    for (final (List<int> bytes, String name, String words) in <(List<int>, String, String)>[
      (jet, 'old.lcb', 'Living Cookbook backup'),
      (noise, 'x.mz2', "MZ2 files can't be read yet"),
      (noise, 'x.crb', 'BigOven has no export file'),
      (noise, 'x.xyz', "We don't know this kind of file."),
      (<int>[], 'e.txt', 'That file is empty.'),
      ('%PDF-1.4 x'.codeUnits, 'e.pdf', 'not a recipe export'),
    ]) {
      await setUri(tester, file(bytes, name));
      await see(tester, words);
    }
    expect(await box(tester), isEmpty);
  });

  testScreen('dataWithoutRecipesOffersPlainText', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file('{"hello":[1,2,3]}'.codeUnits, 'x.json'));
    await see(tester, "Can't import this.");
    if (shownSub('Read it as plain text')) {
      await tap(tester, 'Read it as plain text');
      await tester.pump();
    }
    expect(await box(tester), isEmpty);
  });

  testScreen('aMissingFileSaysSo', (WidgetTester tester) async {
    await start(tester);
    await show(tester, Uri.file(p.join(dir.path, 'gone.zip')).toString());
    await see(tester, "We couldn't open that file.");
    expect(enabled('Choose a file'), isTrue);
  });

  testScreen('pickerOpensAnything_andAPickedFileIsRead', (WidgetTester tester) async {
    await start(tester);
    await show(tester, null);
    await see(tester, 'Choose a file');
    platform.file = Uri.parse(file(Files.paprika(<String>['Test Bread']), 'p.bin')).toFilePath();
    await tap(tester, 'Choose a file');
    expect(platform.filePicks, <List<String>>[
      <String>['*/*'],
    ]);
    await see(tester, 'Looks like Paprika, 1 recipe');
  });

  testScreen('closingThePreviewWritesNothing_andDropsTheCopy', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.paprika(<String>['Test Bread']), 'p.zip'));
    await see(tester, 'Test Bread');
    expect(copies(), isNotEmpty);
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    expect(closed, 1);
    // Kotlin: the activity closes, the ViewModel is cleared.
    await tester.pumpWidget(const SizedBox.shrink());
    await waitUntil(tester, () => copies().isEmpty, what: 'copies gone');
    expect(copies(), isEmpty);
    expect(await box(tester), isEmpty);
  });

  testScreen('recipeKeeper_restorePhotosIsHereToo', (WidgetTester tester) async {
    await start(tester);
    final List<int> bytes = Files.zip(<(String, List<int>)>[
      ('recipes.html', Files.recipeKeeperHtml()),
      ('images/${Files.frittataId}_0.jpg', Files.jpeg),
    ]);
    await show(tester, file(bytes, 'rk.zip'));
    await see(tester, 'Looks like Recipe Keeper, 3 recipes');
    await tap(tester, 'Import 3 recipes');
    await see(tester, 'Imported 3 recipes');
    await tap(tester, 'Done');
    Directory(p.join(dir.path, 'recipe-photos')).deleteSync(recursive: true);
    final Recipe before = (await box(tester)).firstWhere((Recipe it) => it.title == 'Test Garden Frittata');
    await setUri(tester, file(bytes, 'rk2.zip'));
    await see(tester, 'Restore photos for 1 recipe');
    await tap(tester, 'Restore photos for 1 recipe');
    await see(tester, '1 photo restored.');
    final Recipe after = (await box(tester)).firstWhere((Recipe it) => it.title == 'Test Garden Frittata');
    expect(File(after.photo!).readAsBytesSync(), Files.jpeg);
    expect(after.copyWith(photo: before.photo), before);
    expect((await box(tester)).length, 3);
  });

  testScreen('recentImportsCanBeUndoneLater', (WidgetTester tester) async {
    await start(tester);
    await show(tester, file(Files.paprika(<String>['Test Bread']), 'p.zip'));
    await see(tester, 'Import 1 recipe');
    await tap(tester, 'Import 1 recipe');
    await see(tester, 'Imported 1 recipe');
    await tap(tester, 'Done');
    await setUri(tester, null);
    await see(tester, 'Recent imports', ignoreCase: true);
    await see(tester, 'Paprika, 1 recipe');
    await shot(tester, '86-import-recent');
    await tap(tester, 'Undo');
    await see(tester, 'Take out 1 recipe?');
    await tap(tester, 'Keep');
    await tester.pumpAndSettle();
    expect((await box(tester)).length, 1);
    expect(find.bySemanticsLabel(RegExp('^Undo Paprika, 1 recipe')).evaluate().length, 1);
    await tap(tester, 'Undo');
    await see(tester, 'Take out 1 recipe?');
    await tap(tester, 'Take out');
    await see(tester, '1 recipe was taken out again.');
    expect(await box(tester), isEmpty);
  });

  // ---- without the screen: cancel while reading, process death, big files -----------------------------------------

  ImportFileController vm(ImportSavedState saved, String? u) {
    final ImportFileController m = ImportFileController(c, cacheDir: dir, filesDir: dir, saved: saved, initialUri: u);
    vms.add(m);
    return m;
  }

  Future<ImportFilePreview> ready(WidgetTester tester, ImportFileController m) async {
    await waitUntil(tester, () => m.state.value is ImportFilePreview, what: 'preview', timeout: const Duration(seconds: 30));
    return m.state.value as ImportFilePreview;
  }

  List<String> checkedTitles(ImportFilePreview s) => <String>[
        for (final ImportRow it in s.rows)
          if (s.checked.contains(it.key)) it.recipe.title,
      ];

  testScreen('cancellingWhileReadingLeavesNothing', (WidgetTester tester) async {
    await start(tester);
    final ImportFileController m = vm(<String, Object?>{}, file(Files.jsonLd(3000), 'big.json'));
    expect(m.state.value is ImportFileReading, isTrue);
    m.cancelReading();
    expect(m.state.value, const ImportFileStart());
    await waitUntil(tester, () => copies().isEmpty, what: 'copies gone', timeout: const Duration(seconds: 20));
    await tester.pump();
    expect(m.state.value, const ImportFileStart());
    expect(await box(tester), isEmpty);
  });

  testScreen('aBigFileIsReadWithoutHoldingTheMainThread', (WidgetTester tester) async {
    await start(tester);
    final String u = file(Files.jsonLd(3000), 'big.json');
    final Stopwatch t0 = Stopwatch()..start();
    final ImportFileController m = vm(<String, Object?>{}, u);
    expect(t0.elapsedMilliseconds < 1500, isTrue, reason: 'reading ran on the main thread');
    expect(m.state.value is ImportFileReading, isTrue);
    expect((await ready(tester, m)).rows.length, 3000);
    m.importChecked();
    expect(m.state.value, const ImportFileHandedOver());
    await waitUntil(tester, () => c.fileImports.run.value?.active == false,
        what: 'import done', timeout: const Duration(seconds: 60));
    expect(await tester.runAsync(c.data.recipes.count), 3000);
  });

  testScreen('afterProcessDeath_theFileIsReadAgain_withTheSameTicks_andNothingWritten', (WidgetTester tester) async {
    await start(tester);
    final ImportSavedState saved = <String, Object?>{};
    final ImportFileController first = vm(saved, file(Files.paprika(<String>['Test Bread', 'Test Buns']), 'p.zip'));
    final ImportRow buns = (await ready(tester, first)).rows.firstWhere((ImportRow it) => it.recipe.title == 'Test Buns');
    first.toggle(buns.key);
    final ImportFileController again = vm(Map<String, Object?>.of(saved), null);
    expect(checkedTitles(await ready(tester, again)), <String>['Test Bread']);
    expect(await box(tester), isEmpty);
  });

  testScreen('afterProcessDeath_whatWasUntickedIsNeverTickedBecauseItIsADuplicateNow', (WidgetTester tester) async {
    await start(tester);
    final ImportSavedState saved = <String, Object?>{};
    final ImportFileController first = vm(saved, file(Files.paprika(<String>['Test Bread', 'Test Buns']), 'p.zip'));
    first.toggle((await ready(tester, first)).rows.firstWhere((ImportRow it) => it.recipe.title == 'Test Buns').key);
    await tester.runAsync(() => c.data.recipes.save(const Recipe('mine', 'Test Buns')));
    final ImportFileController again = vm(Map<String, Object?>.of(saved), null);
    expect(checkedTitles(await ready(tester, again)), <String>['Test Bread']);
  });

  testScreen('aFailedChoiceHasAWayBack', (WidgetTester tester) async {
    await start(tester);
    final ImportFileController m = vm(<String, Object?>{}, file(Files.paprika(<String>['Test Bread']), 'p.zip'));
    await ready(tester, m);
    m.treatAs(ImportFormat.plainText);
    await waitUntil(tester, () => m.state.value is ImportFileRefused, what: 'refused', timeout: const Duration(seconds: 30));
    expect((m.state.value as ImportFileRefused).chosen, isTrue);
    m.treatAs(null);
    expect((await ready(tester, m)).headline, 'Looks like Paprika, 1 recipe');
  });

  testScreen('bigText_buttonsWrap', (WidgetTester tester) async {
    await start(tester, textScale: 2);
    await show(tester, file(Files.page, 'pie.html'));
    await see(tester, 'Not sure what this is');
    await shot(tester, '87-import-big-text');
    await tester.ensureVisible(find.text('Treat it as plain text'));
    await tester.pump();
    expect(find.bySemanticsLabel('Hide Test Page Pie'), findsOneWidget);
  });

  testScreen('afterProcessDeath_aConfirmedImportIsNotDoneTwice', (WidgetTester tester) async {
    await start(tester);
    final ImportSavedState saved = <String, Object?>{};
    final ImportFileController m = vm(saved, file(Files.paprika(<String>['Test Bread']), 'p.zip'));
    await ready(tester, m);
    m.importChecked();
    await waitUntil(tester, () => c.fileImports.run.value?.active == false,
        what: 'import done', timeout: const Duration(seconds: 30));
    final ImportFileController again = vm(Map<String, Object?>.of(saved), null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(again.state.value, const ImportFileStart());
    expect((await box(tester)).length, 1);
  });

  testScreen('leavingTheScreenDoesNotStopAConfirmedImport_andRecipesShowsIt', (WidgetTester tester) async {
    await start(tester);
    await pumpApp(tester, c, start: Routes.library, filesDir: dir, cacheDir: dir);
    final File f = File(Uri.parse(file(Files.paprika(<String>['Test Bread']), 'p.zip')).toFilePath());
    final ImportSession s =
        (RecipeFileImporter().open(f, 'p', Directory(p.join(dir.path, 'work'))) as ImportOutcomeReady).session;
    c.fileImports.start(ImportRequest(s, s.recipes, 0, 'Paprika, 1 recipe'));
    await see(tester, 'Imported 1 recipe');
    await tester.tap(find.text('See'));
    await see(tester, 'Undo this import');
    await tap(tester, 'Done');
    await waitUntil(tester, () => !shownSub('Undo this import'), what: 'summary gone', timeout: const Duration(seconds: 5));
    expect(shownSub('See'), isFalse);
  });

  testScreen('theAddSheetOffersIt', (WidgetTester tester) async {
    await start(tester);
    await pumpApp(tester, c, start: Routes.library, filesDir: dir, cacheDir: dir);
    await tester.pump();
    await waitForDescription(tester, 'Add a recipe');
    await tester.tap(find.bySemanticsLabel('Add a recipe'));
    await see(tester, 'Import from another app');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import from another app'));
    await see(tester, 'Choose a file');
  });

  testScreen('settingsOffersItToo', (WidgetTester tester) async {
    await start(tester);
    await pumpApp(tester, c, start: Routes.account, filesDir: dir, cacheDir: dir);
    await see(tester, 'From another app or a file');
    await tester.ensureVisible(find.text('From another app or a file'));
    await tester.pump();
    await tap(tester, 'From another app or a file');
    await see(tester, 'Choose a file');
  });

  testScreen('theOldRecipeKeeperScreenHandsOverWhatItCantRead', (WidgetTester tester) async {
    await start(tester);
    final String u = file(Files.copyMeThat, 'cmt.zip');
    await pumpApp(tester, c, start: Routes.importRecipeKeeper(u), filesDir: dir, cacheDir: dir);
    await see(tester, 'Try Import from another app');
    await tap(tester, 'Try Import from another app');
    await see(tester, 'Looks like Copy Me That, 1 recipe');
  });

  // ---- intents ----------------------------------------------------------------------------------------------------

  // Phase 6: the Share / Open with intake is wired (features/common/intake.dart IntakePolicy = Kotlin FileIntake.fileUriOf;
  // the intent's facts are what IntakeChannel.kt reads from an Intent). `context` = a package and its data folder.
  testScreen('fileIntentsAreRecognised_linksStayLinks_ownFilesAreRefused', (WidgetTester tester) async {
    const String pkg = 'digital.bluegrass.coquina.dev';
    final String dataDir = Directory(dir.path).resolveSymbolicLinksSync();
    const String stream = 'content://downloads/export';
    IntentFacts intent(String action, {String? type, String? text, String? stream, String? data}) => IntentFacts(
        action: action, type: type, text: text, stream: stream, data: data, packageName: pkg, ownDirs: <String>[dataDir]);
    IntentFacts send(String type, [String? text]) => intent(IntentFacts.actionSend, type: type, text: text, stream: stream);
    String? take(IntentFacts? i) => IntakePolicy.fileUriOf(i);
    for (final String it in <String>['application/zip', 'application/json', 'text/csv', 'text/plain', 'text/html']) {
      expect(take(send(it)), stream, reason: it);
    }
    expect(take(send('text/plain', 'Look https://example.com/pie')), isNull, reason: 'a shared page is a link');
    expect(take(intent(IntentFacts.actionSend, type: 'text/plain', text: 'https://example.com')), isNull);
    expect(take(intent(IntentFacts.actionView, type: 'application/json', data: stream)), stream);
    expect(take(intent(IntentFacts.actionView, data: 'coquina://join/ABCD2345')), isNull);
    expect(take(intent(IntentFacts.actionView, data: 'https://example.com/a.zip')), isNull);
    expect(take(null), isNull);
    final File own = File(p.join(dataDir, 'files', 'secret.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    expect(take(intent(IntentFacts.actionView, data: Uri.file(own.path).toString())), isNull);
    expect(take(intent(IntentFacts.actionSend, type: 'text/plain', stream: Uri.file(own.path).toString())), isNull);
    expect(take(intent(IntentFacts.actionView, data: '${Uri.file(own.parent.path)}/../files/secret.json')), isNull);
    expect(take(intent(IntentFacts.actionView, data: 'content://$pkg.provider/x')), isNull);
    // And the other way round: an ordinary file outside the app's storage is taken (Kotlin: isFile, not own).
    final Directory elsewhere = Directory.systemTemp.createTempSync('download-');
    addTearDown(() => elsewhere.deleteSync(recursive: true));
    final File download = File(p.join(elsewhere.path, 'export.zip'))..writeAsBytesSync(<int>[1, 2, 3]);
    final String downloadUri = Uri.file(download.path).toString();
    expect(take(intent(IntentFacts.actionView, type: 'application/zip', data: downloadUri)), downloadUri);
    expect(take(intent(IntentFacts.actionView, data: Uri.file(p.join(elsewhere.path, 'gone.zip')).toString())), isNull,
        reason: 'not a file');
  });

  // Phase 6: the Flutter manifest's MainActivity filters (copied from the Kotlin manifest), resolved by a port of
  // IntentFilter.match + PatternMatcher's simple glob (support/android_intents.dart) in place of Robolectric's
  // PackageManager.queryIntentActivities.
  testScreen('manifestOffersFilesButNeverWebAddressesOrEveryTextFile', (WidgetTester tester) async {
    final List<ManifestFilter> pm = activityFilters('android/app/src/main/AndroidManifest.xml');
    bool mine(String action, {String? type, String? data}) =>
        resolves(pm, action, type: type, data: data == null ? null : Uri.parse(data));
    const String send = 'android.intent.action.SEND';
    const String view = 'android.intent.action.VIEW';
    for (final String it in <String>['application/zip', 'application/json', 'text/csv', 'text/html', 'text/plain', 'application/octet-stream']) {
      expect(mine(send, type: it), isTrue, reason: it);
    }
    expect(mine(send, type: 'image/jpeg'), isFalse);
    expect(mine(view, type: 'application/zip', data: 'content://x/1'), isTrue);
    expect(mine(view, type: 'application/octet-stream', data: 'content://x/my.box.paprikarecipes'), isTrue);
    expect(mine(view, type: 'text/plain', data: 'content://x/1'), isFalse);
    expect(mine(view, type: 'application/octet-stream', data: 'content://x/app.apk'), isFalse);
    expect(mine(view, data: 'https://example.com/a.zip'), isFalse);
  });
}
