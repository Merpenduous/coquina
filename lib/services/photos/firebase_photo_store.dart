// Port of core/photos/FirebasePhotoStore.kt: Firebase Storage with the signed-in person's own credentials. No download
// URLs are ever asked for or stored. Metadata as Kotlin: image/jpeg, "private, max-age=31536000, immutable".
//
// Dart difference: firebase_storage reports a FirebaseException code ("object-not-found", ...) but not the server's
// HTTP status, which Kotlin read for ERROR_UNKNOWN (402/403/404/412 = not set up) and ERROR_QUOTA_EXCEEDED (402).
// [meaningOf] keeps the `http` parameter; the adapter passes 0 (unknown), so those two cases answer TryLater (retried
// with backoff, given up after three in a row) instead of NotAvailable (six quiet hours).
import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';

import '../../domain/photo_backup.dart';

class FirebasePhotoStore implements PhotoStore {
  FirebasePhotoStore(this._storage);

  final FirebaseStorage Function() _storage;

  @override
  Future<PhotoStoreResult<void>> put(String ref, Uint8List jpeg) async {
    final Reference r = _storage().ref(ref);
    final PhotoStoreResult<void> result = await _asked<void>(writing: true, () async {
      await r.putData(
        jpeg,
        SettableMetadata(contentType: 'image/jpeg', cacheControl: 'private, max-age=31536000, immutable'),
      );
    });
    // The rules refuse to overwrite: an earlier upload that was cut short before it was recorded is success.
    if (result is PhotoStoreResultNotAvailable &&
        await _asked<FullMetadata>(writing: false, r.getMetadata) is PhotoStoreResultOk<FullMetadata>) {
      return const PhotoStoreResultOk<void>(null);
    }
    return result;
  }

  @override
  Future<PhotoStoreResult<Uint8List>> get(String ref, int maxBytes) => _asked<Uint8List>(writing: false, () async {
        final Uint8List? bytes = await _storage().ref(ref).getData(maxBytes);
        if (bytes == null) throw FirebaseException(plugin: 'firebase_storage', code: 'object-not-found');
        return bytes;
      });

  @override
  Future<PhotoStoreResult<void>> delete(String ref) => _asked<void>(writing: false, () => _storage().ref(ref).delete());

  static Future<PhotoStoreResult<T>> _asked<T>(Future<T> Function() call, {required bool writing}) async {
    try {
      return PhotoStoreResultOk<T>(await call());
    } on FirebaseException catch (e) {
      // Codes only: messages can name paths.
      return meaningOf(e.code, 0, writing);
    } on Object {
      return meaningOf(null, 0, writing);
    }
  }

  /// [code] is firebase_storage's code ("object-not-found" for Kotlin's ERROR_OBJECT_NOT_FOUND ...); [http] is the
  /// server's status, 0 when there was none or it is unknown.
  static PhotoStoreResult<Never> meaningOf(String? code, int http, bool writing) => switch (code) {
        // Uploading to a bucket that does not exist also answers "object not found".
        'object-not-found' => writing ? const PhotoStoreResultNotAvailable() : const PhotoStoreResultNotFound(),
        'bucket-not-found' || 'project-not-found' || 'unauthorized' => const PhotoStoreResultNotAvailable(),
        'quota-exceeded' => http == 402 ? const PhotoStoreResultNotAvailable() : const PhotoStoreResultTryLater(),
        // 402 billing off, 403 refused, 412 the bucket is not linked to Firebase.
        'unknown' => const <int>{402, 403, 404, 412}.contains(http)
            ? const PhotoStoreResultNotAvailable()
            : const PhotoStoreResultTryLater(),
        _ => const PhotoStoreResultTryLater(),
      };
}
