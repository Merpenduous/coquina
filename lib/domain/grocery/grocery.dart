// Port of domain/grocery/Grocery.kt: AisleCategorizer and GroceryMerger.
//
// Regex notes: Java `\s` is [JavaRegex.whitespace] (ASCII only) and Java `\b` is [JavaRegex.wordBoundary] (JDK 19+:
// ASCII word chars, plus a nonspacing mark after a letter or digit), which needs `unicode: true`. No pattern here is
// IGNORE_CASE; the text is lower-cased first with Kotlin's own `lowercase()` ([KotlinString.kotlinLowercase]).
//
// grocery and pantry import each other, as in Kotlin (Dart allows the cycle; every static here is lazy).
//
// Kotlin `Pair<List, List>` from skipPantry is the record `(List<GroceryItem>, List<GroceryItem>)`: `.first` is `.$1`.
// Kotlin default arguments are optional positional parameters, because every Kotlin caller passes them positionally
// (`fromRecipe(recipe, factor, source)`, `display(item, system)`, `shareText(items, system)`).
import 'package:meta/meta.dart';

import '../bounded_cache.dart';
import '../kotlin_compat.dart';
import '../misc.dart' show Ids;
import '../model/models.dart';
import '../pantry/pantry.dart' show PantryLogic;
import '../pantry/pantry_index.dart' show PantryIndex;
import '../parse/parsing.dart' show IngredientParser;
import '../units/units.dart' show FreeUnits, IngredientFormatter, UnitConverter;

const String _ws = JavaRegex.whitespace;
const String _wsChars = JavaRegex.whitespaceChars;
const String _wb = JavaRegex.wordBoundary;

