// Port of core/src/test/.../sync/EchoAndTapTest.kt (14 tests): 0.2.11 one timestamp per write, echoes that change
// nothing write nothing, and fast taps in a row all count.
import 'dart:io';

import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  /// Every reading is later than the last, like a real phone's clock over a slow write.
  late int ticking;
  late int step;
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late SyncRig rig;
  const String pantry = 'users/u1/pantry';

  int addAndGet(int d) => ticking += d;

  setUp(() {
    ticking = 1000000;
    step = 7;
    rig = SyncRig(containerClock: () => addAndGet(step), syncClock: () => ticking);
  });
  tearDown(() => rig.close());

  Future<void> signIn() => rig.signIn(user);
  Future<void> sql(String s) => rig.c.db.customStatement(s);

  Future<void> countWritesTo(String table) async {
    await sql('CREATE TABLE writes_seen (n INTEGER)');
    await sql('CREATE TRIGGER seen_u AFTER UPDATE ON $table BEGIN INSERT INTO writes_seen VALUES (1); END');
    await sql('CREATE TRIGGER seen_i AFTER INSERT ON $table BEGIN INSERT INTO writes_seen VALUES (1); END');
  }

  Future<int> writes() async => (await rig.c.db.customSelect('SELECT COUNT(*) AS n FROM writes_seen').getSingle()).read<int>('n');

  PantryItem cumin() => PantryItem('cumin', 'Cumin', category: PantryCategory.spices);
  Future<PantryItem> local() async => (await rig.c.pantry.all()).singleWhere((PantryItem it) => it.id == 'cumin');
  Future<int> lastQueuedAt() async => (await rig.c.db.syncOutboxDao().next(50)).last.createdAt;
  String content(StampedDoc? d, String f) => (d!.fields[f]! as JsonPrimitive).content;

  // ------------------------------------------------------------------ one timestamp

  test('rowAndQueuedWriteCarryTheSameTime', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await lastQueuedAt(), (await local()).updatedAt);
    final Recipe saved = await rig.c.recipes.save(const Recipe('', 'Chili'));
    expect(await lastQueuedAt(), saved.updatedAt);
    final LocalSyncStore store = LocalSyncStore(rig.c.db);
    await rig.c.plan.upsert(const PlanEntry('e1', 20000, PlanKind.note, 'Out'));
    expect(await lastQueuedAt(), (await store.row(SyncCollection.plan, 'e1'))!.updatedAt);
    await rig.c.grocery.addItems(const <GroceryItem>[GroceryItem('g1', 'egg', 'Eggs')]);
    expect(await lastQueuedAt(), (await store.row(SyncCollection.grocery, 'g1'))!.updatedAt);
    await rig.c.pantry.delete('cumin');
    expect(await lastQueuedAt(), (await store.row(SyncCollection.pantry, 'cumin'))!.updatedAt);
    await rig.c.recipes.delete(saved.id);
    expect(await lastQueuedAt(), (await store.row(SyncCollection.recipes, saved.id))!.updatedAt);
  });

  // ------------------------------------------------------------------ echoes

  test('ourOwnEchoNeverRewritesTheRow', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    await rig.c.pantry.tap(await local());
    expect(await rig.sync.drainOnce(), isTrue);
    final PantryItem before = await local();
    await countWritesTo('pantry');
    for (int i = 0; i < 5; i++) {
      await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    }
    expect(await rig.sync.pullAll(), isTrue);
    expect(await writes(), 0);
    expect(await local(), before);
  });

  test('aRowLeftAheadByAnOlderVersionSettles', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    await sql('UPDATE pantry SET updatedAt = updatedAt + 9'); // what 0.2.10 left behind
    await countWritesTo('pantry');
    for (int i = 0; i < 5; i++) {
      await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    }
    expect(await writes(), 0);
  });

  /// The server's stamps run later than the field it carries (an older phone wrote it): applied once, then quiet.
  test('anOlderPhonesWriteIsAppliedOnce', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    final int at = addAndGet(5000);
    rig.fake.remoteWrite(pantry, 'cumin',
        StampedDoc.stamped(<String, JsonElement>{'level': JsonPrimitive('LOW'), 'updatedAt': JsonPrimitive(at - 8)}, at));
    await countWritesTo('pantry');
    for (int i = 0; i < 5; i++) {
      await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    }
    expect((await local()).level, PantryLevel.low);
    expect(await writes(), 1);
  });

  test('lastWriteStillWins_bothWays', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    // Newer on the server.
    final int later = addAndGet(50);
    rig.fake.remoteWrite(pantry, 'cumin', StampedDoc.stamped(<String, JsonElement>{'note': JsonPrimitive('theirs')}, later));
    await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    expect((await local()).note, 'theirs');
    // Newer here, queued: an older server value must not come back over it.
    addAndGet(50);
    await rig.c.pantry.upsert(<PantryItem>[(await local()).copyWith(note: 'mine')]);
    await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    expect((await local()).note, 'mine');
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(pantry, 'cumin'), 'note'), 'mine');
    // Newer on the server than our queued write: the server's stays.
    await rig.c.pantry.upsert(<PantryItem>[(await local()).copyWith(note: 'mine again')]);
    rig.fake.remoteWrite(
        pantry, 'cumin', StampedDoc.stamped(<String, JsonElement>{'note': JsonPrimitive('theirs again')}, addAndGet(10000)));
    expect(await rig.sync.drainOnce(), isTrue);
    expect((await local()).note, 'theirs again');
  });

  test('aWholeSnapshotIsAppliedInBatches_andABadDocIsSkipped', () async {
    await signIn();
    for (int i = 0; i < 130; i++) {
      rig.fake.remoteWrite(
        pantry,
        'r$i',
        StampedDoc.stamped(
            i == 60
                ? <String, JsonElement>{'level': JsonPrimitive('nonsense')}
                : <String, JsonElement>{'name': JsonPrimitive('Thing $i'), 'level': JsonPrimitive('HALF')},
            5),
      );
    }
    expect(await rig.sync.pullAll(), isTrue);
    expect((await rig.c.pantry.all()).length, 129);
    await countWritesTo('pantry');
    expect(await rig.sync.pullAll(), isTrue);
    expect(await writes(), 0);
  });

  /// The listeners' path: a local tap during a big snapshot is neither lost nor overwritten.
  test('tapsDuringABigSnapshotSurvive', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    for (int i = 0; i < 200; i++) {
      (rig.fake.docs[pantry] ??= <String, StampedDoc>{})['r$i'] =
          StampedDoc.stamped(<String, JsonElement>{'name': JsonPrimitive('Thing $i')}, 5);
    }
    final Future<bool> pull = rig.sync.pullAll();
    final Future<void> taps = () async {
      for (int i = 0; i < 2; i++) {
        await rig.c.pantry.tap(await local());
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }();
    await Future.wait(<Future<Object?>>[pull, taps]);
    expect((await local()).level, PantryLevel.low);
    expect((await rig.c.pantry.all()).length, 201);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(pantry, 'cumin'), 'level'), 'LOW');
  });

  /// A copy read before our own push but applied after it (a long pull) must not put the old value back.
  test('anOutOfDateServerCopyIsIgnored', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    final StampedDoc old = rig.fake.doc(pantry, 'cumin')!;
    await rig.c.pantry.tap(await local());
    expect(await rig.sync.drainOnce(), isTrue);
    await rig.sync.applyRemote(pantry, 'cumin', old);
    expect((await local()).level, PantryLevel.half);
    // The next real change is taken.
    rig.fake.remoteWrite(pantry, 'cumin', StampedDoc.stamped(<String, JsonElement>{'level': JsonPrimitive('LOW')}, addAndGet(50)));
    await rig.sync.applyRemote(pantry, 'cumin', rig.fake.doc(pantry, 'cumin')!);
    expect((await local()).level, PantryLevel.low);
  });

  /// A change from another phone landing in the middle of a local edit is neither lost nor queued back as old.
  test('aRecipeEditAndASyncedChangeBothSurvive', () async {
    await signIn();
    final String id = (await rig.c.recipes.save(const Recipe('', 'Chili'))).id;
    expect(await rig.sync.drainOnce(), isTrue);
    const String path = 'users/u1/recipes';
    final StampedDoc theirs = FieldMerge.merge(
        rig.fake.doc(path, id)!, StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Best chili')}, addAndGet(50)));
    rig.fake.docs[path]![id] = theirs;
    Future<void>? apply;
    await rig.c.recipes.update(id, (Recipe r) {
      apply = rig.sync.applyRemote(path, id, theirs);
      sleep(const Duration(milliseconds: 300)); // long enough to land in between, if it could
      return r.copyWith(favorite: true);
    });
    await apply!.timeout(const Duration(seconds: 20));
    expect(await rig.sync.drainOnce(), isTrue);
    final Recipe here = (await rig.c.recipes.get(id))!;
    expect(here.title, 'Best chili');
    expect(here.favorite, isTrue);
    expect(content(rig.fake.doc(path, id), 'title'), 'Best chili');
  });

  // ------------------------------------------------------------------ taps

  test('fastTapsOnAStaleRowEachCountOnce', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    final PantryItem drawn = await local(); // what the screen shows while all the taps land
    final List<PantryLevel?> levels = await Future.wait(<Future<PantryLevel?>>[
      for (int i = 0; i < 5; i++) rig.c.pantry.tap(drawn),
    ]);
    // FULL -> HALF -> LOW -> OUT -> FULL -> HALF, each step exactly once.
    final List<PantryLevel> want = <PantryLevel>[
      PantryLevel.half, PantryLevel.half, PantryLevel.low, PantryLevel.out, PantryLevel.full, //
    ]..sort((PantryLevel a, PantryLevel b) => a.index.compareTo(b.index));
    final List<PantryLevel> got = levels.whereType<PantryLevel>().toList()
      ..sort((PantryLevel a, PantryLevel b) => a.index.compareTo(b.index));
    expect(got, want);
    expect((await local()).level, PantryLevel.half);
  });

  /// Same millisecond: the queue must still end on the last tap (an exact tie is broken by value).
  test('tapsInTheSameMillisecondSyncInOrder', () async {
    step = 0;
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    for (int i = 0; i < 4; i++) {
      await rig.c.pantry.tap(await local()); // back to FULL
    }
    await rig.c.pantry.tap(await local()); // HALF
    final List<int> stamps = <int>[for (final r in await rig.c.db.syncOutboxDao().next(50)) r.createdAt];
    expect(stamps.toSet().toList(), stamps);
    expect(await rig.sync.drainOnce(), isTrue);
    final StampedDoc doc = rig.fake.doc(pantry, 'cumin')!;
    expect(content(doc, 'level'), 'HALF');
    expect(int.parse(content(doc, 'updatedAt')), (await local()).updatedAt);
    expect((await local()).level, PantryLevel.half);
  });

  test('aTapNeverBringsARemovedItemBack', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    final PantryItem drawn = await local();
    await rig.c.pantry.delete('cumin');
    expect(await rig.c.pantry.tap(drawn), isNull);
    expect(await rig.c.pantry.all(), isEmpty);
  });

  test('theLevelMenuKeepsAChangeMadeMeanwhile', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    final PantryItem drawn = await local();
    await rig.c.pantry.upsert(<PantryItem>[drawn.copyWith(note: 'top shelf')]);
    await rig.c.pantry.setLevel(drawn, PantryLevel.low);
    expect((await local()).note, 'top shelf');
    expect((await local()).level, PantryLevel.low);
  });

  // ------------------------------------------------------------------ decoding

  test('aChangeDecodesOnlyTheRowsItTouched_andScreensShare', () async {
    await rig.c.recipes.saveAll(<Recipe>[
      for (int i = 0; i < 300; i++)
        Recipe('r$i', 'Recipe $i', ingredients: const <Ingredient>[Ingredient('1 egg', name: 'egg')]),
    ]);
    final List<Recipe> first = await rig.c.recipes.observeAll().first.timeout(const Duration(seconds: 20));
    final int decoded = rig.c.recipes.decoder.decodes;
    expect(decoded, 300);
    final List<Recipe> box = await rig.c.recipes.observeBox().first.timeout(const Duration(seconds: 20));
    expect(rig.c.recipes.decoder.decodes, decoded);
    expect(box.toSet(), first.toSet());
    await rig.c.recipes.toggleFavorite('r7');
    final List<Recipe> after = await rig.c.recipes
        .observeAll()
        .firstWhere((List<Recipe> l) => l.any((Recipe it) => it.favorite))
        .timeout(const Duration(seconds: 20));
    expect(rig.c.recipes.decoder.decodes, decoded + 1);
    expect(after.length, 300);
    await rig.c.recipes.delete('r8');
    expect((await rig.c.recipes.all()).any((Recipe it) => it.id == 'r8'), isFalse);
  });
}
