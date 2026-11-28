// Port of core/sync/FirestoreFieldSync.kt: per-field last-write-wins documents on Firestore (cloud_firestore).
//
// Document layout: the fields themselves, plus `_ts: {field: epochMillis}`. Deletes are `isDeleted: true` with their
// own `_ts` entry. Values convert JSON <-> Firestore (objects -> maps, arrays -> lists, integer literals -> int (int64
// on the wire), other numbers -> double). Kept byte-compatible with the Kotlin app, which reads the same documents:
//
// - A push is ONE transaction per document: get, FieldMerge.merge, then `set(changes + their _ts, merge: true)` only
//   when something changed. merge:true deep-merges nested maps (`_ts`, grocery `amount`), exactly as the Android SDK's
//   SetOptions.merge() does. Never mergeFields or update().
// - Dart keeps int and double apart (the VM does), so a pantry fraction 1.0 stays a double and a servings 4 an int64.
//
// Reusable for any `_ts` collection (groups/{g}/recipes, meal trains): `FirestoreFieldSync(() => firestore)`.
//
// Delta sync (1.0.36, Todd: "Change sync to reread changes"): a push to one of the synced collections
// (users/{uid}/recipes|pantry|plan|grocery, families/{fid}/plan|grocery) also sets a top-level `_m` =
// serverTimestamp() in the same write, so a phone can listen to `where('_m', '>', its cursor)` and read only what changed.
// `_m` is never a field of the StampedDoc (older apps decode it as an unknown field and drop it; they never write it
// back, because FieldMerge.changes only writes fields that changed). Group and meal-train paths are NOT stamped: their
// rules list the keys a write may touch.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../data/sync_outbox_writer.dart' show SyncCollection;
import '../../domain/sync/field_merge.dart';
import 'sync_remote.dart';

class FirestoreFieldSync with SyncRemote {
  /// [firestoreOf] is read per call, so a FirebaseProvider.reset (after the wipe) is picked up.
  FirestoreFieldSync(this._firestoreOf);

  final FirebaseFirestore Function() _firestoreOf;

  FirebaseFirestore get _firestore => _firestoreOf();

  @override
  Future<StampedDoc> push(String collectionPath, String docId, StampedDoc local) {
    final DocumentReference<Map<String, dynamic>> ref = _firestore.collection(collectionPath).doc(docId);
    return _firestore.runTransaction<StampedDoc>((Transaction tx) async {
      final DocumentSnapshot<Map<String, dynamic>> snap = await tx.get(ref);
      final StampedDoc remote = snap.exists ? fromFirestore(snap.data() ?? const <String, dynamic>{}) : StampedDoc.empty;
      final StampedDoc merged = FieldMerge.merge(remote, local);
      final StampedDoc write = FieldMerge.changes(remote, merged);
      if (!write.isEmpty) {
        final Map<String, Object?> data = toFirestore(write);
        if (stampsModified(collectionPath)) data[modifiedField] = FieldValue.serverTimestamp();
        tx.set(ref, data, SetOptions(merge: true));
      }
      return merged;
    });
  }

  @override
  Future<List<RemoteDoc>> fetch(String collectionPath) async =>
      _docs((await _firestore.collection(collectionPath).get()).docs);

  @override
  Future<List<RemoteDoc>> fetchFromServer(String collectionPath) async =>
      _docs((await _firestore.collection(collectionPath).get(const GetOptions(source: Source.server))).docs);

  static List<RemoteDoc> _docs(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) =>
      <RemoteDoc>[for (final QueryDocumentSnapshot<Map<String, dynamic>> d in docs) _remoteDoc(d.id, d.data())];

  static RemoteDoc _remoteDoc(String id, Map<String, dynamic> data) =>
      RemoteDoc(id, fromFirestore(data), modifiedMicros: modifiedMicrosOf(data[modifiedField]));

  /// Delta sync: the top-level field holding the server time of a document's last sync write.
  static const String modifiedField = '_m';

  /// Only the per-person and family sync collections carry `_m` (see the header).
  static bool stampsModified(String collectionPath) => SyncCollection.fromPath(collectionPath) != null;

  /// `_m` as microseconds since the epoch; null when missing or not a timestamp (an old writer never sets it).
  static int? modifiedMicrosOf(Object? v) => switch (v) {
        final Timestamp t => t.seconds * 1000000 + t.nanoseconds ~/ 1000,
        final DateTime t => t.microsecondsSinceEpoch,
        _ => null,
      };

