// Port of ui/importfile/ImportRecipeKeeperViewModel.kt.
//
// Dart difference: Kotlin reads and parses on Dispatchers.IO; here the zip is read with async file I/O and parsed as
// its own event on the main isolate (RecipeKeeperImporter is synchronous), as the file import does.
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/recipe_photo_files.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../importer/recipekeeper/recipe_keeper_importer.dart';
import '../../importer/recipekeeper/recipe_keeper_mapper.dart';
import '../../importer/recipekeeper/recipe_keeper_photo_matcher.dart';
import '../../services/cloud_services.dart';
import 'file_intake.dart';

/// One recipe in the preview list.
@immutable
class RecipeKeeperRow {
  const RecipeKeeperRow({
    required this.recipe,
    required this.tags,
    required this.duplicate,
    required this.checked,
    required this.hasPhoto,
  });

  final RecipeKeeperRecipe recipe;
  final List<String> tags;

  /// Set when the box already has it (same Recipe Keeper id, or same title). Such rows start unchecked.
  final RecipeKeeperMapperDuplicate? duplicate;
  final bool checked;
  final bool hasPhoto;

  String get key => recipe.recipeId;
  String get title => recipe.draft.title;

  RecipeKeeperRow copyWith({bool? checked}) => RecipeKeeperRow(
        recipe: recipe,
        tags: tags,
        duplicate: duplicate,
        checked: checked ?? this.checked,
        hasPhoto: hasPhoto,
      );
}

@immutable
class RecipeKeeperSummary {
  const RecipeKeeperSummary({required this.imported, required this.photos, required this.skipped, required this.failed});

  final int imported;
  final int photos;

  /// Rows left unchecked (duplicates the user did not pick, or anything unticked).
  final int skipped;
  final List<String> failed;
}

const PhotoRestorePlan _noPhotos = PhotoRestorePlan(<PhotoRestore>[], <String>[]);

/// Kotlin `sealed interface RecipeKeeperUiState`.
sealed class RecipeKeeperUiState {
  const RecipeKeeperUiState();
}

final class RecipeKeeperLoading extends RecipeKeeperUiState {
  const RecipeKeeperLoading();
}

final class RecipeKeeperFailed extends RecipeKeeperUiState {
  const RecipeKeeperFailed(this.message);

  final String message;
}

final class RecipeKeeperReady extends RecipeKeeperUiState {
  const RecipeKeeperReady(
    this.rows,
    this.warnings, {
    this.photos = _noPhotos,
    this.restoring = false,
    this.restored,
    this.restoreFailed = const <String>[],
  });

  final List<RecipeKeeperRow> rows;
  final List<String> warnings;

  /// Recipes already in the box whose photo is missing on this phone and is in this export.
  final PhotoRestorePlan photos;
  final bool restoring;

  /// Set once a restore ran: how many photos came back, and titles that failed.
  final int? restored;
  final List<String> restoreFailed;

  int get checkedCount => rows.where((RecipeKeeperRow it) => it.checked).length;
  int get duplicateCount => rows.where((RecipeKeeperRow it) => it.duplicate != null).length;

  RecipeKeeperReady copyWith({
    List<RecipeKeeperRow>? rows,
    PhotoRestorePlan? photos,
    bool? restoring,
    int? restored,
    List<String>? restoreFailed,
  }) =>
      RecipeKeeperReady(
        rows ?? this.rows,
        warnings,
        photos: photos ?? this.photos,
        restoring: restoring ?? this.restoring,
        restored: restored ?? this.restored,
        restoreFailed: restoreFailed ?? this.restoreFailed,
      );
}

final class RecipeKeeperImporting extends RecipeKeeperUiState {
  const RecipeKeeperImporting(this.done, this.total);

  final int done;
  final int total;
}

final class RecipeKeeperDone extends RecipeKeeperUiState {
  const RecipeKeeperDone(this.summary);

  final RecipeKeeperSummary summary;
}

