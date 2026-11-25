// Port of core/sync/LocalPhotoMemory.kt.
//
// Which photo file of THIS phone belongs to which account's recipe. Local photo paths are never uploaded, and signing
// in as someone else clears the previous account's rows, so without this the photos would not come back with that
// account. Lives inside the recipe-photos folder (`recipe-photos/by-account.json`, wiped with it; KotlinTakeover
// leaves the Kotlin file in place, so it is read as is); null file = memory only (tests). Callers hold the apply lock.
//
// The file is kotlinx `Json.encodeToString(MapSerializer(String, String))`: a flat JSON object of strings, written
// with kotlinJsonEncode so the bytes match.
import 'dart:convert';
import 'dart:io';

import '../domain/kotlin_compat.dart';
import '../domain/recipe_photos.dart';

class LocalPhotoMemory {
  LocalPhotoMemory(this._file);

  final File? _file;
  Map<String, String>? _paths;

  static String _key(String uid, String recipeId) => '$uid/$recipeId';

  Map<String, String> _load() {
    final Map<String, String>? cached = _paths;
    if (cached != null) return cached;
    Map<String, String> read = <String, String>{};
    final File? f = _file;
    if (f != null) {
      try {
        final Object? decoded = jsonDecode(f.readAsStringSync());
        if (decoded is Map<String, Object?> && decoded.values.every((Object? v) => v is String)) {
          read = decoded.map((String k, Object? v) => MapEntry<String, String>(k, v! as String));
        }
      } on Object {
        // Kotlin runCatching: a missing or unreadable file is an empty memory.
      }
    }
    return _paths = read;
  }

  /// The photo file still on this phone, or null.
  String? recall(String uid, String recipeId) {
    final String? p = _load()[_key(uid, recipeId)];
    return p != null && RecipePhotos.isWorkingLocal(p) ? p : null;
  }

  /// [rows] = (uid, recipe id, its photo): each replaces what was remembered for that recipe.
  void remember(List<(String, String, String?)> rows) {
    if (rows.isEmpty) return;
    final Map<String, String> next = Map<String, String>.of(_load());
    for (final (String uid, String id, String? photo) in rows) {
      if (photo != null && RecipePhotos.isWorkingLocal(photo)) {
        next[_key(uid, id)] = photo;
      } else {
        next.remove(_key(uid, id));
      }
    }
    final Map<String, String> keep = <String, String>{
      for (final MapEntry<String, String> e in next.entries)
        if (RecipePhotos.isWorkingLocal(e.value)) e.key: e.value,
    };
    _paths = keep;
    final File? f = _file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      final File tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(kotlinJsonEncode(keep));
      try {
        tmp.renameSync(f.path);
      } on FileSystemException {
        if (f.existsSync()) f.deleteSync();
        tmp.renameSync(f.path);
      }
    } on Object {
      // Kotlin runCatching: the memory stays in RAM for this process.
    }
  }
}
