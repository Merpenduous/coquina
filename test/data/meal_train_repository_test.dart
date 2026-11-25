// Port of core/src/test/.../data/MealTrainRepositoryTest.kt (5 tests).
import 'dart:convert';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/data/meal_train_repository.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:test/test.dart';

void main() {
  late FakeAuthService auth;
  late DataContainer c;
  final LocalDate mon = LocalDate.of(2026, 3, 2);

  setUp(() {
    auth = FakeAuthService();
    c = DataContainer.inMemory(auth: auth);
  });
  tearDown(() => c.db.close());

  MealTrain draft({String groupId = 'group-family'}) => MealTrain(
        '', groupId, '', 'The Parkers', mon, mon.plusDays(6),
        address: '12 Elm Street', dropoffWindow: '5-6 pm', allergies: 'No peanuts',
      );

  test('createAndClaimSignedOutStaysLocal', () async {
    final String id = await c.mealTrains.create(draft(), <LocalDate>[mon, mon.plusDays(2), mon.plusDays(9)]);
    final MealTrain train = (await c.mealTrains.observe(id).first)!;
    expect(train.organizerUid, MealTrainRepository.localUid);
    expect((await c.mealTrains.slots(id)).length, 2); // the day outside the range is dropped
    final ClaimResult r = await c.mealTrains.claim(id, mon, 'Lasagna', ClaimKind.meal);
    expect(r, isA<ClaimResultClaimed>());
    expect((await c.mealTrains.slots(id)).first.claim!.volunteerName, 'You');
    expect(await c.mealTrains.claim(id, mon, 'Soup', ClaimKind.meal), isA<ClaimResultAlreadyClaimed>());
    expect(await c.mealTrains.claim(id, mon.plusDays(1), 'Soup', ClaimKind.meal), const ClaimResultNotNeeded());
    expect(await c.db.syncOutboxDao().count(), 0);
    expect(c.mealTrains.canSeePrivate(train, await c.mealTrains.slots(id)), isTrue);
  });

  test('signedInSharedGroupQueuesOutboxWithPrivateSplit', () async {
    auth.setUser(const AuthUser('uid-1', 'a@example.com', 'Ann Lee', null));
    final String id = await c.mealTrains.create(draft(groupId: 'g42'), <LocalDate>[mon]);
    final List<SyncOutboxEntity> items = await c.db.syncOutboxDao().next(50);
    final SyncOutboxEntity train = items.singleWhere((SyncOutboxEntity it) => it.collection == 'groups/g42/mealTrains');
    expect(train.fieldsJson.contains('Elm'), isFalse);
    expect(train.fieldsJson.contains('uid-1'), isTrue);
    final SyncOutboxEntity private =
        items.singleWhere((SyncOutboxEntity it) => it.collection == 'groups/g42/mealTrains/$id/private');
    expect(private.docId, 'details');
    expect(private.fieldsJson.contains('12 Elm Street'), isTrue);
    expect(items.where((SyncOutboxEntity it) => it.collection == 'groups/g42/mealTrains/$id/slots').length, 1);

    await c.mealTrains.claim(id, mon, 'Chili', ClaimKind.meal);
    final SyncOutboxEntity claims = (await c.db.syncOutboxDao().next(50))
        .singleWhere((SyncOutboxEntity it) => it.collection == 'groups/g42/mealTrains/$id/claims');
    expect(claims.docId, 'uid-1');
    final String slotId = (await c.mealTrains.slots(id)).single.id;
    // The rules' claims/{uid} shape: {slotId, updatedAt} and nothing else.
    expect((jsonDecode(claims.fieldsJson) as Map<String, Object?>).keys.toSet(), <String>{'slotId', 'updatedAt'});
    expect(claims.fieldsJson.contains(slotId), isTrue);
    expect((await c.mealTrains.slots(id)).single.claim!.volunteerName, 'Ann Lee');

    // Releasing the only day writes no index (the stale one points at a free slot and grants nothing).
    await c.db.syncOutboxDao().clear();
    expect(await c.mealTrains.unclaim(id, mon), isTrue);
    final List<SyncOutboxEntity> after = await c.db.syncOutboxDao().next(50);
    expect(after.every((SyncOutboxEntity it) => !it.collection.endsWith('/claims')), isTrue);
    expect(after.singleWhere((SyncOutboxEntity it) => it.collection.endsWith('/slots')).fieldsJson.contains('"volunteerUid":null'),
        isTrue);
  });

  test('localStubGroupNeverSyncsEvenSignedIn', () async {
    auth.setUser(const AuthUser('uid-1', null, null, null));
    final String id = await c.mealTrains.create(draft(), <LocalDate>[mon]);
    await c.mealTrains.claim(id, mon, 'Chili', ClaimKind.meal);
    expect(await c.db.syncOutboxDao().count(), 0);
  });

  test('claimOnADayWithoutASlotIsRefusedAndWritesNothing', () async {
    auth.setUser(const AuthUser('uid-1', null, null, null));
    // A train synced from someone else with every weekday needed but no slots opened yet.
    await c.db.mealTrainsDao().upsert(MealTrainEntity('t8', 'g42', 'someone-else', 'The Parkers', null, null, 4, null, null,
        mon.toEpochDay(), mon.plusDays(3).toEpochDay(), 127, false, 1, 1));
    expect(await c.mealTrains.claim('t8', mon.plusDays(1), 'Tacos', ClaimKind.meal), const ClaimResultNoSlot());
    expect(await c.mealTrains.slots('t8'), isEmpty);
    expect(await c.db.syncOutboxDao().count(), 0);
  });

  test('nonClaimerCannotSeePrivateAndCannotUnclaimOthers', () async {
    const int now = 1;
    await c.db.mealTrainsDao().upsert(MealTrainEntity('t9', 'group-family', 'someone-else', 'The Parkers', '12 Elm Street',
        '5-6 pm', 4, null, null, mon.toEpochDay(), mon.plusDays(3).toEpochDay(), 127, false, now, now));
    await c.db.mealTrainsDao().upsertSlots(<MealTrainSlotEntity>[
      MealTrainSlotEntity('s1', 't9', mon.toEpochDay(), 'bob', 'Bob', 'Soup', null, false, null, now),
    ]);
    final MealTrain train = (await c.mealTrains.get('t9'))!;
    expect(c.mealTrains.canSeePrivate(train, await c.mealTrains.slots('t9')), isFalse);
    expect(await c.mealTrains.unclaim('t9', mon), isFalse);
    expect(await c.mealTrains.delete('t9'), isFalse);
    // Claim a day: now the address is visible.
    await c.db.mealTrainsDao().upsertSlots(<MealTrainSlotEntity>[
      MealTrainSlotEntity('s2', 't9', mon.plusDays(1).toEpochDay(), null, null, null, null, false, null, now),
    ]);
    expect(await c.mealTrains.claim('t9', mon.plusDays(1), 'Tacos', ClaimKind.meal), isA<ClaimResultClaimed>());
    expect(c.mealTrains.canSeePrivate(train, await c.mealTrains.slots('t9')), isTrue);
    expect(await c.mealTrains.unclaim('t9', mon.plusDays(1)), isTrue);
  });
}
