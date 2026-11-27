// Todd's change (1.0.27): "Cloud sync needs a pack". Sync runs only for an account that ever bought a pack or is on
// the family allowlist; everyone else stays signed in with their data on the phone, and nothing is ever deleted.
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/sync/cloud_sync_gate.dart';
import 'package:test/test.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann', null);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('CloudSyncGateRemote.ask', () {
    Future<bool?> ask({bool? family, Map<String, Object?>? ledger, bool ledgerFails = false, bool noLedger = false}) =>
        CloudSyncGateRemote.ask('u',
            family: () async => family,
            ledger: noLedger
                ? null
                : () async {
                    if (ledgerFails) throw StateError('offline');
                    return ledger;
                  });

    test('family, or any pack ever bought (any size, balance spent or not), may sync', () async {
      expect(await ask(family: true), isTrue);
      expect(await ask(family: false, ledger: <String, Object?>{'bought': 75, 'balance': 0}), isTrue);
      expect(await ask(family: false, ledger: <String, Object?>{'balance': 0, 'used': 3}), isTrue);
      expect(await ask(family: null, ledger: <String, Object?>{'balance': 12}), isTrue);
    });

    test('no pack and not family: no; unsure: null (keep what we had)', () async {
      expect(await ask(family: false, ledger: null), isFalse);
      expect(await ask(family: false, ledger: <String, Object?>{'bought': 0, 'balance': 0}), isFalse);
      expect(await ask(family: null, ledger: null), isNull, reason: 'the family answer is missing');
      expect(await ask(family: false, ledgerFails: true), isNull);
      expect(await ask(family: false, noLedger: true), isNull);
    });
  });

  group('CloudSyncGate', () {
    late FakeAuthService auth;
    late InMemorySettings settings;
    late bool? answer;
    late CloudSyncGate gate;

    setUp(() {
      auth = FakeAuthService();
      settings = InMemorySettings();
      answer = null;
      gate = CloudSyncGate(auth: auth, settings: settings, remote: (String _) async => answer)..start();
    });
    tearDown(() => gate.dispose());

    test('signed out: no sync, no note', () async {
      await _settle();
      expect(gate.effectiveUid.value, isNull);
      expect(gate.needsPack.value, isFalse);
    });

    test('an account with a pack syncs and is remembered for offline starts', () async {
      answer = true;
      auth.setUser(_ann);
      await _settle();
      expect(gate.effectiveUid.value, 'ann');
      expect(gate.needsPack.value, isFalse);
      expect(await settings.cloudSyncEntitledUid(), 'ann');
    });

    test('an account without a pack stays local and sees the note; buying a pack turns sync on', () async {
      answer = false;
      auth.setUser(_ann);
      await _settle();
      expect(gate.effectiveUid.value, isNull, reason: 'sync sees "signed out": nothing pulled, pushed or deleted');
      expect(gate.needsPack.value, isTrue);
      answer = true;
      await gate.recheck();
      expect(gate.effectiveUid.value, 'ann');
      expect(gate.needsPack.value, isFalse);
    });

    test('offline: a confirmed account keeps syncing; an unknown one waits without the note', () async {
      await settings.setCloudSyncEntitledUid('ann');
      answer = null;
      auth.setUser(_ann);
      await _settle();
      expect(gate.effectiveUid.value, 'ann');
      await settings.setCloudSyncEntitledUid(null);
      auth.setUser(const AuthUser('bob', 'bob@example.com', 'Bob', null));
      await _settle();
      expect(gate.effectiveUid.value, isNull);
      expect(gate.needsPack.value, isFalse, reason: 'unsure is not "no"');
    });

    test('a server "no" for a cached account pauses it and forgets the cache (data stays put)', () async {
      await settings.setCloudSyncEntitledUid('ann');
      answer = false;
      auth.setUser(_ann);
      await _settle();
      expect(gate.effectiveUid.value, isNull);
      expect(gate.needsPack.value, isTrue);
      expect(await settings.cloudSyncEntitledUid(), isNull);
    });

    test('signing out clears the note', () async {
      answer = false;
      auth.setUser(_ann);
      await _settle();
      auth.setUser(null);
      await _settle();
      expect(gate.needsPack.value, isFalse);
      expect(gate.effectiveUid.value, isNull);
    });
  });

  test('the note says backup comes with any pack and that export stays free', () {
    expect(cloudSyncNeedsPack, 'Cloud backup comes with any Advanced features pack');
    expect(cloudSyncNeedsPackDetail, contains('nothing is deleted'));
    expect(cloudSyncNeedsPackDetail, contains('Export my recipes is always free'));
  });
}
