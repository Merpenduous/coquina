// Phase 6 prep, Fable-pass fix (Kotlin P2, Recipe\HANDOVER.md "Fable-pass leftovers": "Switching accounts on a shared
// phone still drops A's unsent rows"). Design: HANDOVER.md "Phase 6 prep", item 4. A's queued writes are parked for A
// (never deleted, never pushed into B), an edit made while B is signed in to a row A never sent is queued for A, and
// A's next sign-in pushes all of it. Plus the sync-succeeded hook (item 3). Fakes only.
import 'dart:io';

import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  const AuthUser ann = AuthUser('ann', null, 'Ann', null);
  const AuthUser bob = AuthUser('bob', null, 'Bob', null);
  const String annRecipes = 'users/ann/recipes';
  const String bobRecipes = 'users/bob/recipes';
  late int now;
  late SyncRig rig;

  setUp(() {
    now = 1000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now, scheduler: SyncScheduler.of(() {}));
  });
  tearDown(() => rig.close());

  RecipeDatabase db() => rig.c.db;
  String? field(String path, String id, String name) {
    final JsonElement? t = rig.fake.doc(path, id)?.fields[name];
    return t is JsonPrimitive ? t.content : null;
  }

  Future<List<(String, String)>> queued() async =>
      <(String, String)>[for (final SyncOutboxEntity q in await db().syncOutboxDao().next(100)) (q.collection, q.docId)];

  test('sharedPhone_AtoBtoA_keepsAsUnsentChangesForA_andNeverUploadsThemIntoB', () async {
    // Ann syncs one recipe, then goes offline: an edit to it and a new recipe never reach her cloud.
    await rig.signIn(ann);
    final Recipe soup = await rig.c.recipes.save(const Recipe('', 'Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    rig.fake.failWith = const SocketException('offline');
    now = 2000;
    await rig.c.recipes.update(soup.id, (Recipe it) => it.copyWith(notes: 'Add basil'));
    now = 2100;
    final Recipe pie = await rig.c.recipes.save(const Recipe('', 'Pie'));
    final Recipe gone = await rig.c.recipes.save(const Recipe('', 'Gone'));
    now = 2200;
    await rig.c.recipes.delete(gone.id);
    expect(await rig.sync.drainOnce(), isFalse);
    expect(await db().syncOutboxDao().countFor('ann'), greaterThanOrEqualTo(3));
    final List<(String, String)> annQueued = await queued();
    rig.fake.failWith = null;

    // Ann signs out (the screen warned her: see account_screen_test), Bob signs in on the same phone.
    await rig.signOut();
    await rig.signIn(bob);
    expect(await rig.c.recipes.get(soup.id), isNull, reason: "Ann's synced recipe leaves the phone, as in Kotlin");
    expect((await rig.c.recipes.get(pie.id))!.title, 'Pie', reason: 'a row Ann never sent stays on the phone (Kotlin)');
    expect(await queued(), annQueued, reason: "Ann's unsent writes are parked for her, not deleted");
    expect(await db().syncOutboxDao().countFor('bob'), 0, reason: "Bob's status never counts Ann's writes");
    expect(await rig.sync.enqueueUnsynced(), 0, reason: "Ann's rows are not offered to Bob's account");
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs[bobRecipes] ?? const <String, StampedDoc>{}, isEmpty);
    expect(await queued(), annQueued, reason: "Bob's drain skips Ann's writes and keeps them");

    // Bob edits the recipe Ann never sent: the change is Ann's, queued for her, never sent into Bob's account.
    now = 3000;
    await rig.c.recipes.update(pie.id, (Recipe it) => it.copyWith(title: 'Apple pie'));
    expect((await queued()).last, (annRecipes, pie.id));
    expect(await db().syncOutboxDao().countFor('bob'), 0);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs[bobRecipes] ?? const <String, StampedDoc>{}, isEmpty);
    expect(field(annRecipes, soup.id, 'notes'), '', reason: 'nothing of Ann went anywhere while Bob was signed in');
    expect(rig.fake.doc(annRecipes, pie.id), isNull);

    // Ann comes back: everything she (and the phone, for her) queued goes to her account.
    await rig.signOut();
    await rig.signIn(ann);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(await db().syncOutboxDao().count(), 0);
    expect(field(annRecipes, soup.id, 'notes'), 'Add basil');
    expect(field(annRecipes, pie.id, 'title'), 'Apple pie');
    expect(rig.fake.doc(annRecipes, gone.id)!.isDeleted, isTrue);
    expect(rig.fake.docs[bobRecipes] ?? const <String, StampedDoc>{}, isEmpty);
    expect(await rig.sync.pullAll(), isTrue);
    expect((await rig.c.recipes.get(soup.id))!.notes, 'Add basil', reason: "Ann's edit is back on the phone");
    expect((await rig.c.recipes.get(pie.id))!.title, 'Apple pie');
  });

  test('aDirectSwitchWithoutSignOut_parksTheWritesToo', () async {
    await rig.signIn(ann);
    rig.fake.failWith = const SocketException('offline');
    final Recipe r = await rig.c.recipes.save(const Recipe('', 'Stew'));
    expect(await rig.sync.drainOnce(), isFalse);
    rig.fake.failWith = null;
    rig.auth.setUser(bob);
    await rig.sync.onUserChanged('bob');
    expect(await queued(), <(String, String)>[(annRecipes, r.id)]);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs[bobRecipes] ?? const <String, StampedDoc>{}, isEmpty);
    rig.auth.setUser(ann);
    await rig.sync.onUserChanged('ann');
    expect(await rig.sync.drainOnce(), isTrue);
    expect(field(annRecipes, r.id, 'title'), 'Stew');
  });

  test('aThirdAccountNeitherSendsNorDropsTheOthersParkedWrites', () async {
    await rig.signIn(ann);
    rig.fake.failWith = const SocketException('offline');
    final Recipe a = await rig.c.recipes.save(const Recipe('', 'Ann soup'));
    await rig.sync.drainOnce();
    await rig.signOut();
    await rig.signIn(bob);
    final Recipe b = await rig.c.recipes.save(const Recipe('', 'Bob soup'));
    await rig.sync.drainOnce();
    await rig.signOut();
    rig.fake.failWith = null;
    await rig.signIn(const AuthUser('cy', null, 'Cy', null));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs.keys.where((String k) => k.startsWith('users/')), isEmpty);
    expect((await queued()).toSet(), <(String, String)>{(annRecipes, a.id), (bobRecipes, b.id)});
    await rig.signOut();
    await rig.signIn(bob);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(field(bobRecipes, b.id, 'title'), 'Bob soup');
    expect(rig.fake.doc(annRecipes, a.id), isNull);
    await rig.signOut();
    await rig.signIn(ann);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(field(annRecipes, a.id, 'title'), 'Ann soup');
    expect(await db().syncOutboxDao().count(), 0);
  });

  test('aDeleteWhileBobIsSignedIn_ofARowAnnNeverSent_isQueuedForAnn', () async {
    await rig.signIn(ann);
    rig.fake.failWith = const SocketException('offline');
    final Recipe r = await rig.c.recipes.save(const Recipe('', 'Draft'));
    await rig.sync.drainOnce();
    rig.fake.failWith = null;
    await rig.signOut();
    await rig.signIn(bob);
    now = 5000;
    await rig.c.recipes.delete(r.id);
    final List<SyncOutboxEntity> rows = await db().syncOutboxDao().next(10);
    expect(rows.last.collection, annRecipes);
    expect(rows.last.writerUid, 'ann');
    expect(rows.last.fieldsJson, contains('"isDeleted":true'));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.docs[bobRecipes] ?? const <String, StampedDoc>{}, isEmpty);
  });

  // ---------------------------------------------------------------- sync-succeeded hook (item 3)

  test('syncSucceededHook_runsOnlyAfterAServerSuccessWithNothingLeftForTheAccount', () async {
    final List<String> calls = <String>[];
    rig.sync.setSyncSucceededHook((String uid) async => calls.add(uid));
    // Signed out: never.
    await rig.c.recipes.save(const Recipe('', 'Signed out'));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(await rig.sync.pullAll(serverOnly: true), isTrue);
    expect(calls, isEmpty);
    await rig.signIn(ann);
    // A failed push: never.
    rig.fake.failWith = const SocketException('offline');
    expect(await rig.sync.drainOnce(), isFalse);
    expect(await rig.sync.pullAll(serverOnly: true), isFalse);
    expect(calls, isEmpty);
    // A server read while writes are still queued for the account: never.
    rig.fake.failWith = null;
    expect(await rig.sync.pullAll(serverOnly: true), isTrue);
    expect(calls, isEmpty, reason: 'something is still queued for ann');
    // The push that empties the queue: yes.
    expect(await rig.sync.drainOnce(), isTrue);
    expect(calls, <String>['ann']);
    // A plain (maybe cached) pull: no; a server read: yes.
    expect(await rig.sync.pullAll(), isTrue);
    expect(calls, <String>['ann']);
    expect(await rig.sync.pullAll(serverOnly: true), isTrue);
    expect(calls, <String>['ann', 'ann']);
    // A drain with nothing to push talks to no server: no.
    expect(await rig.sync.drainOnce(), isTrue);
    expect(calls, <String>['ann', 'ann']);
  });

  test('syncSucceededHook_aFailingHookDoesNotFailTheSync', () async {
    rig.sync.setSyncSucceededHook((String uid) async => throw StateError('disk'));
    await rig.signIn(ann);
    await rig.c.recipes.save(const Recipe('', 'Soup'));
    expect(await rig.sync.drainOnce(), isTrue);
    await awaitStatus(rig.sync, const SyncStatusIdle());
  });
}
