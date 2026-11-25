// Shared set-up of the sync tests (each Kotlin class repeats it): an in-memory DataContainer, FakeAuthService, a
// FakeSyncRemote and a FirestoreSyncService that does not follow auth (tests call onUserChanged by hand).
import 'dart:async';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_remote.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';

import 'fake_sync_remote.dart';

class SyncRig {
  /// [seedThroughSync]: first-run seeding pulls through this sync service first (Kotlin `AppContainer(sync = sync)`).
  SyncRig({
    required Clock containerClock,
    required Clock syncClock,
    SyncScheduler? scheduler,
    SyncRemote? remote,
    bool seedThroughSync = false,
  })  : auth = FakeAuthService(),
        fake = FakeSyncRemote() {
    c = DataContainer.inMemory(
      clock: containerClock,
      auth: auth,
      accountPulledForSeeding: seedThroughSync ? (String uid) => sync.pullBeforeSeeding(uid) : null,
    );
    final SyncRemote r = remote ?? fake;
    sync = FirestoreSyncService(
      db: c.db,
      settings: c.settings,
      auth: auth,
      clock: syncClock,
      remote: () => r,
      scheduler: scheduler ?? SyncScheduler.of(() {}),
      observeAuth: false,
    );
  }

  final FakeAuthService auth;
  final FakeSyncRemote fake;
  late final DataContainer c;
  late final FirestoreSyncService sync;

  Future<void> signIn(AuthUser user) async {
    auth.setUser(user);
    await sync.onUserChanged(user.uid);
  }

  Future<void> signOut() async {
    auth.setUser(null);
    await sync.onUserChanged(null);
  }

  Future<void> close() async {
    await sync.dispose();
    await c.db.close();
  }
}

/// Kotlin `awaitStatus`: waits (real time, 5 s) until the status is [expected].
Future<void> awaitStatus(SyncService sync, SyncStatus expected) =>
    sync.status.stream.firstWhere((SyncStatus s) => s == expected).timeout(const Duration(seconds: 5));

/// Kotlin `eventually`: polls [check] every 20 ms for up to 5 s.
Future<void> eventually(FutureOr<bool> Function() check) async {
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!await check()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('condition not met in 5 s');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
