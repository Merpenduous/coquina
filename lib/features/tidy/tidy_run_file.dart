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

  Future<Map<String, Object?>?> read() async {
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
      await tmp.rename(f.path);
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
