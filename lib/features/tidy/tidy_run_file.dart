// 1.0.12 (Todd: "Can clean up work in background?"): an AI Tidy up run (Clean up, Organize) is saved after every
// answer, so a phone that kills Coquina mid-run keeps the answers it already paid for and opens on the review.
//
// One small JSON file per tool in the app's files folder. Written to a .tmp file and renamed over the old one, so a
// kill mid-write leaves the previous copy rather than half a file. Nothing is written to recipes until Apply, so
// losing this file loses only suggestions, never recipe text. No files folder (tests): kept in memory.
import 'dart:convert';
import 'dart:io';

class TidyRunFile {
  TidyRunFile({this.file});

  final File? file;
  Map<String, Object?>? _memory;

  static File? fileIn(Directory? dir, String tool) =>
      dir == null ? null : File('${dir.path}${Platform.pathSeparator}tidy-run-$tool.json');

  /// Reads only after every save and clear asked for so far has landed. Start over clears the file and loads again
  /// at once, and a read that raced the clear brought the thrown-away review straight back (that hung the tidy
  /// background test on Linux and Mac, where the read often won).
  Future<Map<String, Object?>?> read() async {
    await _queue;
    final File? f = file;
    if (f == null) return _memory;
    try {
      if (!await f.exists()) return null;
      final Object? j = jsonDecode(await f.readAsString());
      return j is Map<String, Object?> && j['v'] == version ? j : null;
    } on Object {
      return null; // unreadable: start fresh
    }
  }

  /// Saves are queued, so an older snapshot can never land after a newer one.
  Future<void> write(Map<String, Object?> run) => _queue = _queue.then((_) => _write(run), onError: (Object _) => _write(run));

  Future<void> clear() => _queue = _queue.then((_) => _clear(), onError: (Object _) => _clear());

  Future<void> _queue = Future<void>.value();

  /// Done when every save asked for so far has been written (tests wait on it instead of reading the file mid-write).
  Future<void> get settled => _queue;

  Future<void> _write(Map<String, Object?> run) async {
    final Map<String, Object?> data = <String, Object?>{...run, 'v': version};
    final File? f = file;
    if (f == null) {
      _memory = data;
      return;
    }
    try {
      await f.parent.create(recursive: true);
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      // Windows can hold the old file for a moment (a reader, an antivirus scan): try the swap a few times.
      for (int i = 0;; i++) {
        try {
          await tmp.rename(f.path);
          break;
        } on FileSystemException {
          if (i >= 4) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 20 * (i + 1)));
        }
      }
    } on Object {
      // kept for this run only
    }
  }

  Future<void> _clear() async {
    _memory = null;
    final File? f = file;
    if (f == null) return;
    try {
      if (await f.exists()) await f.delete();
    } on Object {
      // read() ignores a run that is already applied (its recipes no longer match)
    }
  }

  static const int version = 1;
}
