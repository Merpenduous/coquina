// Todd's change (1.0.15): what a Coquina export brings besides its recipes, put in once the recipes are (FileImports'
// afterSave): each recipe's cooks with their photos, and when the file has them the meal plan, pantry, grocery list and
// stores. Nothing here replaces anything: only what is not on this phone yet is added, so importing the same file
// twice adds nothing the second time.
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../data/data_container.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../importer/file/import_model.dart';

abstract final class CoquinaImport {
  /// Where "I made this" photos live (AppPaths.cookPhotosDir).
  static const String cookPhotosDir = 'cook-photos';

  /// [picked] the recipes confirmed; [idsByKey] the id each got. [alreadyHere]: exported recipe id -> the recipe in
  /// the box it was a copy of (left unticked), so plan entries still point at a recipe.
  static Future<void> apply({
    required DataContainer data,
    required Directory? filesDir,
    required ImportSession session,
    required List<ImportedRecipe> picked,
    required Map<String, String> idsByKey,
    Map<String, String> alreadyHere = const <String, String>{},
    Future<void> Function(Map<String, Object?> stores)? mergeStores,
  }) async {
    final Map<String, String> newIds = <String, String>{...alreadyHere};
    final List<CookLog> cooks = <CookLog>[];
    for (final ImportedRecipe r in picked) {
      final CoquinaRecipe? cq = r.coquina;
      final String? id = idsByKey[r.key];
      if (cq == null || id == null) continue;
      if (cq.recipe.id.kotlinIsNotBlank) newIds[cq.recipe.id] = id;
      for (final CookLog c in cq.cooks) {
        cooks.add(c.copyWith(recipeId: id, photo: _cookPhoto(session, filesDir, c.photo)));
      }
    }
    await data.recipes.addCooks(cooks);

    final CoquinaExtras? extras = session.coquina;
    if (extras == null) return;
    final List<PlanEntry>? plan = extras.plan;
    if (plan != null && plan.isNotEmpty) {
      final Set<String> here = <String>{
        for (final PlanEntry e in await data.plan.range(longMinValue, longMaxValue)) e.id,
      };
      final List<PlanEntry> fresh = <PlanEntry>[
        for (final PlanEntry e in plan)
          if (!here.contains(e.id)) e.copyWith(recipeId: e.recipeId == null ? null : (newIds[e.recipeId] ?? e.recipeId)),
      ];
      if (fresh.isNotEmpty) await data.plan.upsertAll(fresh);
    }
    final List<PantryItem>? pantry = extras.pantry;
    if (pantry != null && pantry.isNotEmpty) {
      final List<PantryItem> now = await data.pantry.all();
      final Set<String> ids = <String>{for (final PantryItem it in now) it.id};
      final Set<String> names = <String>{for (final PantryItem it in now) _norm(it.name)};
      final List<PantryItem> fresh = <PantryItem>[
        for (final PantryItem it in pantry)
          if (!ids.contains(it.id) && names.add(_norm(it.name))) it,
      ];
      if (fresh.isNotEmpty) await data.pantry.upsert(fresh);
    }
    final List<GroceryItem>? grocery = extras.grocery;
    if (grocery != null && grocery.isNotEmpty) {
      final List<GroceryItem> now = await data.grocery.all();
      final Set<String> ids = <String>{for (final GroceryItem it in now) it.id};
      final Set<String> keys = <String>{for (final GroceryItem it in now) it.key};
      final List<GroceryItem> fresh = <GroceryItem>[
        for (final GroceryItem it in grocery)
          if (!ids.contains(it.id) && keys.add(it.key)) it,
      ];
      if (fresh.isNotEmpty) await data.grocery.addItems(fresh);
    }
    final Map<String, Object?>? stores = extras.stores;
    if (stores != null && mergeStores != null) await mergeStores(stores);
  }

  static String _norm(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// The cook's photo copied out of the file, as a `file://` uri, or null.
  static String? _cookPhoto(ImportSession session, Directory? filesDir, String? entry) {
    if (entry == null || filesDir == null) return null;
    final Uint8List? bytes = session.photoBytes(ImportedPhoto(null, entry));
    if (bytes == null) return null;
    try {
      final Directory d = Directory(p.join(filesDir.path, cookPhotosDir))..createSync(recursive: true);
      final File f = File(p.join(d.path, '${Ids.newId()}.jpg'))..writeAsBytesSync(bytes);
      return Uri.file(f.absolute.path).toString();
    } on FileSystemException {
      return null;
    }
  }
}