/// Reads a Recipe Keeper export zip, shows what is in it, and saves the picked recipes through the recipe repository
/// (the normal save path, so they sync when someone is signed in). [filesDir] is where photos are copied
/// (`<filesDir>/recipe-photos/<uuid>.jpg`).
class RecipeKeeperController {
  RecipeKeeperController(this._cloud, this._zipUri, {required this._filesDir, RecipeKeeperImporter? importer})
      : _importer = importer ?? const RecipeKeeperImporter() {
    _load();
  }

  final CloudServices _cloud;
  final String? _zipUri;
  final Directory _filesDir;
  final RecipeKeeperImporter _importer;

  final ValueNotifier<RecipeKeeperUiState> state = ValueNotifier<RecipeKeeperUiState>(const RecipeKeeperLoading());

  RecipeKeeperImport? _parsed;
  bool _disposed = false;

  void _set(RecipeKeeperUiState s) {
    if (!_disposed) state.value = s;
  }

  void _load() {
    final String? uri = (_zipUri == null || _zipUri.trim().isEmpty) ? null : _zipUri;
    if (uri == null) {
      _set(const RecipeKeeperFailed(noFile));
      return;
    }
    unawaited(() async {
      RecipeKeeperUiState next;
      try {
        next = await _readAndPreview(uri);
      } on Object {
        next = const RecipeKeeperFailed(readFailed);
      }
      _set(next);
    }());
  }

  Future<RecipeKeeperUiState> _readAndPreview(String uri) async {
    final File? f = FileIntake.fileOf(uri);
    if (f == null || !f.existsSync()) return const RecipeKeeperFailed(readFailed);
    final Uint8List bytes = await f.readAsBytes();
    await Future<void>.delayed(Duration.zero);
    final RecipeKeeperResult result = _importer.import(bytes);
    final RecipeKeeperImport imp;
    switch (result) {
      case RecipeKeeperResultFailure(:final RecipeKeeperError error):
        return RecipeKeeperFailed(error.message);
      case RecipeKeeperResultSuccess(:final RecipeKeeperImport import):
        imp = import;
    }
    if (imp.recipes.isEmpty) return const RecipeKeeperFailed(noRecipes);
    _parsed = imp;
    final List<Recipe> existing = await _cloud.data.recipes.all();
    final List<RecipeKeeperRow> rows = <RecipeKeeperRow>[
      for (final RecipeKeeperRecipe rk in imp.recipes)
        () {
          final RecipeKeeperMapperDuplicate? dup = RecipeKeeperMapper.findDuplicate(rk, existing);
          return RecipeKeeperRow(
            recipe: rk,
            // Preview line: courses first (Breakfast, Dinner...), then the tags that aren't courses.
            tags: <String>[
              for (final Course c in RecipeKeeperMapper.coursesOf(rk)) c.label,
              ...RecipeKeeperMapper.tagsOf(rk),
            ],
            duplicate: dup,
            checked: dup == null,
            hasPhoto: rk.photoEntries.isNotEmpty,
          );
        }(),
    ];
    return RecipeKeeperReady(rows, imp.warnings, photos: RecipeKeeperPhotoMatcher.plan(imp.recipes, existing));
  }

  /// Copies the export's photos back onto the matched recipes: only the photo, only where none can be shown now.
  Future<void> restorePhotos() async {
    final RecipeKeeperUiState now = state.value;
    if (now is! RecipeKeeperReady) return;
    final RecipeKeeperImport? imp = _parsed;
    if (imp == null) return;
    if (now.restoring || now.photos.matches.isEmpty) return;
    _set(now.copyWith(restoring: true));
    int restored = 0;
    final List<String> failed = <String>[];
    for (final PhotoRestore m in now.photos.matches) {
      File? file;
      try {
        file = _copyPhoto(imp, m.from);
        final String? path = file?.absolute.path;
        if (path == null) {
          failed.add(m.recipe.title);
        } else if (await _cloud.data.recipes.restorePhoto(m.recipe.id, path)) {
          restored++;
        } else {
          file!.deleteSync(); // it got a photo meanwhile, or is gone
        }
      } on Object {
        _delete(file);
        failed.add(m.recipe.title);
      }
    }
    final PhotoRestorePlan left = RecipeKeeperPhotoMatcher.plan(imp.recipes, await _cloud.data.recipes.all());
    if (_disposed) return;
    final RecipeKeeperUiState after = state.value;
    if (after is RecipeKeeperReady) {
      _set(after.copyWith(restoring: false, restored: (after.restored ?? 0) + restored, restoreFailed: failed, photos: left));
    }
  }

