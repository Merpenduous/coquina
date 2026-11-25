// Phase 6 prep: the emulator checks Phase 5d and 5e asked for, against the real firestore.rules on the Local Emulator
// Suite (project demo-coquina ONLY; rules read from Claude\firebase, never changed):
//   (a) 5d: unsharing a group recipe (an `isDeleted` marker through the sync outbox) is allowed for the member who shared
//       it and for the group's owner, and refused for another member;
//   (b) 5e: the meal-train "Edit details" writes (removed days, then the train, then new days) go through for the
//       organiser, in that order, and are refused for another member;
//   (c) 5e: a removed claimed day leaves the volunteer's claims/{uid} pointing at it: it must grant nothing.
// The writes are made by the real repositories (MealTrainRepository, SyncOutboxWriter) and pushed by the real
// FirestoreSyncService over RestFirestoreRemote (FirestoreFieldSync's algorithm over REST). Setting up a second group
// member uses the emulator's admin bypass (`Bearer owner`), since only the joinGroup function adds members.
//
// Run: in Claude\firebase `firebase emulators:start --only auth,firestore,storage --project demo-coquina`, then
//   $env:COQUINA_EMULATORS='1'; powershell -NoProfile -File tools\test-locked.ps1 flutter test test/services/emulator
// Without the variable every test here skips.
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/meal_train_repository.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/groups/group_docs.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/emulators.dart';

const String _db = 'http://$emulatorHost:8080/v1/projects/$demoProject/databases/(default)';
const String _docs = 'projects/$demoProject/databases/(default)/documents';

/// The emulator's admin bypass: rules are not applied (set-up and read-back only, never the writes under test).
const String _admin = 'owner';

Future<(int, Object?)> _rest(String method, String url, String bearer, [Object? body]) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest req = await client.openUrl(method, Uri.parse(url));
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final HttpClientResponse res = await req.close();
    final String text = await utf8.decodeStream(res);
    return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
  } finally {
    client.close(force: true);
  }
}

Future<int> _commit(String bearer, List<Map<String, Object?>> writes) async =>
    (await _rest('POST', '$_db/documents:commit', bearer, <String, Object?>{'writes': writes})).$1;

/// A document's fields as Dart values, read past the rules; null when it does not exist.
Future<Map<String, Object?>?> _adminGet(String path) async {
  final (int code, Object? json) = await _rest('GET', '$_db/documents/$path', _admin);
  if (code == 404) return null;
  if (code != 200) throw StateError('admin get $path: $code $json');
  return RestFirestoreRemote.decodeFields((json! as Map<String, Object?>)['fields'] as Map<String, Object?>?);
}

/// Records the order of the pushes the sync service makes.
class _LoggingRemote extends RestFirestoreRemote {
  _LoggingRemote(super.idToken);

  final List<String> pushed = <String>[];
  final List<String> refused = <String>[];

  @override
  Future<StampedDoc> push(String collectionPath, String docId, StampedDoc local) async {
    try {
      final StampedDoc out = await super.push(collectionPath, docId, local);
      pushed.add('$collectionPath/$docId');
      return out;
    } on RestFirestoreException catch (e) {
      refused.add('$collectionPath/$docId ${e.status}');
      rethrow;
    }
  }
}

/// One phone signed in as [uid]: an in-memory database, the real repositories and the real sync service.
class _Phone {
  _Phone(this.uid, String token, String name) : remote = _LoggingRemote(token), auth = FakeAuthService() {
    auth.setUser(AuthUser(uid, null, name, null));
    c = DataContainer.inMemory(clock: () => DateTime.now().millisecondsSinceEpoch, auth: auth);
    sync = FirestoreSyncService(
      db: c.db,
      settings: c.settings,
      auth: auth,
      remote: () => remote,
      scheduler: SyncScheduler.of(() {}),
      observeAuth: false,
    );
  }

  final String uid;
  final _LoggingRemote remote;
  final FakeAuthService auth;
  late final DataContainer c;
  late final FirestoreSyncService sync;

  Future<void> start() => sync.onUserChanged(uid);

  Future<List<SyncOutboxEntity>> queued() => c.db.syncOutboxDao().next(500);

  Future<void> close() async {
    await sync.dispose();
    await c.db.close();
  }
}