abstract final class AisleCategorizer {
  static final List<(String, AisleCategory)> _table = () {
    final List<(String, AisleCategory)> out = <(String, AisleCategory)>[];
    void add(AisleCategory cat, List<String> words) {
      for (final String it in words) {
        out.add((it, cat));
      }
    }

    add(AisleCategory.produce, <String>[
      'tomato', 'cherry tomato', 'roma tomato', 'grape tomato', 'onion', 'red onion', 'yellow onion',
      'green onion', 'scallion', 'shallot', 'garlic', 'lemon', 'lime', 'orange', 'basil', 'parsley',
      'cilantro', 'mint', 'dill', 'thyme', 'rosemary', 'sage', 'chive', 'fresh oregano', 'fresh herb', 'herb',
      'bell pepper', 'red pepper', 'green pepper', 'jalapeno', 'jalapeño', 'potato', 'sweet potato',
      'carrot', 'celery', 'banana', 'apple', 'berry', 'berries', 'strawberry', 'strawberries', 'blueberry',
      'blueberries', 'raspberry', 'raspberries', 'lettuce', 'spinach', 'kale', 'arugula', 'cabbage',
      'cucumber', 'zucchini', 'squash', 'butternut squash', 'mushroom', 'avocado', 'ginger', 'broccoli',
      'cauliflower', 'corn', 'green bean', 'pea', 'peach', 'peaches', 'pear', 'grape', 'lemon juice',
      'lime juice', 'lemon zest', 'eggplant', 'asparagus', 'leek', 'radish', 'radishes', 'mango', 'pineapple',
    ]);
    add(AisleCategory.dairyEggs, <String>[
      'milk', 'whole milk', 'cream', 'heavy cream', 'whipping cream', 'whipped cream', 'half-and-half',
      'butter', 'unsalted butter', 'salted butter', 'cheese', 'cheddar', 'parmesan', 'mozzarella', 'feta',
      'ricotta', 'cream cheese', 'yogurt', 'greek yogurt', 'egg', 'egg yolk', 'egg white', 'buttermilk',
      'sour cream',
    ]);
    add(AisleCategory.meatSeafood, <String>[
      'chicken', 'chicken breast', 'chicken thigh', 'beef', 'ground beef', 'steak', 'pork', 'pork chop',
      'sausage', 'bacon', 'turkey', 'ham', 'lamb', 'fish', 'salmon', 'tuna', 'shrimp', 'cod', 'tilapia',
      'prosciutto', 'pancetta', 'chorizo',
    ]);
    add(AisleCategory.baking, <String>[
      'flour', 'all-purpose flour', 'bread flour', 'sugar', 'brown sugar', 'powdered sugar',
      'granulated sugar', 'baking soda', 'baking powder', 'yeast', 'vanilla', 'vanilla extract',
      'chocolate', 'chocolate chip', 'cocoa', 'cocoa powder', 'oat', 'rolled oat', 'oatmeal', 'cornstarch',
      'molasses', 'shortening', 'sprinkles', 'raisin', 'cream of tartar',
    ]);
    add(AisleCategory.spices, <String>[
      'salt', 'kosher salt', 'sea salt', 'pepper', 'black pepper', 'white pepper', 'peppercorn', 'cumin',
      'paprika', 'smoked paprika', 'cinnamon', 'oregano', 'dried oregano', 'dried basil', 'dried thyme',
      'dried parsley', 'dried rosemary', 'dried dill', 'chili powder', 'nutmeg', 'red pepper flakes',
      'garlic powder', 'onion powder', 'cayenne', 'ground ginger', 'turmeric', 'ground cloves',
      'whole cloves', 'bay leaf', 'bay leaves', 'italian seasoning', 'curry powder', 'allspice',
      'seasoning', 'spice',
    ]);
    add(AisleCategory.cannedJarred, <String>[
      'crushed tomato', 'diced tomato', 'canned tomato', 'tomato sauce', 'tomato paste', 'canned', 'bean',
      'black bean', 'kidney bean', 'chickpea', 'broth', 'stock', 'coconut milk', 'evaporated milk',
      'condensed milk', 'olive', 'salsa', 'pumpkin puree',
    ]);
    add(AisleCategory.pastaGrains, <String>[
      'pasta', 'spaghetti', 'penne', 'macaroni', 'noodle', 'egg noodle', 'rice', 'quinoa', 'bread crumb',
      'breadcrumb', 'panko', 'couscous', 'lasagna', 'orzo', 'barley', 'farro', 'fettuccine', 'linguine',
    ]);
    add(AisleCategory.condiments, <String>[
      'olive oil', 'oil', 'vegetable oil', 'canola oil', 'sesame oil', 'vinegar', 'soy sauce', 'mustard',
      'dijon', 'mayonnaise', 'mayo', 'honey', 'ketchup', 'peanut butter', 'maple syrup', 'hot sauce',
      'fish sauce', 'worcestershire', 'worcestershire sauce', 'jam', 'cooking spray',
    ]);
    add(AisleCategory.bakery, <String>[
      'bread', 'bun', 'tortilla', 'baguette', 'pita', 'bagel', 'croissant', 'english muffin',
    ]);
    add(AisleCategory.frozen, <String>['frozen', 'ice cream']);
    add(AisleCategory.beverages, <String>[
      'wine', 'white wine', 'red wine', 'beer', 'juice', 'orange juice', 'coffee', 'tea', 'club soda',
    ]);
    add(AisleCategory.snacks, <String>[
      'tortilla chip', 'potato chip', 'cracker', 'pretzel', 'nut', 'walnut', 'pecan', 'almond', 'peanut', 'popcorn',
    ]);
    return List<(String, AisleCategory)>.unmodifiable(out);
  }();

  /// Kotlin `Triple(Regex("(?<![a-zà-ÿ])" + Regex.escape(kw) + "(?:s|es)?(?![a-zà-ÿ])"), kw, cat)`.
  static final List<(RegExp, String, AisleCategory)> _compiled = <(RegExp, String, AisleCategory)>[
    for (final (String kw, AisleCategory cat) in _table)
      (RegExp('(?<![a-zà-ÿ])${RegExp.escape(kw)}(?:s|es)?(?![a-zà-ÿ])'), kw, cat),
  ];
  static final RegExp _frozenRx = RegExp('(?<![a-z])frozen(?![a-z])');

  /// Most specific keyword wins: the one ending last in the name (the head noun), then the longest.
  static AisleCategory categorize(String name) => _cache.get(name, _work);

  /// Hundreds of patterns per name: remembered.
  static final BoundedCache<AisleCategory> _cache = BoundedCache<AisleCategory>(2048);

