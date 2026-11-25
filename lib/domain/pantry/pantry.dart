// Port of domain/pantry/Pantry.kt: PantryLogic, SpiceStarter, StarterVariant and RackSection.
//
// Names: the nested Kotlin class `PantryLogic.Name` is `PantryLogicName`. Kotlin has two `matches` (by text and by
// Name); Dart has no overloading, so the Name one is `matchNames`, and the internal `canMake(recipes, index, ...)` is
// `canMakeIndexed`. Kotlin `const val STARTER_ID_PREFIX` is `starterIdPrefix`.
//
// Kotlin default arguments are named here (`canMake(recipes, pantry, allowMissing: 1)`, `drawDown(.., factor: 2.0)`).
// The app's own call `canMake(recipes, pantry) { ensureActive() }` becomes `canMake(recipes, pantry, keepGoing: ...)`.
//
// pantry, pantry_index, pantry_draw and grocery import each other, as in Kotlin (Dart allows the cycle; every static
// here is lazy, so the Kotlin note about declaring `chiles` first does not apply).
//
// Regex notes: `[^a-z0-9à-ÿ]+` runs on lower-cased text and needs no flag. SpiceStarter's `[^\p{L}\p{N}]+` needs
// `unicode: true`; Dart's Unicode tables are newer than JDK 21's 15.0, so a letter or digit assigned after 15.0 is
// kept here and replaced by '-' there.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../bounded_cache.dart';
import '../contracts.dart' show PantryMark;
import '../grocery/grocery.dart' show AisleCategorizer, GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import 'pantry_draw.dart' show PantryDraw;
import 'pantry_index.dart' show PantryIndex;

/// A name as the matcher sees it: its words, and which of the compound foods (by index) they hold. Kotlin
/// `internal class PantryLogic.Name` (no data class: compared by identity).
final class PantryLogicName {
  PantryLogicName(this.words, this.compounds);

  final List<String> words;
  final Set<int> compounds;
}

abstract final class PantryLogic {
  /// Chiles whose name alone means the same food as "`<name>` pepper" (and never the black-pepper spice).
  static const Set<String> _chiles = <String>{'jalapeno', 'jalapeño', 'poblano', 'serrano', 'habanero', 'cayenne'};

  /// Water and the like are always "had" and never shown as Need.
  static const Set<String> alwaysAssumed = <String>{
    'water', 'ice', 'ice water', 'hot water', 'warm water', 'cold water',
  };

  /// Compound foods whose last word is another food: "butter" must not match "peanut butter".
  /// When the longer name holds one of these and the shorter does not, they are different things.
  static final List<List<String>> _compounds = List<List<String>>.unmodifiable(<String>[
    'peanut butter', 'almond butter', 'apple butter', 'buttermilk', 'butternut squash', 'cream cheese',
    'sour cream', 'ice cream', 'cream of tartar', 'coconut cream', 'coconut milk', 'almond milk',
    'oat milk', 'evaporated milk', 'condensed milk', 'garlic powder', 'onion powder', 'chili powder',
    'baking powder', 'baking soda', 'brown sugar', 'powdered sugar', 'bell pepper', 'red pepper flake',
    'chicken stock', 'chicken broth', 'beef stock', 'beef broth', 'vegetable stock', 'vegetable broth',
    'egg noodle', 'rice vinegar', 'tomato paste', 'tomato sauce', 'garlic salt', 'celery salt',
    'lemon pepper', 'cocoa butter',
    // 0.2.4: fresh peppers are not the black-pepper spice, seasoning salts are not salt.
    // (Jalapeño, poblano, serrano, habanero and cayenne peppers are handled by [dropChilePepper] instead, so that
    // "jalapeño pepper" still matches a pantry "Jalapeños" as it did in 0.2.3.)
    'banana pepper', 'chili pepper',
    'chile pepper', 'sweet pepper', 'green pepper', 'red pepper', 'yellow pepper', 'orange pepper',
    'onion salt', 'seasoned salt', 'truffle salt', 'smoked salt', 'pepper jack',
  ].map((String it) => List<String>.unmodifiable(_keyTokens(it))));

  /// The compound foods above as merge-key tokens (shared with PantryMatcher). Kotlin `internal`.
  static List<List<String>> get compoundTokens => _compounds;

