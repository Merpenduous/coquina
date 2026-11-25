// The smaller Phase 3 pieces: TidyStore's file, the sync outbox writer's rows, the recipe decoder, seeding, sample
// photos, the coquina_auth.xml reader, and the copies of Room's exported schemas.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/data/legacy_auth_prefs.dart';
import 'package:coquina/data/recipe_decoder.dart';
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/data/tidy_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/kotlin_db.dart';

void main() {
  late Directory dir;
  setUp(() => dir = newTemp('misc'));
  tearDown(() => deleteTemp(dir));

  group('TidyStore', () {
    // What Kotlin's default Json (encodeDefaults = false) writes for this TidyData: fields in declaration order,
    // defaults left out, Room's model JSON inside.
    const String kotlinText = '{"batches":[{"id":"b1","tool":"CLEAN_UP","label":"Clean up, 1 recipe","at":17,'
        '"uid":"u1","recipes":[{"before":{"id":"r1","title":"Soup"},"after":{"id":"r1","title":"Soup!"}}]},'
        '{"id":"b2","tool":"PANTRY","label":"Pantry","at":18,"pantry":[{"before":{"id":"p1","name":"Salt"}}],'
        '"repointed":[{"from":"a","to":"b","planIds":["e1"]}]}],"notDuplicates":["r1|r2"]}';

    test('reads a Kotlin tidy-up.json and writes the same text back', () async {
      final File f = File(p.join(dir.path, 'tidy-up.json'))..writeAsStringSync(kotlinText);
      final TidyStore store = TidyStore(f);
      final TidyData d = await store.load();
      expect(d.batches.map((UndoBatch b) => b.tool).toList(), <TidyTool>[TidyTool.cleanUp, TidyTool.pantry]);
      expect(d.batches[0].recipes.single.after.title, 'Soup!');
      expect(d.batches[1].pantry.single.after, isNull);
      expect(d.batches[1].repointed.single.planIds, <String>['e1']);
      expect(d.notDuplicates, <String>{'r1|r2'});
      await store.update((TidyData it) => it);
      // Key order inside a batch follows the Kotlin class (repointed before pantry), not the input text.
      final Map<String, Object?> written = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      expect(written, jsonDecode(kotlinText));
      expect(TidyData.fromJson(written), d);
      expect(File('${f.path}.tmp').existsSync(), isFalse);
    });

    test('keeps the newest maxBatches per account and tool; an unreadable file is an empty list', () async {
      final File f = File(p.join(dir.path, 'tidy-up.json'))..writeAsStringSync('not json');
      final TidyStore store = TidyStore(f);
      expect(await store.load(), const TidyData());
      await store.update((TidyData d) => d.copyWith(batches: <UndoBatch>[
            for (int i = 0; i < 60; i++) UndoBatch('o$i', TidyTool.organize, 'x', i),
            for (int i = 0; i < 3; i++) UndoBatch('d$i', TidyTool.duplicates, 'x', i),
            for (int i = 0; i < 55; i++) UndoBatch('u$i', TidyTool.organize, 'x', i, uid: 'u'),
          ]));
      final TidyData d = store.data.value;
      expect(d.batches.where((UndoBatch b) => b.tool == TidyTool.organize && b.uid == null).length, 50);
      expect(d.batches.where((UndoBatch b) => b.uid == 'u').length, 50);
      expect(d.batches.where((UndoBatch b) => b.tool == TidyTool.duplicates).length, 3);
      expect(d.batches.first.id, 'o0');
      await store.clear();
      expect(f.existsSync(), isFalse);
      expect(store.data.value, const TidyData());
    });
  });

  group('SyncOutboxWriter through the repositories', () {
    test('signed out: nothing is queued; signed in: only changed fields, doubles stay doubles', () async {
      final FakeAuthService auth = FakeAuthService();
      final DataContainer c = DataContainer.inMemory(auth: auth);
      try {
        await c.pantry.upsert(<PantryItem>[PantryItem('p1', 'Salt')]);
        expect(await c.db.syncOutboxDao().count(), 0);
        auth.setUser(const AuthUser('u1', null, null, null));
        await c.pantry.upsert(<PantryItem>[PantryItem('p2', 'Cumin', category: PantryCategory.spices)]);
        final SyncOutboxEntity created = (await c.db.syncOutboxDao().next(10)).single;
        expect(created.collection, 'users/u1/pantry');
        expect(created.docId, 'p2');
        expect(created.writerUid, 'u1');
        // The fixed test clock: PantryRepository.stamp() moves each write 1 ms past the last one (p1 took ...000).
        expect(created.createdAt, 1700000000001);
        expect(created.fieldsJson,
            '{"name":"Cumin","category":"SPICES","level":"FULL","note":null,"usesSinceRestock":0,"updatedAt":1700000000001,'
            '"fraction":1.0}');
        await c.db.syncOutboxDao().clear();
        await c.pantry.setLevel((await c.pantry.all()).firstWhere((PantryItem i) => i.id == 'p2'), PantryLevel.low);
        expect((await c.db.syncOutboxDao().next(10)).single.fieldsJson,
            '{"level":"LOW","updatedAt":1700000000002,"fraction":0.33}');
        await c.db.syncOutboxDao().clear();
        await c.pantry.delete('p2');
        expect((await c.db.syncOutboxDao().next(10)).single.fieldsJson, '{"isDeleted":true}');
      } finally {
        await c.close();
      }
    });

    test('a recipe photo on this phone is never queued; photoRef is not part of a whole-row upload', () async {
      final DataContainer c = DataContainer.inMemory(auth: FakeAuthService(initialUser: const AuthUser('u1', null, null, null)));
      try {
        await c.recipes.save(const Recipe('r1', 'Soup', photo: '/data/user/0/digital.bluegrass.coquina/files/recipe-photos/a.jpg',
            photoRef: 'users/u1/recipes/r1/x.jpg'));
        final Map<String, Object?> fields =
            jsonDecode((await c.db.syncOutboxDao().next(10)).single.fieldsJson) as Map<String, Object?>;
        expect(fields.containsKey('photo'), isFalse);
        expect(fields.containsKey('photoRef'), isFalse);
        expect(fields['title'], 'Soup');
        expect(fields.containsKey('id'), isFalse);
      } finally {
        await c.close();
      }
    });
  });

  test('RecipeDecoder decodes only the rows whose JSON changed', () async {
    final RecipeDecoder d = RecipeDecoder();
    const RecipeEntity a = RecipeEntity('a', 'my-box', 'A', 'a ', false, '{"id":"a","title":"A"}', 0, 0);
    const RecipeEntity b = RecipeEntity('b', 'my-box', 'B', 'b ', false, '{"id":"b","title":"B"}', 0, 0);
    final List<Recipe> first = await d.decode(<RecipeEntity>[a, b]);
    expect(d.decodes, 2);
    final List<Recipe> second =
        await d.decode(<RecipeEntity>[a, const RecipeEntity('b', 'my-box', 'B', 'b ', false, '{"id":"b","title":"B2"}', 0, 0)]);
    expect(d.decodes, 3);
    expect(identical(first[0], second[0]), isTrue);
    expect(second[1].title, 'B2');
  });

  group('seeding', () {
    test('the samples keep their ids, fixed old stamp and name-based photo URIs', () {
      expect(SampleRecipes.all().map((Recipe r) => r.id).toList(),
          <String>['sample-tomato-soup', 'sample-shakshuka', 'sample-banana-bread', 'sample-biscuits']);
      expect(SampleRecipes.starters().length, 3);
      for (final Recipe r in SampleRecipes.all()) {
        expect(r.createdAt, 1);
        expect(r.updatedAt, 1);
        expect(r.ingredients, isNotEmpty);
      }
      expect(SampleRecipes.all().first.photo, 'android.resource://digital.bluegrass.coquina/drawable/sample_tomato_soup');
      expect(SampleRecipes.all().last.photo, isNull);
      expect(SamplePhotos.isSample('android.resource://digital.bluegrass.coquina.dev/drawable/sample_shakshuka'), isTrue);
      expect(SamplePhotos.isSample('android.resource://digital.bluegrass.coquina/drawable/other'), isFalse);
      expect(SamplePhotos.isSample('https://x/drawable/sample_shakshuka'), isFalse);
      expect(SamplePhotos.creditFor(SamplePhotos.uri('sample_banana_bread'))!.line, 'Photo: Polina Tankilevitch on Pexels');
      expect(SamplePhotos.assetFor(SamplePhotos.uri('sample_tomato_soup')), 'assets/samples/sample_tomato_soup.webp');
    });

    test('seeds once, only into an empty box, and only after first run for seedIfNeeded', () async {
      final InMemorySettings settings = InMemorySettings();
      final DataContainer c = DataContainer.inMemory(settings: settings);
      try {
        await c.seedIfNeeded();
        expect(await c.recipes.count(), 0, reason: 'first run not done');
        final List<Recipe> seeded = await c.seedFirstRunSamples();
        expect(seeded.map((Recipe r) => r.id).toList(), <String>['sample-tomato-soup', 'sample-shakshuka', 'sample-banana-bread']);
        expect(seeded.first.updatedAt, 1, reason: 'saveAll keeps the samples\' own stamp');
        expect(await settings.isSeeded(), isTrue);
        await c.recipes.delete('sample-shakshuka');
        expect((await c.seedFirstRunSamples()).length, 2, reason: 'never re-seeds a deleted sample');
      } finally {
        await c.close();
      }
    });
  });

  test('coquina_auth.xml reads, writes and clears in Android\'s format', () {
    final File f = File(p.join(dir.path, 'shared_prefs', 'coquina_auth.xml'));
    expect(LegacyAuthPrefs.read(f), const LegacyAuthPrefs());
    LegacyAuthPrefs.write(f, const LegacyAuthPrefs(signedInBefore: true, lastSignInProblem: 'Error <10> & "x"'));
    expect(LegacyAuthPrefs.read(f), const LegacyAuthPrefs(signedInBefore: true, lastSignInProblem: 'Error <10> & "x"'));
    LegacyAuthPrefs.clear(f);
    expect(f.readAsStringSync(), "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map />\n");
    expect(LegacyAuthPrefs.read(f), const LegacyAuthPrefs());
  });

  test('the Room schema copies match the frozen Kotlin tree', () {
    final Directory kotlin = Directory(
        '../android/core/schemas/digital.bluegrass.coquina.core.data.RecipeDatabase');
    if (!Directory('../android').existsSync()) {
      markTestSkipped('Kotlin tree not present on this machine');
      return;
    }
    for (int v = 1; v <= 6; v++) {
      final String want = File(p.join(kotlin.path, '$v.json')).readAsStringSync().replaceAll('\r', '');
      final String got = File('test/data/fixtures/room_schemas/$v.json').readAsStringSync().replaceAll('\r', '');
      expect(got, want, reason: '$v.json');
    }
  });
}
