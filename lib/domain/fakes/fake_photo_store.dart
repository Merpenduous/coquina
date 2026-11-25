// Port of domain/fakes/FakePhotoStore.kt.
//
// Kotlin `ConcurrentHashMap` / `Collections.synchronizedList` / `@Volatile` are plain Dart collections and fields (one
// isolate, no threads). `objects` iterates in insertion order, where ConcurrentHashMap iterates in hash order; the
// Kotlin fake only looks keys up, so nothing depends on that. `Result<Unit>` is `PhotoStoreResult<void>` and
// `Result<Nothing>` is `PhotoStoreResult<Never>`.
import 'dart:async';
import 'dart:typed_data';

import '../photo_backup.dart';

/// In-memory Storage with knobs. Keeps every call, so tests can prove nothing loops or downloads twice.
class FakePhotoStore implements PhotoStore {
  final Map<String, Uint8List> objects = <String, Uint8List>{};
  final List<String> puts = <String>[];
  final List<String> gets = <String>[];
  final List<String> deletes = <String>[];

  /// Non-null = every call answers this.
  PhotoStoreResult<Never>? failWith;

  /// Runs before each put with the number of puts so far (a test can throw, sign out, switch failure on ...).
  /// Kotlin `(suspend (Int) -> Unit)?`; a hook that returns no Future runs inline, as a non-suspending Kotlin lambda
  /// does.
  FutureOr<void> Function(int putsSoFar)? beforePut;

  @override
  Future<PhotoStoreResult<void>> put(String ref, Uint8List jpeg) async {
    final FutureOr<void> Function(int)? hook = beforePut;
    if (hook != null) {
      final FutureOr<void> pending = hook(puts.length);
      if (pending is Future<void>) await pending;
    }
    puts.add(ref);
    final PhotoStoreResult<Never>? fail = failWith;
    if (fail != null) return fail;
    objects[ref] = jpeg;
    return const PhotoStoreResultOk<void>(null);
  }

  @override
  Future<PhotoStoreResult<Uint8List>> get(String ref, int maxBytes) async {
    gets.add(ref);
    final PhotoStoreResult<Never>? fail = failWith;
    if (fail != null) return fail;
    final Uint8List? bytes = objects[ref];
    return bytes != null ? PhotoStoreResultOk<Uint8List>(bytes) : const PhotoStoreResultNotFound();
  }

  @override
  Future<PhotoStoreResult<void>> delete(String ref) async {
    deletes.add(ref);
    final PhotoStoreResult<Never>? fail = failWith;
    if (fail != null) return fail;
    return objects.remove(ref) == null ? const PhotoStoreResultNotFound() : const PhotoStoreResultOk<void>(null);
  }
}