  static AisleCategory _work(String name) {
    final String s = name.kotlinLowercase();
    if (_frozenRx.hasMatch(s)) return AisleCategory.frozen;
    AisleCategory? best;
    int bestEnd = -1;
    int bestLen = -1;
    for (final (RegExp rx, String kw, AisleCategory cat) in _compiled) {
      for (final RegExpMatch m in rx.allMatches(s)) {
        final int end = m.end - 1; // Kotlin m.range.last
        if (end > bestEnd || end == bestEnd && kw.length > bestLen) {
          best = cat;
          bestEnd = end;
          bestLen = kw.length;
        }
      }
    }
    return best ?? AisleCategory.other;
  }
}

abstract final class GroceryMerger {
  static const Set<String> _descriptors = <String>{
    'large', 'small', 'medium', 'extra-large', 'jumbo', 'fresh', 'freshly', 'ripe', 'chopped', 'minced',
    'diced', 'sliced', 'softened', 'melted', 'cold', 'warm', 'room', 'temperature', 'room-temperature',
    'unsalted', 'salted', 'finely', 'roughly', 'coarsely', 'thinly', 'grated', 'shredded', 'peeled',
    'packed', 'lightly', 'firmly', 'beaten', 'divided', 'boneless', 'skinless', 'organic', 'about', 'of',
    'the', 'a', 'an', 'plus', 'more', 'optional', 'halved', 'quartered', 'cubed', 'trimmed', 'rinsed',
    'drained', 'extra-virgin', 'virgin', 'good', 'quality', 'good-quality', 'ground', 'pure', 'heaping',
    'level', 'scant', 'yellow',
  };
  static const Map<String, String> _irregular = <String, String>{
    'leaves': 'leaf', 'loaves': 'loaf', 'halves': 'half', 'knives': 'knife', 'cookies': 'cookie',
    'brownies': 'brownie', 'veggies': 'veggie', 'chilies': 'chili', 'chillies': 'chilli',
    'smoothies': 'smoothie', 'calories': 'calorie', 'pies': 'pie',
  };
  static const Set<String> _unchanged = <String>{
    'molasses', 'asparagus', 'hummus', 'couscous', 'swiss', 'grits', 'citrus', 'bass', 'glass', 'watercress',
    'cress', 'species', 'series', 'brussels', 'tortellini', 'gnocchi',
  };

  /// Kotlin `internal` (cooking, tidy and parse use it): "tomatoes" -> "tomato", "berries" -> "berry".
  static String singular(String word) {
    final String w = word.kotlinLowercase();
    final String? irregular = _irregular[w];
    if (irregular != null) return irregular;
    if (w.length <= 3 || _unchanged.contains(w)) return w;
    if (w.endsWith('ies') && w.length > 4) return '${w.dropLast(3)}y';
    if (w.endsWith('oes')) return w.dropLast(2);
    if (w.endsWith('ches') || w.endsWith('shes') || w.endsWith('xes') || w.endsWith('sses') || w.endsWith('zzes')) {
      return w.dropLast(2);
    }
    if (w.endsWith('ss') || w.endsWith('us') || w.endsWith('is')) return w;
    if (w.endsWith('s')) return w.dropLast(1);
    return w;
  }

  /// Normalised merge key: "Large Eggs" -> "egg", "ripe Roma tomatoes" -> "roma tomato".
  static String keyOf(String name) => keys.get(name, _workOutKey);

  /// Room for a big box's distinct ingredient names; tests read its compute count. Kotlin `internal`.
  @visibleForTesting
  static final BoundedCache<String> keys = BoundedCache<String>(8192);

  // Compiled once: building these per call is what froze the pantry in 0.2.10 (Android's regex engine is slow to
  // compile and holds native memory).
  static final RegExp _servingWords =
      RegExp('${_wb}to taste$_wb|${_wb}as needed$_wb|${_wb}for serving$_wb', unicode: true);
  static final RegExp _notWord = RegExp('[^a-z0-9à-ÿ\\-$_wsChars]');
  static final RegExp _spaces = RegExp('$_ws+');