  @override
  ListenHandle listen(
    String collectionPath, {
    required void Function(List<RemoteDoc> docs) onDocs,
    required void Function(Object error) onError,
    void Function()? onReady,
    int? sinceMicros,
    void Function(int? maxModifiedMicros)? onServerSnapshot,
  }) {
    final CollectionReference<Map<String, dynamic>> col = _firestore.collection(collectionPath);
    final Query<Map<String, dynamic>> query = sinceMicros == null
        ? col
        : col.where(modifiedField, isGreaterThan: Timestamp.fromMicrosecondsSinceEpoch(sinceMicros));
    final Stream<QuerySnapshot<Map<String, dynamic>>> snapshots = query.snapshots();
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub = snapshots.listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        // A snapshot served from the cache alone (offline) says nothing about the server: not "ready".
        if (!snap.metadata.isFromCache) onReady?.call();
        final List<RemoteDoc> docs = <RemoteDoc>[
          for (final DocumentChange<Map<String, dynamic>> c in snap.docChanges)
            if (c.type != DocumentChangeType.removed && !c.doc.metadata.hasPendingWrites)
              _remoteDoc(c.doc.id, c.doc.data() ?? const <String, dynamic>{}),
        ];
        if (docs.isNotEmpty) onDocs(docs);
        if (!snap.metadata.isFromCache && onServerSnapshot != null) {
          int? max;
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs) {
            final int? m = modifiedMicrosOf(d.data()[modifiedField]);
            if (m != null && (max == null || m > max)) max = m;
          }
          onServerSnapshot(max);
        }
      },
      onError: (Object e) => onError(e),
      cancelOnError: true,
    );
    return CallbackListenHandle(() => unawaited(sub.cancel()));
  }

  /// Kotlin `NON_TRANSIENT`: codes a retry can't fix.
  static const Set<String> nonTransientCodes = <String>{
    'permission-denied',
    'invalid-argument',
    'failed-precondition',
    'not-found',
  };

  static const Set<String> _transientCodes = <String>{
    'unavailable',
    'deadline-exceeded',
    'aborted',
    'resource-exhausted',
  };

  static String? _code(Object e) => e is FirebaseException && e.plugin == 'cloud_firestore' ? e.code : null;

  @override
  bool isPermissionDenied(Object e) => _code(e) == 'permission-denied';

  @override
  bool isNonTransient(Object e) => nonTransientCodes.contains(_code(e));

  @override
  bool isTransient(Object e) => _transientCodes.contains(_code(e));

  /// Firestore document data -> fields + `_ts`. Missing `_ts` entries count as time 0; `_ts` keys without a field are
  /// dropped.
  static StampedDoc fromFirestore(Map<String, Object?> data) {
    final Object? rawTs = data[FieldMerge.tsField];
    final Map<String, int> ts = <String, int>{};
    if (rawTs is Map) {
      for (final MapEntry<Object?, Object?> e in rawTs.entries) {
        final Object? k = e.key;
        final Object? v = e.value;
        // Kotlin `(v as? Number)?.toLong()`: a double stamp is truncated toward zero.
        if (k is String && v is num) ts[k] = v is int ? v : _toLong(v.toDouble());
      }
    }
    final Map<String, JsonElement> fields = <String, JsonElement>{
      for (final MapEntry<String, Object?> e in data.entries)
        if (e.key != FieldMerge.tsField && e.key != modifiedField) e.key: toJson(e.value),
    };
    return StampedDoc(fields: fields, ts: <String, int>{
      for (final MapEntry<String, int> e in ts.entries)
        if (fields.containsKey(e.key)) e.key: e.value,
    });
  }

  /// Kotlin `Double.toLong()`: NaN -> 0, saturating at the Long range, else truncation.
  static int _toLong(double d) {
    if (d.isNaN) return 0;
    if (d >= 9.223372036854775807e18) return 0x7FFFFFFFFFFFFFFF;
    if (d <= -9.223372036854775808e18) return -0x8000000000000000;
    return d.truncate();
  }

  /// Fields + `_ts` map, for `set(..., merge: true)` (which merges the nested `_ts` map key by key).
  static Map<String, Object?> toFirestore(StampedDoc doc) => <String, Object?>{
        for (final MapEntry<String, JsonElement> e in doc.fields.entries) e.key: toFirestoreValue(e.value),
        FieldMerge.tsField: <String, Object?>{for (final String k in doc.fields.keys) k: doc.tsOf(k)},
      };

  /// Kotlin `toFirestoreValue`: string, then boolean, then an integer literal as int (int64), else double, else text.
  static Object? toFirestoreValue(JsonElement e) => e.toDart();

  /// Kotlin `toJson`: Firestore value -> JSON element. int -> Long, double -> Double, Timestamp -> epoch millis, lists
  /// and maps recurse, anything else (GeoPoint, references, Blob) by its text.
  static JsonElement toJson(Object? v) => switch (v) {
        null => JsonNull.instance,
        final String s => JsonPrimitive(s),
        final bool b => JsonPrimitive(b),
        final int i => JsonPrimitive(i),
        final double d => JsonPrimitive(d),
        final Timestamp t => JsonPrimitive(t.millisecondsSinceEpoch),
        final DateTime t => JsonPrimitive(t.millisecondsSinceEpoch),
        final List<Object?> xs => JsonArray(<JsonElement>[for (final Object? x in xs) toJson(x)]),
        final Map<Object?, Object?> m => JsonObject(<String, JsonElement>{
            for (final MapEntry<Object?, Object?> e in m.entries) e.key.toString(): toJson(e.value),
          }),
        _ => JsonPrimitive(v.toString()),
      };
}
