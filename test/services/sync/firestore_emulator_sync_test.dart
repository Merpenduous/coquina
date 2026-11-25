// Port of core/src/test/.../sync/FirestoreEmulatorSyncTest.kt (4 tests): real Firestore + Auth (+ Storage) emulators,
// project demo-coquina ONLY. The Kotlin test drove the Android SDK under Robolectric; the Flutter plugins cannot run
// in `flutter test`, so the documents go through the emulators' REST APIs (test/services/support/emulators.dart) with
// FirestoreFieldSync's exact algorithm and conversions, the real FirestoreSyncService, and the real rules.
//
// How to run (from a PowerShell prompt):
//   cd D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase
//   firebase emulators:start --only auth,firestore,storage --project demo-coquina      (leave it running)
//   cd ..\coquina_flutter ; $env:COQUINA_EMULATORS = '1'
//   powershell -NoProfile -File tools\test-locked.ps1 flutter test test/services/sync/firestore_emulator_sync_test.dart
// Without COQUINA_EMULATORS=1 every test here is skipped with that instruction. Like Kotlin, a test also skips (not
// fails) while firestore.rules don't let a signed-in user write users/{uid}/...
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/emulators.dart';

void main() {
  final Object skip = emulatorsUp ? false : emulatorsSkipReason;

  test('perFieldMergeRoundTripsThroughFirestore', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final RestFirestoreRemote remote = RestFirestoreRemote(token);
    final String path = SyncCollection.recipes.path(uid);
    final String id = 'emulator-${DateTime.now().microsecondsSinceEpoch}';
    final StampedDoc first = StampedDoc.stamped(<String, JsonElement>{
      'title': JsonPrimitive('Soup'),
      'servings': JsonPrimitive(4),
      'ingredients': JsonArray(<JsonElement>[
        JsonObject(<String, JsonElement>{
          'raw': JsonPrimitive('2 eggs'),
          'amount': JsonObject(<String, JsonElement>{'min': JsonPrimitive(2.0)}),
        }),
      ]),
    }, 1000);
    try {
      await remote.push(path, id, first);
    } on RestFirestoreException catch (e) {
      if (e.status == 'PERMISSION_DENIED') {
        markTestSkipped("firestore.rules don't allow users/{uid} writes yet (${e.status})");
        return;
      }
      rethrow;
    }
    // Phone B edits notes at 3000. Phone A then pushes a newer title (4000) and an older notes edit (2000):
    // A's title wins, B's notes survive.
    await remote.push(path, id, StampedDoc.stamped(<String, JsonElement>{'notes': JsonPrimitive('Add basil')}, 3000));
    const StampedDoc fromA = StampedDoc(
      fields: <String, JsonElement>{'title': JsonLiteral('Tomato soup', isString: true), 'notes': JsonLiteral('old', isString: true)},
      ts: <String, int>{'title': 4000, 'notes': 2000},
    );
    final StampedDoc merged = await remote.push(path, id, fromA);
    expect(merged.fields['title'], JsonPrimitive('Tomato soup'));
    expect(merged.fields['notes'], JsonPrimitive('Add basil'));

    final StampedDoc fetched = (await remote.fetch(path)).singleWhere((d) => d.id == id).doc;
    expect(fetched.fields['ingredients'], first.fields['ingredients']);
    expect(fetched.fields['servings'], JsonPrimitive(4));
    expect(fetched.tsOf('notes'), 3000);
    expect(fetched.isDeleted, isFalse);

    expect(fetched.tsOf('title'), 4000);

    await remote.push(path, id, StampedDoc.deleted(5000));
    expect((await remote.fetch(path)).singleWhere((d) => d.id == id).doc.isDeleted, isTrue);
    expect((await remote.fetch(path)).singleWhere((d) => d.id == id).doc.tsOf(FieldMerge.deleted), 5000);
  }, skip: skip, timeout: const Timeout(Duration(seconds: 30)));

  /// The whole service: a recipe goes out through the outbox and a second "phone" pulls it into its own database.
  test('recipeRoundTripsBetweenTwoPhones', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final AuthUser user = AuthUser(uid, null, null, null);
    final List<(DataContainer, FirestoreSyncService)> phones = <(DataContainer, FirestoreSyncService)>[];
    for (int i = 0; i < 2; i++) {
      final FakeAuthService auth = FakeAuthService(initialUser: user);
      final DataContainer c = DataContainer.inMemory(auth: auth, clock: () => DateTime.now().millisecondsSinceEpoch);
      final FirestoreSyncService s = FirestoreSyncService(
          db: c.db,
          settings: c.settings,
          auth: auth,
          remote: () => RestFirestoreRemote(token),
          scheduler: SyncScheduler.of(() {}),
          observeAuth: false);
      await s.onUserChanged(uid);
      phones.add((c, s));
    }
    final (DataContainer a, FirestoreSyncService syncA) = phones[0];
    final (DataContainer b, FirestoreSyncService syncB) = phones[1];
    try {
      final Recipe saved = await a.recipes.save(const Recipe(
        '',
        'Emulator chili',
        servings: 6,
        tags: <String>['Dinner'],
        ingredients: <Ingredient>[Ingredient('1 1/2 cups beans', amount: Amount(1.5), name: 'beans')],
      ));
      if (!await syncA.drainOnce() && syncA.status.value == const SyncStatusError(FirestoreSyncService.waitingForRules)) {
        markTestSkipped('rules deny users/{uid}');
        return;
      }
      expect(await syncB.pullAll(), isTrue);
      final Recipe onB = (await b.recipes.get(saved.id))!;
      expect(onB.title, 'Emulator chili');
      expect(onB.ingredients.single.amount!.min, 1.5);
      expect(onB.tags, <String>['Dinner']);
      await b.recipes.toggleFavorite(saved.id);
      expect(await syncB.drainOnce(), isTrue);
      expect(await syncA.pullAll(), isTrue);
      expect((await a.recipes.get(saved.id))!.favorite, isTrue);
    } finally {
      await syncA.dispose();
      await syncB.dispose();
      await a.db.close();
      await b.db.close();
    }
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));

  /// Review fixes against the real emulator + rules: a whole-row upload after a signed-out change back to a default
  /// really resets the server's older value, and a document the rules refuse (a group this user is not in ->
  /// PERMISSION_DENIED) is parked while the user's own row still syncs in the same drain.
  test('defaultsReachTheServer_andARefusedDocumentIsParkedNotBlocking', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final AuthUser user = AuthUser(uid, null, null, null);
    final FakeAuthService auth = FakeAuthService(initialUser: user);
    int now = 10000;
    final DataContainer c = DataContainer.inMemory(auth: auth, clock: () => now);
    final RestFirestoreRemote remote = RestFirestoreRemote(token);
    final FirestoreSyncService sync = FirestoreSyncService(
        db: c.db,
        settings: c.settings,
        auth: auth,
        clock: () => now,
        remote: () => remote,
        scheduler: SyncScheduler.of(() {}),
        observeAuth: false);
    try {
      await sync.onUserChanged(uid);
      final Recipe saved = await c.recipes.save(const Recipe('', 'Fave', favorite: true));
      expect(await sync.drainOnce(), isTrue);
      final String path = SyncCollection.recipes.path(uid);
      expect((await remote.fetch(path)).singleWhere((d) => d.id == saved.id).doc.fields['favorite'], JsonPrimitive(true));

      // Signed out, the favourite is turned off (the default); signing back in uploads the row whole.
      auth.setUser(null);
      await sync.onUserChanged(null);
      now = 20000;
      await c.recipes.update(saved.id, (Recipe it) => it.copyWith(favorite: false));
      // A write the rules refuse, queued before the recipe, so it is pushed (and refused) first.
      final String denied = 'groups/not-a-member-${DateTime.now().microsecondsSinceEpoch}/recipes';
      await c.db.syncOutboxDao().enqueue(
          SyncOutboxEntity(collection: denied, docId: 'x', fieldsJson: '{"title":"Nope"}', createdAt: 1, writerUid: uid));
      auth.setUser(user);
      await sync.onUserChanged(uid);
      final List<String> ids = <String>[for (final r in await c.db.syncOutboxDao().next(10)) r.collection];
      expect(ids.contains(denied) && ids.contains(path), isTrue, reason: '$ids');

      expect(await sync.drainOnce(), isFalse, reason: 'a parked document keeps the drain from reporting done');
      expect((await remote.fetch(path)).singleWhere((d) => d.id == saved.id).doc.fields['favorite'], JsonPrimitive(false));
      final List<SyncOutboxEntity> left = await c.db.syncOutboxDao().next(10);
      expect(<String>[for (final r in left) r.collection], <String>[denied]);
      expect(left.single.attempts, 1);
      expect(
        await sync.status.stream.firstWhere((SyncStatus s) => s is SyncStatusError).timeout(const Duration(seconds: 5)),
        const SyncStatusError(FirestoreSyncService.waitingForRules),
      );
    } finally {
      await sync.dispose();
      await c.db.close();
    }
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));

  /// The Storage emulator against storage.rules (photo backup). Kotlin uploaded over plain HTTP too and then read and
  /// deleted through FirebasePhotoStore; that adapter is the second half of Phase 4, so the reads and deletes here are
  /// the same REST calls, checked for the outcomes PhotoStore maps them to (200 = Ok, 403 = NotAvailable, 404 =
  /// NotFound).
  test('photoStoreAgainstTheStorageEmulator', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    String ref(String owner, String id) => PhotoRefs.of(owner, PhotoRefsKind.recipe, id, 'a' * 32)!;
    final String mine = ref(uid, 'r${DateTime.now().microsecondsSinceEpoch}');
    final List<int> bytes = <int>[for (int i = 0; i < 5000; i++) i & 0xFF];
    expect(await StorageEmulator.upload(mine, bytes, token), 200);
    expect(await StorageEmulator.upload(mine, bytes, token), 403); // never overwritten
    expect(await StorageEmulator.upload(ref('someone-else', 'r1'), bytes, token), 403);
    final (int okCode, List<int> got) = await StorageEmulator.download(mine, token);
    expect(okCode, 200);
    expect(got, bytes);
    expect((await StorageEmulator.download(ref('someone-else', 'r1'), token)).$1, 403);
    expect(await StorageEmulator.delete(mine, token), anyOf(200, 204));
    expect((await StorageEmulator.download(mine, token)).$1, 404);
    expect(await StorageEmulator.delete(mine, token), 404);
  }, skip: skip, timeout: const Timeout(Duration(seconds: 30)));
}