  static String _workOutKey(String name) {
    String s = IngredientParser.takeInnerParens(name.kotlinLowercase(), null);
    s = s.substringBefore(',');
    s = s.replaceAll(_servingWords, ' ');
    s = s.replaceAll(_notWord, ' ');
    final String key = s
        .kotlinSplit(_spaces)
        .map((String it) => it.trimChars('-'))
        .where((String it) => it.isNotEmpty && !_descriptors.contains(it))
        .map(singular)
        .join(' ');
    return key.isNotEmpty ? key : name.kotlinLowercase().kotlinTrim();
  }

  static const Set<String> _leadingDescriptors = <String>{
    'large', 'medium', 'small', 'ripe', 'extra-large', 'jumbo', 'fresh', 'chopped', 'minced', 'diced', 'sliced',
  };

  static String _displayName(String name) {
    final List<String> words = name.kotlinTrim().replaceAll(_spaces, ' ').kotlinSplit(' ');
    while (words.length > 1 && _leadingDescriptors.contains(words.first.kotlinLowercase())) {
      words.removeAt(0);
    }
    return words.join(' ').replaceFirstCharUppercase();
  }

  /// Source tags for [GroceryItem.sources].
  static String planSource(String planEntryId) => 'plan:$planEntryId';

  static String recipeSource(String recipeId) => 'recipe:$recipeId';

  /// True when something on [list] (checked or not) already came from [source].
  static bool hasSource(List<GroceryItem> list, String source) =>
      list.any((GroceryItem it) => it.sources.contains(source));

  /// One grocery item per ingredient (scaled by [factor]); fromRecipes = [recipe.title]; tagged with [source].
  static List<GroceryItem> fromRecipe(Recipe recipe, [double factor = 1.0, String? source]) {
    final List<GroceryItem> out = <GroceryItem>[];
    for (final Ingredient ing in recipe.ingredients) {
      if (!ing.name.kotlinIsNotBlank) continue;
      final String key = keyOf(ing.name);
      if (PantryLogic.alwaysAssumed.contains(key)) continue;
      out.add(GroceryItem(
        Ids.newId(),
        key,
        _displayName(ing.name),
        amount: ing.amount?.times(factor),
        unit: ing.unit,
        unitText: ing.unit == null ? ing.unitText : null,
        category: AisleCategorizer.categorize(ing.name),
        fromRecipes: List<String>.unmodifiable(<String>[recipe.title].where((String it) => it.kotlinIsNotBlank)),
        sources: List<String>.unmodifiable(<String>[?source]),
      ));
    }
    return List<GroceryItem>.unmodifiable(out);
  }

  /// Same key and compatible unit kind -> sum (2 eggs + 1 egg = 3 eggs; 1 cup + 2 tbsp milk = 1⅛ cups). Keeps checked
  /// state of existing.
  ///
  /// A bought (checked) row is never merged into or re-opened: a new need for it becomes its own unchecked line, with
  /// only the new amount. Todd's change (1.0.20): an incoming row that is itself already checked is added as it is,
  /// never summed into an open line (that would count what was bought as still to buy).
  static List<GroceryItem> merge(List<GroceryItem> existing, List<GroceryItem> incoming) {
    final List<GroceryItem> out = List<GroceryItem>.of(existing);
    for (final GroceryItem inc in incoming) {
      GroceryItem? merged;
      final int idx = inc.checked ? -1 : out.indexWhere((GroceryItem cur) {
        if (cur.key != inc.key || cur.checked) return false;
        merged = _combine(cur, inc);
        return merged != null;
      });
      if (idx >= 0) {
        out[idx] = merged!;
      } else {
        out.add(inc);
      }
    }
    return List<GroceryItem>.unmodifiable(out);
  }

  static Amount _add(Amount a, Amount b) {
    final double min = a.min + b.min;
    final double? max = a.isRange || b.isRange ? (a.max ?? a.min) + (b.max ?? b.min) : null;
    return Amount(min, max);
  }

