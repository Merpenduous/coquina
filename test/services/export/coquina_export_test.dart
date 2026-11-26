// Todd's change (1.0.15): "Make a Coquina export." Round trip of a .coquina through the real export and the real
// Import from a file (ImportFileController -> RecipeFileImporter -> FileImports): every field comes back, photos come
// back as files, a second import adds nothing, the optional parts follow their ticks, and a newer or broken file is
// refused politely.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/recipe_photos.dart';
import 'package:coquina/features/importfile/import_file_controller.dart';
import 'package:coquina/importer/file/coquina_box.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/export/coquina_export.dart';
import 'package:coquina/importer/file/imported_recipe_mapper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/part2.dart';

// 16 x 16 JPEG header: enough for the importer's own check; nothing decodes it here.
final Uint8List _jpeg = Uint8List.fromList(
    <int>[-1, -40, -1, -64, 0, 11, 8, 0, 16, 0, 16, 1, 1, 17, 0, -1, -39, 0, 0, 0].map((int b) => b & 0xFF).toList());

void main() {
  int now = 1000000;
  late Directory tmp;
  final List<CloudServices> clouds = <CloudServices>[];
  final List<ImportFileController> vms = <ImportFileController>[];

  setUp(() {
    now = 1000000;
    tmp = tempDir('coquina_export');
  });

  tearDown(() async {
    for (final ImportFileController m in vms) {
      m.dispose();
    }
    vms.clear();
    for (final CloudServices c in clouds) {
      await c.close();
    }
    clouds.clear();
    deleteQuietly(tmp);
  });

  (CloudServices, Directory) phone(String name) {
    final Directory files = Directory(p.join(tmp.path, name, 'files'))..createSync(recursive: true);
    final Directory cache = Directory(p.join(tmp.path, name, 'cache'))..createSync(recursive: true);
    final CloudServices c =
        CloudServices.inMemory(clock: () => now++, auth: FakeAuthService(), filesDir: files, cacheDir: cache);
    clouds.add(c);
    return (c, files);
  }

  File photoFile(Directory files, String name) {
    final Directory d = Directory(p.join(files.path, 'recipe-photos'))..createSync(recursive: true);
    return File(p.join(d.path, name))..writeAsBytesSync(_jpeg);
  }

  /// A box with a bit of everything: unicode, fractions, stars, notes, tags, courses, ease, a photo, cooks.
  Future<List<Recipe>> fill(CloudServices c, Directory files) async {
    final File pic = photoFile(files, 'a.jpg');
    final File cookPic = File(p.join(files.path, 'cook-photos', 'c.jpg'))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(_jpeg);
    final List<Ingredient> ings = <Ingredient>[
      IngredientParser.parse('1 ½ cups sugar', null),
      IngredientParser.parse('2/3 cup crème fraîche, cold', 'For the topping'),
      IngredientParser.parse('a pinch of fleur de sel', null),
    ];
    final Recipe a = await c.data.recipes.save(Recipe(
      'r-creme',
      'Crème brûlée ½ batch 🍮',
      description: 'Silky, wobbly, très bon. 日本語も。',
      photo: pic.path,
      prepMinutes: 20,
      cookMinutes: 40,
      servings: 4,
      sourceUrl: 'https://example.com/creme',
      sourceName: 'Example Kitchen',
      ingredients: ings,
      steps: <Step>[const Step('Heat the cream.'), const Step('Bake at 150 °C.', section: 'Bake')],
      simplifiedSteps: <Step>[const Step('Heat, then bake.')],
      tags: const <String>['dessert', 'français'],
      courses: const <Course>[Course.dinner, Course.snacks],
      favorite: true,
      rating: 4,
      notes: 'Grandma’s — use the blue dish.\nLine two.',
      createdAt: 500,
    ));
    await c.data.recipes.logCook(
        CookLog('cook-1', a.id, 777000, rating: 5, note: 'Perfect 👍', photo: Uri.file(cookPic.path).toString()),
        ease: 4);
    await c.data.recipes.logCook(CookLog('cook-2', a.id, 888000, note: 'Second time'));
    final Recipe b = await c.data.recipes.save(const Recipe('r-web', 'Weeknight chili',
        photo: 'https://example.com/chili.jpg', yieldText: 'Makes 8 bowls', tags: <String>['spicy'], createdAt: 600));
    final Recipe d = await c.data.recipes.save(Recipe('r-plain', 'Plain toast',
        ingredients: <Ingredient>[IngredientParser.parse('1 slice bread', null)], createdAt: 700));
    await c.data.plan.upsertAll(<PlanEntry>[
      PlanEntry('plan-1', 20500, PlanKind.recipe, a.title, recipeId: a.id, servings: 2),
      const PlanEntry('plan-2', 20501, PlanKind.note, 'Pizza night', note: 'Order in'),
    ]);
    await c.data.pantry.upsert(<PantryItem>[PantryItem('pan-1', 'Flour', level: PantryLevel.low)]);
    await c.data.grocery.addItems(<GroceryItem>[const GroceryItem('g-1', 'milk', 'Milk', manual: true)]);
    return <Recipe>[(await c.data.recipes.get(a.id))!, b, d];
  }

  Future<String> export(CloudServices c, {CoquinaExportOptions options = const CoquinaExportOptions()}) async {
    final CoquinaExportJob job = await CoquinaExport.gather(c.data,
        dir: tmp,
        now: DateTime(2026, 11, 26, 9),
        app: '1.0.15 (115)',
        options: options,
        stores: () async => <String, Object?>{
              'book': <String, Object?>{
                'stores': <String>['Kroger', 'Meijer']
              },
              'history': <String>['milk'],
            });
    final List<int> seen = <int>[];
    await CoquinaExport.write(job, inPlace: true, progress: (int done, int total) => seen.add(done));
    expect(seen.last, job.recipes.length);
    // Copied away: the next gather clears the exports folder.
    final File out = File(p.join(tmp.path, 'out-${now++}.coquina'))..writeAsBytesSync(File(job.outPath).readAsBytesSync());
    expect(p.basename(job.outPath), 'Coquina-2026-11-26.coquina');
    return out.path;
  }

  /// Import from a file, all ticked rows, to its end. Answers the preview it showed.
  Future<ImportFilePreview> import(CloudServices c, Directory files, String path) async {
    final ImportFileController vm =
        ImportFileController(c, cacheDir: Directory(p.join(files.parent.path, 'cache')), filesDir: files,
            initialUri: Uri.file(path).toString());
    vms.add(vm);
    final ImportFilePreview preview =
        await eventuallyValue(() => vm.state.value is ImportFilePreview ? vm.state.value as ImportFilePreview : null);
    if (preview.checked.isEmpty) return preview;
    vm.importChecked();
    await eventuallyValue(() => c.fileImports.run.value?.result);
    c.fileImports.dismiss();
    return preview;
  }

  Map<String, Object?> comparable(Recipe r) =>
      Map<String, Object?>.of(r.toJson())..remove('photo')..remove('photoRef')..remove('updatedAt');

  test('roundTripKeepsEveryFieldAndPhotosAndASecondImportAddsNothing', () async {
    final (CloudServices a, Directory aFiles) = phone('a');
    final List<Recipe> before = await fill(a, aFiles);
    final String file = await export(a);

    final (CloudServices b, Directory bFiles) = phone('b');
    final ImportFilePreview preview = await import(b, bFiles, file);
    expect(preview.format, ImportFormat.coquina);
    expect(preview.headline, 'Looks like a Coquina export, 3 recipes');
    expect(preview.checked.length, 3);

    final List<Recipe> after = await b.data.recipes.all();
    expect(after.length, 3);
    for (final Recipe r in before) {
      final Recipe got = after.firstWhere((Recipe it) => it.id == r.id);
      expect(comparable(got), comparable(r), reason: r.title);
    }
    final Recipe creme = after.firstWhere((Recipe it) => it.id == 'r-creme');
    expect(creme.cookedCount, 2);
    expect(creme.easeRating, 4);
    expect(creme.rating, 5); // the cook's 5 stars, as on the first phone
    expect(creme.ingredients.first.amount, before.first.ingredients.first.amount);
    // The photo is a file on this phone again, with the same bytes.
    expect(RecipePhotos.isWorkingLocal(creme.photo), isTrue, reason: creme.photo);
    expect(RecipePhotos.fileOf(creme.photo)!.readAsBytesSync(), _jpeg);
    expect(p.isWithin(bFiles.path, RecipePhotos.fileOf(creme.photo)!.path), isTrue);
    expect(after.firstWhere((Recipe it) => it.id == 'r-web').photo, 'https://example.com/chili.jpg');
    expect(after.firstWhere((Recipe it) => it.id == 'r-plain').photo, isNull);

    final List<CookLog> cooks = await b.data.recipes.allCooks();
    expect(cooks.map((CookLog it) => it.id), <String>['cook-1', 'cook-2']);
    expect(cooks.first.recipeId, 'r-creme');
    expect(cooks.first.rating, 5);
    expect(cooks.first.note, 'Perfect 👍');
    expect(cooks.first.cookedAt, 777000);
    expect(RecipePhotos.isWorkingLocal(cooks.first.photo), isTrue, reason: cooks.first.photo);
    expect(RecipePhotos.fileOf(cooks.first.photo)!.readAsBytesSync(), _jpeg);
    expect(cooks[1].photo, isNull);
    // Nothing optional was ticked.
    expect(await b.data.plan.range(longMinValue, longMaxValue), isEmpty);
    expect(await b.data.pantry.all(), isEmpty);
    expect(await b.data.grocery.all(), isEmpty);

    // The same file again: every recipe is already here, so nothing starts ticked and nothing is added.
    final ImportFilePreview again = await import(b, bFiles, file);
    expect(again.facts.inBox, 3);
    expect(again.checked, isEmpty);
    expect((await b.data.recipes.all()).length, 3);
    expect((await b.data.recipes.allCooks()).length, 2);
  });

  test('sameTitleAndIngredientsUnderAnotherIdIsADuplicate', () async {
    final (CloudServices a, Directory aFiles) = phone('a');
    await fill(a, aFiles);
    final String file = await export(a);
    final (CloudServices b, Directory bFiles) = phone('b');
    await b.data.recipes.save(Recipe('other-id', 'Plain toast',
        ingredients: <Ingredient>[IngredientParser.parse('1 slice bread', null)]));
    final ImportFilePreview preview = await import(b, bFiles, file);
    final ImportRow toast = preview.rows.firstWhere((ImportRow it) => it.recipe.title == 'Plain toast');
    expect(toast.duplicate, isA<ImportDuplicateInBox>());
    expect(preview.checked.length, 2);
    expect((await b.data.recipes.all()).where((Recipe it) => it.title == 'Plain toast').length, 1);
  });

  test('planPantryAndGroceryAreInTheFileOnlyWhenTicked', () async {
    final (CloudServices a, Directory aFiles) = phone('a');
    await fill(a, aFiles);

    final String bare = await export(a);
    final Archive z0 = ZipDecoder().decodeBytes(File(bare).readAsBytesSync());
    final Set<String> names0 = <String>{for (final ArchiveFile f in z0) f.name};
    expect(names0, containsAll(<String>['manifest.json', 'recipes.json', 'cooks.json']));
    expect(names0.intersection(<String>{'plan.json', 'pantry.json', 'grocery.json', 'stores.json'}), isEmpty);
    expect(names0.where((String n) => n.startsWith('photos/')).length, 2);
    final Map<String, Object?> manifest =
        jsonDecode(utf8.decode(z0.findFile('manifest.json')!.content)) as Map<String, Object?>;
    expect(manifest['format'], 'coquina');
    expect(manifest['version'], 1);
    expect(manifest['app'], '1.0.15 (115)');
    expect(manifest['exportedAt'], isA<String>());

    final String full =
        await export(a, options: const CoquinaExportOptions(plan: true, pantry: true, grocery: true));
    final Archive z1 = ZipDecoder().decodeBytes(File(full).readAsBytesSync());
    expect(<String>{for (final ArchiveFile f in z1) f.name},
        containsAll(<String>['plan.json', 'pantry.json', 'grocery.json', 'stores.json']));

    final (CloudServices b, Directory bFiles) = phone('b');
    final ImportFilePreview preview = await import(b, bFiles, full);
    expect(preview.warnings.join(), contains('meal plan, pantry, grocery list and stores'));
    final List<PlanEntry> plan = await b.data.plan.range(longMinValue, longMaxValue);
    expect(plan.map((PlanEntry it) => it.id).toSet(), <String>{'plan-1', 'plan-2'});
    expect(plan.firstWhere((PlanEntry it) => it.id == 'plan-1').recipeId, 'r-creme');
    expect((await b.data.pantry.all()).single.name, 'Flour');
    expect((await b.data.grocery.all()).single.name, 'Milk');

    // A second import adds none of them again.
    await b.data.recipes.delete('r-plain'); // one new recipe, so the import runs
    await import(b, bFiles, full);
    expect((await b.data.plan.range(longMinValue, longMaxValue)).length, 2);
    expect((await b.data.pantry.all()).length, 1);
    expect((await b.data.grocery.all()).length, 1);

    // The bare file brings none of them.
    final (CloudServices c, Directory cFiles) = phone('c');
    await import(c, cFiles, bare);
    expect(await c.data.plan.range(longMinValue, longMaxValue), isEmpty);
    expect(await c.data.pantry.all(), isEmpty);
    expect(await c.data.grocery.all(), isEmpty);
  });

  ImportOutcome open(List<int> bytes, String name) {
    final File f = File(p.join(tmp.path, name))..writeAsBytesSync(bytes);
    final Directory work = Directory(p.join(tmp.path, 'work'))..createSync(recursive: true);
    final ImportOutcome o = RecipeFileImporter().open(f, name, work);
    if (o is ImportOutcomeReady) o.session.close();
    return o;
  }

  List<int> zipOf(Map<String, String> entries) {
    final Archive a = Archive();
    entries.forEach((String n, String s) => a.addFile(ArchiveFile.bytes(n, utf8.encode(s))));
    return ZipEncoder().encodeBytes(a);
  }

  test('aNewerVersionIsRefusedPolitely', () {
    final ImportOutcome o = open(
        zipOf(<String, String>{
          'manifest.json': '{"format":"coquina","version":2,"exportedAt":"2027-01-01T00:00:00.000Z"}',
          'recipes.json': '[{"id":"x","title":"Future soup"}]',
        }),
        'Coquina-2027-01-01.coquina');
    expect(o, isA<ImportOutcomeRefused>());
    expect((o as ImportOutcomeRefused).reason, RefusalReason.newerCoquina);
    expect(o.message, 'This file is from a newer Coquina. Update the app and try again.');
    expect(o.canTreatAsText, isFalse);
  });

  test('recognisedByItsManifestWhateverItIsCalled', () {
    final ImportOutcome o = open(
        zipOf(<String, String>{
          'manifest.json': '{"format":"coquina","version":1}',
          'recipes.json': '[{"id":"x","title":"Soup","rating":3}]',
        }),
        'backup.zip');
    expect(o, isA<ImportOutcomeReady>());
  });

  test('aCorruptFileGivesAFriendlyRefusal', () async {
    // Not a zip at all.
    final ImportOutcome junk = open(List<int>.generate(4000, (int i) => (i * 37) & 0xFF), 'Coquina-2026-11-26.coquina');
    expect((junk as ImportOutcomeRefused).reason, RefusalReason.damaged);
    // A real export cut in half.
    final (CloudServices a, Directory aFiles) = phone('a');
    await fill(a, aFiles);
    final List<int> real = File(await export(a)).readAsBytesSync();
    final ImportOutcome cut = open(real.sublist(0, real.length ~/ 2), 'Coquina-cut.coquina');
    expect(cut, isA<ImportOutcomeRefused>());
    expect((cut as ImportOutcomeRefused).message, isNotEmpty);
    // A zip with a manifest and garbage for recipes.
    final ImportOutcome garbage = open(
        zipOf(<String, String>{'manifest.json': '{"format":"coquina","version":1}', 'recipes.json': '{not json'}),
        'x.coquina');
    expect((garbage as ImportOutcomeRefused).reason, RefusalReason.damaged);
    // A .coquina zip without a manifest.
    final ImportOutcome noManifest = open(zipOf(<String, String>{'a.txt': 'hello'}), 'y.coquina');
    expect((noManifest as ImportOutcomeRefused).reason, RefusalReason.damaged);
    expect(noManifest.message, "That file is damaged or cut short, so we couldn't open it.");
  });

  test('cancelDeletesTheHalfWrittenFile', () async {
    final (CloudServices a, Directory aFiles) = phone('a');
    await fill(a, aFiles);
    final CoquinaExportJob job = await CoquinaExport.gather(a.data, dir: tmp, now: DateTime(2026, 11, 26), app: 'x');
    final CoquinaExportRun run = CoquinaExportRun();
    await expectLater(
        CoquinaExport.write(job, inPlace: true, run: run, progress: (int done, int total) {
          if (done == 1) run.cancel();
        }),
        throwsA(isA<CoquinaExportCancelled>()));
    expect(File(job.outPath).existsSync(), isFalse);
  });

  test('theFileIsWrittenInAnotherIsolateOutsideTests', () async {
    final (CloudServices a, Directory aFiles) = phone('a');
    await fill(a, aFiles);
    final CoquinaExportJob job = await CoquinaExport.gather(a.data, dir: tmp, now: DateTime(2026, 11, 26), app: 'x');
    final List<int> seen = <int>[];
    final CoquinaWriteResult r =
        await CoquinaExport.write(job, inPlace: false, progress: (int done, int total) => seen.add(done));
    expect(r.recipes, 3);
    expect(r.cooks, 2);
    expect(r.photos, 2);
    expect(seen.last, 3);
    expect(File(job.outPath).lengthSync(), r.bytes);
    expect(CoquinaBox.fileName(DateTime(2026, 1, 5)), 'Coquina-2026-01-05.coquina');
  });
}
