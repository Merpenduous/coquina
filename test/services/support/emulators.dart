// Host-side clients of the Firebase Local Emulator Suite (project demo-coquina ONLY), for the tests that the Kotlin app
// ran against the emulators through the real Android SDK under Robolectric. The Flutter plugins cannot run in
// `flutter test`, so these talk to the emulators' REST APIs:
//
//   - [AuthEmulator] / [RestAuthBackend]: identitytoolkit accounts:signUp / accounts:signInWithIdp. The Auth emulator
//     accepts an unsigned JSON "Google id token", exactly as the Kotlin test relied on.
//   - [RestFirestoreRemote]: a SyncRemote with FirestoreFieldSync's algorithm (one transaction per document: read in the
//     transaction, FieldMerge.merge, commit only the winning fields with merge semantics) over the Firestore REST API,
//     so the documents really go through Firestore's typed values (integerValue vs doubleValue) and its rules.
//
// Start the emulators from Claude\firebase (read-only; flags on the command line only):
//   firebase emulators:start --only auth,firestore,storage --project demo-coquina
// then run with COQUINA_EMULATORS=1 (see test/services/sync/firestore_emulator_sync_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/firebase_auth_service.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:coquina/services/sync/sync_remote.dart';

const String emulatorHost = '127.0.0.1';
const String demoProject = 'demo-coquina';

/// Set by whoever started the emulators; without it the emulator tests skip.
bool get emulatorsUp => Platform.environment['COQUINA_EMULATORS'] == '1';

const String emulatorsSkipReason =
    'Firebase emulators not started: from Claude\\firebase run `firebase emulators:start --only auth,firestore,storage '
    '--project demo-coquina`, then set COQUINA_EMULATORS=1 for the test run';

Future<(int, Object?)> _send(String method, Uri uri, {Object? body, String? bearer, Map<String, String>? headers, List<int>? bytes}) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest req = await client.openUrl(method, uri);
    if (bearer != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    headers?.forEach(req.headers.set);
    if (bytes != null) {
      req.add(bytes);
    } else if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final HttpClientResponse res = await req.close();
    final String text = await utf8.decodeStream(res);
    Object? json;
    try {
      json = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      json = text;
    }
    return (res.statusCode, json);
  } finally {
    client.close(force: true);
  }
}

/// Auth emulator REST.
abstract final class AuthEmulator {
  static Uri _uri(String op) => Uri.parse('http://$emulatorHost:9099/identitytoolkit.googleapis.com/v1/accounts:$op?key=demo-key');

  /// Anonymous sign-in: (uid, idToken).
  static Future<(String, String)> signUpAnonymously() async {
    final (int code, Object? json) = await _send('POST', _uri('signUp'), body: <String, Object?>{'returnSecureToken': true});
    if (code != 200) throw StateError('auth emulator signUp: $code $json');
    final Map<String, Object?> m = json! as Map<String, Object?>;
    return (m['localId']! as String, m['idToken']! as String);
  }

  /// Google sign-in with an id token (the emulator accepts unsigned JSON).
  static Future<Map<String, Object?>> signInWithGoogle(String idToken) async {
    final (int code, Object? json) = await _send('POST', _uri('signInWithIdp'), body: <String, Object?>{
      'postBody': 'id_token=${Uri.encodeQueryComponent(idToken)}&providerId=google.com',
      'requestUri': 'http://localhost',
      'returnIdpCredential': true,
      'returnSecureToken': true,
    });
    if (code != 200) throw AuthBackendException(AuthFailureKind.invalidCredentials, 'signInWithIdp: $code');
    return json! as Map<String, Object?>;
  }
}

/// [AuthBackend] over the Auth emulator: what FirebaseAuthBackend does through the plugin.
class RestAuthBackend implements AuthBackend {
  AuthUser? _user;

  @override
  Future<AuthUser?> currentUser() async => _user;

  @override
  Stream<AuthUser?> userChanges() => const Stream<AuthUser?>.empty();

  @override
  Future<AuthUser?> signInWithGoogleIdToken(String idToken) async {
    final Map<String, Object?> m = await AuthEmulator.signInWithGoogle(idToken);
    return _user = AuthUser(m['localId']! as String, m['email'] as String?, m['displayName'] as String?, m['photoUrl'] as String?);
  }

