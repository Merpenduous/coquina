// Port of core/photos/CloudPhotos.kt: backed-up photos that are not on this phone, fetched only when a screen shows one
// and kept in the cache folder ([maxBytes], least recently shown goes first). A photo is downloaded once; a failed one
// waits before it is asked for again, so scrolling past it never loops. Only the signed-in person's own photos are ever
// asked for. File names match Kotlin's (`<hash>-<Integer.toHexString(ref.hashCode())>.jpg`), so a Kotlin-era cache in
// cacheDir/cloud-photos is used as it is.
//
// Dart difference (cancellation): Kotlin cancels the coroutine of a tile that scrolls away; a fetch still waiting for a
// download lane is then dropped, one already downloading is finished and kept. A Dart future cannot be cancelled, so a
// tile passes [FetchTicket] and cancels that: the fetch answers null at once, and when its turn for a lane comes it
// gives the lane back without downloading (unless another, live tile asked for the same photo meanwhile).
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../data/sync_outbox_writer.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/photo_backup.dart';

/// A tile's interest in a photo; [cancel] when it goes away.
class FetchTicket {
  bool _cancelled = false;
  final Completer<void> _gone = Completer<void>();

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _gone.complete();
  }
}

/// kotlinx `Semaphore(n)`.
class _Lanes {
  _Lanes(this._free);

  int _free;
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  Future<void> acquire() {
    if (_free > 0) {
      _free--;
      return Future<void>.value();
    }
    final Completer<void> c = Completer<void>();
    _waiting.add(c);
    return c.future;
  }

  void release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _free++;
    }
  }
}

class _Download {
  _Download();

  final Completer<File?> done = Completer<File?>();
  int liveAskers = 0;
}

class CloudPhotos {
  CloudPhotos(this._dir, this._store, this._uid, {Clock? clock, this.maxBytes = 200 * 1024 * 1024})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Directory? _dir;
  final PhotoStore? Function() _store;
  final String? Function() _uid;
  final Clock _clock;
  final int maxBytes;

  final Map<String, _Download> _running = <String, _Download>{};
  final _Lanes _lanes = _Lanes(3);
  final Map<String, int> _notBefore = <String, int>{};
  int _allNotBefore = 0;
  final Mutex _trimLock = Mutex();
  int _size = -1;

  File? _fileOf(String hash, String ref) {
    final Directory? d = _dir;
    if (d == null) return null;
    final String h = (javaStringHash(ref) & 0xFFFFFFFF).toRadixString(16);
    return File(p.join(d.path, '$hash-$h.jpg'));
  }

