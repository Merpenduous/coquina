// Tests for lib/domain/photo_backup.dart (PhotoRefs, PhotoStoreResult, PhotoBackupStatus). There is no Kotlin test
// class for PhotoBackup.kt in :domain; these pin the behaviour of the Kotlin code as written.
import 'dart:typed_data';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:test/test.dart';

const String _hash = '0123456789abcdef0123456789abcdef';

void main() {
  group('PhotoRefs.of', () {
    test('builds the private Storage path for a recipe or a cook', () {
      expect(PhotoRefs.of('uid_1', PhotoRefsKind.recipe, 'r-1', _hash), 'users/uid_1/recipes/r-1/$_hash.jpg');
      expect(PhotoRefs.of('U', PhotoRefsKind.cook, 'log9', _hash), 'users/U/cooks/log9/$_hash.jpg');
      expect(PhotoRefs.of('a' * 128, PhotoRefsKind.recipe, 'b' * 128, _hash), isNotNull);
    });

    test('refuses an id that is not one path segment, and a hash that is not 32 lower-case hex digits', () {
      for (final String bad in <String>['', 'a/b', 'a b', 'ü', 'a.b', 'a' * 129, 'abc\n']) {
        expect(PhotoRefs.of(bad, PhotoRefsKind.recipe, 'r1', _hash), isNull, reason: 'uid ${bad.length}');
        expect(PhotoRefs.of('u1', PhotoRefsKind.recipe, bad, _hash), isNull, reason: 'docId ${bad.length}');
      }
      expect(PhotoRefs.of('u1', PhotoRefsKind.recipe, 'r1', _hash.toUpperCase()), isNull);
      expect(PhotoRefs.of('u1', PhotoRefsKind.recipe, 'r1', _hash.substring(1)), isNull);
      expect(PhotoRefs.of('u1', PhotoRefsKind.recipe, 'r1', '0' * 32), 'users/u1/recipes/r1/${'0' * 32}.jpg');
    });
  });

  group('PhotoRefs.parse', () {
    test('reads back what of() builds', () {
      final String ref = PhotoRefs.of('u1', PhotoRefsKind.cook, 'c1', _hash)!;
      expect(PhotoRefs.parse(ref), const PhotoRefsParsed('u1', PhotoRefsKind.cook, 'c1', _hash));
      expect(PhotoRefs.parse('users/u1/recipes/r1/$_hash.jpg')!.kind, PhotoRefsKind.recipe);
    });

    test('is null for anything that is not exactly such a path', () {
      for (final String? bad in <String?>[
        null,
        '',
        'users/u1/recipes/r1/$_hash.png',
        'users/u1/photos/r1/$_hash.jpg',
        '/users/u1/recipes/r1/$_hash.jpg',
        'users/u1/recipes/r1/$_hash.jpg\n',
        'users/u1/recipes/r1/$_hash.jpg ',
        'https://x/users/u1/recipes/r1/$_hash.jpg',
        'users/u1/recipes/r/1/$_hash.jpg',
      ]) {
        expect(PhotoRefs.parse(bad), isNull, reason: '$bad');
      }
    });

    test('isOwn needs a uid and a ref of that uid', () {
      final String ref = 'users/u1/recipes/r1/$_hash.jpg';
      expect(PhotoRefs.isOwn(ref, 'u1'), isTrue);
      expect(PhotoRefs.isOwn(ref, 'u2'), isFalse);
      expect(PhotoRefs.isOwn(ref, null), isFalse);
      expect(PhotoRefs.isOwn(null, 'u1'), isFalse);
      expect(PhotoRefs.isOwn('not a ref', 'u1'), isFalse);
    });
  });

  test('PhotoRefs.afterSave keeps the backed-up ref unless the photo changed', () {
    const Recipe base = Recipe('r1', 'Soup', photo: '/a.jpg', photoRef: 'users/u/recipes/r1/old.jpg');
    // Same photo: the existing ref wins, else the incoming one.
    expect(PhotoRefs.afterSave(base, base.copyWith(photoRef: null)), 'users/u/recipes/r1/old.jpg');
    expect(PhotoRefs.afterSave(base.copyWith(photoRef: null), base.copyWith(photoRef: 'new')), 'new');
    expect(PhotoRefs.afterSave(base.copyWith(photoRef: null), base.copyWith(photoRef: null)), isNull);
    // A new photo with a new ref keeps the new ref; a new photo with the old ref drops it.
    expect(PhotoRefs.afterSave(base, base.copyWith(photo: '/b.jpg', photoRef: 'new')), 'new');
    expect(PhotoRefs.afterSave(base, base.copyWith(photo: '/b.jpg', photoRef: null)), isNull);
    expect(PhotoRefs.afterSave(base, base.copyWith(photo: '/b.jpg')), isNull);
  });

  test('PhotoRefsKind carries the Kotlin name and the path segment', () {
    expect(PhotoRefsKind.recipe.segment, 'recipes');
    expect(PhotoRefsKind.cook.segment, 'cooks');
    expect(PhotoRefsKind.fromWire('COOK'), PhotoRefsKind.cook);
    expect(PhotoRefsKind.fromWire('cook'), isNull);
    expect('${PhotoRefsKind.recipe}', 'RECIPE');
    expect(const PhotoRefsParsed('u', PhotoRefsKind.recipe, 'd', 'h').toString(), 'Parsed(uid=u, kind=RECIPE, docId=d, hash=h)');
  });

  group('PhotoStoreResult', () {
    String describe(PhotoStoreResult<Uint8List> r) => switch (r) {
          PhotoStoreResultOk<Uint8List>(:final Uint8List value) => 'ok ${value.length}',
          PhotoStoreResultNotFound() => 'gone',
          PhotoStoreResultNotAvailable() => 'off',
          PhotoStoreResultTryLater() => 'later',
        };

    test('is a sealed family with Kotlin-style equality and names', () {
      final Uint8List bytes = Uint8List.fromList(<int>[1, 2]);
      expect(describe(PhotoStoreResultOk<Uint8List>(bytes)), 'ok 2');
      expect(describe(const PhotoStoreResultNotFound()), 'gone');
      expect(describe(const PhotoStoreResultNotAvailable()), 'off');
      expect(describe(const PhotoStoreResultTryLater()), 'later');
      // A ByteArray compares by identity in Kotlin, as a Uint8List does here.
      expect(PhotoStoreResultOk<Uint8List>(bytes), PhotoStoreResultOk<Uint8List>(bytes));
      expect(PhotoStoreResultOk<Uint8List>(bytes), isNot(PhotoStoreResultOk<Uint8List>(Uint8List.fromList(<int>[1, 2]))));
      expect(const PhotoStoreResultOk<void>(null), const PhotoStoreResultOk<void>(null));
      expect(const PhotoStoreResultNotFound().toString(), 'NotFound');
      expect(const PhotoStoreResultTryLater(), isNot(const PhotoStoreResultNotAvailable()));
      const PhotoStoreResult<void> unit = PhotoStoreResultNotFound();
      expect(unit, isA<PhotoStoreResult<void>>());
    });
  });

  group('PhotoBackupStatus', () {
    test('defaults, copyWith, equality and toString follow the Kotlin data class', () {
      const PhotoBackupStatus s = PhotoBackupStatus();
      expect(s.state, PhotoBackupState.signedOut);
      expect(s, const PhotoBackupStatus(state: PhotoBackupState.signedOut, done: 0, total: 0, unreadable: 0, ask: false));
      expect(s.toString(), 'PhotoBackupStatus(state=SIGNED_OUT, done=0, total=0, unreadable=0, ask=false)');
      final PhotoBackupStatus running = s.copyWith(state: PhotoBackupState.running, done: 3, total: 9);
      expect(running, const PhotoBackupStatus(state: PhotoBackupState.running, done: 3, total: 9));
      expect(running, isNot(s));
      expect(running.hashCode, const PhotoBackupStatus(state: PhotoBackupState.running, done: 3, total: 9).hashCode);
    });

    test('PhotoBackupState names', () {
      expect(PhotoBackupState.values.map((PhotoBackupState s) => s.wire),
          <String>['SIGNED_OUT', 'OFF', 'NOT_AVAILABLE', 'WAITING', 'RUNNING', 'DONE']);
      expect(PhotoBackupState.fromWire('NOT_AVAILABLE'), PhotoBackupState.notAvailable);
      expect(PhotoBackupState.fromWire('nope'), isNull);
    });
  });
}
