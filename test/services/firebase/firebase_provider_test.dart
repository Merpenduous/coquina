// Port of core/src/test/.../firebase/FirebaseProviderTest.kt (5 tests).
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:coquina/data/settings/preferences_file.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/firebase/firebase_provider.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

class _TerminableFirestore extends FakeFirebaseFirestore {
  bool terminated = false;

  @override
  Future<void> terminate() async => terminated = true;
}

void main() {
  test('buildConfigDecidesEmulatorsAndTheEmulatorAppIsDemoOnly', () {
    // Phone builds use the real project unless built with --dart-define=USE_EMULATORS=true; the emulator app always
    // lands on demo-coquina.
    final FirebaseConfig cfg = FirebaseConfig.fromEnvironment();
    expect(cfg.useEmulators, const bool.fromEnvironment('USE_EMULATORS'));
    expect(cfg.emulatorHost.trim(), isNotEmpty);
    expect(FirebaseConfig.demoOptions.projectId, 'demo-coquina');
    expect(FirebaseConfig.demoOptions.projectId.startsWith('demo-'), isTrue);
  });

  test('neverInitialisesUnderRobolectric', () async {
    // Kotlin: never under Robolectric. Here: never under `flutter test`.
    final FirebaseProvider p = FirebaseProvider();
    expect(FirebaseProvider.isUnderTests, isTrue);
    expect(await p.init(), isNull);
    expect(p.app, isNull);
    expect(p.isAvailable, isFalse);
  });

  /// The local data wipe terminates Firestore; afterwards the provider must hand out a NEW client, not the terminated
  /// one. Kotlin built the demo-coquina app under Robolectric; the Flutter plugins cannot run on the host, so the
  /// provider's cache is driven with fake_cloud_firestore clients. (The Functions half of the Kotlin test, which only
  /// checks that the client is re-read, cannot run here: FirebaseFunctions needs a real FirebaseApp.)
  test('resetAfterTerminateGivesAFreshFirestore', () async {
    final FirebaseProvider p = FirebaseProvider.withClients(firestore: _TerminableFirestore.new);
    expect(p.isAvailable, isTrue);
    expect(p.hasFirestoreInstance, isFalse);
    final FirebaseFirestore first = p.firestore;
    expect(identical(first, p.firestore), isTrue); // cached
    await first.terminate();
    expect((first as _TerminableFirestore).terminated, isTrue);
    p.reset();
    expect(p.hasFirestoreInstance, isFalse);
    final FirebaseFirestore second = p.firestore;
    expect(identical(first, second), isFalse, reason: 'a terminated client must not come back');
    expect(p.hasFirestoreInstance, isTrue);
    await second.terminate();
    p.reset();
  });

  test('inMemoryContainerKeepsSignedOutFakes', () async {
    final CloudServices c = CloudServices.inMemory();
    addTearDown(c.data.close);
    expect(c.firebase, isNull);
    expect(c.auth.signedInUser.value, isNull);
    expect(c.auth.googleSignInAvailable, isFalse);
    expect(c.sync.status.value, const SyncStatusSignedOut());
    expect(c.entitlements.plus.value.active, isFalse);
  });

  test('dataStoreSettingsHaveMilestone2Defaults', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('coquina_ds');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final DataStoreSettings s = DataStoreSettings(PreferencesFile(File('${tmp.path}/settings.preferences_pb')));
    expect(await s.firstRunDone.first, isFalse);
    expect(await s.storePreference.first, GroceryStorePreference.kroger);
    expect(await s.lastSyncAt.first, isNull);
    await s.setFirstRunDone(true);
    await s.setStorePreference(GroceryStorePreference.instacart);
    await s.setLastSyncAt(42);
    expect(await s.firstRunDone.first, isTrue);
    expect(await s.storePreference.first, GroceryStorePreference.instacart);
    expect(await s.lastSyncAt.first, 42);
    await s.setLastSyncAt(null);
    expect(await s.lastSyncAt.first, isNull);
  });
}
