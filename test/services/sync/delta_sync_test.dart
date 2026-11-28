// Delta sync (1.0.36, Todd 2026-11-28: "Change sync to reread changes"): pushes stamp `_m`, a reopened app reads only
// the documents changed since its cursor, a full read still runs once a day and on Sync now, and the cursors are
// forgotten whenever the local synced rows are swapped. The read counts are what Firestore bills (FakeSyncRemote.reads:
// one per document returned, one for a query that returns nothing).
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_cursors.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
  const AuthUser bob = AuthUser('bob', 'bob@example.com', 'Bob', null);
  const String recipes = 'users/ann/recipes';
  const int day = SyncCursors.fullEvery;
  late int now;
  late SyncRig rig;
  late FirestoreSyncService app;

  setUp(() {
    now = 1000000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now, scheduler: SyncScheduler.of(() {}));
    rig.fake.deliverInitial = true;
    app = rig.sync;
  });
  tearDown(() async {
    if (!identical(app, rig.sync)) await app.dispose();
    await rig.close();
  });

  /// The app process starts again (killed in the background): a new sync service over the same database and settings.
  Future<void> reopen(AuthUser user) async {
    app.stop();
    if (!identical(app, rig.sync)) await app.dispose();
    app = FirestoreSyncService(
      db: rig.c.db,
      settings: rig.c.settings,
      auth: rig.auth,
      clock: () => now,
      remote: () => rig.fake,
      scheduler: SyncScheduler.of(() {}),
      observeAuth: false,
    );
    app.start();
    await app.onUserChanged(user.uid);
  }

  Future<List<String>> ownRecipes(int n) async {
    await rig.signIn(ann);
    final List<String> ids = <String>[];
    for (int i = 0; i < n; i++) {
      ids.add((await rig.c.recipes.save(Recipe('', 'Recipe $i'))).id);
    }
    expect(await rig.sync.drainOnce(), isTrue);
    return ids;
  }

  StampedDoc titled(String title, int at) =>
      StampedDoc(fields: <String, JsonElement>{'title': JsonPrimitive(title)}, ts: <String, int>{'title': at});

  Future<String?> localTitle(String id) async {
    final LocalSyncRow? row = await LocalSyncStore(rig.c.db).row(SyncCollection.recipes, id);
    final JsonElement? t = row?.fields['title'];
    return t is JsonPrimitive ? t.content : null;
  }

  Future<void> cursorSettled(String path) => eventually(() => app.cursors.of(path)?.full != null);

  test('aReopenedApp_readsOnlyTheChangedDocuments_notTheWholeBox', () async {
    final List<String> ids = await ownRecipes(200);
    // Open 1 (no cursor yet = what EVERY open cost before 1.0.36): every document of the four collections.
    rig.fake.reads = 0;
    await reopen(ann);
    await cursorSettled(recipes);
    final int before = rig.fake.reads;
    expect(before, 200 + 3); // 200 recipes + one read each for the empty pantry, plan and grocery list

    // Another phone edits three recipes while this app is closed.
    app.stop();
    now += 60000;
    for (final String id in ids.take(3)) {
      rig.fake.remoteWrite(recipes, id, titled('Edited ${id.substring(0, 4)}', now));
    }

    // Open 2, an hour later: only the changed recipes.
    now += 3600000;
    rig.fake.reads = 0;
    await reopen(ann);
    await eventually(() async => await localTitle(ids[2]) == 'Edited ${ids[2].substring(0, 4)}');
    final int after = rig.fake.reads;
    // The three changed recipes, the one at the cursor (read again by `_m >= cursor`), one each for the empty three.
    expect(after, 3 + 1 + 3);
    expect(await localTitle(ids[0]), 'Edited ${ids[0].substring(0, 4)}');
    expect(rig.fake.listens.where(((String, int?) l) => l.$1 == recipes).last.$2, isNotNull);
    // ignore: avoid_print
    print('Delta sync reads on reopen: before $before, after $after (${(100 - after * 100 / before).toStringAsFixed(1)}% fewer)');
  });

  test('pushesStamp_m_onlyOnTheSyncCollections', () {
    expect(FirestoreFieldSync.stampsModified('users/u1/recipes'), isTrue);
    expect(FirestoreFieldSync.stampsModified('users/u1/pantry'), isTrue);
    expect(FirestoreFieldSync.stampsModified('users/u1/plan'), isTrue);
    expect(FirestoreFieldSync.stampsModified('users/u1/grocery'), isTrue);
    expect(FirestoreFieldSync.stampsModified('families/f1/plan'), isTrue);
    expect(FirestoreFieldSync.stampsModified('families/f1/grocery'), isTrue);
    // Rules list the keys these writes may touch, so they are never stamped.
    expect(FirestoreFieldSync.stampsModified('families/f1/mealWishes'), isFalse);
    expect(FirestoreFieldSync.stampsModified('groups/g1/recipes'), isFalse);
    expect(FirestoreFieldSync.stampsModified('groups/g1/mealTrains'), isFalse);
    expect(FirestoreFieldSync.stampsModified('groups/g1/mealTrains/t1/slots'), isFalse);
    expect(FirestoreFieldSync.stampsModified('users/u1/cooks'), isFalse);
  });

  test('_m_isNeverAFieldOfTheDocument', () {
    final StampedDoc d = FirestoreFieldSync.fromFirestore(<String, Object?>{
      'title': 'Soup',
      '_ts': <String, Object?>{'title': 5},
      '_m': DateTime.fromMicrosecondsSinceEpoch(123456789),
    });
    expect(d.fields.keys, <String>['title']);
    expect(FirestoreFieldSync.modifiedMicrosOf(DateTime.fromMicrosecondsSinceEpoch(123456789)), 123456789);
    expect(FirestoreFieldSync.modifiedMicrosOf(17), isNull); // never a number
  });

  test('anEditByAnOlderApp_withoutM_arrivesAtTheDailyFullRead', () async {
    final List<String> ids = await ownRecipes(5);
    await reopen(ann);
    await cursorSettled(recipes);
    app.stop();
    now += 1000;
    rig.fake.remoteWrite(recipes, ids[0], titled('From iPhone 1.0.11', now), stampsM: false);

    now += 3600000;
    await reopen(ann);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await localTitle(ids[0]), 'Recipe 0', reason: 'a delta read cannot see a write without _m');

    now += day;
    rig.fake.reads = 0;
    await reopen(ann);
    await eventually(() async => await localTitle(ids[0]) == 'From iPhone 1.0.11');
    expect(rig.fake.listens.where(((String, int?) l) => l.$1 == recipes).last.$2, isNull, reason: 'a full read');
    expect(rig.fake.reads, 5 + 3);
    await eventually(() => app.cursors.of(recipes)!.full == now);
  });

  test('syncNow_readsEverything_andCatchesAnOlderAppsEdit', () async {
    final List<String> ids = await ownRecipes(5);
    await reopen(ann);
    await cursorSettled(recipes);
    now += 1000;
    rig.fake.remoteWrite(recipes, ids[1], titled('From the old web app', now), stampsM: false);
    expect(await app.syncNow(), isTrue);
    expect(await localTitle(ids[1]), 'From the old web app');
  });

  test('aLiveEditByANewApp_isHeardByTheDeltaListener', () async {
    final List<String> ids = await ownRecipes(5);
    await reopen(ann);
    await cursorSettled(recipes);
    now += 3600000;
    await reopen(ann);
    final int cursor = app.cursors.of(recipes)!.m!;
    now += 1000;
    rig.fake.remoteWrite(recipes, ids[3], titled('Live', now));
    await eventually(() async => await localTitle(ids[3]) == 'Live');
    await eventually(() => app.cursors.of(recipes)!.m! > cursor);
    expect(app.cursors.of(recipes)!.m, rig.fake.modifiedOf(recipes, ids[3]));
  });

  test('anotherAccountOnThePhone_forgetsTheCursors_soTheFirstComesBackWhole', () async {
    final List<String> ids = await ownRecipes(4);
    await reopen(ann);
    await cursorSettled(recipes);
    // Bob signs in on the same phone: Ann's synced rows leave it.
    await app.onUserChanged(null);
    await app.onUserChanged(bob.uid);
    expect(app.cursors.of(recipes), isNull);
    expect(await localTitle(ids[0]), isNull);
    // Ann again: a full read brings everything back.
    await app.onUserChanged(null);
    rig.fake.reads = 0;
    await app.onUserChanged(ann.uid);
    await eventually(() async => await localTitle(ids[3]) == 'Recipe 3');
    expect(rig.fake.listens.where(((String, int?) l) => l.$1 == recipes).last.$2, isNull);
  });

  test('theSameAccountSigningInAgain_keepsItsCursors', () async {
    await ownRecipes(2);
    await reopen(ann);
    await cursorSettled(recipes);
    final SyncCursor kept = app.cursors.of(recipes)!;
    await app.onUserChanged(null);
    await app.onUserChanged(ann.uid);
    expect(app.cursors.of(recipes), kept);
    expect(rig.fake.listens.where(((String, int?) l) => l.$1 == recipes).last.$2, isNotNull);
  });

  test('aWipe_forgetsTheCursors', () async {
    await ownRecipes(2);
    await reopen(ann);
    await cursorSettled(recipes);
    await app.haltForWipe(() async {});
    expect(app.cursors.of(recipes), isNull);
  });

  test('cursorsSurviveARestart_inSettings', () async {
    await ownRecipes(2);
    await reopen(ann);
    await cursorSettled(recipes);
    final Map<String, SyncCursor> stored = SyncCursors.decode(await rig.c.settings.syncCursors());
    expect(stored[recipes], app.cursors.of(recipes));
    await rig.c.settings.clearAll();
    expect(await rig.c.settings.syncCursors(), isNull);
  });

  group('SyncCursors.planFor', () {
    const int t = 5000000000;
    test('noCursor_isFull', () => expect(SyncCursors.planFor(null, t).isFull, isTrue));
    test('noFullReadYet_isFull', () => expect(SyncCursors.planFor(const SyncCursor(m: 9), t).isFull, isTrue));
    test('aDayOld_isFull', () => expect(SyncCursors.planFor(const SyncCursor(m: 9, full: t - day), t).isFull, isTrue));
    test('clockMovedBack_isFull', () => expect(SyncCursors.planFor(const SyncCursor(m: 9, full: t + 1), t).isFull, isTrue));
    test('fresh_readsSinceTheCursorLessTheOverlap', () {
      const int m = 1700000000000000;
      expect(SyncCursors.planFor(const SyncCursor(m: m, full: t - 1000), t).sinceMicros, m - SyncCursors.overlapMicros);
    });
    test('noMYet_readsSinceZero', () => expect(SyncCursors.planFor(const SyncCursor(full: t), t).sinceMicros, 0));
    test('brokenStoredValue_readsAsNone', () {
      expect(SyncCursors.decode('{not json'), isEmpty);
      expect(SyncCursors.decode('[1]'), isEmpty);
      expect(SyncCursors.decode(null), isEmpty);
    });
  });
}
