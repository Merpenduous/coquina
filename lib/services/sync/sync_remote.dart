// Port of the SyncRemote seam (core/sync/FirestoreFieldSync.kt): the server side of sync. FirestoreFieldSync over
// cloud_firestore in the app; an in-memory fake (test/services/sync/fake_sync_remote.dart) and a REST client of the
// Firestore emulator (test/services/support/) in host tests.
import '../../domain/sync/field_merge.dart';

/// A document as read from the server. Kotlin `RemoteDoc(id, doc)`.
final class RemoteDoc {
  const RemoteDoc(this.id, this.doc, {this.modifiedMicros});

  final String id;
  final StampedDoc doc;

  /// Delta sync (1.0.36): the document's top-level `_m` (server time of its last sync write, microseconds), or null
  /// for a document no new app has written yet (old apps, the web app before it stamps `_m`, functions). Not part of
  /// equality: it is bookkeeping about the copy, not its content.
  final int? modifiedMicros;

  @override
  bool operator ==(Object other) => other is RemoteDoc && other.id == id && other.doc == doc;

  @override
  int get hashCode => Object.hash(id, doc);

  @override
  String toString() => 'RemoteDoc(id=$id, doc=$doc)';
}

/// Kotlin `AutoCloseable` returned by [SyncRemote.listen].
abstract interface class ListenHandle {
  void close();
}

/// A [ListenHandle] around a closure.
final class CallbackListenHandle implements ListenHandle {
  CallbackListenHandle(this._onClose);

  final void Function() _onClose;

  @override
  void close() => _onClose();
}

/// Kotlin `interface SyncRemote` (default members kept: implementations `extends` or `with` it).
abstract mixin class SyncRemote {
  /// Merges [local] into `collectionPath/docId` atomically with per-field last-write-wins (a transaction: read,
  /// [FieldMerge.merge], write only the fields that won) and returns the merged document. Needs the network.
  Future<StampedDoc> push(String collectionPath, String docId, StampedDoc local);

  /// Every document in the collection, once (the local cache answers when offline).
  Future<List<RemoteDoc>> fetch(String collectionPath);

  /// Like [fetch] but from the server only: throws when offline instead of answering from an empty cache.
  Future<List<RemoteDoc>> fetchFromServer(String collectionPath) => fetch(collectionPath);

  /// Live changes (added/modified documents; own unacknowledged writes skipped). Close the result to stop.
  /// [onReady] runs on every successful snapshot that is not from the cache alone, empty ones included.
  /// After [onError] the listener is dead: close it and listen again.
  ///
  /// Delta sync (1.0.36): with [sinceMicros] only documents whose `_m` is greater are read (a document without `_m`
  /// never matches); null = every document, as before. [onServerSnapshot] runs after [onDocs] for every snapshot that
  /// is not from the cache alone, with the greatest `_m` of the whole result set (null when none has one).
  ListenHandle listen(
    String collectionPath, {
    required void Function(List<RemoteDoc> docs) onDocs,
    required void Function(Object error) onError,
    void Function()? onReady,
    int? sinceMicros,
    void Function(int? maxModifiedMicros)? onServerSnapshot,
  });

  /// True when [e] means "no connection / try later" rather than a real failure.
  bool isTransient(Object e) => false;

  /// True when the server refused the write/read (PERMISSION_DENIED).
  bool isPermissionDenied(Object e) => false;

  /// True when retrying [e] as-is cannot succeed: refused, bad data, failed precondition, not found. The drain parks
  /// that one document and carries on; anything else stops the drain to retry later.
  bool isNonTransient(Object e) => isPermissionDenied(e);
}