  void toggle(String key) => _updateRows((List<RecipeKeeperRow> rows) => <RecipeKeeperRow>[
        for (final RecipeKeeperRow it in rows) it.key == key ? it.copyWith(checked: !it.checked) : it,
      ]);

  void setAll(bool checked) => _updateRows((List<RecipeKeeperRow> rows) => <RecipeKeeperRow>[
        for (final RecipeKeeperRow it in rows) it.copyWith(checked: checked),
      ]);

  void _updateRows(List<RecipeKeeperRow> Function(List<RecipeKeeperRow>) change) {
    final RecipeKeeperUiState s = state.value;
    if (s is RecipeKeeperReady) _set(s.copyWith(rows: change(s.rows)));
  }

  Future<void> importChecked() async {
    final RecipeKeeperUiState now = state.value;
    if (now is! RecipeKeeperReady) return;
    final RecipeKeeperImport? imp = _parsed;
    if (imp == null) return;
    final List<RecipeKeeperRow> picked = <RecipeKeeperRow>[
      for (final RecipeKeeperRow it in now.rows)
        if (it.checked) it,
    ];
    if (picked.isEmpty) return;
    _set(RecipeKeeperImporting(0, picked.length));
    int imported = 0;
    int photos = 0;
    final List<String> failed = <String>[];
    for (int i = 0; i < picked.length; i++) {
      final RecipeKeeperRow row = picked[i];
      File? photoFile;
      try {
        photoFile = _copyPhoto(imp, row.recipe);
        await _cloud.data.recipes.save(RecipeKeeperMapper.toRecipe(row.recipe, photo: photoFile?.absolute.path));
        imported++;
        if (photoFile != null) photos++;
      } on Object {
        _delete(photoFile);
        failed.add(row.title);
      }
      _set(RecipeKeeperImporting(i + 1, picked.length));
    }
    _set(RecipeKeeperDone(
      RecipeKeeperSummary(imported: imported, photos: photos, skipped: now.rows.length - picked.length, failed: failed),
    ));
  }

  /// The main photo only: a recipe holds one. Null when there is none.
  File? _copyPhoto(RecipeKeeperImport imp, RecipeKeeperRecipe rk) {
    final Uint8List? bytes = imp.mainPhotoBytes(rk);
    if (bytes == null || bytes.isEmpty) return null;
    return RecipePhotoFiles.write(_filesDir, bytes);
  }

  static void _delete(File? f) {
    try {
      if (f != null && f.existsSync()) f.deleteSync();
    } on Object {
      // File.delete() returns false
    }
  }

  /// Small LRU so a long list never holds every photo at once.
  final LinkedHashMap<String, Uint8List?> _thumbs = LinkedHashMap<String, Uint8List?>();

  /// The main photo's bytes, per visible row. Null = no photo (letter tile).
  Future<Uint8List?> thumbnail(String key) async {
    if (_thumbs.containsKey(key)) {
      final Uint8List? hit = _thumbs.remove(key);
      _thumbs[key] = hit;
      return hit;
    }
    final RecipeKeeperImport? imp = _parsed;
    if (imp == null) return null;
    final RecipeKeeperRecipe? rk = imp.recipes.where((RecipeKeeperRecipe it) => it.recipeId == key).firstOrNull;
    if (rk == null) return null;
    final Uint8List? bytes = imp.mainPhotoBytes(rk);
    _thumbs[key] = bytes;
    while (_thumbs.length > _thumbCache) {
      _thumbs.remove(_thumbs.keys.first);
    }
    return bytes;
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }

  static const int _thumbCache = 40;
  static const String noFile = 'No file was picked. Choose your Recipe Keeper export zip.';
  static const String readFailed = "We couldn't open that file. Try exporting again from Recipe Keeper.";
  static const String noRecipes = "We didn't find any recipes in that export.";
}
