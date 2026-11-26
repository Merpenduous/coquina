// Port of core/importfile/FileImports.kt: brings the picked recipes of a file into the box, apart from any screen.
//
// All or nothing: first the photos are copied (the slow part, can be cancelled), then every recipe goes in in ONE
// transaction with one timestamp. What it is about to write is in the journal file (filesDir/file-imports.json, the SAME
// file the Kotlin app wrote, kotlinx with encodeDefaults = false) before the first byte, so after the app was killed the
// next start knows whether the recipes made it (they can be undone) or not (the photos are dropped).
//
// Dart differences: the import runs on this isolate as an un-awaited future (Kotlin: Dispatchers.IO), with a yield to
// the event loop after each photo so the UI keeps drawing. There is no usable-space API in Dart: a disk-full write
// (ENOSPC, errno 28; Windows ERROR_DISK_FULL 112 / ERROR_HANDLE_DISK_FULL 39) is what reports "no room" instead of
// Kotlin's pre-check against usableSpace - 64 MB.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../../data/recipe_photo_files.dart';
import '../../data/repositories.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../importer/file/import_model.dart';
import '../../importer/file/imported_recipe_mapper.dart';
import '../tidy/tidy_ai.dart';

/// [photo] is a file name in recipe-photos, never a path.
@immutable
final class ImportedItem {
  const ImportedItem(this.id, {this.photo});

  factory ImportedItem.fromJson(Map<String, Object?> j) => ImportedItem(
        KotlinJson.required(j, 'id', KotlinJson.decodeString),
        photo: KotlinJson.nullable(j, 'photo', KotlinJson.decodeString),
      );

  static ImportedItem decode(Object? v, String p) => ImportedItem.fromJson(KotlinJson.decodeObject(v, p));

  final String id;
  final String? photo;

  Map<String, Object?> toJson() => <String, Object?>{'id': id, if (photo != null) 'photo': photo};

  ImportedItem copyWith({Object? photo = unset}) => ImportedItem(id, photo: copyArg<String?>(photo, this.photo));

  @override
  bool operator ==(Object other) => other is ImportedItem && other.id == id && other.photo == photo;

  @override
  int get hashCode => Object.hash(id, photo);

  @override
  String toString() => 'ImportedItem(id=$id, photo=$photo)';
}

/// One import, for Undo. [done] false = it was still being prepared.
@immutable
final class ImportBatch {
  const ImportBatch(this.id, this.label, this.at, {this.uid, this.done = false, this.items = const <ImportedItem>[]});

  factory ImportBatch.fromJson(Map<String, Object?> j) => ImportBatch(
        KotlinJson.required(j, 'id', KotlinJson.decodeString),
        KotlinJson.required(j, 'label', KotlinJson.decodeString),
        KotlinJson.required(j, 'at', KotlinJson.decodeLong),
        uid: KotlinJson.nullable(j, 'uid', KotlinJson.decodeString),
        done: KotlinJson.optional(j, 'done', KotlinJson.decodeBoolean, () => false),
        items: KotlinJson.optional(j, 'items', (Object? v, String p) => KotlinJson.decodeList(v, p, ImportedItem.decode),
            () => const <ImportedItem>[]),
      );

  static ImportBatch decode(Object? v, String p) => ImportBatch.fromJson(KotlinJson.decodeObject(v, p));

  final String id;
  final String label;

  /// The one timestamp every recipe of it was written with: a recipe edited since has another.
  final int at;

  /// Who was signed in.
  final String? uid;
  final bool done;
  final List<ImportedItem> items;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'label': label,
        'at': at,
        if (uid != null) 'uid': uid,
        if (done) 'done': done,
        if (items.isNotEmpty) 'items': <Object?>[for (final ImportedItem it in items) it.toJson()],
      };

  ImportBatch copyWith({bool? done, List<ImportedItem>? items}) =>
      ImportBatch(id, label, at, uid: uid, done: done ?? this.done, items: items ?? this.items);

  @override
  bool operator ==(Object other) =>
      other is ImportBatch &&
      other.id == id &&
      other.label == label &&
      other.at == at &&
      other.uid == uid &&
      other.done == done &&
      _listEq(other.items, items);

  @override
  int get hashCode => Object.hash(id, label, at, uid, done, Object.hashAll(items));
}