  @override
  Future<void> signOut() async => _user = null;
}

/// A Firestore REST failure, by its canonical status ("PERMISSION_DENIED", ...).
class RestFirestoreException implements Exception {
  RestFirestoreException(this.status, this.httpCode, this.body);

  final String status;
  final int httpCode;
  final Object? body;

  @override
  String toString() => 'RestFirestoreException($status, $httpCode)';
}

/// FirestoreFieldSync's algorithm over the emulator's REST API, as the signed-in user [idToken].
class RestFirestoreRemote with SyncRemote {
  RestFirestoreRemote(this.idToken, {this.stampsM = true});

  final String idToken;

  /// False = write like an app before 1.0.36 (no `_m`).
  final bool stampsM;

  static const String _db = 'http://$emulatorHost:8080/v1/projects/$demoProject/databases/(default)';
  static const String _docsName = 'projects/$demoProject/databases/(default)/documents';

  Future<Map<String, Object?>> _call(String method, String url, [Object? body]) async {
    final (int code, Object? json) = await _send(method, Uri.parse(url), body: body, bearer: idToken);
    if (code >= 300) {
      final Object? err = json is Map<String, Object?> ? json['error'] : null;
      final String status = err is Map<String, Object?> ? (err['status'] as String? ?? 'UNKNOWN') : 'UNKNOWN';
      throw RestFirestoreException(status, code, json);
    }
    return json is Map<String, Object?> ? json : <String, Object?>{};
  }

  @override
  Future<StampedDoc> push(String collectionPath, String docId, StampedDoc local) async {
    final String name = '$_docsName/$collectionPath/$docId';
    final String tx = (await _call('POST', '$_db/documents:beginTransaction', <String, Object?>{}))['transaction']! as String;
    try {
      final (int code, Object? got) = await _send('POST', Uri.parse('$_db/documents:batchGet'),
          body: <String, Object?>{'documents': <String>[name], 'transaction': tx}, bearer: idToken);
      if (code >= 300) {
        final Object? err = got is List && got.isNotEmpty ? (got.first as Map<String, Object?>)['error'] : (got as Map?)?['error'];
        throw RestFirestoreException(err is Map ? (err['status'] as String? ?? 'UNKNOWN') : 'UNKNOWN', code, got);
      }
      final Map<String, Object?> first = (got! as List<Object?>).first! as Map<String, Object?>;
      final Map<String, Object?>? found = first['found'] as Map<String, Object?>?;
      final StampedDoc remote =
          found == null ? StampedDoc.empty : FirestoreFieldSync.fromFirestore(decodeFields(found['fields'] as Map<String, Object?>?));
      final StampedDoc merged = FieldMerge.merge(remote, local);
      final StampedDoc write = FieldMerge.changes(remote, merged);
      final List<Object?> writes = <Object?>[];
      if (!write.isEmpty) {
        final Map<String, Object?> data = FirestoreFieldSync.toFirestore(write);
        writes.add(<String, Object?>{
          'update': <String, Object?>{'name': name, 'fields': encodeFields(data)},
          // SetOptions.merge(): the mask is every leaf field path of the data (nested maps merge key by key).
          'updateMask': <String, Object?>{'fieldPaths': leafPaths(data)},
          // Delta sync (1.0.36): FieldValue.serverTimestamp() on the wire.
          if (stampsM && FirestoreFieldSync.stampsModified(collectionPath))
            'updateTransforms': <Object?>[
              <String, Object?>{'fieldPath': FirestoreFieldSync.modifiedField, 'setToServerValue': 'REQUEST_TIME'},
            ],
        });
      }
      await _call('POST', '$_db/documents:commit', <String, Object?>{'writes': writes, 'transaction': tx});
      return merged;
    } on Object {
      try {
        await _call('POST', '$_db/documents:rollback', <String, Object?>{'transaction': tx});
      } on Object {
        // already gone
      }
      rethrow;
    }
  }

