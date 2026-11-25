// Port of core/src/test/.../sync/SyncReviewFixesTest.kt (15 tests): regression tests for the milestone-2 review
// findings in sync / data / entitlement / wipe. Fakes only.
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/data/legacy_auth_prefs.dart';
import 'package:coquina/data/local_data_wipe.dart';
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/data/settings/entitlement_cache.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_remote.dart';
import 'sync_test_support.dart';

void main() {
  const AuthUser u1 = AuthUser('u1', 'one@example.com', 'One', null);
  const AuthUser u2 = AuthUser('u2', 'two@example.com', 'Two', null);
  late int now;
  late int cancels;
  late SyncRig rig;
  const String r1 = 'users/u1/recipes';
  const String r2 = 'users/u2/recipes';

  setUp(() {
    now = 1000;
    cancels = 0;
    rig = SyncRig(
      containerClock: () => now,
      syncClock: () => now,
      scheduler: SyncScheduler.of(() {}, cancel: () => cancels++),
      seedThroughSync: true,
    );
  });
  tearDown(() => rig.close());

  RecipeDatabase db() => rig.c.db;
  String? title(String path, String id) {
    final JsonElement? t = rig.fake.doc(path, id)?.fields['title'];
    return t is JsonPrimitive ? t.content : null;
  }

  // ---------------------------------------------------------------- 1. samples: very old stamp, pull before seeding

  test('seededSamplesAreStampedVeryOld_soCloudEditsAndDeletesWin', () async {
    await rig.signIn(u1);
    // The account already deleted one sample and renamed another, on another phone.
    rig.fake.remoteWrite(r1, 'sample-tomato-soup', StampedDoc.deleted(500));
    rig.fake.remoteWrite(r1, 'sample-shakshuka', StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive("Grandma's shakshuka")}, 400));
    await rig.c.recipes.saveAll(SampleRecipes.starters());
    final queued = await db().syncOutboxDao().next(50);
    expect(queued.length, 3);
    expect(queued.every((SyncOutboxEntity it) => it.createdAt == SampleRecipes.sampleTimestamp), isTrue);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(r1, 'sample-tomato-soup')!.isDeleted, isTrue);
    expect(await rig.c.recipes.get('sample-tomato-soup'), isNull);
    expect((await rig.c.recipes.get('sample-shakshuka'))!.title, "Grandma's shakshuka");
    expect(title(r1, 'sample-shakshuka'), "Grandma's shakshuka");
  });

  test('samplesSeededSignedOutUploadWithTheSampleStamp', () async {
    await rig.c.seedFirstRunSamples();
    expect(await db().syncOutboxDao().count(), 0);
    await rig.signIn(u1);
    final queued = await db().syncOutboxDao().next(50);
    expect(queued.length, 3);
    expect(queued.every((SyncOutboxEntity it) => it.createdAt == SampleRecipes.sampleTimestamp), isTrue);
  });

  test('firstRunSignedIn_accountWithRecipesGetsNoSamples', () async {
    rig.fake.remoteWrite(r1, 'mine', StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Chili')}, 5000));
    rig.auth.setUser(u1); // signed in on the welcome step; the sync service hasn't heard yet
    final List<Recipe> shown = await rig.c.seedFirstRunSamples();
    expect(shown, isEmpty);
    expect(<String>[for (final Recipe r in await rig.c.recipes.all()) r.title], <String>['Chili']);
    expect(await rig.c.settings.isSeeded(), isTrue);
  });

  test('firstRunSignedIn_offline_seedsNothingYetAndRetriesLater', () async {
    rig.fake.serverUnreachable = true;
    rig.auth.setUser(u1);
    await rig.c.seedFirstRunSamples();
    expect(await rig.c.recipes.count(), 0);
    expect(await rig.c.settings.isSeeded(), isFalse);
    // Back online, empty account: the next try seeds.
    rig.fake.serverUnreachable = false;
    expect((await rig.c.seedFirstRunSamples()).length, 3);
    expect(await rig.c.recipes.count(), 3);
  });

  // ---------------------------------------------------------------- 2. whole-row uploads carry defaults

  test('wholeRowUploadSendsDefaults_soAChangeBackToDefaultIsNotUndone', () async {
    // Another phone favourited it and gave it a photo at t=500.
    rig.fake.remoteWrite(
      r1,
      'r1',
      StampedDoc.stamped(<String, JsonElement>{
        'title': JsonPrimitive('Soup'),
        'favorite': JsonPrimitive(true),
        'photo': JsonPrimitive('https://x/p.jpg'),
      }, 500),
    );
    // This phone, signed out at t=1000: un-favourited, no photo (both the defaults).
    await rig.c.recipes.save(const Recipe('r1', 'Soup'));
    await rig.signIn(u1);
    final Map<String, JsonElement> fields =
        LocalSyncStore.parseFields((await db().syncOutboxDao().next(1)).single.fieldsJson);
    expect(fields['favorite'], JsonPrimitive(false));
    expect(fields['photo'], JsonNull.instance);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(r1, 'r1')!.fields['favorite'], JsonPrimitive(false));
    expect(rig.fake.doc(r1, 'r1')!.fields['photo'], JsonNull.instance);
    final Recipe local = (await rig.c.recipes.get('r1'))!;
    expect(local.favorite, isFalse);
    expect(local.photo, isNull);
  });

  test('newObjectSavedSignedInQueuesTheFullFieldSet', () async {
    await rig.signIn(u1);
    await rig.c.recipes.save(const Recipe('', 'Soup'));
    final Map<String, JsonElement> fields =
        LocalSyncStore.parseFields((await db().syncOutboxDao().next(1)).single.fieldsJson);
    expect(<String>['favorite', 'rating', 'photo', 'tags', 'cookedCount', 'notes'].every(fields.containsKey), isTrue);
  });

  // ---------------------------------------------------------------- 3. drain parks refused documents

  test('refusedDocumentIsParked_othersStillPush_droppedAfterMaxAttempts', () async {
    await rig.signIn(u1);
    final Recipe a = await rig.c.recipes.save(const Recipe('', 'A'));
    now = 2000;
    final Recipe b = await rig.c.recipes.save(const Recipe('', 'B'));
    rig.fake.failDoc[a.id] = Invalid();
    expect(await rig.sync.drainOnce(), isFalse);
    expect(title(r1, b.id), 'B');
    expect(<String>[for (final r in await db().syncOutboxDao().next(10)) r.docId], <String>[a.id]);
    expect((await db().syncOutboxDao().next(10)).single.attempts, 1);
    for (int i = 0; i < FirestoreSyncService.maxAttempts - 1; i++) {
      await rig.sync.drainOnce();
    }
    expect(await db().syncOutboxDao().count(), 0, reason: 'given up after MAX_ATTEMPTS refusals');
    expect(await rig.sync.drainOnce(), isTrue);
    // The row still waits to sync, so Sync now / the next sign-in offers it again, whole.
    expect(await rig.sync.enqueueUnsynced(), 1);
  });

  test('transientErrorStopsTheDrainWithoutCountingAttempts', () async {
    await rig.signIn(u1);
    final Recipe a = await rig.c.recipes.save(const Recipe('', 'A'));
    now = 2000;
    final Recipe b = await rig.c.recipes.save(const Recipe('', 'B'));
    rig.fake.failDoc[a.id] = const SocketException('offline');
    expect(await rig.sync.drainOnce(), isFalse);
    expect(title(r1, b.id), isNull);
    expect((await db().syncOutboxDao().next(10)).every((SyncOutboxEntity it) => it.attempts == 0), isTrue);
    await awaitStatus(rig.sync, const SyncStatusOffline());
  });

  // ---------------------------------------------------------------- 4. account switch

  test('differentAccountClearsThePreviousAccountsSyncedRows_andUploadsOnlyNeverSyncedOnes', () async {
    await rig.signIn(u1);
    final Recipe mine = await rig.c.recipes.save(const Recipe('', "One's soup"));
    rig.fake.remoteWrite(r1, 'fromCloud', StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive("One's chili")}, 900));
    expect(await rig.sync.syncNow(), isTrue);
    expect(await rig.c.recipes.get('fromCloud'), isNotNull);
    expect(await rig.c.settings.syncOwnerUid(), 'u1');
    // Edited while signed out after One left: still One's data.
    await rig.signOut();
    await rig.c.recipes.update(mine.id, (Recipe it) => it.copyWith(notes: 'edited signed out'));
    final Recipe fresh = await rig.c.recipes.save(const Recipe('', 'Made signed out'));

    await rig.signIn(u2);
    expect(await rig.c.recipes.get(mine.id), isNull);
    expect(await rig.c.recipes.get('fromCloud'), isNull);
    expect((await rig.c.recipes.get(fresh.id))!.title, 'Made signed out');
    expect(await rig.c.settings.syncOwnerUid(), 'u2');
    final queued = await db().syncOutboxDao().next(50);
    expect(<(String, String)>[for (final q in queued) (q.collection, q.docId)], <(String, String)>[(r2, fresh.id)]);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs[r2]!.keys.toSet(), <String>{fresh.id});
    expect(rig.fake.docs[r1]!.keys.toSet(), <String>{mine.id, 'fromCloud'});
    // One's row (and its signed-out edit) was cleared here, never uploaded into Two's account.
    expect(rig.fake.doc(r1, mine.id)!.fields['notes'], JsonPrimitive(''));
  });

  test('groupWritesWaitForTheirWriter_acrossSignOutAndAnotherAccount', () async {
    await rig.signIn(u1);
    await rig.c.syncOutbox.enqueue('groups/g1/recipes', 'r9',
        <String, JsonElement>{'title': JsonPrimitive('Pie'), 'ownerUid': JsonPrimitive('u1')}, 4000);
    // A writer that doesn't tag (raw DAO, pre-version-3 rows): belongs to whoever is signed in.
    await db().syncOutboxDao().enqueue(const SyncOutboxEntity(
        collection: 'groups/g1/mealTrains', docId: 't1', fieldsJson: '{"recipientName":"Sam"}', createdAt: 4000));
    await rig.signOut();
    expect(<String?>[for (final r in await db().syncOutboxDao().next(10)) r.writerUid], <String>['u1', 'u1']);

    await rig.signIn(u2);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc('groups/g1/recipes', 'r9'), isNull);
    expect(await db().syncOutboxDao().count(), 2);
    expect(await db().syncOutboxDao().countFor('u2'), 0);
    await awaitStatus(rig.sync, const SyncStatusIdle());

    await rig.signOut();
    await rig.signIn(u1);
    expect(await db().syncOutboxDao().countFor('u1'), 2);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(title('groups/g1/recipes', 'r9'), 'Pie');
    expect(rig.fake.doc('groups/g1/mealTrains', 't1'), isNotNull);
    expect(await db().syncOutboxDao().count(), 0);
  });

  test('mealTrainRowsAreRequeuedAtSignIn_andSettledOncePushed', () async {
    rig.auth.setUser(u1);
    final LocalDate mon = LocalDate.of(2026, 3, 2);
    final String id = await rig.c.mealTrains.create(
      MealTrain('', 'g42', '', 'The Parkers', mon, mon.plusDays(6)),
      <LocalDate>[mon],
    );
    expect(await db().syncOutboxDao().count(), greaterThanOrEqualTo(3));
    await db().syncOutboxDao().clear(); // lost (e.g. cleared by an older build's sign-out)
    rig.sync.setSignedInHook((String uid) async => rig.c.mealTrains.requeuePending(uid));
    await rig.sync.onUserChanged('u1');
    final Set<String> paths = <String>{for (final r in await db().syncOutboxDao().next(50)) r.collection};
    expect(paths.contains('groups/g42/mealTrains'), isTrue);
    expect(paths.contains('groups/g42/mealTrains/$id/slots'), isTrue);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc('groups/g42/mealTrains', id), isNotNull);
    expect(await db().mealTrainsDao().pendingTrains(), isEmpty);
    expect(await db().mealTrainsDao().pendingSlots(), isEmpty);
    expect(await rig.c.mealTrains.requeuePending('u1'), 0);
  });

  // ---------------------------------------------------------------- 5. status recovers

  test('pushErrorIsStaleOnceNothingIsLeftToPush_readErrorsAreNot', () {
    const SyncProblem push = SyncProblem(transient: false, message: 'x', source: SyncProblemSource.push);
    const SyncProblem pull = SyncProblem(transient: false, message: 'x', source: SyncProblemSource.pull);
    expect(FirestoreSyncService.statusOf('u', 0, false, push), const SyncStatusIdle());
    expect(FirestoreSyncService.statusOf('u', 2, false, push), const SyncStatusError('x'));
    expect(FirestoreSyncService.statusOf('u', 0, false, pull), const SyncStatusError('x'));
  });

  test('successfulPullClearsAPullError', () async {
    await rig.signIn(u1);
    rig.fake.failWith = const SocketException('offline');
    expect(await rig.sync.pullAll(), isFalse);
    await awaitStatus(rig.sync, const SyncStatusOffline());
    rig.fake.failWith = null;
    expect(await rig.sync.pullAll(), isTrue);
    await awaitStatus(rig.sync, const SyncStatusIdle());
  });

  test('listenerErrorDetaches_startReattaches_andTheFirstSnapshotClearsTheError', () async {
    await rig.signIn(u1);
    rig.sync.start();
    expect(rig.fake.listenerCount(), 4);
    rig.fake.breakListener(r1, Denied());
    expect(rig.fake.listenerCount(), 0);
    await awaitStatus(rig.sync, const SyncStatusError(FirestoreSyncService.waitingForRules));
    rig.sync.start();
    expect(rig.fake.listenerCount(), 4);
    rig.fake.snapshotAll();
    await awaitStatus(rig.sync, const SyncStatusIdle());
  });

  // ---------------------------------------------------------------- 9. local data wipe

  test('localDataWipeStopsSyncSignsOutAndClearsCachesAndPrefs', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('coquina_wipe');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final AppPaths paths = AppPaths(filesDir: Directory('${tmp.path}/files'), cacheDir: Directory('${tmp.path}/cache'));
    final InMemoryEntitlementCache cache =
        InMemoryEntitlementCache(const CachedEntitlement('u1', EntitlementSource.family, true));
    await rig.signIn(u1);
    await rig.c.recipes.save(const Recipe('', 'Soup'));
    rig.sync.start();
    LegacyAuthPrefs.write(paths.authPrefsFile, const LegacyAuthPrefs(signedInBefore: true));

    await LocalDataWipe.wipe(
      db: db(),
      settings: rig.c.settings,
      tidyStore: rig.c.tidyStore,
      auth: rig.auth,
      entitlementCache: cache,
      paths: paths,
      hooks: CloudServices.wipeHooksFor(sync: rig.sync),
    );

    expect(cancels, 1);
    expect(rig.fake.listenerCount(), 0);
    expect(rig.auth.signedInUser.value, isNull);
    expect(await rig.c.recipes.count(), 0);
    expect(await db().syncOutboxDao().count(), 0);
    expect(cache.value, isNull);
    expect(LegacyAuthPrefs.read(paths.authPrefsFile), const LegacyAuthPrefs());
    expect(paths.authPrefsFile.readAsStringSync(), LegacyAuthPrefs.emptyXml);
    expect(await rig.c.settings.syncOwnerUid(), isNull);
    expect(await rig.c.settings.firstRunDone.first, isFalse);
  });
}
