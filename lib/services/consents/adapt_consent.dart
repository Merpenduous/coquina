// Todd's change (1.0.22): the Adapt disclaimer acceptance ("save the date and time they accepted"). On "I understand"
// the app writes users/{uid}/consents/adapt_v{N} = {disclaimerVersion, textHash (sha256 of the exact text),
// acceptedAt (the server's time), appVersion, platform}; the rules let the owner create it once and never change or
// delete it, and it goes with the account (deleteAccount deletes users/{uid} recursively). aiRequest refuses kind
// 'adapt' while it is missing.
//
// A copy is kept on the phone (adapt-consent.json in the files folder: uid -> version), so a later Adapt does not ask
// again, even offline. The FIRST Adapt needs the server record: [accept] confirms it exists (or creates it) before
// anything is sent, and throws when it cannot.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';

import '../../app_version.dart';
import '../../domain/tidy/adapt.dart';
import '../firebase/firebase_provider.dart';

/// The server side: one record per person and version.
abstract class ConsentRemote {
  /// True when users/{uid}/consents/{id} exists on the server (not from a cache). Throws when it cannot be told.
  Future<bool> exists(String uid, String id);

  /// Creates it with [fields] plus acceptedAt = the server's time. Throws when the server did not take it.
  Future<void> create(String uid, String id, Map<String, Object?> fields);
}

class FirestoreConsentRemote implements ConsentRemote {
  FirestoreConsentRemote(this._firebase);

  final FirebaseProvider _firebase;

  DocumentReference<Map<String, dynamic>> _doc(String uid, String id) =>
      _firebase.firestore.doc('users/$uid/consents/$id');

  @override
  Future<bool> exists(String uid, String id) async =>
      (await _doc(uid, id).get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 10))).exists;

  @override
  Future<void> create(String uid, String id, Map<String, Object?> fields) => _doc(uid, id)
      .set(<String, Object?>{...fields, 'acceptedAt': FieldValue.serverTimestamp()})
      .timeout(const Duration(seconds: 10));
}

/// Tests and builds without Firebase: a map, with an [offline] switch.
class InMemoryConsentRemote implements ConsentRemote {
  final Map<String, Map<String, Object?>> docs = <String, Map<String, Object?>>{};
  bool offline = false;
  int creates = 0;

  @override
  Future<bool> exists(String uid, String id) async {
    if (offline) throw const SocketException('offline');
    return docs.containsKey('users/$uid/consents/$id');
  }

  @override
  Future<void> create(String uid, String id, Map<String, Object?> fields) async {
    if (offline) throw const SocketException('offline');
    final String path = 'users/$uid/consents/$id';
    if (docs.containsKey(path)) throw StateError('create-only');
    creates++;
    docs[path] = <String, Object?>{...fields, 'acceptedAt': 'server time'};
  }
}

class AdaptConsentException implements Exception {
  const AdaptConsentException();
}

class AdaptConsentStore {
  AdaptConsentStore({this._file, this._remote, String Function()? platform, String Function()? version})
      : _platform = platform ?? _thisPlatform,
        _version = version ?? (() => appVersion);

  final File? _file;
  final ConsentRemote? _remote;

  /// The server side (null without Firebase).
  ConsentRemote? get remote => _remote;
  final String Function() _platform;
  final String Function() _version;

  /// uid -> the disclaimer version accepted on this phone.
  Map<String, int>? _cache;

  static File fileIn(Directory? dir) =>
      File('${(dir ?? Directory.systemTemp).path}${Platform.pathSeparator}adapt-consent.json');

  static String get docId => 'adapt_v${AdaptLogic.disclaimerVersion}';

  /// sha256 (hex) of the exact disclaimer text, as the server's config.js ADAPT_DISCLAIMER.textHash.
  static String get textHash => sha256.convert(utf8.encode(AdaptLogic.disclaimerText)).toString();

  static String _thisPlatform() => Platform.isIOS ? 'ios' : (Platform.isAndroid ? 'android' : 'other');

  /// The record's fields (acceptedAt is added by the server).
  Map<String, Object?> fields() => <String, Object?>{
        'disclaimerVersion': AdaptLogic.disclaimerVersion,
        'textHash': textHash,
        'appVersion': _clip(_version(), 40),
        'platform': _platform(),
      };

  static String _clip(String s, int n) => s.length <= n ? s : s.substring(0, n);

  Future<Map<String, int>> _load() async {
    final Map<String, int>? c = _cache;
    if (c != null) return c;
    final Map<String, int> out = <String, int>{};
    final File? f = _file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? j = jsonDecode(await f.readAsString());
          if (j is Map) {
            for (final MapEntry<Object?, Object?> e in j.entries) {
              if (e.key is String && e.value is int) out[e.key! as String] = e.value! as int;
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
      // Asked again next time; the server record stays.
    }
  }

  /// Has [uid] accepted the current disclaimer on this phone? No network.
  Future<bool> acceptedHere(String uid) async => ((await _load())[uid] ?? 0) >= AdaptLogic.disclaimerVersion;

  /// "I understand": the server record first (kept when it is already there), then the phone copy. Throws
  /// [AdaptConsentException] when the server record cannot be confirmed; the phone copy is then not written.
  Future<void> accept(String uid) async {
    final ConsentRemote? r = _remote;
    if (r == null) throw const AdaptConsentException();
    try {
      if (!await r.exists(uid, docId)) {
        try {
          await r.create(uid, docId, fields());
        } on Object {
          // A write that reached the server after all (or another phone's) is just as good.
          if (!await r.exists(uid, docId)) rethrow;
        }
      }
    } on Object {
      throw const AdaptConsentException();
    }
    (await _load())[uid] = AdaptLogic.disclaimerVersion;
    await _save();
  }

  /// The server says the record is missing although this phone has a copy (e.g. a restored backup of the phone's
  /// files): ask again next time.
  Future<void> forget(String uid) async {
    (await _load()).remove(uid);
    await _save();
  }

  /// Local data wipe.
  Future<void> clear() async {
    _cache = <String, int>{};
    try {
      final File? f = _file;
      if (f != null && await f.exists()) await f.delete();
    } on Object {
      // nothing to keep
    }
  }
}
