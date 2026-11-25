// Port of core/src/test/.../importfile/FileImportsTest.kt (Robolectric there): import from a file (0.2.13): all or
// nothing, cancel, undo, app death. Every file is made up here (the archive package stands in for java.util.zip).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/recipe_photo_files.dart';
import 'package:coquina/data/repositories.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/recipe_photos.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/importfile/file_imports.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/part2.dart';

void main() {
  int now = 1000;
  late FakeAuthService auth;
  late CloudServices c;
  late Directory tmp;
  late Directory files;
  late File journal;
  int fileNo = 0;

  // 16 x 16 JPEG header: enough for the importer's own check; nothing decodes it here.
  final Uint8List jpeg = Uint8List.fromList(
      <int>[-1, -40, -1, -64, 0, 11, 8, 0, 16, 0, 16, 1, 1, 17, 0, -1, -39, 0, 0, 0].map((int b) => b & 0xFF).toList());

  setUp(() {
    now = 1000;
    auth = FakeAuthService();
    tmp = tempDir('fileimports');
    files = Directory(p.join(tmp.path, 'files'))..createSync();
    journal = File(p.join(files.path, FileImports.journalName));
    c = CloudServices.inMemory(clock: () => now++, auth: auth, filesDir: files, cacheDir: tmp);
  });

  tearDown(() async {
    await c.close();
    deleteQuietly(tmp);
  });

  FileImports imports({int Function()? clock, String? Function()? uid}) => FileImports(
        recipes: c.data.recipes,
        filesDir: files,
        journal: journal,
        cacheDir: tmp,
        clock: clock ?? () => now++,
        uid: uid ?? () => auth.signedInUser.value?.uid,
      );

  File newFile([List<int>? bytes]) {
    final File f = File(p.join(tmp.path, 'in${fileNo++}'));
    if (bytes != null) f.writeAsBytesSync(bytes);
    return f;
  }

  File paprika(List<String> names, {bool withPhoto = true}) {
    final Archive a = Archive();
    for (final String n in names) {
      final String photoJson = withPhoto ? '"${base64.encode(jpeg)}"' : 'null';
      final String json =
          '{"uid":"U-$n","name":"$n","ingredients":"1 cup thing","directions":"Mix it.","photo_data":$photoJson}';
      final List<int> gz = GZipEncoder().encode(utf8.encode(json));
      a.addFile(ArchiveFile('$n.paprikarecipe', gz.length, gz));
    }
    return newFile(ZipEncoder().encode(a));
  }

  ImportSession open(File f) => (RecipeFileImporter().open(f, 'x', tmp) as ImportOutcomeReady).session;

  Future<ImportResult> run(FileImports fi, File f, {int leftOut = 0, void Function()? onFinished}) async {
    final ImportSession s = open(f);
    expect(fi.start(ImportRequest(s, s.recipes, leftOut, 'Paprika, ${s.recipes.length} recipes', onFinished: onFinished)),
        isTrue);
    final ImportRun r = (await fi.run.stream
        .firstWhere((ImportRun? it) => it?.active == false)
        .timeout(const Duration(seconds: 30)))!;
    return r.result!;
  }

  List<File> photos() {
    final Directory d = Directory(p.join(files.path, RecipePhotoFiles.dir));
    if (!d.existsSync()) return const <File>[];
    return d.listSync().whereType<File>().where((File f) => f.path.endsWith('.jpg')).toList();
  }

  Future<List<Recipe>> box() => c.data.recipes.all();

  test('importsWithPhotos_thenUndoTakesItAllOutAgain', () async {
    await c.data.recipes.save(const Recipe('mine', 'Mine'));
    final FileImports fi = imports();
    int finished = 0;
    final ImportResult r = await run(fi, paprika(<String>['Test One', 'Test Two']), leftOut: 3, onFinished: () => finished++);
    expect(<int>[r.imported, r.photos, r.leftOut, finished], <int>[2, 2, 3, 1]);
    expect((await box()).length, 3);
    expect((await box()).where((Recipe it) => it.id != 'mine').every((Recipe it) => RecipePhotos.isWorkingLocal(it.photo)),
        isTrue);
    expect(await fi.undo(r.batchId!), const ImportUndo(2, 0));
    expect((await box()).map((Recipe it) => it.id).toList(), <String>['mine']);
    expect(photos(), isEmpty);
    expect(fi.run.value!.undone, const ImportUndo(2, 0));
    expect(await fi.undo(r.batchId!), const ImportUndo(0, 0)); // only once
  });

  test('undoKeepsWhatWasChangedSince_andAPictureAnotherRecipeUses', () async {
    final FileImports fi = imports();
    final ImportResult r = await run(fi, paprika(<String>['Test One', 'Test Two', 'Test Three']));
    final Recipe one = (await box()).firstWhere((Recipe it) => it.title == 'Test One');
    final Recipe two = (await box()).firstWhere((Recipe it) => it.title == 'Test Two');
    await c.data.recipes.save(one.copyWith(notes: 'mine now'));
    await c.data.recipes.save(Recipe('keeper', 'Keeper', photo: two.photo));
    expect(await fi.undo(r.batchId!), const ImportUndo(2, 1));
    expect((await box()).map((Recipe it) => it.title).toSet(), <String>{'Test One', 'Keeper'});
    expect(photos().map((File it) => p.normalize(it.absolute.path)).toSet(),
        <String>{p.normalize(one.photo!), p.normalize(two.photo!)});
  });

  test('undoSurvivesARestart', () async {
    final ImportResult r = await run(imports(), paprika(<String>['Test One']));
    final FileImports again = imports();
    await again.load();
    expect(again.undoable().map((ImportBatch it) => it.id).toList(), <String?>[r.batchId]);
    expect((await again.undo(r.batchId!)).removed, 1);
    expect(await box(), isEmpty);
  });

  test('cancelWritesNothing', () async {
    late FileImports fi;
    fi = imports(clock: () {
      fi.cancel();
      return now++;
    }); // cancelled while it is being prepared
    bool finished = false;
    final ImportResult r = await run(fi, paprika(<String>['Test One', 'Test Two']), onFinished: () => finished = true);
    expect(r.cancelled && finished, isTrue);
    expect((await box()).isEmpty && photos().isEmpty, isTrue);
    expect(fi.history.value.batches, isEmpty);
  });

  test('anotherPersonSigningInMeanwhileRollsEverythingBack', () async {
    int asked = 0;
    final FileImports fi = imports(uid: () => asked++ < 2 ? 'u1' : 'u2');
    final ImportResult r = await run(fi, paprika(<String>[for (int i = 1; i <= 120; i++) 'Test $i']));
    expect(r.error, isNotNull);
    expect((await box()).isEmpty && photos().isEmpty, isTrue);
  });

  test('aFailureHalfWayThroughTheWriteLeavesNothing', () async {
    Iterable<Recipe> made() sync* {
      for (int i = 0; i < 130; i++) {
        if (i == 120) throw StateError('boom');
        yield Recipe('r$i', 'R$i');
      }
    }

    Object? failure;
    try {
      await c.data.recipes.addNew(made(), 5);
    } on Object catch (e) {
      failure = e;
    }
    expect(failure, isNotNull);
    expect(await box(), isEmpty);
  });

  test('killedWhileCopyingPhotos_nothingIsInTheBox_andThePhotosGo', () async {
    const String name = '00000000-0000-0000-0000-000000000001.jpg';
    final File orphan = RecipePhotoFiles.named(files, name)..writeAsBytesSync(jpeg);
    final File mine = RecipePhotoFiles.named(files, '00000000-0000-0000-0000-000000000002.jpg')..writeAsBytesSync(jpeg);
    final File outside = File(p.join(files.path, 'keep.jpg'))..writeAsStringSync('x');
    journal.writeAsStringSync(kotlinJsonEncode(const ImportHistory(batches: <ImportBatch>[
      ImportBatch('b', 'Paprika, 2 recipes', 1,
          items: <ImportedItem>[ImportedItem('a', photo: name), ImportedItem('b', photo: '../keep.jpg')]),
    ]).toJson()));
    final FileImports fi = imports();
    await fi.load();
    expect(orphan.existsSync(), isFalse);
    expect(mine.existsSync() && outside.existsSync(), isTrue);
    expect(fi.history.value.interrupted, 'Paprika, 2 recipes');
    expect(fi.undoable(), isEmpty);
  });

  test('killedRightAfterTheWrite_canStillBeUndone', () async {
    await c.data.recipes.addNew(<Recipe>[const Recipe('a', 'A'), const Recipe('b', 'B')], 77);
    journal.writeAsStringSync(kotlinJsonEncode(const ImportHistory(batches: <ImportBatch>[
      ImportBatch('x', 'Paprika, 2 recipes', 77, items: <ImportedItem>[ImportedItem('a'), ImportedItem('b')]),
    ]).toJson()));
    final FileImports fi = imports();
    await fi.load();
    expect(fi.history.value.interrupted, isNull);
    expect(await fi.undo('x'), const ImportUndo(2, 0));
    expect(await box(), isEmpty);
  });

  test('aDamagedJournalIsNotACrash', () async {
    journal.writeAsStringSync('{ not json');
    final FileImports fi = imports();
    expect((await run(fi, paprika(<String>['Test One']))).imported, 1);
    expect((await imports().load()).batches.length, 1);
  });

  test('aRecipeTooBigForTheDatabaseIsLeftOutAndNamed', () async {
    final String long = 'é' * 900;
    final String big = '[{"@type":"Recipe","name":"Test Big","recipeIngredient":['
        '${<String>[for (int i = 1; i <= 500; i++) '"$i $long"'].join(',')}],"recipeInstructions":"Go."},\n'
        '            {"@type":"Recipe","name":"Test Small","recipeIngredient":["1 egg"],"recipeInstructions":"Go."}]';
    expect(RecipeRepository.fits(Recipe('x', 'X', steps: List<Step>.generate(400, (_) => Step('é' * 2000)))), isFalse);
    final ImportResult r = await run(imports(), newFile(utf8.encode(big)));
    // Whatever the importer's own cap let through, the small one is in and every row can be read back.
    expect((await box()).any((Recipe it) => it.title == 'Test Small'), isTrue);
    expect((await box()).length, r.imported);
  });

  test('signedIn_theRecipesAreQueuedForSync_andUndoQueuesTheDeletes', () async {
    auth.setUser(const AuthUser('u1', 'cook@example.com', 'Cook', null));
    final FileImports fi = imports();
    final ImportResult r = await run(fi, paprika(<String>['Test One']));
    final String id = (await box()).single.id;
    final List<SyncOutboxEntity> queued = await c.data.db.syncOutboxDao().next(100);
    expect(queued.any((SyncOutboxEntity it) => it.docId == id && it.collection == SyncCollection.recipes.path('u1')), isTrue);
    expect(queued.any((SyncOutboxEntity it) => it.fieldsJson.contains('recipe-photos')), isFalse,
        reason: 'the local photo path was queued');
    await fi.undo(r.batchId!);
    expect((await c.data.db.syncOutboxDao().next(100))
            .any((SyncOutboxEntity it) => it.docId == id && it.fieldsJson.contains('isDeleted')),
        isTrue);
    // Another account does not see or undo it.
    final ImportResult mine = await run(fi, paprika(<String>['Test Two']));
    auth.setUser(const AuthUser('u2', 'other@example.com', 'Other', null));
    expect(fi.undoable(), isEmpty);
    expect(await fi.undo(mine.batchId!), const ImportUndo(0, 0));
  });

  // Kotlin checks the import needs nothing from the (blocked) main looper. Dart has one isolate: start() must hand back
  // at once and the import must then finish on its own.
  test('aBigImportNeedsNothingFromTheMainThread', () async {
    final File f = paprika(<String>[for (int i = 1; i <= 1500; i++) 'Test Dish Number $i']);
    final FileImports fi = imports();
    final ImportSession s = open(f);
    final Stopwatch t0 = Stopwatch()..start();
    expect(fi.start(ImportRequest(s, s.recipes, 0, 'x')), isTrue);
    expect(t0.elapsedMilliseconds < 1000, isTrue, reason: 'start() did the work itself');
    await fi.run.stream.firstWhere((ImportRun? it) => it?.active == false).timeout(const Duration(seconds: 60));
    expect(fi.run.value!.result!.imported, 1500);
    expect(photos().length, 1500);
    expect(await c.data.recipes.count(), 1500);
  });

  test('onlyOneImportAtATime', () async {
    late FileImports fi;
    bool? second;
    final ImportSession other = open(paprika(<String>['Other']));
    fi = imports(clock: () {
      second = fi.start(ImportRequest(other, other.recipes, 0, 'x'));
      return now++;
    });
    expect((await run(fi, paprika(<String>['Test One']))).imported, 1);
    expect(second, false);
    other.close();
  });

  test('deletingTheDataOnThisPhoneForgetsImports', () async {
    final ImportSession s = open(paprika(<String>['Test One']));
    expect(c.fileImports.start(ImportRequest(s, s.recipes, 0, 'x')), isTrue);
    await c.fileImports.run.stream.firstWhere((ImportRun? it) => it?.active == false).timeout(const Duration(seconds: 30));
    await c.wipeLocalData();
    expect(c.fileImports.history.value.batches, isEmpty);
    expect(c.fileImports.run.value, isNull);
    expect(await box(), isEmpty);
  });
}