  static final Map<String, List<int>> _compoundsByFirstWord = () {
    final Map<String, List<int>> out = <String, List<int>>{};
    for (int i = 0; i < _compounds.length; i++) {
      if (_compounds[i].isNotEmpty) (out[_compounds[i].first] ??= <int>[]).add(i);
    }
    return out;
  }();

  /// Each distinct name is read once (bounded); tests read its compute count. Kotlin `internal`.
  @visibleForTesting
  static final BoundedCache<PantryLogicName> names = BoundedCache<PantryLogicName>(8192);

  /// Kotlin `internal` (PantryIndex uses it).
  static PantryLogicName nameOf(String name) => names.get(name, (String it) {
        final List<String> words = _keyTokens(it);
        final List<int> held = <int>[
          for (final String w in words.toSet()) ...?_compoundsByFirstWord[w],
        ].where((int c) => _contains(words, _compounds[c])).toList();
        return PantryLogicName(
          List<String>.unmodifiable(words),
          held.isEmpty ? const <int>{} : Set<int>.unmodifiable(held.toSet()),
        );
      });

  static List<String> _tokens(String text) =>
      text.kotlinLowercase().kotlinSplit(_notWord).where((String it) => it.isNotEmpty).toList();

  static final RegExp _notWord = RegExp('[^a-z0-9à-ÿ]+');

  static List<String> _keyTokens(String name) => dropChilePepper(_tokens(GroceryMerger.keyOf(name)));

  /// "jalapeño pepper" -> "jalapeño", "cayenne pepper" -> "cayenne": the same food as the short name, and (with the
  /// "pepper" gone) no longer a match for the black-pepper "Pepper". Shared with PantryMatcher. Kotlin `internal`.
  static List<String> dropChilePepper(List<String> words) => <String>[
        for (int i = 0; i < words.length; i++)
          if (!(words[i] == 'pepper' && i > 0 && _chiles.contains(words[i - 1]))) words[i],
      ];

  /// Kotlin `needle.isNotEmpty() && Collections.indexOfSubList(haystack, needle) >= 0`.
  static bool _contains(List<String> haystack, List<String> needle) {
    final int n = needle.length;
    if (n == 0) return false;
    outer:
    for (int i = 0; i + n <= haystack.length; i++) {
      for (int j = 0; j < n; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return true;
    }
    return false;
  }

  static const ListEquality<String> _wordsEq = ListEquality<String>();

  static bool matches(String pantryName, String ingredientName) => matchNames(nameOf(pantryName), nameOf(ingredientName));

  /// Kotlin `internal fun matches(pantry: Name, ingredient: Name)`.
  static bool matchNames(PantryLogicName pantry, PantryLogicName ingredient) {
    final List<String> a = pantry.words;
    final List<String> b = ingredient.words;
    if (a.isEmpty || b.isEmpty) return false;
    if (_wordsEq.equals(a, b)) return true;
    final (PantryLogicName shorter, PantryLogicName longer) =
        a.length <= b.length ? (pantry, ingredient) : (ingredient, pantry);
    if (!_contains(longer.words, shorter.words)) return false;
    return shorter.compounds.containsAll(longer.compounds);
  }

  /// Kotlin `internal` (PantryIndex and PantryDraw use it).
  static bool isAssumed(String name) {
    final String lower = name.kotlinTrim().kotlinLowercase();
    return alwaysAssumed.contains(lower) || alwaysAssumed.contains(GroceryMerger.keyOf(name));
  }

  /// One ingredient. For several against the same pantry, build one [PantryIndex] and ask that.
  static PantryMark mark(Ingredient ingredient, List<PantryItem> pantry) => PantryIndex(pantry).mark(ingredient.name);

  static void _keepGoing() {}

  /// Recipes whose every ingredient (bar [allowMissing]) is in the pantry at FULL/HALF/LOW or always assumed.
  /// Still real work for a big box: call it off the UI isolate. [keepGoing] runs once per recipe and may throw to
  /// cancel.
  static List<Recipe> canMake(
    List<Recipe> recipes,
    List<PantryItem> pantry, {
    int allowMissing = 0,
    void Function() keepGoing = _keepGoing,
  }) =>
      canMakeIndexed(recipes, PantryIndex(pantry), allowMissing, keepGoing);

  /// Kotlin `internal fun canMake(recipes, index: PantryIndex, allowMissing, keepGoing)`.
  @visibleForTesting
  static List<Recipe> canMakeIndexed(
    List<Recipe> recipes,
    PantryIndex index,
    int allowMissing,
    void Function() keepGoing,
  ) {
    final List<Recipe> out = <Recipe>[];
    for (final Recipe recipe in recipes) {
      keepGoing();
      int real = 0;
      int missing = 0;
      for (final Ingredient ing in recipe.ingredients) {
        if (ing.name.kotlinIsBlank) continue;
        real++;
        if (index.mark(ing.name) == PantryMark.need && ++missing > allowMissing) break;
      }
      if (real > 0 && missing <= allowMissing) out.add(recipe);
    }
    return List<Recipe>.unmodifiable(out);
  }

  /// Items used often since restock (usesSinceRestock >= 3) whose gauge still shows 2 or 3 bars: the gauge says
  /// plenty but the cook log says otherwise. LOW (1 red bar) and OUT already say so on the gauge. Since 0.2.4 the
  /// gauge of herbs, spices, blends, basics and oils drains by itself as you cook (PantryDraw), so those are left
  /// to the gauge; this nudge is for the manual-gauge items (fridge, baking, pantry staples...).
  static List<PantryItem> probablyLow(List<PantryItem> pantry) => List<PantryItem>.unmodifiable(pantry.where(
      (PantryItem it) => it.usesSinceRestock >= 3 && it.level.bars >= 2 && !PantryDraw.drains(it)));

  /// After "I made this" (0.2.4): see PantryDraw.draw. Replaces 0.2.3's count-based drop (2 uses -> 2 bars,
  /// 4 -> 1, 6 -> out). Returns the changed items only.
  static List<PantryItem> drawDown(Recipe recipe, List<PantryItem> pantry, int now, {double factor = 1.0}) =>
      List<PantryItem>.unmodifiable(PantryDraw.draw(recipe, pantry, now, factor: factor).map((it) => it.after));
}

abstract final class SpiceStarter {
  static List<String> get herbs => _herbs;

