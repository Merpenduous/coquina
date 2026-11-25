// Port of core/src/test/.../sync/FakeSyncRemote.kt: in-memory "Firestore" with the same per-field LWW push as
// FirestoreFieldSync.
import 'dart:io';

import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/sync_remote.dart';

class _Listener {
  _Listener(this.onDocs, this.onError, this.onReady);

  final void Function(List<RemoteDoc>) onDocs;
  final void Function(Object) onError;
  final void Function() onReady;
}

class FakeSyncRemote with SyncRemote {
  final Map<String, Map<String, StampedDoc>> docs = <String, Map<String, StampedDoc>>{};
  Object? failWith;

  /// Per document id: fail only pushes of that document.
  final Map<String, Object> failDoc = <String, Object>{};

  /// Server-only reads fail (offline: the cache could still answer [fetch]).
  bool serverUnreachable = false;
  int _pushes = 0;

  int get pushes => _pushes;
  final List<String> pushedIds = <String>[];
  final Map<String, List<_Listener>> _listeners = <String, List<_Listener>>{};

  StampedDoc? doc(String path, String id) => docs[path]?[id];

  /// Another phone writes straight to the server (and listeners hear about it).
  void remoteWrite(String path, String id, StampedDoc change) {
    final StampedDoc merged = FieldMerge.merge(doc(path, id) ?? StampedDoc.empty, change);
    (docs[path] ??= <String, StampedDoc>{})[id] = merged;
    for (final _Listener l in List<_Listener>.of(_listeners[path] ?? const <_Listener>[])) {
      l.onDocs(<RemoteDoc>[RemoteDoc(id, merged)]);
      l.onReady();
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
    final StampedDoc merged = FieldMerge.merge(doc(collectionPath, docId) ?? StampedDoc.empty, local);
    (docs[collectionPath] ??= <String, StampedDoc>{})[docId] = merged;
    return merged;
  }

  @override
  Future<List<RemoteDoc>> fetch(String collectionPath) async {
    final Object? f = failWith;
    if (f != null) throw f;
    return <RemoteDoc>[
      for (final MapEntry<String, StampedDoc> e in (docs[collectionPath] ?? const <String, StampedDoc>{}).entries)
        RemoteDoc(e.key, e.value),
    ];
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
  }) {
    final _Listener l = _Listener(onDocs, onError, onReady ?? () {});
    (_listeners[collectionPath] ??= <_Listener>[]).add(l);
    return CallbackListenHandle(() => _listeners[collectionPath]?.remove(l));
  }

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
