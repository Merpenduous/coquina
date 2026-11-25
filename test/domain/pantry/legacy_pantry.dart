// Port of domain/src/test/.../pantry/LegacyPantry.kt (a test helper, not a test).
//
// Word-for-word copy of the 0.2.10 matcher (the one behind the ANR), kept only so PantryDifferentialTest can prove the
// fast one gives the same answers. Change nothing here; a deliberate matching change updates this copy too.
//
// It is written independently of lib/domain where Dart allows: the Regex objects are built per call as in Kotlin,
// keyOf removes brackets with Kotlin's `\([^)]*\)` regex (lib uses IngredientParser.takeInnerParens), and andRx/orRx
// use `caseSensitive: false` (lib spells [aA][nN][dD]); none of a, n, d, o, r has a non-ASCII case fold on the JVM or
// in Dart's non-unicode mode, so both spellings are Kotlin's IGNORE_CASE exactly.
import 'package:coquina/domain/contracts.dart' show PantryMark;
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';

const String _ws = JavaRegex.whitespace;
const String _wb = JavaRegex.wordBoundary;

abstract final class LegacyMerger {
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

  /// Off by default, as in Kotlin (the 0.2.10 code worked every key out again). PantryDifferentialTest switches it on:
  /// keyOf is a pure function, so remembering its answers changes no answer, only the time the oracle takes.
  static Map<String, String>? memo;

  /// Normalised merge key: "Large Eggs" -> "egg", "ripe Roma tomatoes" -> "roma tomato".
  static String keyOf(String name) {
    final Map<String, String>? m = memo;
    return m == null ? _keyOf(name) : m.putIfAbsent(name, () => _keyOf(name));
  }

  static String _keyOf(String name) {
    String s = name.kotlinLowercase().replaceAll(RegExp(r'\([^)]*\)'), ' ');
    s = s.substringBefore(',');
    s = s.replaceAll(RegExp('${_wb}to taste$_wb|${_wb}as needed$_wb|${_wb}for serving$_wb', unicode: true), ' ');
    s = s.replaceAll(RegExp('[^a-z0-9à-ÿ\\-${JavaRegex.whitespaceChars}]'), ' ');
    final List<String> words = s
        .kotlinSplit(RegExp('$_ws+'))
        .map((String it) => it.trimChars('-'))
        .where((String it) => it.isNotEmpty && !_descriptors.contains(it))
        .map(singular)
        .toList();
    final String key = words.join(' ');
    return key.isEmpty ? name.kotlinLowercase().kotlinTrim() : key;
  }

  /// Splits into (toBuy, skipped): skipped are items the pantry has at FULL or LOW. OUT items stay, with pantryNote
  /// "From your pantry: out".
  static (List<GroceryItem>, List<GroceryItem>) skipPantry(List<GroceryItem> items, List<PantryItem> pantry) {
    final List<GroceryItem> toBuy = <GroceryItem>[];
    final List<GroceryItem> skipped = <GroceryItem>[];
    for (final GroceryItem item in items) {
      if (item.manual) {
        toBuy.add(item);
        continue;
      }
      final List<PantryItem> matches =
          pantry.where((PantryItem it) => LegacyPantryLogic.matches(it.name, item.name)).toList();
      if (matches.any((PantryItem it) => it.level != PantryLevel.out)) {
        skipped.add(item);
      } else if (matches.isNotEmpty) {
        toBuy.add(item.copyWith(pantryNote: 'From your pantry: out'));
      } else {
        toBuy.add(item);
      }
    }
    return (toBuy, skipped);
  }
}

abstract final class LegacyPantryLogic {
  static const Set<String> _chiles = <String>{'jalapeno', 'jalapeño', 'poblano', 'serrano', 'habanero', 'cayenne'};

  static const Set<String> alwaysAssumed = <String>{
    'water', 'ice', 'ice water', 'hot water', 'warm water', 'cold water',
  };

