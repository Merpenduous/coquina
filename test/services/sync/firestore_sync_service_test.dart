// Port of core/src/test/.../sync/FirestoreSyncServiceTest.kt (15 tests): outbox enqueue (repository hooks) and
// drain/apply against FakeSyncRemote. Host only, no Firebase.
import 'dart:io';

import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_remote.dart';
import 'sync_test_support.dart';

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late int now;
  late int scheduled;
  late SyncRig rig;
  const String recipes = 'users/u1/recipes';

  setUp(() {
    now = 1000;
    scheduled = 0;
    rig = SyncRig(containerClock: () => now, syncClock: () => now, scheduler: SyncScheduler.of(() => scheduled++));
  });
  tearDown(() => rig.close());

  Future<void> signIn() => rig.signIn(user);
  Recipe recipe(String title) => Recipe('', title);
  String content(StampedDoc? d, String f) => (d!.fields[f]! as JsonPrimitive).content;

  test('signedOutWritesQueueNothing', () async {
    await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.c.db.syncOutboxDao().count(), 0);
    expect(FirestoreSyncService.statusOf(null, 0, false, null), const SyncStatusSignedOut());
  });

  test('editsQueueOnlyChangedFields', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    now = 2000;
    await rig.c.recipes.toggleFavorite(saved.id);
    final rows = await rig.c.db.syncOutboxDao().next(10);
    expect(rows.length, 2);
    expect(rows[0].collection, recipes);
    final Map<String, JsonElement> second = LocalSyncStore.parseFields(rows[1].fieldsJson);
    expect(second.keys.toSet(), <String>{'favorite', 'updatedAt'});
    expect(rows[1].createdAt, 2000);
  });

  test('deleteQueuesTombstone', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    now = 3000;
    await rig.c.recipes.delete(saved.id);
    final last = (await rig.c.db.syncOutboxDao().next(10)).last;
    expect(LocalSyncStore.parseFields(last.fieldsJson), <String, JsonElement>{FieldMerge.deleted: JsonPrimitive(true)});
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(recipes, saved.id)!.isDeleted, isTrue);
  });

  test('drainPushesAndEmptiesOutbox', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    await rig.c.pantry.upsert(<PantryItem>[PantryItem('p1', 'Salt')]);
    await rig.c.plan.upsert(const PlanEntry('pl1', 20000, PlanKind.note, 'Out'));
    await rig.c.grocery.addItems(const <GroceryItem>[GroceryItem('g1', 'egg', 'Eggs')]);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(await rig.c.db.syncOutboxDao().count(), 0);
    expect(content(rig.fake.doc(recipes, saved.id), 'title'), 'Soup');
    expect(rig.fake.doc(recipes, saved.id)!.tsOf('title'), 1000);
    expect(rig.fake.doc('users/u1/pantry', 'p1'), isNotNull);
    expect(rig.fake.doc('users/u1/plan', 'pl1'), isNotNull);
    expect(rig.fake.doc('users/u1/grocery', 'g1')!.fields[SyncMappers.sortOrder], JsonPrimitive(0));
    expect((await LocalSyncStore(rig.c.db).row(SyncCollection.recipes, saved.id))!.pendingSync, isFalse);
    expect(await rig.c.settings.lastSyncAt.first, 1000);
  });

  test('firstSignInUploadsExistingLocalData', () async {
    final Recipe a = await rig.c.recipes.save(recipe('Before sign-in'));
    await rig.c.pantry.upsert(<PantryItem>[PantryItem('p1', 'Salt')]);
    expect(await rig.c.db.syncOutboxDao().count(), 0);
    await signIn();
    expect(await rig.c.db.syncOutboxDao().count(), 2);
    expect(scheduled, greaterThan(0));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(recipes, a.id), 'title'), 'Before sign-in');
    expect(rig.fake.doc('users/u1/pantry', 'p1'), isNotNull);
    // Nothing is uploaded twice: rows are synced now.
    expect(await rig.sync.enqueueUnsynced(), 0);
  });

  test('concurrentEditsToDifferentFieldsBothSurvive', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    // Other phone changes the notes at t=5000 ...
    rig.fake.remoteWrite(recipes, saved.id, StampedDoc.stamped(<String, JsonElement>{'notes': JsonPrimitive('Add basil')}, 5000));
    // ... while this phone (offline) renames it at t=6000.
    now = 6000;
    await rig.c.recipes.update(saved.id, (Recipe it) => it.copyWith(title: 'Tomato soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    final Recipe local = (await rig.c.recipes.get(saved.id))!;
    expect(local.title, 'Tomato soup');
    expect(local.notes, 'Add basil');
    final StampedDoc server = rig.fake.doc(recipes, saved.id)!;
    expect(content(server, 'title'), 'Tomato soup');
    expect(content(server, 'notes'), 'Add basil');
  });

  test('remoteChangeAppliesButNewerQueuedLocalFieldWins', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    now = 9000;
    await rig.c.recipes.update(saved.id, (Recipe it) => it.copyWith(title: 'Local title')); // queued, not pushed
    // Server says title (older, t=8000) and notes (t=8000).
    await rig.sync.applyRemote(
      recipes,
      saved.id,
      StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Remote title'), 'notes': JsonPrimitive('Remote notes')}, 8000),
    );
    final Recipe local = (await rig.c.recipes.get(saved.id))!;
    expect(local.title, 'Local title');
    expect(local.notes, 'Remote notes');
    expect((await LocalSyncStore(rig.c.db).row(SyncCollection.recipes, saved.id))!.pendingSync, isTrue);
  });

  test('remoteNewerFieldReplacesLocal', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    await rig.sync.applyRemote(recipes, saved.id, StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Better soup')}, 5000));
    expect((await rig.c.recipes.get(saved.id))!.title, 'Better soup');
    expect(await rig.c.db.syncOutboxDao().count(), 0); // applying remote never queues an echo
  });

  test('remoteDeleteHidesAndRemoteNewRecipeAppears', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    await rig.sync.applyRemote(recipes, saved.id, StampedDoc.deleted(5000));
    expect(await rig.c.recipes.get(saved.id), isNull);
    await rig.sync.applyRemote(recipes, 'fromOtherPhone',
        StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Chili'), 'updatedAt': JsonPrimitive(5000)}, 5000));
    expect((await rig.c.recipes.get('fromOtherPhone'))!.title, 'Chili');
    // A document that is incomplete for the model is skipped, not crashed on.
    await rig.sync.applyRemote(recipes, 'junk', StampedDoc.stamped(<String, JsonElement>{'rating': JsonPrimitive('x')}, 5000));
    expect(await rig.c.recipes.get('junk'), isNull);
  });

  test('listenersDeliverWhileForegroundOnly', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    rig.sync.start();
    expect(rig.fake.listenerCount(), 4);
    rig.fake.remoteWrite(recipes, saved.id, StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Live')}, 7000));
    await eventually(() async => (await rig.c.recipes.get(saved.id))?.title == 'Live');
    rig.sync.stop();
    expect(rig.fake.listenerCount(), 0);
  });

  test('pushFailureKeepsOutboxAndReportsOffline', () async {
    await signIn();
    await rig.c.recipes.save(recipe('Soup'));
    rig.fake.failWith = const SocketException('offline');
    expect(await rig.sync.drainOnce(), isFalse);
    expect(await rig.c.db.syncOutboxDao().count(), 1);
    // Offline is not the document's fault: no attempt is counted towards giving up on it.
    expect((await rig.c.db.syncOutboxDao().next(1)).single.attempts, 0);
    await awaitStatus(rig.sync, const SyncStatusOffline());
    rig.fake.failWith = null;
    expect(await rig.sync.drainOnce(), isTrue);
    await awaitStatus(rig.sync, const SyncStatusIdle());
  });

  test('permissionDeniedSaysWaitingForServerRulesAndKeepsTheOutbox', () async {
    await signIn();
    await rig.c.recipes.save(recipe('Soup'));
    rig.fake.failWith = Denied();
    expect(await rig.sync.drainOnce(), isFalse);
    expect(await rig.sync.pullAll(), isFalse);
    expect(await rig.c.db.syncOutboxDao().count(), 1);
    await awaitStatus(rig.sync, const SyncStatusError(FirestoreSyncService.waitingForRules));
    // Rules deployed: the queued change goes through and the status settles.
    rig.fake.failWith = null;
    expect(await rig.sync.drainOnce(), isTrue);
    await awaitStatus(rig.sync, const SyncStatusIdle());
  });

  test('signOutKeepsTheAccountsQueuedWritesAndRows', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(recipe('Soup'));
    rig.auth.setUser(null);
    await rig.sync.onUserChanged(null);
    expect(await rig.c.db.syncOutboxDao().count(), 1);
    await awaitStatus(rig.sync, const SyncStatusSignedOut());
    expect((await rig.c.recipes.get(saved.id))!.title, 'Soup');
    // Signing back in pushes it (queued once, not twice).
    await signIn();
    expect(await rig.c.db.syncOutboxDao().count(), 1);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(recipes, saved.id), 'title'), 'Soup');
  });

  test('otherCollectionsArePushedButNotAppliedLocally', () async {
    await signIn();
    await rig.c.syncOutbox.enqueue('groups/g1/mealTrains', 't1', <String, JsonElement>{'recipientName': JsonPrimitive('Sam')}, 4000);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc('groups/g1/mealTrains', 't1'), 'recipientName'), 'Sam');
  });

  test('statusMapping', () {
    const SyncProblem p = SyncProblem(transient: false, message: 'nope');
    expect(FirestoreSyncService.statusOf('u', 0, false, null), const SyncStatusIdle());
    expect(FirestoreSyncService.statusOf('u', 3, false, null), const SyncStatusPending(3));
    expect(FirestoreSyncService.statusOf('u', 3, true, null), const SyncStatusSyncing());
    expect(FirestoreSyncService.statusOf('u', 3, false, p), const SyncStatusError('nope'));
    expect(FirestoreSyncService.statusOf('u', 3, false, p.copyWith(transient: true)), const SyncStatusOffline());
  });
}
