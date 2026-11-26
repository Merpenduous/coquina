// Todd's change (1.0.15): "Make a Coquina export." The .coquina file is a zip:
//
//   manifest.json   {"format":"coquina","version":1,"exportedAt":"<ISO 8601, UTC>","app":"1.0.15 (115)",
//                    "counts":{...},"contents":["recipes","cooks",...]}
//   recipes.json    [Recipe.toJson(), ...]   every field; `photo` is a zip entry, a web link, or left out
//   cooks.json      [CookLog.toJson(), ...]  "I made this", with ratings, notes and photos (zip entries)
//   plan.json, pantry.json, grocery.json, stores.json   only when ticked before the export
//   photos/recipes/<n>.<ext>, photos/cooks/<n>.<ext>  stored as they are (pictures do not compress)
//
// Pure Dart (importer rule). [CoquinaBoxWriter] runs off the main isolate; [CoquinaBoxReader] runs inside
// RecipeFileImporter, so a .coquina goes through the usual preview, duplicates and import. A manifest with a higher
// version is refused politely; anything unreadable is "damaged", never a crash.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart' as zip_out;

import '../../domain/kotlin_compat.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/recipe_photos.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'photos.dart';
import 'safe_zip.dart';
import 'safety.dart';

abstract final class CoquinaBox {
  static const String extension = 'coquina';
  static const String format = 'coquina';

  /// The newest layout this app reads and the one it writes.
  static const int version = 1;

  static const String manifestName = 'manifest.json';
  static const String recipesName = 'recipes.json';
  static const String cooksName = 'cooks.json';
  static const String planName = 'plan.json';
  static const String pantryName = 'pantry.json';
  static const String groceryName = 'grocery.json';
  static const String storesName = 'stores.json';
  static const String photoDir = 'photos/';

  /// `Coquina-2026-11-26.coquina` (the phone's own date).
  static String fileName(DateTime day) {
    String two(int n) => n < 10 ? '0$n' : '$n';
    return 'Coquina-${day.year}-${two(day.month)}-${two(day.day)}.$extension';
  }

  static bool isWebPhoto(String? photo) {
    final String p = (photo ?? '').kotlinTrim().toLowerCase();
    return p.startsWith('https://') || p.startsWith('http://');
  }

  static bool isEntry(String? photo) => photo != null && photo.startsWith(photoDir);
}

/// Everything one export writes, as plain data (it is sent to another isolate). [exportedAt] epoch ms.
final class CoquinaExportJob {
  const CoquinaExportJob({
    required this.outPath,
    required this.app,
    required this.exportedAt,
    required this.recipes,
    this.cooks = const <CookLog>[],
    this.plan,
    this.pantry,
    this.grocery,
    this.stores,
  });

  final String outPath;
  final String app;
  final int exportedAt;
  final List<Recipe> recipes;
  final List<CookLog> cooks;
  final List<PlanEntry>? plan;
  final List<PantryItem>? pantry;
  final List<GroceryItem>? grocery;
  final Map<String, Object?>? stores;
}

final class CoquinaWriteResult {
  const CoquinaWriteResult({required this.recipes, required this.cooks, required this.photos, required this.bytes});

  final int recipes;
  final int cooks;
  final int photos;
  final int bytes;
}

/// Cancel was tapped: the half-written file is gone.
final class CoquinaExportCancelled implements Exception {
  const CoquinaExportCancelled();
}

