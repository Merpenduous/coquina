// Todd's change (1.0.19): "Slide out for filters ... Make high level course, diet, ingredient". A diet is only ever
// read from the recipe's own `tags` (a tag the person, an import or Tidy up put there). Nothing here looks at
// ingredients or guesses: a recipe without the tag never matches, whatever is in it.
import 'recipe_search.dart' show SearchText;

abstract final class DietTags {
  /// Offered on every box and recipe page, in this order, even before any recipe carries them.
  static const List<String> builtIn = <String>[
    'Gluten-free',
    'Dairy-free',
    'Vegetarian',
    'Vegan',
    'Sugar-free',
    'Low-carb',
  ];

  /// Other tags that read as a diet (by [key]). Any tag whose key ends in "free" ("Nut-free", "egg free") counts too.
  static const Set<String> _known = <String>{
    'glutenfree', 'dairyfree', 'vegetarian', 'vegan', 'sugarfree', 'lowcarb', 'keto', 'paleo', 'whole30',
    'pescatarian', 'plantbased', 'lowfat', 'lowsodium', 'lowsugar', 'lowcalorie', 'highprotein', 'kosher', 'halal',
    'lowfodmap', 'diabetic', 'nosugaradded',
  };

  /// "Gluten-free", "gluten free", "GLUTENFREE" and "Gluten_Free" are one diet: the folded words with no gaps.
  static String key(String tag) => SearchText.fold(tag).replaceAll(' ', '');

  /// True when [tag] reads as a diet.
  static bool isDiet(String tag) {
    final String k = key(tag);
    if (k.isEmpty) return false;
    return _known.contains(k) || (k.length > 4 && k.endsWith('free'));
  }

  /// [tags] carry the diet [diet] (by [key]).
  static bool has(List<String> tags, String diet) {
    final String k = key(diet);
    return k.isNotEmpty && tags.any((String t) => key(t) == k);
  }

  /// [tags] with [diet] added (as typed here) when missing, or every spelling of it taken out when present. The other
  /// tags keep their order and spelling.
  static List<String> toggle(List<String> tags, String diet) {
    final String k = key(diet);
    if (k.isEmpty) return tags;
    if (has(tags, diet)) return <String>[for (final String t in tags) if (key(t) != k) t];
    return <String>[...tags, diet];
  }
}
