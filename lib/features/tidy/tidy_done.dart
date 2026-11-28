// Todd's change (1.0.34): "Clean up and Organize: one tap runs all recipes in the background with one review at the
// end, and remember which recipes were already done so later runs skip them unless edited."
//
// A recipe is "done" for a tool once a run has looked at it and the review is over: nothing to change, applied, or
// turned down. What is remembered is a fingerprint of the recipe's content (title, ingredients, steps, tags, courses),
// so an edit (by hand, by sync, or by another tool) makes it new again, while the tool's own applied change does not
// (the fingerprint is taken after applying). Kept per tool in files/tidy_done_<tool>.json; tests keep it in memory.
import 'dart:convert';
import 'dart:io';

import '../../domain/model/course.dart';
import '../../domain/model/models.dart';

class TidyDoneStore {
  /// [withTags]: Organize also reads (and writes) tags and courses; Clean up does not, so an Organize change does not
  /// make a recipe new for Clean up.
  TidyDoneStore({File? file, this.withTags = true}) : _file = file; // ignore: prefer_initializing_formals

  final bool withTags;

  static File? fileIn(Directory? dir, String tool) =>
      dir == null ? null : File('${dir.path}${Platform.pathSeparator}tidy_done_$tool.json');

  final File? _file;
  Map<String, String>? _done;

  /// The content fingerprint (FNV-1a 64-bit over the fields a tool reads, hex).
  String fingerprint(Recipe r) => fingerprintOf(r, withTags: withTags);

  static String fingerprintOf(Recipe r, {bool withTags = true}) {
    final StringBuffer b = StringBuffer()
      ..write(r.title)
      ..write('\u0001');
    for (final Ingredient i in r.ingredients) {
      b
        ..write(i.raw)
        ..write('\u0002');
    }
    b.write('\u0001');
    for (final Step s in r.steps) {
      b
        ..write(s.text)
        ..write('\u0002');
    }
    if (withTags) {
      b
        ..write('\u0001')
        ..write(r.tags.join('\u0002'))
        ..write('\u0001')
        ..write(<String>[for (final Course c in r.courses) c.name].join('\u0002'));
    }
    int h = 0xcbf29ce484222325;
    for (final int unit in utf8.encode(b.toString())) {
      h ^= unit;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toUnsigned(64).toRadixString(16);
  }

  Future<Map<String, String>> _load() async {
    final Map<String, String>? d = _done;
    if (d != null) return d;
    final Map<String, String> m = <String, String>{};
    final File? f = _file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? j = jsonDecode(await f.readAsString());
          if (j is Map) {
            j.forEach((Object? k, Object? v) {
              if (k is String && v is String) m[k] = v;
            });
          }
        }
      } on Object {
        // A broken file: everything counts as new (a run costs uses, but nothing is lost).
      }
    }
    return _done = m;
  }

  /// The recipes a "run on new and edited" would take: never done, or changed since.
  Future<List<Recipe>> notDone(List<Recipe> recipes) async {
    final Map<String, String> d = await _load();
    return <Recipe>[for (final Recipe r in recipes) if (d[r.id] != fingerprint(r)) r];
  }

  Future<bool> isDone(Recipe r) async => (await _load())[r.id] == fingerprint(r);

  /// 1.0.36: marks now come after every answer, so writes are queued one after another (two at once would race
  /// on the same .tmp file).
  Future<void> _writing = Future<void>.value();

  Future<void> markDone(Iterable<Recipe> recipes) {
    final List<Recipe> list = List<Recipe>.of(recipes);
    final Future<void> next = _writing.then((_) => _markDone(list), onError: (Object _) => _markDone(list));
    _writing = next.catchError((Object _) {});
    return next;
  }

  Future<void> _markDone(List<Recipe> recipes) async {
    final Map<String, String> d = await _load();
    bool any = false;
    for (final Recipe r in recipes) {
      final String fp = fingerprint(r);
      if (d[r.id] != fp) {
        d[r.id] = fp;
        any = true;
      }
    }
    if (!any) return;
    final File? f = _file;
    if (f == null) return;
    try {
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(d), flush: true);
      await tmp.rename(f.path);
    } on Object {
      // Not remembered this time: the next run just offers them again.
    }
  }

  /// "Start over": every recipe counts as new again.
  Future<void> forgetAll() async {
    _done = <String, String>{};
    try {
      await _file?.delete();
    } on Object {
      // already gone
    }
  }
}
