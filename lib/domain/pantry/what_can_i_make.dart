// Todd's feedback (1.0.4): "show the recipes you can make with what's in the pantry". Not in Kotlin: the pantry's
// "You can make N recipes" card only counted them. This lists them, and the ones a thing or two short, saying what.
//
// Same matching as PantryLogic.canMake (a PantryIndex mark per ingredient: FULL/HALF/LOW or always-assumed = have it,
// OUT or not in the pantry = need it), so the count on the card and the "Ready to cook" list always agree.
import '../contracts.dart' show PantryMark;
import '../kotlin_compat.dart';
import '../model/models.dart';
import 'pantry_index.dart';

/// One recipe measured against the pantry.
final class PantryMatch {
  const PantryMatch(this.recipe, {this.missing = const <String>[], this.low = const <String>[]});

  final Recipe recipe;

  /// Ingredient names the pantry does not have (or has run out of), in recipe order, each once.
  final List<String> missing;

  /// Ingredient names the pantry has, but low.
  final List<String> low;

  bool get ready => missing.isEmpty;
}

abstract final class WhatCanIMake {
  /// How many missing things still count as "almost".
  static const int almostMissing = 2;

  static void _keepGoing() {}

  /// Every recipe the pantry covers with at most [maxMissing] things short: ready ones first (fewest low first), then
  /// by how many are missing, then by title. A recipe with no real ingredient is never listed. [keepGoing] runs once
  /// per recipe and may throw to cancel.
  static List<PantryMatch> of(
    List<Recipe> recipes,
    List<PantryItem> pantry, {
    int maxMissing = almostMissing,
    void Function() keepGoing = _keepGoing,
  }) {
    if (pantry.isEmpty) return const <PantryMatch>[];
    final PantryIndex index = PantryIndex(pantry);
    final List<PantryMatch> out = <PantryMatch>[];
    for (final Recipe recipe in recipes) {
      keepGoing();
      final PantryMatch? m = _match(recipe, index, maxMissing);
      if (m != null) out.add(m);
    }
    return List<PantryMatch>.unmodifiable(sortedWith<PantryMatch>(out, (PantryMatch a, PantryMatch b) {
      final int byMissing = a.missing.length.compareTo(b.missing.length);
      if (byMissing != 0) return byMissing;
      final int byLow = a.low.length.compareTo(b.low.length);
      if (byLow != 0) return byLow;
      return a.recipe.title.kotlinLowercase().compareTo(b.recipe.title.kotlinLowercase());
    }));
  }

  static PantryMatch? _match(Recipe recipe, PantryIndex index, int maxMissing) {
    int real = 0;
    final List<String> missing = <String>[];
    final List<String> low = <String>[];
    final Set<String> seen = <String>{};
    for (final Ingredient ing in recipe.ingredients) {
      final String name = ing.name.kotlinTrim();
      if (name.isEmpty) continue;
      real++;
      final PantryMark mark = index.mark(ing.name);
      if (mark != PantryMark.need && mark != PantryMark.low) continue;
      if (!seen.add(name.kotlinLowercase())) continue;
      if (mark == PantryMark.low) {
        low.add(name);
      } else {
        missing.add(name);
        if (missing.length > maxMissing) return null;
      }
    }
    if (real == 0) return null;
    return PantryMatch(recipe, missing: List<String>.unmodifiable(missing), low: List<String>.unmodifiable(low));
  }
}
