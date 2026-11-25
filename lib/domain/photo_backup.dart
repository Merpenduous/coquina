// Port of domain/PhotoBackup.kt.
//
// Nested Kotlin types are named Outer + Inner: `PhotoRefs.Kind` -> [PhotoRefsKind], `PhotoRefs.Parsed` ->
// [PhotoRefsParsed], `PhotoStore.Result` -> [PhotoStoreResult] with [PhotoStoreResultOk], [PhotoStoreResultNotFound],
// [PhotoStoreResultNotAvailable], [PhotoStoreResultTryLater]. `Result<Unit>` is `PhotoStoreResult<void>` (an Ok
// carries null: `const PhotoStoreResultOk<void>(null)`), and `ByteArray` is `Uint8List`.
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'kotlin_compat.dart';
import 'model/models.dart';

/// Kotlin `PhotoRefs.Kind`: which folder a backed-up photo sits in.
enum PhotoRefsKind {
  recipe('RECIPE', 'recipes'),
  cook('COOK', 'cooks');

  const PhotoRefsKind(this.wire, this.segment);

  /// The Kotlin enum name.
  final String wire;

  /// The Storage path segment.
  final String segment;

  static PhotoRefsKind? fromWire(String wire) {
    for (final PhotoRefsKind k in values) {
      if (k.wire == wire) return k;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// Kotlin `PhotoRefs.Parsed`.
@immutable
final class PhotoRefsParsed {
  const PhotoRefsParsed(this.uid, this.kind, this.docId, this.hash);

  final String uid;
  final PhotoRefsKind kind;
  final String docId;
  final String hash;

  PhotoRefsParsed copyWith({String? uid, PhotoRefsKind? kind, String? docId, String? hash}) =>
      PhotoRefsParsed(uid ?? this.uid, kind ?? this.kind, docId ?? this.docId, hash ?? this.hash);

  @override
  bool operator ==(Object other) =>
      other is PhotoRefsParsed && other.uid == uid && other.kind == kind && other.docId == docId && other.hash == hash;

  @override
  int get hashCode => Object.hash(uid, kind, docId, hash);

  @override
  String toString() => 'Parsed(uid=$uid, kind=$kind, docId=$docId, hash=$hash)';
}

/// Photo backup (0.2.12). A backed-up photo is a Storage object in the person's own private folder, and the recipe or
/// cook doc carries only its PATH (`photoRef`): never a path on a phone, never a public link.
///
///     users/{uid}/recipes/{recipeId}/{hash}.jpg
///     users/{uid}/cooks/{logId}/{hash}.jpg
///
/// The same shape is enforced by `Claude/firebase/storage.rules`: change both together.
abstract final class PhotoRefs {
  static final RegExp _idShape = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final RegExp _shape =
      RegExp(r'^users/([A-Za-z0-9_-]{1,128})/(recipes|cooks)/([A-Za-z0-9_-]{1,128})/([0-9a-f]{32})\.jpg$');

  /// The path, or null when an id could not be one path segment (nothing is uploaded for it then).
  static String? of(String uid, PhotoRefsKind kind, String docId, String hash) {
    if (!uid.kotlinMatches(_idShape) || !docId.kotlinMatches(_idShape)) return null;
    final String path = 'users/$uid/${kind.segment}/$docId/$hash.jpg';
    return path.kotlinMatches(_shape) ? path : null;
  }

  /// Null for anything that is not exactly such a path (a ref comes from a synced document, so it is never trusted).
  static PhotoRefsParsed? parse(String? ref) {
    final RegExpMatch? m = ref?.kotlinMatchEntire(_shape);
    if (m == null) return null;
    final PhotoRefsKind kind = PhotoRefsKind.values.firstWhere((PhotoRefsKind k) => k.segment == m[2]);
    return PhotoRefsParsed(m[1]!, kind, m[3]!, m[4]!);
  }

  static bool isOwn(String? ref, String? uid) => uid != null && parse(ref)?.uid == uid;

  /// Which backed-up photo a save keeps. A screen may hold a copy of the recipe read before the backup finished, so a
  /// save that does not change the photo never drops the reference; one that does change it does.
  static String? afterSave(Recipe existing, Recipe incoming) {
    if (incoming.photo == existing.photo) return existing.photoRef ?? incoming.photoRef;
    if (incoming.photoRef != existing.photoRef) return incoming.photoRef;
    return null;
  }
}

/// Kotlin `PhotoStore.Result<out T>` (Dart generics are covariant, so the `Never` cases fit every T).
sealed class PhotoStoreResult<T> {
  const PhotoStoreResult();
}

@immutable
final class PhotoStoreResultOk<T> extends PhotoStoreResult<T> {
  const PhotoStoreResultOk(this.value);

  final T value;

  /// Kotlin compares a `ByteArray` value by identity, and so does `==` on a `Uint8List`.
  @override
  bool operator ==(Object other) => other is PhotoStoreResultOk<Object?> && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'Ok(value=${kotlinToString(value)})';
}

/// No such object.
@immutable
final class PhotoStoreResultNotFound extends PhotoStoreResult<Never> {
  const PhotoStoreResultNotFound();

  @override
  bool operator ==(Object other) => other is PhotoStoreResultNotFound;

  @override
  int get hashCode => 0x4E6F46;

  @override
  String toString() => 'NotFound';
}

/// No bucket, rules not deployed, or the server refuses: trying again soon cannot help.
@immutable
final class PhotoStoreResultNotAvailable extends PhotoStoreResult<Never> {
  const PhotoStoreResultNotAvailable();

  @override
  bool operator ==(Object other) => other is PhotoStoreResultNotAvailable;

  @override
  int get hashCode => 0x4E6F41;

  @override
  String toString() => 'NotAvailable';
}

/// Offline, timed out, over a limit: try again later.
@immutable
final class PhotoStoreResultTryLater extends PhotoStoreResult<Never> {
  const PhotoStoreResultTryLater();

  @override
  bool operator ==(Object other) => other is PhotoStoreResultTryLater;

  @override
  int get hashCode => 0x547279;

  @override
  String toString() => 'TryLater';
}

/// Where photos are kept: Firebase Storage in the app, a map in tests.
abstract class PhotoStore {
  /// Stores the photo. One already there under the same (content-hashed) path is [PhotoStoreResultOk] too.
  Future<PhotoStoreResult<void>> put(String ref, Uint8List jpeg);

  Future<PhotoStoreResult<Uint8List>> get(String ref, int maxBytes);

  /// [PhotoStoreResultNotFound] = already gone.
  Future<PhotoStoreResult<void>> delete(String ref);
}

enum PhotoBackupState {
  signedOut('SIGNED_OUT'),

  /// The Settings switch.
  off('OFF'),

  /// Storage is not set up (or refuses): the app behaves as it did before photo backup existed.
  notAvailable('NOT_AVAILABLE'),
  waiting('WAITING'),
  running('RUNNING'),
  done('DONE');

  const PhotoBackupState(this.wire);

  /// The Kotlin enum name.
  final String wire;

  static PhotoBackupState? fromWire(String wire) {
    for (final PhotoBackupState s in values) {
      if (s.wire == wire) return s;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// What Settings shows: [done] of [total] photos are backed up; [unreadable] can't be (not a picture any more).
@immutable
final class PhotoBackupStatus {
  const PhotoBackupStatus({
    this.state = PhotoBackupState.signedOut,
    this.done = 0,
    this.total = 0,
    this.unreadable = 0,
    this.ask = false,
  });

  final PhotoBackupState state;
  final int done;
  final int total;
  final int unreadable;

  /// There are photos to upload, but the person has not been told yet: the app says so first.
  final bool ask;

  PhotoBackupStatus copyWith({PhotoBackupState? state, int? done, int? total, int? unreadable, bool? ask}) =>
      PhotoBackupStatus(
        state: state ?? this.state,
        done: done ?? this.done,
        total: total ?? this.total,
        unreadable: unreadable ?? this.unreadable,
        ask: ask ?? this.ask,
      );

  @override
  bool operator ==(Object other) =>
      other is PhotoBackupStatus &&
      other.state == state &&
      other.done == done &&
      other.total == total &&
      other.unreadable == unreadable &&
      other.ask == ask;

  @override
  int get hashCode => Object.hash(state, done, total, unreadable, ask);

  @override
  String toString() => 'PhotoBackupStatus(state=$state, done=$done, total=$total, unreadable=$unreadable, ask=$ask)';
}
