// 1.0.13 store readiness: what a person has agreed to, per account.
//   * AI disclosure + consent (App Store 5.1.2(i)): before the first advanced feature sends anything.
//   * Terms of Use (App Store 1.2, Play UGC policy): before the first idea post and the first group create / join.
// Kept on the phone (agreements.json in the files folder, keyed by uid) and on the account (users/{uid} fields
// `aiConsentVersion`/`aiConsentAt`, `termsVersion`/`termsAcceptedAt`; the person's own doc, which the rules already let
// them write), so a second phone or a reinstall does not ask again. A failed cloud write is fine: the phone copy
// decides, and the next answer is written again.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../firebase/firebase_provider.dart';

enum Agreement {
  /// Bump [version] when the sheet's words change in a way people must see again.
  aiConsent('aiConsent', 1),
  terms('terms', 1);

  const Agreement(this.key, this.version);

  final String key;
  final int version;

  String get versionField => key == 'terms' ? 'termsVersion' : 'aiConsentVersion';
  String get atField => key == 'terms' ? 'termsAcceptedAt' : 'aiConsentAt';
}

abstract class AgreementsRemote {
  /// The account doc's fields, or null when it cannot be read (offline, no doc).
  Future<Map<String, Object?>?> read(String uid);

  Future<void> write(String uid, Agreement a);
}

class FirestoreAgreementsRemote implements AgreementsRemote {
  FirestoreAgreementsRemote(this._firebase);

  final FirebaseProvider _firebase;

  @override
  Future<Map<String, Object?>?> read(String uid) async {
    final DocumentSnapshot<Map<String, dynamic>> d =
        await _firebase.firestore.doc('users/$uid').get().timeout(const Duration(seconds: 8));
    return d.data();
  }

  @override
  Future<void> write(String uid, Agreement a) => _firebase.firestore.doc('users/$uid').set(
        <String, Object?>{a.versionField: a.version, a.atField: FieldValue.serverTimestamp()},
        SetOptions(merge: true),
      );
}

class AccountAgreements {
  AccountAgreements({this._file, this._remote});

  final File? _file;
  final AgreementsRemote? _remote;

  /// uid -> agreement key -> version agreed.
  Map<String, Map<String, int>>? _cache;

  static File fileIn(Directory? dir) =>
      File('${(dir ?? Directory.systemTemp).path}${Platform.pathSeparator}agreements.json');

  Future<Map<String, Map<String, int>>> _load() async {
    final Map<String, Map<String, int>>? c = _cache;
    if (c != null) return c;
    final Map<String, Map<String, int>> out = <String, Map<String, int>>{};
    final File? f = _file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? j = jsonDecode(await f.readAsString());
          if (j is Map) {
            for (final MapEntry<Object?, Object?> e in j.entries) {
              final Object? v = e.value;
              if (e.key is String && v is Map) {
                out[e.key! as String] = <String, int>{
                  for (final MapEntry<Object?, Object?> x in v.entries)
                    if (x.key is String && x.value is int) x.key! as String: x.value! as int,
                };
              }
            }
          }
        }
      } on Object {
        // An unreadable file asks again; it never blocks.
      }
    }
    return _cache = out;
  }

  Future<void> _save() async {
    final File? f = _file;
    if (f == null || _cache == null) return;
    try {
      await f.parent.create(recursive: true);
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(_cache));
      await tmp.rename(f.path);
    } on Object {
      // The account copy still holds it.
    }
  }

  /// Has [uid] agreed to (this version of) [a]? The phone first, then the account (remembered on the phone).
  Future<bool> has(String uid, Agreement a) async {
    final Map<String, Map<String, int>> c = await _load();
    if ((c[uid]?[a.key] ?? 0) >= a.version) return true;
    final AgreementsRemote? r = _remote;
    if (r == null) return false;
    try {
      final Map<String, Object?>? doc = await r.read(uid);
      final Object? v = doc?[a.versionField];
      if (v is num && v.toInt() >= a.version) {
        (c[uid] ??= <String, int>{})[a.key] = v.toInt();
        await _save();
        return true;
      }
    } on Object {
      // Offline: ask (an answer is cheap and never wrong).
    }
    return false;
  }

  Future<void> record(String uid, Agreement a) async {
    final Map<String, Map<String, int>> c = await _load();
    (c[uid] ??= <String, int>{})[a.key] = a.version;
    await _save();
    try {
      await _remote?.write(uid, a).timeout(const Duration(seconds: 8));
    } on Object {
      // Kept on the phone; the account copy is a convenience.
    }
  }

  /// Local data wipe / account deletion.
  Future<void> clear() async {
    _cache = <String, Map<String, int>>{};
    try {
      final File? f = _file;
      if (f != null && await f.exists()) await f.delete();
    } on Object {
      // nothing to keep
    }
  }
}