  static GroceryItem? _combine(GroceryItem a, GroceryItem b) {
    // Kotlin `(a + b).distinct()`: first occurrences, in order (a LinkedHashSet, as Dart's set literal is).
    final List<String> from = List<String>.unmodifiable(<String>{...a.fromRecipes, ...b.fromRecipes});
    final String? note = a.pantryNote ?? b.pantryNote;
    final GroceryItem base = a.copyWith(
      fromRecipes: from,
      pantryNote: note,
      manual: a.manual || b.manual,
      sources: List<String>.unmodifiable(<String>{...a.sources, ...b.sources}),
    );
    final Amount? aa = a.amount;
    final Amount? ba = b.amount;
    if (aa == null && ba == null) return base;
    // One side has no amount ("Salt"): the amount-bearing side's quantity wins.
    if (aa == null) return base.copyWith(amount: ba, unit: b.unit, unitText: b.unitText);
    if (ba == null) return base;
    final MeasureUnit? au = a.unit;
    final MeasureUnit? bu = b.unit;
    if (au != null && bu != null) {
      if (au.kind != bu.kind) return null;
      // Todd's change (1.0.20): within one family (tsp/tbsp/cup, oz/lb, g/kg, ml/l) the sum is shown in the unit that
      // reads cleanest (3 tsp -> 1 tbsp, 4 tbsp -> ¼ cup, 16 oz -> 1 lb). Anything else keeps the Kotlin rule below.
      final (Amount, MeasureUnit)? tidy = _tidySum(aa, au, ba, bu);
      if (tidy != null) return base.copyWith(amount: tidy.$1, unit: tidy.$2, unitText: null);
      if (au == bu) return base.copyWith(amount: _add(aa, ba));
      final MeasureUnit larger = UnitConverter.baseFactor(au) >= UnitConverter.baseFactor(bu) ? au : bu;
      final double fa = UnitConverter.baseFactor(au);
      final double fb = UnitConverter.baseFactor(bu);
      final double fl = UnitConverter.baseFactor(larger);
      final double min = (aa.min * fa + ba.min * fb) / fl;
      final double max = ((aa.max ?? aa.min) * fa + (ba.max ?? ba.min) * fb) / fl;
      return base.copyWith(amount: Amount(min, (max - min).abs() > 1e-9 ? max : null), unit: larger, unitText: null);
    }
    if (au == null && bu == null) {
      final String? at = _freeUnitOf(a.unitText);
      final String? bt = _freeUnitOf(b.unitText);
      if (at != bt) return null;
      return base.copyWith(amount: _add(aa, ba));
    }
    return null;
  }

  /// Todd's change (1.0.20): the unit families a sum may move within, largest unit first.
  static const List<List<MeasureUnit>> _families = <List<MeasureUnit>>[
    <MeasureUnit>[MeasureUnit.cup, MeasureUnit.tbsp, MeasureUnit.tsp],
    <MeasureUnit>[MeasureUnit.lb, MeasureUnit.oz],
    <MeasureUnit>[MeasureUnit.kg, MeasureUnit.g],
    <MeasureUnit>[MeasureUnit.l, MeasureUnit.ml],
  ];

  static const Map<MeasureUnit, double> _exact = <MeasureUnit, double>{
    MeasureUnit.tsp: 1, MeasureUnit.tbsp: 3, MeasureUnit.cup: 48, MeasureUnit.oz: 1, MeasureUnit.lb: 16,
    MeasureUnit.g: 1, MeasureUnit.kg: 1000, MeasureUnit.ml: 1, MeasureUnit.l: 1000,
  };

  /// Todd's change (1.0.20): [a] in [au] plus [b] in [bu], in the largest unit of their family where it comes out
  /// even. Null (the caller keeps the Kotlin rule) when the units are in different families or nothing is even.
  static (Amount, MeasureUnit)? _tidySum(Amount a, MeasureUnit au, Amount b, MeasureUnit bu) {
    final List<MeasureUnit>? family =
        _families.where((List<MeasureUnit> f) => f.contains(au) && f.contains(bu)).firstOrNull;
    if (family == null) return null;
    // Exact sizes in the family's smallest unit (UnitConverter's ml/g factors are rounded: 3 tsp != 1 tbsp there).
    final double fa = _exact[au]!;
    final double fb = _exact[bu]!;
    final double min = a.min * fa + b.min * fb;
    final double? max = a.isRange || b.isRange ? (a.max ?? a.min) * fa + (b.max ?? b.min) * fb : null;
    for (final MeasureUnit u in family) {
      final double f = _exact[u]!;
      final double? lo = _even(u, min / f);
      if (lo == null) continue;
      if (max == null) return (Amount(lo), u);
      final double? hi = _even(u, max / f);
      if (hi != null) return (Amount(lo, (hi - lo).abs() > 1e-9 ? hi : null), u);
    }
    return null;
  }