abstract final class CoquinaBoxWriter {
  static const Set<String> _photoExtensions = <String>{'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'heif'};

  /// Writes [job] to [CoquinaExportJob.outPath]. [progress] gets (recipes done, recipes) after each recipe;
  /// [cancelled] is asked between recipes; [breathe] (when the caller is on the main isolate) lets it draw.
  /// On cancel or failure the file is deleted and the error rethrown.
  static Future<CoquinaWriteResult> write(
    CoquinaExportJob job, {
    void Function(int done, int total)? progress,
    bool Function()? cancelled,
    Future<void> Function()? breathe,
  }) async {
    final File file = File(job.outPath);
    file.parent.createSync(recursive: true);
    final zip_out.OutputFileStream out = zip_out.OutputFileStream(job.outPath);
    final zip_out.ZipEncoder enc = zip_out.ZipEncoder();
    bool closed = false;
    bool ok = false;
    try {
      enc.startEncode(out, modified: DateTime.fromMillisecondsSinceEpoch(job.exportedAt));
      final Set<String> exported = <String>{for (final Recipe r in job.recipes) r.id};
      final Map<String, List<CookLog>> cooksOf = <String, List<CookLog>>{};
      for (final CookLog c in job.cooks) {
        if (exported.contains(c.recipeId)) cooksOf.putIfAbsent(c.recipeId, () => <CookLog>[]).add(c);
      }
      final List<Object?> recipes = <Object?>[];
      final List<Object?> cooks = <Object?>[];
      int photos = 0;
      int cookPhotoNo = 0;
      final int total = job.recipes.length;
      progress?.call(0, total);
      for (int i = 0; i < total; i++) {
        if (cancelled?.call() ?? false) throw const CoquinaExportCancelled();
        final Recipe r = job.recipes[i];
        final String? photo = _photo(enc, r.photo, 'photos/recipes/${i + 1}');
        if (CoquinaBox.isEntry(photo)) photos++;
        recipes.add(r.copyWith(photo: photo).toJson());
        for (final CookLog c in cooksOf[r.id] ?? const <CookLog>[]) {
          final String? cp = c.photo == null ? null : _photo(enc, c.photo, 'photos/cooks/${++cookPhotoNo}');
          if (CoquinaBox.isEntry(cp)) photos++;
          cooks.add(c.copyWith(photo: cp).toJson());
        }
        progress?.call(i + 1, total);
        if (breathe != null) await breathe();
      }
      if (cancelled?.call() ?? false) throw const CoquinaExportCancelled();
      void json(String name, Object? value) => enc.add(zip_out.ArchiveFile.bytes(name, utf8.encode(kotlinJsonEncode(value))));
      json(CoquinaBox.recipesName, recipes);
      json(CoquinaBox.cooksName, cooks);
      final List<String> contents = <String>['recipes', 'cooks'];
      final Map<String, Object?> counts = <String, Object?>{
        'recipes': recipes.length,
        'cooks': cooks.length,
        'photos': photos,
      };
      if (job.plan case final List<PlanEntry> plan) {
        json(CoquinaBox.planName, <Object?>[for (final PlanEntry e in plan) e.toJson()]);
        contents.add('plan');
        counts['plan'] = plan.length;
      }
      if (job.pantry case final List<PantryItem> pantry) {
        json(CoquinaBox.pantryName, <Object?>[for (final PantryItem e in pantry) e.toJson()]);
        contents.add('pantry');
        counts['pantry'] = pantry.length;
      }
      if (job.grocery case final List<GroceryItem> grocery) {
        json(CoquinaBox.groceryName, <Object?>[for (final GroceryItem e in grocery) e.toJson()]);
        contents.add('grocery');
        counts['grocery'] = grocery.length;
      }
      if (job.stores case final Map<String, Object?> stores) {
        json(CoquinaBox.storesName, stores);
        contents.add('stores');
      }
      json(CoquinaBox.manifestName, <String, Object?>{
        'format': CoquinaBox.format,
        'version': CoquinaBox.version,
        'exportedAt': DateTime.fromMillisecondsSinceEpoch(job.exportedAt, isUtc: true).toIso8601String(),
        'exportedAtMs': job.exportedAt,
        'app': job.app,
        'counts': counts,
        'contents': contents,
      });
      enc.endEncode();
      out.closeSync();
      closed = true;
      ok = true;
      return CoquinaWriteResult(recipes: recipes.length, cooks: cooks.length, photos: photos, bytes: file.lengthSync());
    } finally {
      if (!ok) {
        if (!closed) {
          try {
            out.closeSync();
          } on Object {
            // already broken
          }
        }
        try {
          if (file.existsSync()) file.deleteSync();
        } on Object {
          // nothing more to do
        }
      }
    }
  }

  /// The photo as it goes into the file: a web link stays, a file on this phone goes in as `base.ext`, anything
  /// else that only meant something here is left out (the recipe keeps its backed-up copy, photoRef).
  static String? _photo(zip_out.ZipEncoder enc, String? photo, String base) {
    if (photo == null || photo.kotlinIsBlank) return null;
    if (CoquinaBox.isWebPhoto(photo)) return photo;
    if (!RecipePhotos.isLocal(photo)) return photo; // a bundled sample
    final File? f = RecipePhotos.fileOf(photo);
    if (f == null) return null;
    try {
      final int length = f.lengthSync();
      if (length < 1 || length > const ImportLimits().maxPhotoBytes) return null;
      final Uint8List bytes = f.readAsBytesSync();
      final String dot = f.path.contains('.') ? f.path.substring(f.path.lastIndexOf('.') + 1).toLowerCase() : '';
      final String name = '$base.${_photoExtensions.contains(dot) ? dot : 'jpg'}';
      enc.add(zip_out.ArchiveFile.bytes(name, bytes)..compression = zip_out.CompressionType.none);
      return name;
    } on FileSystemException {
      return null;
    }
  }
}

/// Reads a .coquina inside RecipeFileImporter (the zip is already open through SafeZip, so its limits hold).
abstract final class CoquinaBoxReader {
  static const int _maxManifestBytes = 1 << 20;