  static final List<List<String>> _compounds = <String>[
    'peanut butter', 'almond butter', 'apple butter', 'buttermilk', 'butternut squash', 'cream cheese',
    'sour cream', 'ice cream', 'cream of tartar', 'coconut cream', 'coconut milk', 'almond milk',
    'oat milk', 'evaporated milk', 'condensed milk', 'garlic powder', 'onion powder', 'chili powder',
    'baking powder', 'baking soda', 'brown sugar', 'powdered sugar', 'bell pepper', 'red pepper flake',
    'chicken stock', 'chicken broth', 'beef stock', 'beef broth', 'vegetable stock', 'vegetable broth',
    'egg noodle', 'rice vinegar', 'tomato paste', 'tomato sauce', 'garlic salt', 'celery salt',
    'lemon pepper', 'cocoa butter',
    'banana pepper', 'chili pepper',
    'chile pepper', 'sweet pepper', 'green pepper', 'red pepper', 'yellow pepper', 'orange pepper',
    'onion salt', 'seasoned salt', 'truffle salt', 'smoked salt', 'pepper jack',
  ].map(_keyTokens).toList();

  static List<List<String>> get compoundTokens => _compounds;

  static List<String> _tokens(String text) =>
      text.kotlinLowercase().kotlinSplit(RegExp('[^a-z0-9à-ÿ]+')).where((String it) => it.isNotEmpty).toList();

  /// See [LegacyMerger.memo] (a pure function too; the lists are never changed after they are made).
  static Map<String, List<String>>? memo;

  static List<String> _keyTokens(String name) {
    final Map<String, List<String>>? m = memo;
    return m == null ? _workOutKeyTokens(name) : m.putIfAbsent(name, () => _workOutKeyTokens(name));
  }

  static List<String> _workOutKeyTokens(String name) => dropChilePepper(_tokens(LegacyMerger.keyOf(name)));

  static List<String> dropChilePepper(List<String> words) {
    final List<String> out = <String>[];
    words.asMap().forEach((int i, String w) {
      if (!(w == 'pepper' && i > 0 && _chiles.contains(words[i - 1]))) out.add(w);
    });
    return out;
  }

  /// `needle.isNotEmpty() && Collections.indexOfSubList(haystack, needle) >= 0` (the JDK's brute-force scan).
  static bool _contains(List<String> haystack, List<String> needle) {
    if (needle.isEmpty) return false;
    final int max = haystack.length - needle.length;
    nextCand:
    for (int candidate = 0; candidate <= max; candidate++) {
      for (int i = 0, j = candidate; i < needle.length; i++, j++) {
        if (needle[i] != haystack[j]) continue nextCand;
      }
      return true;
    }
    return false;
  }

  static bool matches(String pantryName, String ingredientName) {
    final List<String> a = _keyTokens(pantryName);
    final List<String> b = _keyTokens(ingredientName);
    if (a.isEmpty || b.isEmpty) return false;
    if (a.length == b.length && _contains(a, b)) return true; // Kotlin `a == b` (same length + sublist = equal)
    final (List<String> shorter, List<String> longer) = a.length <= b.length ? (a, b) : (b, a);
    if (!_contains(longer, shorter)) return false;
    for (final List<String> c in _compounds) {
      if (_contains(longer, c) && !_contains(shorter, c)) return false;
    }
    return true;
  }

  static bool isAssumed(String name) {
    final String lower = name.kotlinTrim().kotlinLowercase();
    return alwaysAssumed.contains(lower) || alwaysAssumed.contains(LegacyMerger.keyOf(name));
  }

  static PantryItem? _bestMatch(String name, List<PantryItem> pantry) =>
      minByOrNull(pantry.where((PantryItem it) => matches(it.name, name)), (PantryItem it) => it.level.index);

  static PantryMark mark(Ingredient ingredient, List<PantryItem> pantry) {
    final String name = ingredient.name;
    if (name.kotlinIsBlank) return PantryMark.unknown;
    if (isAssumed(name)) return PantryMark.haveIt;
    return switch (_bestMatch(name, pantry)?.level) {
      PantryLevel.full || PantryLevel.half => PantryMark.haveIt,
      PantryLevel.low => PantryMark.low,
      PantryLevel.out || null => PantryMark.need,
    };
  }