  static List<String> get spices => _spices;

  static List<String> get basics => _basics;

  /// Step 2 of the first run.
  static List<String> get staples => _staples;

  /// Step 3 of the first run.
  static List<String> get fridge => _fridge;

  /// Ticked by default on first run.
  static Set<String> get preselected => _preselected;

  /// Common blends, shown like herbs/spices on step 1.
  static List<String> get blends => _blends;

  /// Step 1 of the starter: herbs, spices, basics and blends. Each has the common pills plus a collapsed
  /// "More options" list of less-common items and variant rows (Paprika -> sweet / smoked / hot).
  static List<RackSection> get rackSections => _rack;

  /// Variant row for [base] ("Paprika", "Pepper", "Chili"), case-insensitive; empty when there is none.
  static List<String> variantsOf(String base) =>
      _rack
          .expand((RackSection it) => it.variants)
          .firstWhereOrNull((StarterVariant it) => it.base.equalsIgnoreCase(base.kotlinTrim()))
          ?.options ??
      const <String>[];

  /// Every name the starter can offer, common and extra, on all three steps.
  static List<String> get allNames => List<String>.unmodifiable(<String>{
        for (final RackSection s in _rack) ...s.allNames,
        ..._staples,
        ..._fridge,
      });

  static const List<String> _herbs = <String>['Basil', 'Oregano', 'Thyme', 'Rosemary', 'Dill', 'Bay leaves', 'Parsley', 'Sage'];
  static const List<String> _spices = <String>[
    'Cinnamon', 'Cumin', 'Paprika', 'Smoked paprika', 'Chili powder', 'Nutmeg', 'Garlic powder', 'Ginger',
    'Turmeric', 'Red pepper flakes', 'Cloves',
  ];
  static const List<String> _basics = <String>['Kosher salt', 'Black pepper', 'Vanilla'];
  static const List<String> _blends = <String>['Italian seasoning', 'Curry powder', 'Garam masala', 'Chinese five-spice'];