void main() {
  final Object skip = emulatorsUp ? false : emulatorsSkipReason;
  int seq = DateTime.now().millisecondsSinceEpoch;
  String unique(String prefix) => '$prefix${seq++}';

  /// A group owned by [owner] whose members are [members] too (the owner's batch create through the rules, then the
  /// other members added past them, as joinGroup's Admin SDK write would).
  Future<String> groupOf(String owner, String ownerToken, List<String> members) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final GroupMember me = GroupMember(owner, 'Owner', role: GroupRole.owner, joinedAt: now);
    final Group g = Group(unique('g'), 'Family', owner,
        members: <GroupMember>[me], inviteCode: InviteCodes.generate(), inviteExpiresAt: now + InviteCodes.expiryMillis, createdAt: now);
    final Map<String, Object?> data = GroupDocs.groupData(g, me, GroupDocs.timestampOf(now));
    final (int created, Object? body) = await _rest('POST', '$_db/documents:commit', ownerToken, <String, Object?>{
      'writes': <Object?>[
        <String, Object?>{
          'update': <String, Object?>{
            'name': '$_docs/groups/${g.id}',
            'fields': <String, Object?>{
              for (final MapEntry<String, Object?> e in data.entries) e.key: _value(e.value),
            },
          },
        },
      ],
    });
    if (created != 200) throw StateError('group create refused: $created $body');
    final Map<String, Object?> everyone = <String, Object?>{
      owner: GroupDocs.memberData(me),
      for (final String m in members) m: GroupDocs.memberData(GroupMember(m, 'Member', joinedAt: now)),
    };
    final int added = await _commit(_admin, <Map<String, Object?>>[
      <String, Object?>{
        'update': <String, Object?>{
          'name': '$_docs/groups/${g.id}',
          'fields': <String, Object?>{
            'members': _value(everyone),
            'memberUids': _value(<Object?>[owner, ...members]),
          },
        },
        'updateMask': <String, Object?>{'fieldPaths': <String>['members', 'memberUids']},
      },
    ]);
    if (added != 200) throw StateError('admin member add: $added');
    return g.id;
  }

  // ---------------------------------------------------------------- (a) 5d group-recipe unshare

  test('groupRecipeUnshare_allowedForTheSharerAndTheOwner_refusedForAnotherMember', () async {
    final (String owner, String ownerToken) = await AuthEmulator.signUpAnonymously();
    final (String sharer, String sharerToken) = await AuthEmulator.signUpAnonymously();
    final (String other, String otherToken) = await AuthEmulator.signUpAnonymously();
    final String g = await groupOf(owner, ownerToken, <String>[sharer, other]);
    final String path = GroupDocs.recipesPath(g);

    // The sharer shares two recipes (the outbox shape ShareToGroupButton queues).
    final _Phone sharerPhone = _Phone(sharer, sharerToken, 'Sam');
    addTearDown(sharerPhone.close);
    await sharerPhone.start();
    for (final String id in <String>['pie', 'stew']) {
      final GroupRecipe gr = GroupRecipe(g, Recipe(id, id), sharer, ownerName: 'Sam', sharedAt: 1);
      await sharerPhone.c.syncOutbox.enqueue(path, id, GroupDocs.shareFields(gr), DateTime.now().millisecondsSinceEpoch);
    }
    expect(await sharerPhone.sync.drainOnce(), isTrue, reason: '${sharerPhone.remote.refused}');

    /// GroupsRepository.unshareRecipe's write: `{isDeleted: true}` on the group copy, through the outbox.
    Future<bool> unshare(_Phone phone, String id) async {
      await phone.c.syncOutbox.enqueue(
          path, id, <String, JsonElement>{FieldMerge.deleted: JsonPrimitive(true)}, DateTime.now().millisecondsSinceEpoch);
      return phone.sync.drainOnce();
    }

    // Another member (neither sharer nor owner): refused, the copy stays shared.
    final _Phone otherPhone = _Phone(other, otherToken, 'Oli');
    addTearDown(otherPhone.close);
    await otherPhone.start();
    expect(await unshare(otherPhone, 'pie'), isFalse);
    expect(otherPhone.remote.refused, <String>['$path/pie PERMISSION_DENIED']);
    expect((await _adminGet('$path/pie'))!['isDeleted'], isFalse);

    // The sharer takes "pie" out; the group's owner takes "stew" out.
    expect(await unshare(sharerPhone, 'pie'), isTrue, reason: '${sharerPhone.remote.refused}');
    expect((await _adminGet('$path/pie'))!['isDeleted'], isTrue);
    final _Phone ownerPhone = _Phone(owner, ownerToken, 'Ann');
    addTearDown(ownerPhone.close);
    await ownerPhone.start();
    expect(await unshare(ownerPhone, 'stew'), isTrue, reason: '${ownerPhone.remote.refused}');
    final Map<String, Object?> stew = (await _adminGet('$path/stew'))!;
    expect(stew['isDeleted'], isTrue);
    expect(stew['ownerUid'], sharer, reason: 'the owner changed only isDeleted (+ _ts)');
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));

  // ---------------------------------------------------------------- (b) + (c) 5e meal-train Edit details

  test('mealTrainEditDetails_organiserWritesGoThroughInOrder_othersAreRefused_andAStaleClaimGrantsNothing', () async {
    final (String org, String orgToken) = await AuthEmulator.signUpAnonymously();
    final (String vol, String volToken) = await AuthEmulator.signUpAnonymously();
    final (String other, String otherToken) = await AuthEmulator.signUpAnonymously();
    final String g = await groupOf(org, orgToken, <String>[vol, other]);
    final LocalDate today = LocalDate.fromDateTime(DateTime.now());
    final LocalDate d1 = today.plusDays(1), d2 = today.plusDays(2), d3 = today.plusDays(3), d8 = today.plusDays(8);

    // The organiser starts a train over days 1..3.
    final _Phone orgPhone = _Phone(org, orgToken, 'Ann');
    addTearDown(orgPhone.close);
    await orgPhone.start();
    final String id = await orgPhone.c.mealTrains.create(
        MealTrain('', g, '', 'The Parkers', d1, today.plusDays(7), address: '1 Main St'), <LocalDate>[d1, d2, d3]);
    expect(await orgPhone.sync.drainOnce(), isTrue, reason: '${orgPhone.remote.refused}');
    final String trainPath = '${MealTrainRepository.trainCollection(g)}/$id';
    String slotId(LocalDate d) => '$id-${d.toEpochDay()}';

    // The volunteer's phone has the train (as its listener would bring it) and claims day 2.
    final _Phone volPhone = _Phone(vol, volToken, 'Vic');
    addTearDown(volPhone.close);
    await volPhone.start();
    await volPhone.c.db.mealTrainsDao().upsert((await orgPhone.c.db.mealTrainsDao().get(id))!);
    await volPhone.c.db.mealTrainsDao().upsertSlots(await orgPhone.c.db.mealTrainsDao().slots(id));
    expect(await volPhone.c.mealTrains.claim(id, d2, 'Lasagna', ClaimKind.meal), isA<ClaimResultClaimed>());
    expect(await volPhone.sync.drainOnce(), isTrue, reason: '${volPhone.remote.refused}');
    expect((await _adminGet('$trainPath/claims/$vol'))!['slotId'], slotId(d2));
    expect((await _rest('GET', '$_db/documents/$trainPath/private/${MealTrainRepository.privateDoc}', volToken)).$1, 200,
        reason: 'a live claim reads the address');
    // The organiser's phone hears of the claim.
    await orgPhone.c.db.mealTrainsDao().upsertSlots(<MealTrainSlotEntity>[
      for (final MealTrainSlotEntity s in await volPhone.c.db.mealTrainsDao().slots(id))
        if (s.id == slotId(d2)) s,
    ]);

    // Edit details: days 2..9, meal days 3 and 8. Day 1 (open) and day 2 (claimed, confirmed) go; day 8 is new.
    final MealTrain before = (await orgPhone.c.mealTrains.get(id))!;
    expect(await orgPhone.c.mealTrains.updateDetails(id, before.copyWith(start: d2, end: today.plusDays(9)), <LocalDate>[d3, d8]),
        isA<EditTrainNeedsConfirm>());
    expect(await orgPhone.c.mealTrains.updateDetails(id, before.copyWith(start: d2, end: today.plusDays(9)), <LocalDate>[d3, d8],
            releaseClaimed: true),
        isA<EditTrainSaved>());
    final List<SyncOutboxEntity> edit = await orgPhone.queued();
    final List<String> editDocs = <String>[for (final SyncOutboxEntity e in edit) '${e.collection}/${e.docId}'];
    expect(editDocs, <String>[
      '$trainPath/slots/${slotId(d1)}',
      '$trainPath/slots/${slotId(d2)}',
      trainPath,
      '$trainPath/private/${MealTrainRepository.privateDoc}',
      '$trainPath/slots/${slotId(d8)}',
    ]);

    // (b) The same writes from another member, then from the volunteer: every one refused.
    for (final (String who, String token) in <(String, String)>[('other', otherToken), ('volunteer', volToken)]) {
      final RestFirestoreRemote r = RestFirestoreRemote(token);
      for (final SyncOutboxEntity e in edit) {
        final String doc = '${e.collection}/${e.docId}';
        Object? failure;
        try {
          await r.push(e.collection, e.docId,
              FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[(LocalSyncStore.parseFields(e.fieldsJson), e.createdAt)]));
        } on RestFirestoreException catch (x) {
          failure = x.status;
        }
        // (The volunteer may give their own day back, volunteerUid -> null, but isDeleted is not theirs to set.)
        expect(failure, 'PERMISSION_DENIED', reason: '$who $doc');
      }
    }
    expect((await _adminGet('$trainPath/slots/${slotId(d1)}'))!['isDeleted'], isFalse, reason: 'nothing of theirs landed');
    expect(await _adminGet('$trainPath/slots/${slotId(d8)}'), isNull);

    // (b) The organiser's own drain: every write goes through, in the outbox order.
    expect(await orgPhone.sync.drainOnce(), isTrue, reason: '${orgPhone.remote.refused}');
    expect(orgPhone.remote.pushed.sublist(orgPhone.remote.pushed.length - editDocs.length), editDocs);
    expect(await orgPhone.c.db.syncOutboxDao().count(), 0);
    final Map<String, Object?> train = (await _adminGet(trainPath))!;
    expect((train['startEpochDay'], train['endEpochDay']), (d2.toEpochDay(), today.plusDays(9).toEpochDay()));
    final Map<String, Object?> removedClaimed = (await _adminGet('$trainPath/slots/${slotId(d2)}'))!;
    expect((removedClaimed['isDeleted'], removedClaimed['volunteerUid']), (true, null));
    expect((await _adminGet('$trainPath/slots/${slotId(d1)}'))!['isDeleted'], isTrue);
    expect((await _adminGet('$trainPath/slots/${slotId(d8)}'))!['epochDay'], d8.toEpochDay());

    // (c) The volunteer's claims/{uid} still points at the removed day, and it grants nothing.
    expect((await _adminGet('$trainPath/claims/$vol'))!['slotId'], slotId(d2));
    expect((await _rest('GET', '$_db/documents/$trainPath/private/${MealTrainRepository.privateDoc}', volToken)).$1, 403,
        reason: 'hasLiveClaim checks the slot, whose volunteerUid is now null');
    final RestFirestoreRemote volRemote = RestFirestoreRemote(volToken);
    Object? repoint;
    try {
      await volRemote.push('$trainPath/claims', vol,
          StampedDoc.stamped(<String, JsonElement>{'slotId': JsonPrimitive(slotId(d2)), 'updatedAt': JsonPrimitive(1)},
              DateTime.now().millisecondsSinceEpoch));
    } on RestFirestoreException catch (x) {
      repoint = x.status;
    }
    expect(repoint, 'PERMISSION_DENIED', reason: 'a claim index can only point at a day you hold');
    // The only clean-up the rules allow is a delete (the organiser or the volunteer); the outbox only merges, so the
    // app does not write one (HANDOVER "Phase 6 prep"). Another member may not delete it; the organiser may.
    expect((await _rest('DELETE', '$_db/documents/$trainPath/claims/$vol', otherToken)).$1, 403);
    expect((await _rest('DELETE', '$_db/documents/$trainPath/claims/$vol', orgToken)).$1, 200);
    expect(await _adminGet('$trainPath/claims/$vol'), isNull);
  }, skip: skip, timeout: const Timeout(Duration(seconds: 90)));
}

/// A Dart value as a Firestore typed value (Timestamps from GroupDocs included).
Map<String, Object?> _value(Object? v) => switch (v) {
    final Timestamp t => <String, Object?>{'timestampValue': t.toDate().toUtc().toIso8601String()},
    final Map<String, Object?> m => <String, Object?>{
        'mapValue': <String, Object?>{'fields': <String, Object?>{for (final MapEntry<String, Object?> e in m.entries) e.key: _value(e.value)}},
      },
    final List<Object?> xs => <String, Object?>{
        'arrayValue': <String, Object?>{'values': <Object?>[for (final Object? x in xs) _value(x)]},
      },
    _ => RestFirestoreRemote.encodeValue(v),
  };
