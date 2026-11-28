// Port of core/src/test/.../sync/FakeSyncRemote.kt: in-memory "Firestore" with the same per-field LWW push as
// FirestoreFieldSync.
import 'dart:io';

//
// Delta sync (1.0.36): like Firestore, a push to a sync collection stamps the document's `_m` with the "server time"
// ([serverMicros], one tick per write); listen(sinceMicros:) only hears documents whose `_m` is greater, and
// [reads] counts every document a read returns, as Firestore bills them. With [deliverInitial] a new listener gets
// its first snapshot (every matching document) as Firestore does; without it (the default, as the Kotlin fake) only
// later writes are heard.
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:coquina/services/sync/sync_remote.dart';

class _Listener {
  _Listener(this.onDocs, this.onError, this.onReady, this.since, this.onServerSnapshot);

  final void Function(List<RemoteDoc>) onDocs;
  final void Function(Object) onError;
  final void Function() onReady;
  final int? since;
  final void Function(int?)? onServerSnapshot;
}

class FakeSyncRemote with SyncRemote {
  final Map<String, Map<String, StampedDoc>> docs = <String, Map<String, StampedDoc>>{};
  Object? failWith;

  /// Per document id: fail only pushes of that document.
  final Map<String, Object> failDoc = <String, Object>{};

  /// Server-only reads fail (offline: the cache could still answer [fetch]).
  bool serverUnreachable = false;
  int _pushes = 0;

  /// Listeners also hear this phone's own pushes (Firestore does: they are transactions, not local writes).
  bool notifyOnPush = false;

  int get pushes => _pushes;

  /// Documents returned by reads (fetches, listener snapshots), as Firestore bills them.
  int reads = 0;

  /// New listeners get their initial snapshot (see the header).
  bool deliverInitial = false;

  /// The server's clock for `_m`, in microseconds; every stamped write moves it on.
  int serverMicros = 1700000000000000;

  /// `_m` per path and document id (absent = never stamped).
  final Map<String, Map<String, int>> modified = <String, Map<String, int>>{};

  int? modifiedOf(String path, String id) => modified[path]?[id];

  int _stamp(String path, String id) {
    serverMicros += 1000;
    return (modified[path] ??= <String, int>{})[id] = serverMicros;
  }

  bool _matches(_Listener l, String path, String id) {
    final int? since = l.since;
    if (since == null) return true;
    final int? m = modifiedOf(path, id);
    return m != null && m > since;
  }

  int? _maxModified(String path, int? since) {
    int? max;
    for (final int m in (modified[path] ?? const <String, int>{}).values) {
      if (since != null && m <= since) continue;
      if (max == null || m > max) max = m;
    }
    return max;
  }

  RemoteDoc _remoteDoc(String path, String id) => RemoteDoc(id, docs[path]![id]!, modifiedMicros: modifiedOf(path, id));
  final List<String> pushedIds = <String>[];
  final Map<String, List<_Listener>> _listeners = <String, List<_Listener>>{};

  StampedDoc? doc(String path, String id) => docs[path]?[id];

  /// Another phone writes straight to the server (and listeners hear about it).
  /// [stampsM] false = an older app (or the web before 1.0.36) wrote it: `_m` stays as it was.
  void remoteWrite(String path, String id, StampedDoc change, {bool stampsM = true}) {
    final StampedDoc merged = FieldMerge.merge(doc(path, id) ?? StampedDoc.empty, change);
    (docs[path] ??= <String, StampedDoc>{})[id] = merged;
    if (stampsM && FirestoreFieldSync.stampsModified(path)) _stamp(path, id);
    _notify(path, id);
  }

  void _notify(String path, String id) {
    for (final _Listener l in List<_Listener>.of(_listeners[path] ?? const <_Listener>[])) {
      if (!_matches(l, path, id)) continue;
      reads++;
      l.onDocs(<RemoteDoc>[_remoteDoc(path, id)]);
      l.onReady();
      l.onServerSnapshot?.call(_maxModified(path, l.since));
    }
  }