  /// The photo if it is already here.
  Future<File?> cached(String ref) async {
    final PhotoRefsParsed? parsed = PhotoRefs.parse(ref);
    if (parsed == null) return null;
    final File? f = _fileOf(parsed.hash, ref);
    if (f == null) return null;
    try {
      if (!f.existsSync() || f.lengthSync() <= 0) return null;
      f.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(_clock()));
    } on Object {
      // Kotlin setLastModified returns false; the file is still there.
    }
    return f.existsSync() ? f : null;
  }

  /// The photo, downloaded if need be; null = show the letter tile.
  Future<File?> fetch(String ref, {FetchTicket? ticket}) async {
    final PhotoRefsParsed? parsed = PhotoRefs.parse(ref);
    if (parsed == null) return null;
    final File? target = _fileOf(parsed.hash, ref);
    if (target == null) return null;
    final File? here = await cached(ref);
    if (here != null) return here;
    if (!_mayAsk(ref, parsed.uid)) return null;
    final bool live = ticket == null || !ticket.cancelled;
    _Download? d = _running[ref];
    if (d == null) {
      final _Download mine = _Download();
      d = mine;
      _running[ref] = mine;
      if (live) {
        mine.liveAskers++;
        unawaited(ticket?._gone.future.then((_) => mine.liveAskers--));
      }
      unawaited(_start(ref, parsed.uid, target, mine));
    } else {
      final _Download joined = d;
      if (live) {
        joined.liveAskers++;
        unawaited(ticket?._gone.future.then((_) => joined.liveAskers--));
      }
    }
    if (ticket == null) return d.done.future;
    return Future.any(<Future<File?>>[d.done.future, ticket._gone.future.then((_) => null)]);
  }

  Future<void> _start(String ref, String owner, File target, _Download d) async {
    await _lanes.acquire(); // still given up when every tile went away before its turn
    if (d.liveAskers <= 0) {
      _lanes.release();
      _running.remove(ref);
      d.done.complete(null);
      return;
    }
    File? result;
    try {
      result = await _download(ref, owner, target);
    } on Object {
      result = null;
    } finally {
      _running.remove(ref);
      _lanes.release();
    }
    d.done.complete(result);
  }

  Future<File?> _download(String ref, String owner, File target) async {
    final File? here = await cached(ref); // another screen fetched it meanwhile
    if (here != null) return here;
    if (!_mayAsk(ref, owner)) return null;
    final PhotoStore? store = _store();
    if (store == null) return null;
    final PhotoStoreResult<Uint8List> r = await store.get(ref, maxPhotoBytes);
    switch (r) {
      case PhotoStoreResultOk<Uint8List>(:final Uint8List value):
        if (_uid() != owner) return null;
        if (!_isJpeg(value)) {
          _notBefore[ref] = _clock() + _goneWait;
          return null;
        }
        final File? kept = await _keep(target, value);
        if (kept == null) {
          // A full disk: downloading it (or the next one) again can't help yet.
          _notBefore[ref] = _clock() + _refusedWait;
          _allNotBefore = _clock() + _retryWait;
        }
        return kept;
      case PhotoStoreResultNotFound():
        _notBefore[ref] = _clock() + _goneWait;
        return null;
      case PhotoStoreResultNotAvailable():
        _allNotBefore = _clock() + _refusedWait;
        return null;
      case PhotoStoreResultTryLater():
        _notBefore[ref] = _clock() + _retryWait;
        _allNotBefore = _clock() + _offlineWait;
        return null;
    }
  }

  bool _mayAsk(String ref, String owner) =>
      _uid() == owner && _clock() >= _allNotBefore && _clock() >= (_notBefore[ref] ?? 0);

  static bool _isJpeg(Uint8List b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8;

  Future<File?> _keep(File target, Uint8List bytes) async {
    bool done;
    File? tmp;
    try {
      target.parent.createSync(recursive: true);
      tmp = File(p.join(target.parent.path, '${Ids.newId()}.tmp'));
      tmp.writeAsBytesSync(bytes, flush: true);
      tmp.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(_clock()));
      tmp.renameSync(target.path);
      done = true;
    } on Object {
      done = false;
    } finally {
      try {
        if (tmp != null && tmp.existsSync()) tmp.deleteSync(); // nothing left of it once renamed
      } on Object {
        // nothing more
      }
    }
    if (!done) return null;
    await _trimLock.withLock(() {
      _size = _size < 0 ? _files().fold<int>(0, (int s, File f) => s + _length(f)) : _size + bytes.length;
      if (_size > maxBytes) {
        final List<File> byAge = sortedBy<File>(_files(), _modified);
        for (final File old in byAge) {
          if (_size <= maxBytes * 9 ~/ 10) break;
          if (p.equals(old.path, target.path)) continue;
          final int n = _length(old);
          try {
            old.deleteSync();
            _size -= n;
          } on Object {
            // Kotlin delete() returned false
          }
        }
      }
    });
    return target;
  }

  static int _length(File f) {
    try {
      return f.lengthSync();
    } on Object {
      return 0;
    }
  }

  static int _modified(File f) {
    try {
      return f.lastModifiedSync().millisecondsSinceEpoch;
    } on Object {
      return 0;
    }
  }

  List<File> _files() {
    final Directory? d = _dir;
    if (d == null || !d.existsSync()) return const <File>[];
    try {
      return d.listSync().whereType<File>().toList();
    } on Object {
      return const <File>[];
    }
  }

  /// "Delete data on this phone".
  Future<void> clear() async {
    await _trimLock.withLock(() async {
      final Directory? d = _dir;
      if (d != null && d.existsSync()) await d.delete(recursive: true);
      _size = -1;
    });
    _notBefore.clear();
  }

  static const String dirName = 'cloud-photos';

  /// The same limit as storage.rules.
  static const int maxPhotoBytes = 512 * 1024;
  static const int _goneWait = 6 * 60 * 60 * 1000;
  static const int _retryWait = 60 * 1000;
  static const int _offlineWait = 15 * 1000;
  static const int _refusedWait = 10 * 60 * 1000;
}
