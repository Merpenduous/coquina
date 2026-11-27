// Todd's change (1.0.27): with a gate, sync follows the account allowed to sync, not the raw sign-in. An account
// without a pack pushes nothing and its local recipes are never cleared; once allowed, what waited goes up.
import 'package:coquina/data/data_container.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_remote.dart';

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  test('signed in without a pack: nothing goes up, nothing is cleared; with a pack the waiting recipe goes up',
      () async {
    final FakeAuthService auth = FakeAuthService();
    final DataContainer c = DataContainer.inMemory(clock: () => 1000, auth: auth);
    final FakeSyncRemote remote = FakeSyncRemote();
    final MutableStateFlow<String?> allowed = MutableStateFlow<String?>(null);
    final FirestoreSyncService sync = FirestoreSyncService(
      db: c.db,
      settings: c.settings,
      auth: auth,
      clock: () => 1000,
      remote: () => remote,
      scheduler: SyncScheduler.of(() {}),
      syncUser: allowed,
    );
    addTearDown(() async {
      await sync.dispose();
      await c.close();
    });

    auth.setUser(const AuthUser('ann', 'ann@example.com', 'Ann', null));
    await _settle();
    final Recipe soup = await c.recipes.save(const Recipe('', 'Soup'));
    await sync.drainOnce();
    expect(remote.pushes, 0, reason: 'no pack: the cloud is not touched');
    expect(sync.status.value, const SyncStatusSignedOut(), reason: 'sync sees "signed out"');
    expect((await c.recipes.get(soup.id))?.title, 'Soup', reason: 'local data stays');

    allowed.value = 'ann'; // a pack was bought
    await _settle();
    await sync.enqueueUnsynced();
    await sync.drainOnce();
    expect(remote.pushedIds, contains(soup.id), reason: 'what waited goes up');
    expect((await c.recipes.get(soup.id))?.title, 'Soup');
  });
}
