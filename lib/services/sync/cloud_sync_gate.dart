// Todd's change (1.0.27): "make backup an advanced feature" -> "Cloud sync needs a pack" (re-confirmed 2026-11-27
// 09:11Z). Cloud sync and backup of recipes, plan, pantry and grocery run only for an account that has EVER bought an
// Advanced features pack (any size; the balance does not matter) or is on the family allowlist (Todd, the review
// account). Everyone else still signs in (groups, sharing, Ideas, feedback, account deletion all work); their data
// simply stays on the phone, and Settings > Export my recipes stays free.
//
// How: the sync service follows [effectiveUid] instead of the raw sign-in. For an account without a pack it reads
// null, exactly like being signed out: nothing is pulled or pushed, NOTHING is deleted (here or in the cloud), and
// changes made meanwhile wait in the outbox (queued as signed-out rows) to go up as soon as sync is allowed. Buying a
// pack (or the server confirming one later) flips it back on.
//
// The decision follows the entitlement, not the Advanced features switch: turning advanced features off on this
// phone does not stop the backup a person paid for.
import 'dart:async';

import '../../data/settings/settings_store.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';

/// Shown in Settings while sync is paused for want of a pack.
const String cloudSyncNeedsPack = 'Cloud backup comes with any Advanced features pack';
const String cloudSyncNeedsPackDetail =
    'Your recipes, plan and lists stay on this phone and nothing is deleted. Get any pack and they back up and sync '
    'again. Export my recipes is always free.';

class CloudSyncGate {
  /// [remote] asks the server for [uid]: true (a pack was bought or family), false (neither), null (could not tell:
  /// offline, no Firebase). The last confirmed account is kept in [settings], so an offline start keeps syncing.
  CloudSyncGate({required this._auth, required this._settings, required this._remote});

  final AuthService _auth;
  final SettingsStore _settings;
  final Future<bool?> Function(String uid) _remote;

  final MutableStateFlow<String?> _effective = MutableStateFlow<String?>(null);
  final MutableStateFlow<bool> _needsPack = MutableStateFlow<bool>(false);
  StreamSubscription<AuthUser?>? _sub;
  int _generation = 0;

  /// The account sync may use: the signed-in uid once it is allowed to sync, else null.
  late final StateFlow<String?> effectiveUid = _effective.asStateFlow();

  /// Family (2026-11-27): whether the person's OWN data syncs (their pack). [effectiveUid] can also be set while this
  /// is false: then only their family's plan and grocery list sync ("one pack covers the family").
  late final StateFlow<bool> personalAllowed = _personal.asStateFlow();
  final MutableStateFlow<bool> _personal = MutableStateFlow<bool>(false);
  String? _personalUid;
  bool _familySyncs = false;

  /// Family: the signed-in person's family syncs (FamilyService, from families/{fid}.entitled).
  void setFamilySyncs(bool on) {
    _familySyncs = on;
    _publish();
  }

  void _setPersonal(String? uid) {
    _personalUid = uid;
    _publish();
  }

  void _publish() {
    final String? signedIn = _auth.signedInUser.value?.uid;
    _personal.value = _personalUid != null;
    _effective.value = _personalUid ?? (_familySyncs ? signedIn : null);
  }

  /// Signed in, checked, and not allowed: Settings shows [cloudSyncNeedsPack] with a link to the packs.
  late final StateFlow<bool> needsPack = _needsPack.asStateFlow();

  /// Starts following sign-in. Idempotent.
  void start() {
    _sub ??= _auth.signedInUser.stream.listen((AuthUser? u) => unawaited(_check(u?.uid)));
    unawaited(_check(_auth.signedInUser.value?.uid));
  }

  /// Asks again (after a purchase, on "Check again", when the app comes back to the front).
  Future<void> recheck() => _check(_auth.signedInUser.value?.uid);

  Future<void> _check(String? uid) async {
    final int gen = ++_generation;
    if (uid == null) {
      _setPersonal(null);
      _needsPack.value = false;
      return;
    }
    // A confirmed account syncs at once (offline starts included); the server can still say no below.
    final String? cached = await _settingsSafe<String?>(() => _settings.cloudSyncEntitledUid());
    if (gen != _generation) return;
    if (cached == uid) {
      _setPersonal(uid);
      _needsPack.value = false;
    } else if (_personalUid != uid) {
      // Another account than the one syncing: nothing syncs for it until the server says it may.
      _setPersonal(null);
      _needsPack.value = false;
    }
    bool? allowed;
    try {
      allowed = await _remote(uid);
    } on Object {
      allowed = null;
    }
    if (gen != _generation || _auth.signedInUser.value?.uid != uid) return;
    if (allowed == null) return; // could not tell: keep what we had (cached account syncs, others wait)
    if (allowed) {
      _setPersonal(uid);
      _needsPack.value = false;
      if (cached != uid) await _settingsSafe(() => _settings.setCloudSyncEntitledUid(uid));
    } else {
      _setPersonal(null);
      _needsPack.value = true;
      if (cached == uid) await _settingsSafe(() => _settings.setCloudSyncEntitledUid(null));
    }
  }

  Future<T?> _settingsSafe<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on Object {
      return null;
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }

  /// The server's ledger fields say a pack was bought at some point (bought, used or a balance left).
  static bool everBought(Map<String, Object?>? ledger) {
    if (ledger == null) return false;
    num n(String k) => (ledger[k] as num?) ?? 0;
    return n('bought') > 0 || n('used') > 0 || n('balance') > 0;
  }
}

/// The server's answer for the gate: family (getQuota) or a pack bought at some point (the ledger the owner may read).
abstract final class CloudSyncGateRemote {
  /// True / false, or null when it could not tell (offline, no Firebase, a failed read).
  static Future<bool?> ask(
    String uid, {
    required Future<bool?> Function() family,
    required Future<Map<String, Object?>?> Function()? ledger,
  }) async {
    bool? fam;
    try {
      fam = await family();
    } on Object {
      fam = null;
    }
    if (fam == true) return true;
    if (ledger == null) return null;
    try {
      if (CloudSyncGate.everBought(await ledger())) return true;
    } on Object {
      return null;
    }
    // No pack on record; without the family answer we cannot be sure it is a "no".
    return fam == null ? null : false;
  }
}
