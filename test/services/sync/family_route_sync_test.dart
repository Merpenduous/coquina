// Family (2026-11-27): while the plan and grocery tables are routed to a family, sync reads and writes
// families/{fid}/plan|grocery; the person's own plan docs are not applied over the family's; a person without a pack
// of their own syncs ONLY the family's plan and list; writes for a family the phone no longer routes are dropped.
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/services/sync/cloud_sync_gate.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_remote.dart';

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 50));

StampedDoc _plan(String id, String title, int day) => StampedDoc.stamped(
    SyncMappers.planFields(PlanEntry(id, day, PlanKind.note, title)).map(
        (String k, JsonElement v) => MapEntry<String, JsonElement>(k, v))
      ..[FieldMerge.deleted] = JsonPrimitive(false),
    5000);

void main() {
  test('SyncCollection: family paths for the plan and the list only', () {
    expect(SyncCollection.plan.pathFor('ann', 'f1'), 'families/f1/plan');
    expect(SyncCollection.grocery.pathFor('ann', 'f1'), 'families/f1/grocery');
    expect(SyncCollection.recipes.pathFor('ann', 'f1'), 'users/ann/recipes');
    expect(SyncCollection.plan.pathFor('ann', null), 'users/ann/plan');
    expect(SyncCollection.fromPath('families/f1/plan'), SyncCollection.plan);
    expect(SyncCollection.fromPath('families/f1/recipes'), isNull);
    expect(SyncCollection.familyOf('families/f1/grocery'), 'f1');
    expect(SyncCollection.uidOf('families/f1/grocery'), isNull);
  });

  test('the gate opens sync for an entitled family without a pack of your own, and keeps "personal" off', () async {
    final FakeAuthService auth = FakeAuthService(initialUser: const AuthUser('ann', null, 'Ann', null));
    final CloudSyncGate gate =
        CloudSyncGate(auth: auth, settings: InMemorySettings(), remote: (String _) async => false);
    gate.start();
    await _settle();
    expect(gate.effectiveUid.value, isNull);
    expect(gate.needsPack.value, isTrue);
    gate.setFamilySyncs(true);
    expect(gate.effectiveUid.value, 'ann');
    expect(gate.personalAllowed.value, isFalse);
    gate.setFamilySyncs(false);
    expect(gate.effectiveUid.value, isNull);
    await gate.dispose();
  });

  test('routed to a family: pulls and pushes go to the family, own plan docs stay out, own recipes need a pack',
      () async {
    final FakeAuthService auth = FakeAuthService(initialUser: const AuthUser('ann', null, 'Ann', null));
    final DataContainer c = DataContainer.inMemory(clock: () => 6000, auth: auth);
    final FakeSyncRemote remote = FakeSyncRemote();
    final MutableStateFlow<String?> allowed = MutableStateFlow<String?>('ann');
    final MutableStateFlow<bool> personal = MutableStateFlow<bool>(false); // no pack of her own
    final FirestoreSyncService sync = FirestoreSyncService(
      db: c.db,
      settings: c.settings,
      auth: auth,
      clock: () => 6000,
      remote: () => remote,
      scheduler: SyncScheduler.of(() {}),
      syncUser: allowed,
      family: c.familyRoute.active,
      personal: personal,
    );
    addTearDown(() async {
      await sync.dispose();
      await c.close();
    });
    await c.familyRoute.route('ann', 'f1');
    await _settle();

    remote.docs['families/f1/plan'] = <String, StampedDoc>{'p1': _plan('p1', 'Tacos', 10)};
    remote.docs['users/ann/plan'] = <String, StampedDoc>{'own': _plan('own', 'My own', 11)};
    expect(await sync.pullAll(), isTrue);
    final List<PlanEntry> plan = await c.plan.range(0, 100);
    expect(plan.map((PlanEntry e) => e.title), <String>['Tacos'], reason: "only the family's plan is on screen");

    await c.plan.upsert(const PlanEntry('p2', 12, PlanKind.note, 'Pizza'));
    final Recipe soup = await c.recipes.save(const Recipe('', 'Soup'));
    await sync.drainOnce();
    expect(remote.doc('families/f1/plan', 'p2'), isNotNull, reason: "the edit went to the family's plan");
    expect(remote.doc('users/ann/plan', 'p2'), isNull);
    expect(remote.doc('users/ann/recipes', soup.id), isNull, reason: 'her own recipes need a pack of her own');

    // She leaves: a write still queued for the family has nowhere to go and is dropped, not sent.
    await c.plan.upsert(const PlanEntry('p3', 13, PlanKind.note, 'Late edit'));
    await c.familyRoute.route('ann', null);
    await _settle();
    await sync.drainOnce();
    expect(remote.doc('families/f1/plan', 'p3'), isNull);
    expect(await c.db.syncOutboxDao().countForDoc('families/f1/plan', 'p3'), 0);
  });
}