  /// Recipes whose every ingredient (bar allowMissing) is in the pantry at FULL/HALF/LOW or always assumed.
  static List<Recipe> canMake(List<Recipe> recipes, List<PantryItem> pantry, [int allowMissing = 0]) =>
      recipes.where((Recipe recipe) {
        final List<Ingredient> real = recipe.ingredients.where((Ingredient it) => it.name.kotlinIsNotBlank).toList();
        return real.isNotEmpty &&
            real.where((Ingredient it) => mark(it, pantry) == PantryMark.need).length <= allowMissing;
      }).toList();
}

abstract final class LegacyPantryMatcher {
  static const Map<String, String> _aliases = <String, String>{
    'crushed red pepper': 'red pepper flake',
    'crushed red pepper flake': 'red pepper flake',
    'chile flake': 'chili flake',
    'chilli flake': 'chili flake',
    'pepper flake': 'red pepper flake',
    'peppercorn': 'black pepper',
    'black peppercorn': 'black pepper',
    'ground pepper': 'black pepper',
    'extra virgin olive oil': 'olive oil',
    'evoo': 'olive oil',
    'cilantro leaf': 'cilantro',
    'coriander leaf': 'cilantro',
    'vanilla extract': 'vanilla',
    'pure vanilla extract': 'vanilla',
  };

  static const Set<String> _garlicForms = <String>{'clove', 'head', 'bulb'};

  static List<String> tokens(String name) {
    final String unbracketed = name.replaceAll('(', ' ').replaceAll(')', ' ');
    List<String> words = LegacyPantryLogic.dropChilePepper(
        LegacyMerger.keyOf(unbracketed).split(' ').where((String it) => it.isNotEmpty).toList());
    if (words.contains('garlic')) words = words.where((String it) => !_garlicForms.contains(it)).toList();
    final String joined = words.join(' ');
    return (_aliases[joined] ?? joined).split(' ').where((String it) => it.isNotEmpty).toList();
  }

  static final List<Set<String>> _compounds =
      LegacyPantryLogic.compoundTokens.map((List<String> it) => it.toSet()).toList();

  static bool _setEquals(Set<String> a, Set<String> b) => a.length == b.length && a.every(b.contains);

  static int? score(String pantryName, String ingredientName) {
    final Set<String> p = tokens(pantryName).toSet();
    final Set<String> i = tokens(ingredientName).toSet();
    if (p.isEmpty || i.isEmpty) return null;
    if (_setEquals(p, i)) return 100;
    final bool pantryGeneral = i.containsAll(p);
    final bool pantrySpecific = p.containsAll(i);
    if (!pantryGeneral && !pantrySpecific) return null;
    final (Set<String> shorter, Set<String> longer) = pantryGeneral ? (p, i) : (i, p);
    if (_compounds.any((Set<String> it) => longer.containsAll(it) && !shorter.containsAll(it))) return null;
    return pantryGeneral ? 50 + p.length : 20 - (p.length - i.length);
  }

  static PantryItem? bestFor(String ingredientName, List<PantryItem> pantry) {
    final List<(PantryItem, int)> scored = <(PantryItem, int)>[];
    for (final PantryItem item in pantry) {
      final int? s = score(item.name, ingredientName);
      if (s != null) scored.add((item, s));
    }
    return maxByOrNull(scored, ((PantryItem, int) it) => it.$2)?.$1;
  }

  static List<PantryItem> itemsFor(String ingredientName, List<PantryItem> pantry) {
    final String name = ingredientName.substringBefore(',');
    final List<PantryItem> found = <PantryItem>[];
    for (final String part in name.kotlinSplit(RegExp('$_ws+and$_ws+|$_ws*&$_ws*|$_ws*\\+$_ws*', caseSensitive: false))) {
      PantryItem? first;
      for (final String alternative in part.kotlinSplit(RegExp('$_ws+or$_ws+', caseSensitive: false))) {
        first = bestFor(alternative, pantry);
        if (first != null) break;
      }
      if (first != null) found.add(first);
    }
    return distinctBy(found, (PantryItem it) => it.id);
  }
}