  static const List<String> _moreHerbs = <String>[
    'Tarragon', 'Chervil', 'Marjoram', 'Lovage', 'Savory', 'Lemongrass', 'Curry leaves', 'Fenugreek leaves',
    'Mint', 'Chives', 'Cilantro', 'Makrut lime leaves',
  ];
  static const List<String> _moreSpices = <String>[
    'Sumac', "Za'atar", 'Star anise', 'Green cardamom', 'Black cardamom', 'Juniper berries', 'Asafoetida', 'Ajwain',
    'Nigella seeds', 'Mace', 'Fenugreek seed', 'Annatto', 'Long pepper', 'Allspice', 'Coriander seed',
    'Fennel seed', 'Mustard seed', 'Caraway seed', 'Celery seed', 'Saffron',
  ];
  static const List<String> _moreBasics = <String>['Sea salt', 'Flaky salt', 'Sichuan peppercorns', 'Vanilla beans', 'Almond extract'];
  static const List<String> _moreBlends = <String>[
    'Ras el hanout', 'Baharat', 'Berbere', 'Herbes de Provence', 'Furikake', 'Shichimi togarashi',
    'Pumpkin pie spice', 'Cajun seasoning', 'Jerk seasoning', 'Dukkah', 'Everything bagel seasoning',
  ];
  static const StarterVariant _paprika = StarterVariant('Paprika', <String>['Sweet paprika', 'Smoked paprika', 'Hot paprika']);
  static const StarterVariant _pepper = StarterVariant('Pepper', <String>['Black pepper', 'White pepper', 'Pink peppercorns']);
  static const StarterVariant _chili =
      StarterVariant('Chili', <String>['Chili flakes', 'Chili powder', 'Chipotle powder', 'Ancho chili powder']);

  static const List<RackSection> _rack = <RackSection>[
    RackSection('herbs', 'Herbs', PantryCategory.herbs, _herbs, _moreHerbs),
    RackSection('spices', 'Spices', PantryCategory.spices, _spices, _moreSpices, variants: <StarterVariant>[_paprika, _chili]),
    RackSection('basics', 'Basics', PantryCategory.basics, _basics, _moreBasics, variants: <StarterVariant>[_pepper]),
    // Blends file under Spices in the pantry: PantryCategory is stored by name and an older build would not
    // know a new BLENDS value.
    RackSection('blends', 'Blends', PantryCategory.spices, _blends, _moreBlends),
  ];
  static const List<String> _staples = <String>[
    'All-purpose flour', 'Sugar', 'Brown sugar', 'Baking soda', 'Baking powder', 'Rolled oats', 'Olive oil',
    'Vegetable oil', 'Rice', 'Pasta', 'Honey', 'Soy sauce', 'Vinegar', 'Chicken stock',
  ];
  static const List<String> _fridge = <String>[
    'Eggs', 'Butter', 'Milk', 'Heavy cream', 'Cheddar', 'Parmesan', 'Lemons', 'Onions', 'Garlic', 'Yogurt',
  ];

  /// Kotlin `linkedSetOf`: a Dart set literal keeps insertion order too.
  static const Set<String> _preselected = <String>{
    'Basil', 'Oregano', 'Rosemary', 'Bay leaves', 'Cinnamon', 'Cumin', 'Paprika', 'Chili powder',
    'Garlic powder', 'Red pepper flakes', 'Kosher salt', 'Black pepper',
    'All-purpose flour', 'Sugar', 'Olive oil', 'Eggs', 'Butter', 'Onions', 'Garlic',
  };
  static const Set<String> _bakingStaples = <String>{
    'all-purpose flour', 'sugar', 'brown sugar', 'baking soda', 'baking powder', 'rolled oats',
  };
  static const Set<String> _produceFridge = <String>{'onions', 'garlic', 'lemons'};

  static bool _inList(List<String> list, String lower) => list.any((String it) => it.kotlinLowercase() == lower);

  static PantryCategory categoryOf(String name) {
    final String lower = name.kotlinTrim().kotlinLowercase();
    final RackSection? rack = _rack.firstWhereOrNull((RackSection it) => _inList(it.common, lower)) ??
        _rack.firstWhereOrNull((RackSection it) => _inList(it.extras, lower));
    if (rack != null) return rack.category;
    if (_inList(_staples, lower)) return _bakingStaples.contains(lower) ? PantryCategory.baking : PantryCategory.pantry;
    if (_inList(_fridge, lower)) return _produceFridge.contains(lower) ? PantryCategory.produce : PantryCategory.fridge;
    return switch (AisleCategorizer.categorize(name)) {
      AisleCategory.produce => PantryCategory.produce,
      AisleCategory.dairyEggs || AisleCategory.meatSeafood => PantryCategory.fridge,
      AisleCategory.baking => PantryCategory.baking,
      AisleCategory.spices => PantryCategory.spices,
      AisleCategory.frozen => PantryCategory.freezer,
      AisleCategory.cannedJarred ||
      AisleCategory.pastaGrains ||
      AisleCategory.condiments ||
      AisleCategory.snacks ||
      AisleCategory.beverages ||
      AisleCategory.bakery =>
        PantryCategory.pantry,
      AisleCategory.other => PantryCategory.other,
    };
  }

