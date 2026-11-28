// Todd's change (1.0.37, "Build the family shopping notify"): this phone's push address for the family grocery list.
//
// The server (functions/familyNotify.js, onFamilyGroceryAdded) tells the other members when someone adds to the
// shared list. It finds each member's phones at users/{uid}/devices/{id} {token, platform, familyNotify, updatedAt}.
// This keeps that document current: written while someone is signed in (only when it changed: the last one written is
// remembered in settings), the switch in Settings sets `familyNotify`, and sign-out deletes it first (after
// sign-out the rules no longer let this phone touch the account's documents, and the next person must not get the
// previous one's notifications). Account deletion removes it with the rest of users/{uid} on the server.
//
// iPhone: FCM needs an APNs key in the Firebase console and the push capability on the app id (Todd's steps); until
// then getToken() fails, which is caught and simply means no device document.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../data/settings/settings_store.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';

/// The push side (FirebaseMessaging in the app, a fake in tests).
abstract interface class PushTokens {
  /// Asks for notification permission where the OS wants it (Android 13+, iOS). True = may show them.
  Future<bool> askPermission();

  /// This install's push token, or null when there is none (no Play services, no APNs key yet, offline).
  Future<String?> token();

  Stream<String> get tokenRefresh;

  /// Messages that arrive while the app is open (the OS shows the others itself): (title, body).
  Stream<(String, String)> get foreground;
}

/// Where the device documents live (Firestore in the app, a map in tests).
abstract interface class DeviceDocs {
  Future<void> put(String uid, String id, Map<String, Object?> data);
  Future<void> remove(String uid, String id);
}

class FamilyNotifyDevices {
  FamilyNotifyDevices({
    required this._push,
    required this._docs,
    required this._user,
    required this._settings,
    required this._platform,
    required this._family,
  });

  /// The family whose list this phone shares (FamilyService.routed): no family, no device document and no
  /// notification-permission question.
  final StateFlow<String?> _family;

  final PushTokens _push;
  final DeviceDocs _docs;
  final StateFlow<AuthUser?> _user;
  final SettingsStore _settings;
  final String _platform;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  final Mutex _lock = Mutex();
  String? _token;

  /// Shown at the top of the app while it is open.
  Stream<(String, String)> get foreground => _push.foreground;

  static String idOf(String token) => sha256.convert(utf8.encode(token)).toString().substring(0, 24);

  void start() {
    _subs.add(_user.stream.listen((AuthUser? u) => unawaited(refresh())));
    _subs.add(_family.stream.listen((String? _) => unawaited(refresh())));
    _subs.add(_push.tokenRefresh.listen((String t) {
      _token = t;
      unawaited(refresh());
    }, onError: (Object _) {}));
    unawaited(refresh());
  }

  /// Writes this phone's document for whoever is signed in, when anything about it changed.
  Future<void> refresh() => _lock.withLock(() async {
        final String? uid = _user.value?.uid;
        if (uid == null || _family.value == null) return;
        try {
          final bool on = await _settings.familyNotifyOn();
          if (on && !await _push.askPermission()) return;
          final String? t = _token ?? await _push.token();
          if (t == null || t.isEmpty) return;
          _token = t;
          final String id = idOf(t);
          final String key = '$uid|$id|$on';
          if (await _settings.familyNotifyRegistered() == key) return;
          await _docs.put(uid, id, <String, Object?>{'token': t, 'platform': _platform, 'familyNotify': on});
          await _settings.setFamilyNotifyRegistered(key);
        } on Object {
          // No token (no Play services, no APNs key yet) or offline: tried again at the next start or sign-in.
        }
      });

  /// Settings switch.
  Future<void> setOn(bool on) async {
    await _settings.setFamilyNotifyOn(on);
    await refresh();
  }

  /// Before sign-out: the account's document for this phone goes (while the rules still allow it).
  Future<void> forget() => _lock.withLock(() async {
        final String? uid = _user.value?.uid;
        final String? t = _token;
        try {
          if (uid != null && t != null) await _docs.remove(uid, idOf(t));
        } on Object {
          // offline: the server prunes it once FCM reports the token gone, or it is replaced at the next sign-in
        }
        await _settings.setFamilyNotifyRegistered(null);
      });

  Future<void> dispose() async {
    for (final StreamSubscription<Object?> s in _subs) {
      await s.cancel();
    }
  }
}