  /// The manifest when [zip] is a Coquina export, else null (not ours: the other readers try it).
  static Map<String, Object?>? manifestOf(SafeZip zip) {
    final String? key = zip.resolve(CoquinaBox.manifestName);
    if (key == null) return null;
    try {
      final Object? j = _json(zip, key, _maxManifestBytes);
      if (j is Map<String, Object?> && j['format'] == CoquinaBox.format) return j;
    } on ImportControl {
      rethrow;
    } on Object {
      return null;
    }
    return null;
  }

  static Object? _json(SafeZip zip, String key, int max) {
    final Uint8List b = useStream(zip.open(key, max), (InputStream it) => SafeZip.readUpTo(it, max + 1));
    if (b.length > max) throw const ImportRefused(RefusalReason.limit);
    String text = utf8.decode(b);
    if (text.startsWith('﻿')) text = text.substring(1);
    return jsonDecode(text);
  }

  /// [manifest] from [manifestOf]. Throws ImportRefused (newer version, damaged, no recipes).
  static ImportSession read(SafeZip zip, Map<String, Object?> manifest, Staging staging, ImportLimits limits) {
    final Object? v = manifest['version'];
    if (v is! int || v < 1) throw const ImportRefused(RefusalReason.damaged);
    if (v > CoquinaBox.version) throw const ImportRefused(RefusalReason.newerCoquina);
    Object? entry(String name) {
      final String? key = zip.resolve(name);
      if (key == null) return null;
      try {
        return _json(zip, key, limits.maxEntryBytes);
      } on ImportControl {
        rethrow;
      } on FormatException {
        throw const ImportRefused(RefusalReason.damaged);
      }
    }

    List<T>? listOf<T>(String name, T Function(Map<String, Object?>) decode) {
      final Object? j = entry(name);
      if (j == null) return null;
      if (j is! List) throw const ImportRefused(RefusalReason.damaged);
      final List<T> out = <T>[];
      for (final Object? it in j) {
        try {
          if (it is Map<String, Object?>) out.add(decode(it));
        } on ImportControl {
          rethrow;
        } on Object {
          // one broken item is left out
        }
      }
      return out;
    }

    final Object? rawRecipes = entry(CoquinaBox.recipesName);
    if (rawRecipes is! List) throw const ImportRefused(RefusalReason.damaged);
    final List<CookLog> allCooks = listOf<CookLog>(CoquinaBox.cooksName, CookLog.fromJson) ?? const <CookLog>[];
    final Map<String, List<CookLog>> cooksOf = <String, List<CookLog>>{};
    for (final CookLog c in allCooks) {
      cooksOf.putIfAbsent(c.recipeId, () => <CookLog>[]).add(c);
    }
    final List<ImportedRecipe> recipes = <ImportedRecipe>[];
    final List<SkippedRecipe> skipped = <SkippedRecipe>[];
    final List<String> warnings = <String>[];
    final Set<String> seenIds = <String>{};
    for (int i = 0; i < rawRecipes.length; i++) {
      final Object? it = rawRecipes[i];
      if (recipes.length >= limits.maxRecipes) {
        warnings.add('Only the first ${limits.maxRecipes} recipes were read.');
        break;
      }
      Recipe recipe;
      try {
        if (it is! Map<String, Object?>) throw const FormatException();
        recipe = Recipe.fromJson(it);
      } on Object {
        final Object? t = it is Map ? it['title'] : null;
        skipped.add(SkippedRecipe(t is String && t.isNotEmpty ? t : 'Recipe ${i + 1}', 'It could not be read.'));
        continue;
      }
      final String exportedId = recipe.id;
      // The same id twice in one file: the second is a copy (it would overwrite the first), so it gets a new id.
      final bool twin = recipe.id.kotlinIsBlank || !seenIds.add(recipe.id);
      if (twin) recipe = recipe.copyWith(id: '');
      final String? photo = recipe.photo;
      final String? photoEntry = CoquinaBox.isEntry(photo) ? zip.resolve(photo!) : null;
      final List<CookLog> cooks = <CookLog>[
        if (!twin)
          for (final CookLog c in cooksOf[exportedId] ?? const <CookLog>[])
          c.copyWith(photo: CoquinaBox.isEntry(c.photo) ? zip.resolve(c.photo!) : null),
      ];
      final Recipe kept = recipe.copyWith(photo: photoEntry ?? (CoquinaBox.isEntry(photo) ? null : photo));
      recipes.add(ImportedRecipe(
        key: 'coquina:$i',
        format: ImportFormat.coquina,
        title: recipe.title,
        description: recipe.description,
        ingredients: <ImportedLine>[for (final Ingredient g in recipe.ingredients) ImportedLine(g.raw, g.section)],
        steps: <ImportedLine>[for (final Step s in recipe.steps) ImportedLine(s.text, s.section)],
        servings: recipe.servings,
        yieldText: recipe.yieldText,
        prepMinutes: recipe.prepMinutes,
        cookMinutes: recipe.cookMinutes,
        totalMinutes: recipe.totalMinutes,
        rating: recipe.rating,
        favorite: recipe.favorite,
        tags: <String>[for (final Course c in recipe.courses) c.label, ...recipe.tags],
        notes: recipe.notes,
        sourceName: recipe.sourceName,
        sourceUrl: recipe.sourceUrl,
        photos: photoEntry == null ? const <ImportedPhoto>[] : <ImportedPhoto>[ImportedPhoto(null, photoEntry)],
        coquina: CoquinaRecipe(kept, cooks: cooks),
      ));
    }
    if (recipes.isEmpty) {
      final SkippedRecipe? first = skipped.firstOrNull;
      throw ImportRefused(RefusalReason.noRecipes, first == null ? null : '${skipped.length} left out. ${first.reason}');
    }
    Map<String, Object?>? stores;
    final Object? s = entry(CoquinaBox.storesName);
    if (s is Map<String, Object?>) stores = s;
    final CoquinaExtras extras = CoquinaExtras(
      version: v,
      app: manifest['app'] is String ? manifest['app']! as String : null,
      plan: listOf<PlanEntry>(CoquinaBox.planName, PlanEntry.fromJson),
      pantry: listOf<PantryItem>(CoquinaBox.pantryName, PantryItem.fromJson),
      grocery: listOf<GroceryItem>(CoquinaBox.groceryName, GroceryItem.fromJson),
      stores: stores,
    );
    final List<String> also = <String>[
      if (extras.plan != null) 'meal plan',
      if (extras.pantry != null) 'pantry',
      if (extras.grocery != null) 'grocery list',
      if (extras.stores != null) 'stores',
    ];
    if (also.isNotEmpty) {
      final String list = also.length == 1
          ? also.first
          : '${also.sublist(0, also.length - 1).join(', ')} and ${also.last}';
      warnings.add('Also in this file: $list. What is not on this phone yet is added with the recipes.');
    }
    return ImportSession(
      format: ImportFormat.coquina,
      certainty: Certainty.sure,
      recipes: List<ImportedRecipe>.unmodifiable(recipes),
      warnings: List<String>.unmodifiable(warnings),
      skipped: List<SkippedRecipe>.unmodifiable(skipped),
      alternatives: const <ImportFormat>[],
      zip: zip,
      staging: staging,
      limits: limits,
      coquina: extras,
    );
  }
}
