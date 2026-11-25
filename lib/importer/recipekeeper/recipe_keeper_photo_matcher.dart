// Port of importer/recipekeeper/RecipeKeeperPhotoMatcher.kt: pairs an export's photos with recipes already in the box
// that lost theirs (a reinstall, a new phone).
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/recipe_photos.dart';
import 'recipe_keeper_importer.dart';
import 'recipe_keeper_mapper.dart';

/// Kotlin `PhotoRestore`: a recipe in the box that has no photo to show, and the export's recipe whose photo it
/// should get.
@immutable
final class PhotoRestore {
  const PhotoRestore(this.recipe, this.from);

  final Recipe recipe;
  final RecipeKeeperRecipe from;

  @override
  bool operator ==(Object other) => other is PhotoRestore && other.recipe == recipe && other.from == from;

  @override
  int get hashCode => Object.hash(recipe, from);

  @override
  String toString() => 'PhotoRestore(recipe=$recipe, from=$from)';
}

/// Kotlin `PhotoRestorePlan`: [matches] are safe to restore; [unsure] are export titles that fit more than one recipe
/// (or the other way round).
@immutable
final class PhotoRestorePlan {
  const PhotoRestorePlan(this.matches, this.unsure);

  final List<PhotoRestore> matches;
  final List<String> unsure;

  @override
  bool operator ==(Object other) =>
      other is PhotoRestorePlan &&
      const ListEquality<PhotoRestore>().equals(other.matches, matches) &&
      const ListEquality<String>().equals(other.unsure, unsure);

  @override
  int get hashCode =>
      Object.hash(const ListEquality<PhotoRestore>().hash(matches), const ListEquality<String>().hash(unsure));

  @override
  String toString() => 'PhotoRestorePlan(matches=${kotlinToString(matches)}, unsure=${kotlinToString(unsure)})';
}

/// Kotlin `RecipeKeeperPhotoMatcher`. In order: the Recipe Keeper id the import stored; the same web page; the same
/// title with mostly the same ingredients. Anything that could be two recipes is listed instead of guessed. A recipe
/// that still shows a photo is never touched.
abstract final class RecipeKeeperPhotoMatcher {
  static const double _enough = 0.6;

  static PhotoRestorePlan plan(List<RecipeKeeperRecipe> exported, List<Recipe> box) {
    final List<(Recipe, DuplicateCheckerPrint)> prints = <(Recipe, DuplicateCheckerPrint)>[
      for (final Recipe it in box) (it, DuplicateChecker.print(it)),
    ];
    // Recipes without a photo compete too: a photo must not land on the recipe they really are.
    final Map<RecipeKeeperRecipe, List<Recipe>> found = <RecipeKeeperRecipe, List<Recipe>>{};
    for (final RecipeKeeperRecipe rk in exported) {
      found[rk] = _candidates(rk, prints);
    }

    final List<String> unsure = <String>[];
    final List<PhotoRestore> single = <PhotoRestore>[];
    found.forEach((RecipeKeeperRecipe rk, List<Recipe> all) {
      final bool anyNeedy =
          all.any((Recipe it) => RecipePhotos.usable(it.photo) == null && it.photoRef == null); // a backed-up photo is not lost
      if (!anyNeedy) {
        // nothing to restore
      } else if (all.length == 1) {
        single.add(PhotoRestore(all.single, rk));
      } else if (rk.photoEntries.isEmpty) {
        // nothing to give
      } else {
        unsure.add(rk.title);
      }
    });
    // Two export recipes for one of ours: an id match (written by our own import) beats a name or link match.
    final Map<String, List<PhotoRestore>> byRecipe = <String, List<PhotoRestore>>{};
    for (final PhotoRestore it in single) {
      byRecipe.putIfAbsent(it.recipe.id, () => <PhotoRestore>[]).add(it);
    }
    final List<PhotoRestore> matches = <PhotoRestore>[];
    for (final List<PhotoRestore> same in byRecipe.values) {
      final List<PhotoRestore> byId =
          same.where((PhotoRestore it) => RecipeKeeperMapper.recipeIdOf(it.recipe) == it.from.recipeId).toList();
      PhotoRestore? chosen;
      if (same.length == 1) {
        chosen = same.single;
      } else if (byId.length == 1) {
        chosen = byId.single;
      } else {
        final PhotoRestore? withPhoto = same.firstWhereOrNull((PhotoRestore it) => it.from.photoEntries.isNotEmpty);
        if (withPhoto != null) unsure.add(withPhoto.from.title);
      }
      if (chosen != null && chosen.from.photoEntries.isNotEmpty) matches.add(chosen);
    }
    return PhotoRestorePlan(matches, unsure.toSet().toList());
  }

  static List<Recipe> _candidates(RecipeKeeperRecipe rk, List<(Recipe, DuplicateCheckerPrint)> box) {
    final List<Recipe> byId = <Recipe>[
      for (final (Recipe r, DuplicateCheckerPrint _) in box)
        if (RecipeKeeperMapper.recipeIdOf(r) == rk.recipeId) r,
    ];
    if (byId.isNotEmpty) return byId;
    // A recipe imported as ANOTHER Recipe Keeper recipe is that one, whatever its link or name.
    final List<(Recipe, DuplicateCheckerPrint)> others = <(Recipe, DuplicateCheckerPrint)>[
      for (final (Recipe, DuplicateCheckerPrint) it in box)
        if (RecipeKeeperMapper.recipeIdOf(it.$1) == null) it,
    ];
    final DuplicateCheckerPrint mine = DuplicateChecker.print(RecipeKeeperMapper.toRecipe(rk));
    // Same page and same link query: a page that only differs in its query is another recipe.
    final String? mineUrl = mine.url;
    final List<Recipe> samePage = <Recipe>[
      for (final (Recipe r, DuplicateCheckerPrint p) in others)
        if (mineUrl != null &&
            !mineUrl.startsWith(RecipeKeeperMapper.markerScheme) &&
            p.url == mineUrl &&
            p.query == mine.query)
          r,
    ];
    if (samePage.isNotEmpty) return samePage;
    return <Recipe>[
      for (final (Recipe r, DuplicateCheckerPrint p) in others)
        if (mine.title.isNotEmpty && p.title == mine.title && DuplicateChecker.overlap(mine.keys, p.keys) >= _enough) r,
    ];
  }
}