  @override
  Future<List<RemoteDoc>> fetch(String collectionPath) async {
    final List<RemoteDoc> out = <RemoteDoc>[];
    String? page;
    do {
      final Map<String, Object?> m = await _call(
          'GET', '$_db/documents/$collectionPath?pageSize=300${page == null ? '' : '&pageToken=${Uri.encodeQueryComponent(page)}'}');
      for (final Object? d in (m['documents'] as List<Object?>?) ?? const <Object?>[]) {
        final Map<String, Object?> doc = d! as Map<String, Object?>;
        out.add(_remoteDoc(doc));
      }
      page = m['nextPageToken'] as String?;
    } while (page != null && page.isNotEmpty);
    reads += out.isEmpty ? 1 : out.length;
    return out;
  }

  /// Documents returned by reads, as Firestore bills them (an empty result counts one).
  int reads = 0;

  static RemoteDoc _remoteDoc(Map<String, Object?> doc) {
    final String n = doc['name']! as String;
    final Map<String, Object?> data = decodeFields(doc['fields'] as Map<String, Object?>?);
    return RemoteDoc(n.substring(n.lastIndexOf('/') + 1), FirestoreFieldSync.fromFirestore(data),
        modifiedMicros: FirestoreFieldSync.modifiedMicrosOf(data[FirestoreFieldSync.modifiedField]));
  }

  /// The delta read a listener with `sinceMicros` makes: `where('_m', '>', since)`, as a REST runQuery.
  Future<List<RemoteDoc>> fetchChangedSince(String collectionPath, int sinceMicros) async {
    final int cut = collectionPath.lastIndexOf('/');
    final String parent = collectionPath.substring(0, cut);
    final String collectionId = collectionPath.substring(cut + 1);
    final (int code, Object? got) = await _send('POST', Uri.parse('$_db/documents/$parent:runQuery'),
        body: <String, Object?>{
          'structuredQuery': <String, Object?>{
            'from': <Object?>[<String, Object?>{'collectionId': collectionId}],
            'where': <String, Object?>{
              'fieldFilter': <String, Object?>{
                'field': <String, Object?>{'fieldPath': FirestoreFieldSync.modifiedField},
                'op': 'GREATER_THAN',
                'value': <String, Object?>{
                  'timestampValue': DateTime.fromMicrosecondsSinceEpoch(sinceMicros, isUtc: true).toIso8601String(),
                },
              },
            },
          },
        },
        bearer: idToken);
    if (code >= 300) {
      final Object? err = got is List && got.isNotEmpty ? (got.first as Map<String, Object?>)['error'] : (got as Map?)?['error'];
      throw RestFirestoreException(err is Map ? (err['status'] as String? ?? 'UNKNOWN') : 'UNKNOWN', code, got);
    }
    final List<RemoteDoc> out = <RemoteDoc>[
      for (final Object? e in (got as List<Object?>?) ?? const <Object?>[])
        if ((e! as Map<String, Object?>)['document'] != null) _remoteDoc((e as Map<String, Object?>)['document']! as Map<String, Object?>),
    ];
    reads += out.isEmpty ? 1 : out.length;
    return out;
  }

  @override
  ListenHandle listen(String collectionPath,
          {required void Function(List<RemoteDoc> docs) onDocs,
          required void Function(Object error) onError,
          void Function()? onReady,
          int? sinceMicros,
          void Function(int? maxModifiedMicros)? onServerSnapshot}) =>
      throw UnsupportedError('no listeners over REST');

  @override
  bool isPermissionDenied(Object e) => e is RestFirestoreException && e.status == 'PERMISSION_DENIED';

  @override
  bool isNonTransient(Object e) =>
      e is RestFirestoreException &&
      <String>{'PERMISSION_DENIED', 'INVALID_ARGUMENT', 'FAILED_PRECONDITION', 'NOT_FOUND'}.contains(e.status);

  @override
  bool isTransient(Object e) =>
      e is SocketException ||
      (e is RestFirestoreException && <String>{'UNAVAILABLE', 'DEADLINE_EXCEEDED', 'ABORTED', 'RESOURCE_EXHAUSTED'}.contains(e.status));

  // ---- Firestore typed values (what the Android SDK puts on the wire) ----

  static Map<String, Object?> encodeFields(Map<String, Object?> data) =>
      <String, Object?>{for (final MapEntry<String, Object?> e in data.entries) e.key: encodeValue(e.value)};