bool _listEq(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// [interrupted] = the app was closed in the middle of that import and nothing of it was added.
@immutable
final class ImportHistory {
  const ImportHistory({this.batches = const <ImportBatch>[], this.interrupted});

  factory ImportHistory.fromJson(Map<String, Object?> j) => ImportHistory(
        batches: KotlinJson.optional(j, 'batches', (Object? v, String p) => KotlinJson.decodeList(v, p, ImportBatch.decode),
            () => const <ImportBatch>[]),
        interrupted: KotlinJson.nullable(j, 'interrupted', KotlinJson.decodeString),
      );

  final List<ImportBatch> batches;
  final String? interrupted;

  Map<String, Object?> toJson() => <String, Object?>{
        if (batches.isNotEmpty) 'batches': <Object?>[for (final ImportBatch b in batches) b.toJson()],
        if (interrupted != null) 'interrupted': interrupted,
      };

  ImportHistory copyWith({List<ImportBatch>? batches, Object? interrupted = unset}) => ImportHistory(
      batches: batches ?? this.batches, interrupted: copyArg<String?>(interrupted, this.interrupted));

  @override
  bool operator ==(Object other) =>
      other is ImportHistory && _listEq(other.batches, batches) && other.interrupted == interrupted;

  @override
  int get hashCode => Object.hash(Object.hashAll(batches), interrupted);
}

/// [cancelled] or [error]: nothing was added.
@immutable
final class ImportResult {
  const ImportResult({
    this.imported = 0,
    this.photos = 0,
    this.photosFailed = 0,
    this.leftOut = 0,
    this.failed = const <String>[],
    this.tidyable = 0,
    this.notesOnly = 0,
    this.batchId,
    this.cancelled = false,
    this.error,
  });

  final int imported;
  final int photos;
  final int photosFailed;
  final int leftOut;
  final List<String> failed;

  /// Added, worth a look, and something the AI clean up in Tidy up can work with.
  final int tidyable;

  /// Added with everything in the notes.
  final int notesOnly;
  final String? batchId;
  final bool cancelled;
  final String? error;

  @override
  String toString() => 'ImportResult(imported=$imported, photos=$photos, photosFailed=$photosFailed, leftOut=$leftOut, '
      'failed=$failed, tidyable=$tidyable, notesOnly=$notesOnly, batchId=$batchId, cancelled=$cancelled, error=$error)';
}

/// [leftAlone] = changed since the import (edited, cooked, synced), so they were kept.
@immutable
final class ImportUndo {
  const ImportUndo(this.removed, this.leftAlone);

  final int removed;
  final int leftAlone;

  @override
  bool operator ==(Object other) => other is ImportUndo && other.removed == removed && other.leftAlone == leftAlone;

  @override
  int get hashCode => Object.hash(removed, leftAlone);

  @override
  String toString() => 'ImportUndo(removed=$removed, leftAlone=$leftAlone)';
}

/// [saving]: the photos are ready and the recipes are going in, so it is too late to cancel; Undo is next.
@immutable
final class ImportRun {
  const ImportRun(this.label, this.done, this.total,
      {this.saving = false, this.cancelling = false, this.result, this.undone});

  final String label;
  final int done;
  final int total;
  final bool saving;
  final bool cancelling;
  final ImportResult? result;
  final ImportUndo? undone;

  bool get active => result == null;

  ImportRun copyWith({int? done, bool? saving, bool? cancelling, Object? result = unset, Object? undone = unset}) => ImportRun(
        label,
        done ?? this.done,
        total,
        saving: saving ?? this.saving,
        cancelling: cancelling ?? this.cancelling,
        result: copyArg<ImportResult?>(result, this.result),
        undone: copyArg<ImportUndo?>(undone, this.undone),
      );
}

/// What the person confirmed. [FileImports] owns [session] from [FileImports.start] on; [onFinished] then drops the
/// copied file.
class ImportRequest {
  ImportRequest(this.session, this.recipes, this.leftOut, this.label, {void Function()? onFinished, this.afterSave})
      : onFinished = onFinished ?? _nothing;

  static void _nothing() {}

  final ImportSession session;
  final List<ImportedRecipe> recipes;
  final int leftOut;
  final String label;
  final void Function() onFinished;

  /// Todd's change (1.0.15): once the recipes are in (session still open): [ImportedRecipe.key] -> the id each got.
  /// A Coquina export brings its cooks, plan, pantry and grocery list in here. A failure here keeps the recipes.
  final Future<void> Function(Map<String, String> idsByKey)? afterSave;
}

class _Stopped implements Exception {}

class _NoSpace implements Exception {}

class _AccountChanged implements Exception {}

class FileImports {
  FileImports({
    required this._recipes,
    required this._filesDir,
    required this._journal,
    required this._cacheDir,
    required this._clock,
    required this._uid,
  });

  final RecipeRepository _recipes;
  final Directory? _filesDir;
  final File? _journal;
  final Directory? _cacheDir;
  final Clock _clock;
  final String? Function() _uid;

  final Mutex _lock = Mutex();
  final Mutex _undoLock = Mutex();
  bool _loaded = false;
  final MutableStateFlow<ImportHistory> _history = MutableStateFlow<ImportHistory>(const ImportHistory());
  final MutableStateFlow<ImportRun?> _run = MutableStateFlow<ImportRun?>(null);
  Future<void>? _active;
  bool _activeRunning = false;
  bool _stop = false;

  /// Filled by [load].
  late final StateFlow<ImportHistory> history = _history.asStateFlow();

  /// The import going on, or the last one until [dismiss].
  late final StateFlow<ImportRun?> run = _run.asStateFlow();

  /// False when another import is still going on (the caller keeps its session then).
  bool start(ImportRequest request) {
    if (_activeRunning || request.recipes.isEmpty) return false;
    _stop = false;
    _run.value = ImportRun(request.label, 0, request.recipes.length);
    _activeRunning = true;
    _active = Future<void>(() => _go(request)).whenComplete(() => _activeRunning = false);
    return true;
  }

  /// Stops before anything is written. No effect once the recipes are going in.
  void cancel() {
    _stop = true;
    final ImportRun? it = _run.value;
    if (it != null && it.active && !it.saving) _run.value = it.copyWith(cancelling: true);
  }

  /// The summary was read.
  void dismiss() {
    if (_run.value?.active == false) _run.value = null;
  }

  void _updateRun(ImportRun Function(ImportRun) change) {
    final ImportRun? it = _run.value;
    if (it != null) _run.value = change(it);
  }

  Future<void> _go(ImportRequest request) async {
    ImportBatch? batch;
    ImportResult result;
    try {
      await load();
      final String? owner = _uid();
      final Set<String> taken = <String>{};
      final List<ImportedItem> items = <ImportedItem>[
        for (final ImportedRecipe it in request.recipes)
          ImportedItem(await _idFor(it, taken), photo: it.photos.isEmpty ? null : '${Ids.newId()}.jpg'),
      ];
      final ImportBatch b = ImportBatch(Ids.newId(), request.label, _clock(), uid: owner, items: items);
      batch = b;
      await _update((ImportHistory it) =>
          it.copyWith(batches: <ImportBatch>[b, ...it.batches].take(maxBatches).toList(), interrupted: null));
      result = await _add(request, b, owner);
    } on _Stopped {
      result = const ImportResult(cancelled: true);
    } on _NoSpace {
      result = const ImportResult(error: "There isn't enough room on this phone. Nothing was added.");
    } on _AccountChanged {
      result = const ImportResult(error: 'Someone else signed in, so we stopped. Nothing was added.');
    } on Object {
      // Kotlin catches Exception and OutOfMemoryError.
      result = const ImportResult(error: failedMessage);
    } finally {
      try {
        request.session.close();
      } on Object {
        // runCatching
      }
      try {
        request.onFinished();
      } on Object {
        // runCatching
      }
    }
    final ImportBatch? b = batch;
    if (result.batchId == null && b != null) {
      try {
        await _drop(b);
      } on Object {
        // runCatching
      }
    }
    final ImportResult r = result;
    _updateRun((ImportRun it) => it.copyWith(saving: false, cancelling: false, result: r));
  }

  /// Todd's change (1.0.15): a recipe from a Coquina export keeps its own id while no recipe here has it (so the
  /// account's copy and a second import know it); one ticked although it is here gets a new id, never overwrites.
  Future<String> _idFor(ImportedRecipe r, Set<String> taken) async {
    final String? own = r.coquina?.recipe.id;
    if (own != null && own.kotlinIsNotBlank && !taken.contains(own) && await _recipes.get(own) == null) {
      taken.add(own);
      return own;
    }
    return Ids.newId();
  }

  static bool _diskFull(FileSystemException e) {
    final int? code = e.osError?.errorCode;
    return code == 28 || code == 112 || code == 39;
  }

  Future<ImportResult> _add(ImportRequest request, ImportBatch batch, String? owner) async {
    final Map<String, String> photoPaths = <String, String>{};
    int photosFailed = 0;
    int written = 0;
    final Directory? filesDir = _filesDir;
    for (int i = 0; i < request.recipes.length; i++) {
      if (_stop) throw _Stopped();
      final ImportedRecipe r = request.recipes[i];
      final ImportedItem item = batch.items[i];
      final String? photoName = item.photo;
      if (photoName != null && filesDir != null) {
        // The main picture: a recipe here has one. A broken one hands over to the next.
        Uint8List? bytes;
        for (final ImportedPhoto ph in r.photos) {
          bytes = request.session.photoBytes(ph);
          if (bytes != null) break;
        }
        if (bytes == null || written + bytes.length > _maxPhotoBytes) {
          photosFailed++;
        } else {
          final File file = RecipePhotoFiles.named(filesDir, photoName);
          try {
            file.writeAsBytesSync(bytes);
            written += bytes.length;
            photoPaths[item.id] = file.absolute.path;
          } on FileSystemException catch (e) {
            try {
              if (file.existsSync()) file.deleteSync();
            } on Object {
              // nothing more
            }
            if (_diskFull(e)) throw _NoSpace();
            photosFailed++;
          }
        }
        await Future<void>.delayed(Duration.zero); // let the UI draw between photos
      }
      _updateRun((ImportRun it) => it.copyWith(done: i + 1));
    }

    // The last moment to cancel: past this line it runs to its end.
    if (_stop) throw _Stopped();
    _updateRun((ImportRun it) => it.copyWith(saving: true, cancelling: false));
    final List<String> failed = <String>[];
    final List<ImportedItem> kept = <ImportedItem>[];
    final Map<String, String> idsByKey = <String, String>{};
    int tidyable = 0;
    int notesOnly = 0;
    // Made one by one inside the transaction, so thousands of recipes are never held twice.
    Iterable<Recipe> made() sync* {
      for (int i = 0; i < request.recipes.length; i++) {
        final ImportedRecipe r = request.recipes[i];
        final ImportedItem item = batch.items[i];
        Recipe? recipe;
        try {
          final Recipe made = ImportedRecipeMapper.toRecipe(r, id: item.id, photo: photoPaths[item.id]);
          recipe = RecipeRepository.fits(made) ? made : null;
        } on Object {
          recipe = null;
        }
        if (recipe == null) {
          failed.add(r.title);
          continue;
        }
        kept.add(item.copyWith(photo: photoPaths.containsKey(item.id) ? item.photo : null));
        idsByKey[r.key] = item.id;
        if (r.needsReview) {
          if (recipe.ingredients.isEmpty && recipe.steps.isEmpty) {
            notesOnly++;
          } else if (TidyAi.canCleanUp(recipe)) {
            tidyable++;
          }
        }
        yield recipe;
      }
    }

    // Todd's change (1.0.15): a Coquina export keeps when each recipe was first added.
    await _recipes.addNew(made(), batch.at, keepCreatedAt: request.session.format == ImportFormat.coquina, check: () {
      if (_uid() != owner) throw _AccountChanged();
    });
    // Should this write fail, the next start finds the recipes in the box and marks the import done itself.
    if (kept.isNotEmpty) {
      try {
        await _update((ImportHistory h) => h.copyWith(batches: <ImportBatch>[
              for (final ImportBatch it in h.batches) it.id == batch.id ? batch.copyWith(done: true, items: kept) : it,
            ]));
      } on Object {
        // runCatching
      }
    }
    final Future<void> Function(Map<String, String>)? after = request.afterSave;
    if (after != null && idsByKey.isNotEmpty) {
      try {
        await after(idsByKey);
      } on Object {
        // the recipes are in; what came with them is a bonus
      }
    }
    final Set<String> keptIds = kept.map((ImportedItem it) => it.id).toSet();
    for (final ImportedItem it in batch.items) {
      if (!keptIds.contains(it.id) && it.photo != null) _deletePhoto(it.photo!);
    }
    return ImportResult(
      imported: kept.length,
      photos: kept.where((ImportedItem it) => it.photo != null).length,
      photosFailed: photosFailed,
      leftOut: request.leftOut,
      failed: failed,
      tidyable: tidyable,
      notesOnly: notesOnly,
      batchId: kept.isNotEmpty ? batch.id : null,
    );
  }

  void _deletePhoto(String name) {
    final Directory? d = _filesDir;
    if (d == null || !name.kotlinMatches(_photoName)) return;
    final File f = RecipePhotoFiles.named(d, name);
    try {
      if (f.existsSync()) f.deleteSync();
    } on Object {
      // Kotlin File.delete() returns false
    }
  }

  /// Nothing of [batch] is in the box: drop its photos and forget it.
  Future<void> _drop(ImportBatch batch) async {
    for (final ImportedItem it in batch.items) {
      if (it.photo != null) _deletePhoto(it.photo!);
    }
    await _update((ImportHistory h) => h.copyWith(batches: h.batches.where((ImportBatch it) => it.id != batch.id).toList()));
  }

  /// Reads the journal once per process, and settles an import the app was closed in the middle of.
  Future<ImportHistory> load() => _lock.withLock(_loadLocked);

  Future<ImportHistory> _loadLocked() async {
    if (_loaded) return _history.value;
    ImportHistory read = const ImportHistory();
    final File? f = _journal;
    if (f != null) {
      try {
        read = ImportHistory.fromJson(KotlinJson.decodeObject(jsonDecode(await f.readAsString()), r'$'));
      } on Object {
        read = const ImportHistory();
      }
    }
    String? interrupted = read.interrupted;
    final List<ImportBatch> settled = <ImportBatch>[];
    for (final ImportBatch b in read.batches) {
      if (b.done) {
        settled.add(b);
        continue;
      }
      // One transaction: either all of them are there or none is.
      bool any = false;
      for (final ImportedItem it in b.items) {
        if (await _recipes.get(it.id) != null) {
          any = true;
          break;
        }
      }
      if (any) {
        settled.add(b.copyWith(done: true));
        continue;
      }
      for (final ImportedItem it in b.items) {
        if (it.photo != null) _deletePhoto(it.photo!);
      }
      interrupted = b.label;
    }
    _loaded = true;
    _history.value = ImportHistory(batches: settled, interrupted: interrupted);
    if (_history.value != read) {
      try {
        await _write(_history.value);
      } on Object {
        // runCatching
      }
    }
    return _history.value;
  }

  Future<void> _update(ImportHistory Function(ImportHistory) change) => _lock.withLock(() async {
        final ImportHistory next = change(await _loadLocked());
        await _write(next);
        _history.value = next;
      });

  Future<void> _write(ImportHistory h) async {
    final File? f = _journal;
    if (f == null) return;
    // Written beside and renamed, so a crash half-way never leaves a broken list.
    final File tmp = File('${f.path}.tmp');
    await tmp.writeAsString(kotlinJsonEncode(h.toJson()));
    try {
      await tmp.rename(f.path);
    } on FileSystemException {
      if (f.existsSync()) await f.delete();
      await tmp.rename(f.path);
    }
  }

  /// What can be undone, newest first. An import made signed out belongs to whoever uses this phone.
  List<ImportBatch> undoable([ImportHistory? h]) => (h ?? _history.value)
      .batches
      .where((ImportBatch it) => it.done && (it.uid == null || it.uid == _uid()))
      .toList();

  /// Takes the whole import out again. Recipes changed since stay. Runs to its end even when the screen is left.
  Future<ImportUndo> undo(String batchId) => _undoLock.withLock(() async {
        await load();
        final ImportBatch? batch = undoable().where((ImportBatch it) => it.id == batchId).firstOrNull;
        if (batch == null) return const ImportUndo(0, 0);
        final (List<String> removed, int leftAlone) =
            await _recipes.removeUnchanged(batch.items.map((ImportedItem it) => it.id).toList(), batch.at);
        final Set<String> gone = removed.toSet();
        // Merging duplicates may have given one of these pictures to another recipe.
        final Set<String> inUse = <String>{
          for (final Recipe r in await _recipes.all())
            if (r.photo != null) p.basename(r.photo!),
        };
        for (final ImportedItem it in batch.items) {
          if (gone.contains(it.id) && it.photo != null && !inUse.contains(it.photo)) _deletePhoto(it.photo!);
        }
        await _update((ImportHistory h) => h.copyWith(batches: h.batches.where((ImportBatch it) => it.id != batchId).toList()));
        final ImportUndo u = ImportUndo(removed.length, leftAlone);
        final ImportRun? r = _run.value;
        if (r?.result?.batchId == batchId) _run.value = r!.copyWith(undone: u);
        return u;
      });

  /// "Delete data on this phone": stops an import before it writes, then forgets everything.
  Future<void> wipe() async {
    _stop = true;
    try {
      await _active;
    } on Object {
      // it has settled itself
    }
    await _lock.withLock(() async {
      _loaded = true;
      _history.value = const ImportHistory();
      final File? f = _journal;
      if (f != null && f.existsSync()) await f.delete();
    });
    _run.value = null;
    final Directory? c = _cacheDir;
    if (c != null) {
      final Directory d = Directory(p.join(c.path, cacheDirName));
      if (d.existsSync()) await d.delete(recursive: true);
    }
  }

  /// Under cacheDir: the private copy of a picked or shared file, and its work folder.
  static const String cacheDirName = 'file-import';
  static const String journalName = 'file-imports.json';
  static const int maxBatches = 20;
  static const int _maxPhotoBytes = 1 << 30;
  static final RegExp _photoName = RegExp(r'[0-9a-f-]{36}\.jpg');
  static const String failedMessage = 'Something went wrong while saving. Nothing was added.';

  static String label(ImportFormat format, int count) =>
      '${format.label.replaceFirstCharUppercase()}, ${count == 1 ? '1 recipe' : '$count recipes'}';
}
