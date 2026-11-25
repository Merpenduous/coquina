// Port of core/src/test/.../photos/CloudPhotosTest.kt. Two adaptations, both forced by Dart having no coroutine
// cancellation or WorkManager:
// - a tile that "goes away" cancels its FetchTicket (Kotlin cancels the tile's coroutine);
// - theJobWaitsForWifi checks PhotoBackupConstraints, the in-process runner's copy of WorkManager's constraints.
// storageErrors pass firebase_storage's codes for Kotlin's StorageException.ERROR_* constants.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/fakes/fake_photo_store.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/services/photos/cloud_photos.dart';
import 'package:coquina/services/photos/firebase_photo_store.dart';
import 'package:coquina/services/photos/photo_backup.dart';
import 'package:coquina/services/photos/photo_backup_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/part2.dart';

/// Kotlin `object : PhotoStore by store { get waits for gate }`.
class _Slow implements PhotoStore {
  _Slow(this._store, this.gate);

  final FakePhotoStore _store;
  final Completer<void> gate;

  @override
  Future<PhotoStoreResult<void>> put(String ref, Uint8List jpeg) => _store.put(ref, jpeg);

  @override
  Future<PhotoStoreResult<Uint8List>> get(String ref, int maxBytes) async {
    await gate.future;
    return _store.get(ref, maxBytes);
  }

  @override
  Future<PhotoStoreResult<void>> delete(String ref) => _store.delete(ref);
}

