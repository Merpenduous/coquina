// Todd's change (1.0.20): Fill my week "Mixed" ("call it mixed"). A recipe's main protein (from its name and
// ingredient names) and cuisine (from its tags), so the fill can keep back-to-back days from repeating either.
// On the phone, no AI and no nutrition: plain word lists.
import 'package:meta/meta.dart';

import '../model/models.dart';
import '../search/recipe_search.dart';

/// What Mixed compares. Either can be null (not known): an unknown never counts as a repeat.
@immutable
final class MealKind {
  const MealKind(this.protein, this.cuisine);

  final String? protein;
  final String? cuisine;

  /// How much [other] repeats this one: 1 for the same protein, 1 for the same cuisine.
  int clash(MealKind other) =>
      (protein != null && protein == other.protein ? 1 : 0) + (cuisine != null && cuisine == other.cuisine ? 1 : 0);

  @override
  bool operator ==(Object other) => other is MealKind && other.protein == protein && other.cuisine == cuisine;

  @override
  int get hashCode => Object.hash(protein, cuisine);

  @override
  String toString() => 'MealKind(protein=$protein, cuisine=$cuisine)';
}

abstract final class MealVariety {
  static MealKind of(Recipe r) => MealKind(mainProtein(r), cuisine(r));

  /// The main protein: the first one the name says, else the first ingredient that is one. Eggs count only when
  /// nothing else does (they are in half of everything). Broth, stock and sauces are not a protein ("chicken broth").
  static String? mainProtein(Recipe r) {
    final List<String> title = SearchText.words(r.title);
    final List<List<String>> names = <List<String>>[for (final Ingredient i in r.ingredients) SearchText.words(i.name)];
    for (final bool eggs in const <bool>[false, true]) {
      // A name like "Chicken in Peanut Sauce" is still chicken; only an ingredient line is skipped for "sauce".
      final String? named = _proteinIn(title, eggs: eggs, line: false);
      if (named != null) return named;
      for (final List<String> w in names) {
        final String? p = _proteinIn(w, eggs: eggs, line: true);
        if (p != null) return p;
      }
    }
    return null;
  }

  static String? _proteinIn(List<String> words, {required bool eggs, required bool line}) {
    if (line && words.any(_notProtein.contains)) return null;
    for (final String w in words) {
      final String? p = _proteins[w];
      if (p != null && (p != 'eggs' || eggs)) return p;
    }
    return null;
  }

  /// The first tag that names a cuisine ("Italian", "Tex-Mex", "Middle Eastern cuisine").
  static String? cuisine(Recipe r) {
    for (final String t in r.tags) {
      final String f = SearchText.fold(t).trim();
      final String c = _cuisineAlias[f] ?? f;
      if (_cuisines.contains(c)) return c;
      for (final String w in SearchText.words(t)) {
        final String cw = _cuisineAlias[w] ?? w;
        if (_cuisines.contains(cw)) return cw;
      }
    }
    return null;
  }

  static const Map<String, String> _proteins = <String, String>{
    'chicken': 'chicken', 'chickens': 'chicken', 'poultry': 'chicken',
    'beef': 'beef', 'steak': 'beef', 'steaks': 'beef', 'brisket': 'beef', 'sirloin': 'beef', 'veal': 'beef',
    'pork': 'pork', 'bacon': 'pork', 'ham': 'pork', 'sausage': 'pork', 'sausages': 'pork', 'chorizo': 'pork',
    'prosciutto': 'pork', 'pancetta': 'pork',
    'turkey': 'turkey',
    'lamb': 'lamb', 'mutton': 'lamb',
    'fish': 'seafood', 'salmon': 'seafood', 'tuna': 'seafood', 'shrimp': 'seafood', 'prawn': 'seafood',
    'prawns': 'seafood', 'seafood': 'seafood', 'cod': 'seafood', 'tilapia': 'seafood', 'halibut': 'seafood',
    'crab': 'seafood', 'lobster': 'seafood', 'scallops': 'seafood', 'mussels': 'seafood', 'clams': 'seafood',
    'tofu': 'tofu', 'tempeh': 'tofu',
    'beans': 'beans', 'bean': 'beans', 'lentils': 'beans', 'lentil': 'beans', 'chickpeas': 'beans',
    'chickpea': 'beans', 'garbanzo': 'beans',
    'egg': 'eggs', 'eggs': 'eggs',
  };

  static const Set<String> _notProtein = <String>{
    'broth', 'stock', 'bouillon', 'sauce', 'paste', 'powder', 'base', 'fat', 'drippings', 'noodles', 'sprouts',
  };

  static const Map<String, String> _cuisineAlias = <String, String>{
    'tex mex': 'mexican', 'texmex': 'mexican', 'cajun': 'southern', 'creole': 'southern', 'soul food': 'southern',
    'bbq': 'american', 'barbecue': 'american', 'middle eastern cuisine': 'middle eastern', 'lebanese': 'middle eastern',
    'persian': 'middle eastern', 'turkish': 'middle eastern',
  };

  static const Set<String> _cuisines = <String>{
    'italian', 'mexican', 'chinese', 'thai', 'indian', 'japanese', 'korean', 'vietnamese', 'french', 'greek',
    'mediterranean', 'spanish', 'american', 'southern', 'middle eastern', 'moroccan', 'caribbean', 'german',
    'british', 'irish', 'cuban', 'brazilian', 'peruvian', 'filipino', 'ethiopian', 'african', 'asian',
  };
}