  static Map<String, Object?> encodeValue(Object? v) => switch (v) {
        null => <String, Object?>{'nullValue': null},
        final bool b => <String, Object?>{'booleanValue': b},
        final int i => <String, Object?>{'integerValue': '$i'},
        final double d => <String, Object?>{'doubleValue': d},
        final String s => <String, Object?>{'stringValue': s},
        final List<Object?> xs => <String, Object?>{
            'arrayValue': <String, Object?>{'values': <Object?>[for (final Object? x in xs) encodeValue(x)]},
          },
        final Map<String, Object?> m => <String, Object?>{'mapValue': <String, Object?>{'fields': encodeFields(m)}},
        _ => throw ArgumentError.value(v, 'v', 'not a Firestore value'),
      };

  static Map<String, Object?> decodeFields(Map<String, Object?>? fields) => <String, Object?>{
        for (final MapEntry<String, Object?> e in (fields ?? const <String, Object?>{}).entries)
          e.key: decodeValue(e.value! as Map<String, Object?>),
      };

  /// Typed value -> what cloud_firestore hands Dart: int64 -> int, double -> double (even 2.0), timestamp -> DateTime.
  static Object? decodeValue(Map<String, Object?> v) {
    if (v.containsKey('nullValue')) return null;
    if (v.containsKey('booleanValue')) return v['booleanValue'];
    if (v.containsKey('integerValue')) return int.parse('${v['integerValue']}');
    if (v.containsKey('doubleValue')) {
      final Object? d = v['doubleValue'];
      return d is num ? d.toDouble() : double.parse('$d');
    }
    if (v.containsKey('stringValue')) return v['stringValue'];
    if (v.containsKey('timestampValue')) return DateTime.parse(v['timestampValue']! as String);
    if (v.containsKey('arrayValue')) {
      final Object? values = (v['arrayValue']! as Map<String, Object?>)['values'];
      return <Object?>[for (final Object? x in (values as List<Object?>?) ?? const <Object?>[]) decodeValue(x! as Map<String, Object?>)];
    }
    if (v.containsKey('mapValue')) return decodeFields((v['mapValue']! as Map<String, Object?>)['fields'] as Map<String, Object?>?);
    throw ArgumentError.value(v, 'v', 'unsupported Firestore value');
  }

  static final RegExp _simple = RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$');

  static String _segment(String s) =>
      _simple.hasMatch(s) ? s : '`${s.replaceAll(r'\', r'\\').replaceAll('`', r'\`')}`';

  /// Every leaf field path (a non-empty map recurses; anything else, an empty map included, is a leaf).
  static List<String> leafPaths(Map<String, Object?> data, [String prefix = '']) => <String>[
        for (final MapEntry<String, Object?> e in data.entries)
          if (e.value is Map<String, Object?> && (e.value! as Map<String, Object?>).isNotEmpty)
            ...leafPaths(e.value! as Map<String, Object?>, '$prefix${_segment(e.key)}.')
          else
            '$prefix${_segment(e.key)}',
      ];
}

/// Storage emulator REST (Kotlin's test uploaded over plain HTTP too): status codes only.
abstract final class StorageEmulator {
  static const String _base = 'http://$emulatorHost:9199/v0/b/$demoProject.appspot.com/o';

  static Future<int> upload(String path, List<int> bytes, String idToken) async =>
      (await _send('POST', Uri.parse('$_base?name=${Uri.encodeQueryComponent(path)}'),
              bytes: bytes, headers: <String, String>{'Authorization': 'Firebase $idToken', 'Content-Type': 'image/jpeg'}))
          .$1;

  static Future<(int, List<int>)> download(String path, String idToken) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest req =
          await client.getUrl(Uri.parse('$_base/${Uri.encodeComponent(path)}?alt=media'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Firebase $idToken');
      final HttpClientResponse res = await req.close();
      final List<int> bytes = <int>[for (final List<int> chunk in await res.toList()) ...chunk];
      return (res.statusCode, bytes);
    } finally {
      client.close(force: true);
    }
  }

  static Future<int> delete(String path, String idToken) async =>
      (await _send('DELETE', Uri.parse('$_base/${Uri.encodeComponent(path)}'),
              headers: <String, String>{'Authorization': 'Firebase $idToken'}))
          .$1;
}