void main() {
  late Directory tmp;
  late FakePhotoStore store;
  int now = 1000000;
  String? uid = 'ann';
  final Uint8List jpeg = Uint8List.fromList(<int>[0xFF, 0xD8, ...List<int>.filled(98, 0)]);

  setUp(() {
    tmp = tempDir('cloudphotos');
    store = FakePhotoStore();
    now = 1000000;
    uid = 'ann';
  });
  tearDown(() => deleteQuietly(tmp));

  String ref(String id, [String owner = 'ann']) =>
      PhotoRefs.of(owner, PhotoRefsKind.recipe, id, PhotoBackup.hashOf(Uint8List.fromList(utf8.encode(id))))!;
  CloudPhotos photos([int max = 1000000]) =>
      CloudPhotos(Directory(p.join(tmp.path, 'c')), () => store, () => uid, clock: () => now, maxBytes: max);
  String put(String id) {
    final String r = ref(id);
    store.objects[r] = jpeg;
    return r;
  }

  test('downloadedOnce_evenAskedForAtOnceAndAfterARestart', () async {
    final String r = put('a');
    final CloudPhotos ph = photos();
    final List<File?> got = await Future.wait(<Future<File?>>[for (int i = 0; i < 20; i++) ph.fetch(r)]);
    expect(got.every((File? it) => it != null && _same(it.readAsBytesSync(), jpeg)), isTrue);
    expect(store.gets.length, 1);
    expect(await photos().fetch(r), isNotNull);
    expect(await photos().cached(r), isNotNull);
    expect(store.gets.length, 1);
  });

  test('failuresWait_neverLoop', () async {
    final CloudPhotos ph = photos();
    for (int i = 0; i < 50; i++) {
      expect(await ph.fetch(ref('missing')), isNull);
    }
    expect(store.gets.length, 1);
    // Offline: one try stands for everything for a moment.
    store.failWith = const PhotoStoreResultTryLater();
    for (int i = 0; i < 20; i++) {
      await ph.fetch(put('r$i'));
    }
    expect(store.gets.length, 2);
    now += 16000;
    for (int i = 0; i < 20; i++) {
      await ph.fetch(ref('r$i'));
    }
    expect(store.gets.length, 3);
    store.failWith = const PhotoStoreResultNotAvailable();
    now += 120000;
    for (int i = 0; i < 20; i++) {
      await ph.fetch(ref('r$i'));
    }
    expect(store.gets.length, 4);
    store.failWith = null;
    now += 11 * 60000;
    expect(await ph.fetch(ref('r3')), isNotNull);
  });

  test('onlyOnesOwn_wellFormedReferences_andOnlyPictures', () async {
    final CloudPhotos ph = photos();
    final String bobs = ref('b', 'bob');
    store.objects[bobs] = jpeg;
    for (final String bad in <String>[bobs, '../x', 'users/ann/recipes/a/x.jpg', 'https://example.com/a.jpg', 'gs://b/users/ann', '']) {
      expect(await ph.fetch(bad), isNull);
    }
    uid = null;
    expect(await ph.fetch(put('a')), isNull);
    expect(store.gets.length, 0);
    uid = 'ann';
    final String html = ref('h');
    store.objects[html] = Uint8List.fromList(utf8.encode('<html>'));
    for (int i = 0; i < 3; i++) {
      expect(await ph.fetch(html), isNull);
    }
    expect(store.gets.length, 1);
  });

  test('cacheStaysUnderItsCap_oldestShownGoesFirst_andClears', () async {
    final CloudPhotos ph = photos(1000);
    for (int i = 0; i < 10; i++) {
      now += 2000;
      await ph.fetch(put('r$i'));
    }
    now += 2000;
    expect(await ph.cached(ref('r0')), isNotNull); // shown again
    now += 2000;
    await ph.fetch(put('r10'));
    final Directory dir = Directory(p.join(tmp.path, 'c'));
    expect(dir.listSync().whereType<File>().fold<int>(0, (int s, File f) => s + f.lengthSync()) <= 1000, isTrue);
    expect(await ph.cached(ref('r0')), isNotNull);
    expect(await ph.cached(ref('r1')), isNull);
    expect(await ph.cached(ref('r10')), isNotNull);
    await ph.clear();
    expect(await ph.cached(ref('r0')), isNull);
  });

  test('storageErrors_meanWhatTheyShould', () {
    PhotoStoreResult<Never> m(String code, int http, {bool writing = false}) => FirebasePhotoStore.meaningOf(code, http, writing);
    expect(m('object-not-found', 404), const PhotoStoreResultNotFound());
    expect(m('object-not-found', 404, writing: true), const PhotoStoreResultNotAvailable()); // no bucket
    expect(m('bucket-not-found', 404), const PhotoStoreResultNotAvailable());
    expect(m('unauthorized', 403), const PhotoStoreResultNotAvailable());
    expect(m('unknown', 412), const PhotoStoreResultNotAvailable());
    expect(m('unknown', 0), const PhotoStoreResultTryLater());
    expect(m('retry-limit-exceeded', 0), const PhotoStoreResultTryLater());
    expect(m('unauthenticated', 401), const PhotoStoreResultTryLater());
    expect(m('quota-exceeded', 429), const PhotoStoreResultTryLater());
  });

  test('theJobWaitsForWifi_unlessMobileDataIsChosen', () {
    expect(PhotoBackupConstraints.of(false).requiredNetworkType, PhotoNetworkType.unmetered);
    expect(PhotoBackupConstraints.of(true).requiredNetworkType, PhotoNetworkType.connected);
    expect(PhotoBackupConstraints.of(true).requiresBatteryNotLow, isTrue);
  });

  test('aDownloadThatStarted_isKeptEvenIfTheTileGoesAway_andOneThatHasNotIsDropped', () async {
    final Completer<void> gate = Completer<void>();
    final _Slow slow = _Slow(store, gate);
    final CloudPhotos ph = CloudPhotos(Directory(p.join(tmp.path, 'c')), () => slow, () => uid, clock: () => now);
    final List<String> refs = <String>[for (int i = 0; i < 5; i++) put('r$i')];
    final List<FetchTicket> tiles = <FetchTicket>[];
    for (final String r in refs) {
      final FetchTicket t = FetchTicket();
      tiles.add(t);
      unawaited(ph.fetch(r, ticket: t));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    for (final FetchTicket t in tiles) {
      t.cancel();
    }
    // Scrolled back while it is still coming: the same download, not a second one.
    final Future<File?> again = ph.fetch(refs[0]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    expect(await again, isNotNull);
    await eventuallyValue(() async {
      for (final String r in refs.take(3)) {
        if (await ph.cached(r) == null) return null;
      }
      return true;
    });
    expect(store.gets.toSet(), refs.take(3).toSet());
    expect(store.gets.length, 3);
    for (final String r in refs.skip(3)) {
      expect(await ph.fetch(r), isNotNull); // the lanes are free again
    }
  });

  test('whatCannotBeKept_isNotDownloadedOverAndOver_andLeavesNothingBehind', () async {
    final File blocked = File(p.join(tmp.path, 'file'))..writeAsStringSync('x'); // a file where the folder should be
    final CloudPhotos ph = CloudPhotos(Directory(blocked.path), () => store, () => uid, clock: () => now);
    for (int i = 0; i < 10; i++) {
      expect(await ph.fetch(put('a')), isNull);
    }
    expect(await ph.fetch(put('b')), isNull);
    expect(store.gets.length, 1);
    now += 11 * 60000;
    expect(await ph.fetch(ref('a')), isNull);
    expect(store.gets.length, 2);
    expect(tmp.listSync().length, 1);
  });
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