  /// [v] snapped to an even amount of [u] (¼ or ⅓ cup, ½ tbsp, ⅛ tsp, ¼ lb or oz, 0.1 kg or l, whole g or ml); null
  /// when it is not one, or is too small or large for that unit.
  static double? _even(MeasureUnit u, double v) {
    double? on(int parts) {
      final double n = v * parts;
      return (n - n.roundToDouble()).abs() < 1e-6 ? n.roundToDouble() / parts : null;
    }

    switch (u) {
      case MeasureUnit.cup:
        if (v < 0.25 - 1e-9) return null;
        return on(4) ?? on(3) ?? (v >= 1 ? on(8) : null);
      case MeasureUnit.tbsp:
        return v < 1 - 1e-9 ? null : on(2);
      case MeasureUnit.tsp:
        return v > 12 + 1e-9 ? null : on(8);
      case MeasureUnit.lb:
        return v < 1 - 1e-9 ? null : on(4);
      case MeasureUnit.oz:
        return on(4);
      case MeasureUnit.kg:
      case MeasureUnit.l:
        return v < 1 - 1e-9 ? null : on(10);
      case MeasureUnit.g:
      case MeasureUnit.ml:
        return on(1);
      default:
        return null;
    }
  }

  /// Kotlin `unitText?.takeIf { it.isNotBlank() }?.let { FreeUnits.singular(it) }`.
  static String? _freeUnitOf(String? unitText) =>
      unitText != null && unitText.kotlinIsNotBlank ? FreeUnits.singular(unitText) : null;

  /// Splits into (toBuy, skipped): skipped are items the pantry has at FULL, HALF or LOW. OUT items stay, with
  /// pantryNote "From your pantry: out".
  static (List<GroceryItem>, List<GroceryItem>) skipPantry(List<GroceryItem> items, List<PantryItem> pantry) {
    final List<GroceryItem> toBuy = <GroceryItem>[];
    final List<GroceryItem> skipped = <GroceryItem>[];
    final PantryIndex index = PantryIndex(pantry);
    for (final GroceryItem item in items) {
      if (item.manual) {
        toBuy.add(item);
        continue;
      }
      final List<PantryItem> matches = index.matching(item.name);
      if (matches.any((PantryItem it) => it.level != PantryLevel.out)) {
        skipped.add(item);
      } else if (matches.isNotEmpty) {
        toBuy.add(item.copyWith(pantryNote: 'From your pantry: out'));
      } else {
        toBuy.add(item);
      }
    }
    return (List<GroceryItem>.unmodifiable(toBuy), List<GroceryItem>.unmodifiable(skipped));
  }

  /// "Roma tomatoes, 4½ lb" / "Lemons, 3" / "Salt".
  static String display(GroceryItem item, [UnitSystem system = UnitSystem.us]) {
    final String amountText = IngredientFormatter.display(
      Ingredient(item.name, amount: item.amount, unit: item.unit, unitText: item.unitText, name: item.name),
      1.0,
      system,
    ).amountText;
    return amountText.kotlinIsBlank ? item.name : '${item.name}, $amountText';
  }

  /// Plain text for SMS: aisle headings, unchecked items only.
  static String shareText(List<GroceryItem> items, [UnitSystem system = UnitSystem.us]) {
    final List<GroceryItem> open = items.where((GroceryItem it) => !it.checked).toList();
    final List<String> blocks = <String>[];
    for (final AisleCategory cat in AisleCategory.values) {
      final List<GroceryItem> inAisle = open.where((GroceryItem it) => it.category == cat).toList();
      if (inAisle.isEmpty) continue;
      blocks.add(<String>[
        cat.label.kotlinUppercase(),
        for (final GroceryItem it in inAisle) '- ${display(it, system)}',
      ].join('\n'));
    }
    return blocks.isEmpty ? 'Grocery list' : 'Grocery list\n\n${blocks.join('\n\n')}';
  }
}