  /// Starter items get a deterministic id, `starter-` + the normalised name ("Black pepper" -> starter-black-pepper),
  /// so two phones (or a reinstall) picking the same starter write the same synced document instead of duplicates.
  static String starterId(String name) =>
      starterIdPrefix + name.kotlinTrim().kotlinLowercase().replaceAll(_notIdChar, '-').trimChars('-');

  static final RegExp _notIdChar = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static const String starterIdPrefix = 'starter-';

  /// Kotlin takes a `Collection<String>`.
  static List<PantryItem> toPantryItems(Iterable<String> names, int now) => List<PantryItem>.unmodifiable(
        distinctBy<String, String>(names.map((String it) => it.kotlinTrim()).where((String it) => it.isNotEmpty), starterId).map(
          (String name) => PantryItem(
            starterId(name),
            name,
            category: categoryOf(name),
            level: PantryLevel.full,
            updatedAt: now,
          ),
        ),
      );
}

const ListEquality<String> _stringsEq = ListEquality<String>();

/// A variant row inside a "More options" list: [base] ("Paprika") and its kinds ("Sweet paprika", ...).
@immutable
final class StarterVariant {
  const StarterVariant(this.base, this.options);

  final String base;
  final List<String> options;

  StarterVariant copyWith({String? base, List<String>? options}) =>
      StarterVariant(base ?? this.base, options ?? this.options);

  @override
  bool operator ==(Object other) => other is StarterVariant && other.base == base && _stringsEq.equals(other.options, options);

  @override
  int get hashCode => Object.hash(base, _stringsEq.hash(options));

  @override
  String toString() => 'StarterVariant(base=$base, options=${kotlinToString(options)})';
}

/// One section of the spice-rack step: the common pills, then the collapsed less-common list and variant rows.
@immutable
final class RackSection {
  const RackSection(this.key, this.title, this.category, this.common, this.more, {this.variants = const <StarterVariant>[]});

  /// Stable key ("herbs", "spices", "basics", "blends").
  final String key;
  final String title;

  /// Where these items file in the pantry.
  final PantryCategory category;
  final List<String> common;
  final List<String> more;
  final List<StarterVariant> variants;

  /// Names that only appear once "More options" is open (variant kinds already among [common] excluded).
  List<String> get extras => List<String>.unmodifiable(<String>{
        ...more,
        for (final StarterVariant v in variants) ...v.options,
      }.where((String e) => !common.any((String it) => it.equalsIgnoreCase(e))));

  List<String> get allNames => List<String>.unmodifiable(<String>{...common, ...extras});

  RackSection copyWith({
    String? key,
    String? title,
    PantryCategory? category,
    List<String>? common,
    List<String>? more,
    List<StarterVariant>? variants,
  }) =>
      RackSection(
        key ?? this.key,
        title ?? this.title,
        category ?? this.category,
        common ?? this.common,
        more ?? this.more,
        variants: variants ?? this.variants,
      );

  static const ListEquality<StarterVariant> _variantsEq = ListEquality<StarterVariant>();

  @override
  bool operator ==(Object other) =>
      other is RackSection &&
      other.key == key &&
      other.title == title &&
      other.category == category &&
      _stringsEq.equals(other.common, common) &&
      _stringsEq.equals(other.more, more) &&
      _variantsEq.equals(other.variants, variants);

  @override
  int get hashCode =>
      Object.hash(key, title, category, _stringsEq.hash(common), _stringsEq.hash(more), _variantsEq.hash(variants));

  @override
  String toString() => 'RackSection(key=$key, title=$title, category=$category, common=${kotlinToString(common)}, '
      'more=${kotlinToString(more)}, variants=${kotlinToString(variants)})';
}
