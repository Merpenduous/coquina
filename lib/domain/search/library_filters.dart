// Todd's change (1.0.39, "Library filters", OK'd 2026-11-28 05:45Z): Ease, Time and Protein beside Favorites.
//
// Ease: three levels. The stored easeRating stays 1..5 (older apps and the web app read it), and is folded here
// without being rewritten: 4-5 Easy, 3 Medium, 1-2 Takes effort. A pick writes 5, 3 or 1.
// Time: Quick under 30 minutes, Average 30-60, Long over 60, from totalMinutes or else prep + cook. A recipe with no
// time shows only while no time filter is on.
// Protein: the cook's pick (Recipe.protein, set on the recipe screen) or else guessed from the title and ingredient
// names, so every recipe has one without a server or an older app being involved.
import '../model/models.dart';
import 'recipe_search.dart' show SearchText;

enum EaseLevel {
  effort(1, 'Takes effort', 1),
  medium(2, 'Medium', 3),
  easy(3, 'Easy', 5);

  const EaseLevel(this.faces, this.label, this.stored);

  /// How many smiling faces show (3 = easiest).
  final int faces;
  final String label;

  /// What a pick writes to easeRating (1..5 scale).
  final int stored;

  static EaseLevel? of(int? easeRating) {
    if (easeRating == null) return null;
    if (easeRating >= 4) return easy;
    if (easeRating == 3) return medium;
    return effort;
  }
}

enum TimeBucket {
  quick('Quick', 'Under 30 min'),
  average('Average', '30 to 60 min'),
  long('Long', 'Over an hour');

  const TimeBucket(this.label, this.note);

  final String label;
  final String note;

  static TimeBucket? of(Recipe r) {
    final int? m = r.effectiveTotalMinutes;
    if (m == null || m <= 0) return null;
    if (m < 30) return quick;
    if (m <= 60) return average;
    return long;
  }
}

abstract final class ProteinGuess {
  /// In the order they are offered; the first that matches wins (seafood before fish words, turkey before poultry).
  static const List<String> names = <String>[
    'Chicken', 'Beef', 'Pork', 'Turkey', 'Seafood', 'Fish', 'Eggs', 'Beans and lentils', 'Tofu', 'Vegetarian', 'Other',
  ];

  static const Map<String, List<String>> _words = <String, List<String>>{
    'Chicken': <String>['chicken', 'poultry', 'drumstick', 'drumsticks', 'chicken thigh', 'chicken thighs'],
    'Beef': <String>['beef', 'steak', 'brisket', 'sirloin', 'ground chuck', 'chuck roast', 'short ribs', 'veal', 'oxtail'],
    'Pork': <String>['pork', 'bacon', 'ham', 'sausage', 'sausages', 'chorizo', 'prosciutto', 'pancetta', 'pork chop'],
    'Turkey': <String>['turkey'],
    'Seafood': <String>['shrimp', 'prawn', 'prawns', 'crab', 'lobster', 'scallop', 'scallops', 'mussels', 'clams',
      'oysters', 'squid', 'calamari'],
    'Fish': <String>['fish', 'salmon', 'tuna', 'cod', 'tilapia', 'halibut', 'trout', 'catfish', 'haddock', 'mahi',
      'sardines', 'anchovies', 'snapper'],
    'Eggs': <String>['egg', 'eggs', 'frittata', 'omelet', 'omelette', 'quiche'],
    'Beans and lentils': <String>['beans', 'bean', 'lentils', 'lentil', 'chickpeas', 'chickpea', 'garbanzo', 'black beans',
      'kidney beans', 'pinto beans', 'split peas'],
    'Tofu': <String>['tofu', 'tempeh', 'seitan'],
  };

  /// Main-dish words only from the title and ingredient names; eggs count when the title says so, or in a recipe that
  /// is not baking (eggs are in most baking).
  static String of(Recipe r) {
    // Todd's change (1.0.39): the cook's own pick wins over the guess.
    final String? picked = r.protein;
    if (picked != null && names.contains(picked)) return picked;
    return guess(r);
  }

  /// From the title and ingredients only (what a new recipe starts with).
  static String guess(Recipe r) {
    final String title = ' ${SearchText.fold(r.title)} ';
    final String all = ' ${SearchText.fold(<String>[r.title, for (final Ingredient i in r.ingredients) i.name].join(' '))} ';
    bool has(String hay, String w) => hay.contains(' $w ');
    for (final String n in names) {
      final List<String>? ws = _words[n];
      if (ws == null || n == 'Eggs') continue;
      if (ws.any((String w) => has(all, w))) return n;
    }
    final List<String> eggs = _words['Eggs']!;
    final bool baking = has(all, 'flour') || has(all, 'sugar');
    if (eggs.any((String w) => has(title, w)) || (!baking && eggs.any((String w) => has(all, w)))) return 'Eggs';
    if (r.ingredients.isEmpty) return 'Other';
    return 'Vegetarian';
  }
}