  @override
  Future<StampedDoc> push(String collectionPath, String docId, StampedDoc local) async {
    final Object? f = failWith;
    if (f != null) throw f;
    final Object? d = failDoc[docId];
    if (d != null) throw d;
    _pushes++;
    pushedIds.add(docId);
    final StampedDoc before = doc(collectionPath, docId) ?? StampedDoc.empty;
    final StampedDoc merged = FieldMerge.merge(before, local);
    (docs[collectionPath] ??= <String, StampedDoc>{})[docId] = merged;
    if (!FieldMerge.changes(before, merged).isEmpty) {
      if (FirestoreFieldSync.stampsModified(collectionPath)) _stamp(collectionPath, docId);
      if (notifyOnPush) _notify(collectionPath, docId);
    }
    return merged;
  }

  @override
  Future<List<RemoteDoc>> fetch(String collectionPath) async {
    final Object? f = failWith;
    if (f != null) throw f;
    final List<RemoteDoc> out = <RemoteDoc>[
      for (final String id in (docs[collectionPath] ?? const <String, StampedDoc>{}).keys) _remoteDoc(collectionPath, id),
    ];
    reads += out.isEmpty ? 1 : out.length;
    return out;
  }

  @override
  Future<List<RemoteDoc>> fetchFromServer(String collectionPath) async {
    if (serverUnreachable) throw const SocketException('offline');
    return fetch(collectionPath);
  }

  @override
  ListenHandle listen(
    String collectionPath, {
    required void Function(List<RemoteDoc> docs) onDocs,
    required void Function(Object error) onError,
    void Function()? onReady,
    int? sinceMicros,
    void Function(int? maxModifiedMicros)? onServerSnapshot,
  }) {
    final _Listener l = _Listener(onDocs, onError, onReady ?? () {}, sinceMicros, onServerSnapshot);
    (_listeners[collectionPath] ??= <_Listener>[]).add(l);
    listens.add((collectionPath, sinceMicros));
    if (deliverInitial) {
      final List<RemoteDoc> first = <RemoteDoc>[
        for (final String id in (docs[collectionPath] ?? const <String, StampedDoc>{}).keys)
          if (_matches(l, collectionPath, id)) _remoteDoc(collectionPath, id),
      ];
      // Firestore bills a query that matches nothing as one read.
      reads += first.isEmpty ? 1 : first.length;
      if (first.isNotEmpty) l.onDocs(first);
      l.onReady();
      l.onServerSnapshot?.call(_maxModified(collectionPath, sinceMicros));
    }
    return CallbackListenHandle(() => _listeners[collectionPath]?.remove(l));
  }

  /// Every listen call: (path, sinceMicros).
  final List<(String, int?)> listens = <(String, int?)>[];

  int listenerCount() => _listeners.values.fold(0, (int n, List<_Listener> l) => n + l.length);

  /// The server breaks one listener (as Firestore does on a rules change or a lost permission).
  void breakListener(String path, Object e) {
    for (final _Listener l in List<_Listener>.of(_listeners[path] ?? const <_Listener>[])) {
      l.onError(e);
    }
  }

  /// Every listener gets an (empty) successful snapshot.
  void snapshotAll() {
    for (final _Listener l in <_Listener>[for (final List<_Listener> ls in _listeners.values) ...ls]) {
      l.onReady();
    }
  }

  @override
  bool isTransient(Object e) => e is IOException;

  @override
  bool isPermissionDenied(Object e) => e is Denied;

  @override
  bool isNonTransient(Object e) => e is Denied || e is Invalid;
}

/// Stands in for Firestore PERMISSION_DENIED (rules not deployed yet).
class Denied implements Exception {
  @override
  String toString() => 'PERMISSION_DENIED';
}

/// Stands in for INVALID_ARGUMENT (a document the server will never accept).
class Invalid implements Exception {
  @override
  String toString() => 'INVALID_ARGUMENT';
}
