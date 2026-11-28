// Port of domain/pantry/PantryDraw.kt: PantryDrawRates, PantryUse, PantryMatcher and PantryDraw.
//
// Names: Kotlin `PantryDrawRates.DEFAULT` is `PantryDrawRates.defaultRates` (`default` is a Dart keyword; the model
// package did the same with MealSlot.DEFAULT -> MealSlot.defaultSlot). Kotlin's two `score` functions (by text and by
// token set) are the public `score(String, String)` and a private set version.
//
// Kotlin default arguments are named here: `draw(recipe, pantry, now, factor: 2.0, rates: fast)`,
// `amountFor(item, ing, factor: .., rates: ..)`, `drains(item, rates: ..)`.
//
// Regex notes: andRx/orRx are Kotlin IGNORE_CASE, which on the JVM also adds UNICODE_CASE. No character outside ASCII
// folds to a, n, d, o or r there, so each letter is spelled as an explicit class ([aA][nN][dD]) and matched
// case-sensitively; Java `\s` is [JavaRegex.whitespace]. `[^a-z]+` runs on lower-cased text and needs no flag.
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../bounded_cache.dart';
import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../units/units.dart' show UnitConverter;
import 'pantry.dart' show PantryLogic, SpiceStarter;
import 'pantry_package.dart';

/// Every number behind "the spice rack empties a bit each time you make a recipe" (0.2.4), in one place to tune.
/// All rates are fractions of a full container (1.0 = full jar).
@immutable
final class PantryDrawRates {
  const PantryDrawRates({
    this.spicePerTsp = 0.08,
    this.staplePerTsp = 0.02,
    this.oilPerTsp = 0.01,
    this.minUnknown = 0.04,
    this.stapleMinUnknown = 0.02,
    this.minKnown = 0.01,
    this.capPerMake = 0.34,
    this.pinchTsp = 1.0 / 16,
    this.dashTsp = 1.0 / 8,
    this.dropTsp = 1.0 / 76,
    this.smidgenTsp = 1.0 / 32,
    this.sprigTsp = 0.5,
    this.handfulTsp = 6.0,
    this.bunchTsp = 24.0,
    this.gramsPerTsp = 3.0,
    this.perPiece = 0.04,
    this.drainedCategories = const <PantryCategory>{PantryCategory.herbs, PantryCategory.spices, PantryCategory.basics},
  });

  /// Kotlin `PantryDrawRates.DEFAULT`.
  static const PantryDrawRates defaultRates = PantryDrawRates();

  /// Herbs, spices, blends, vanilla: a ~2 oz jar holds 12-15 tsp, so 0.08/tsp empties it in ~10-15 recipes.
  final double spicePerTsp;

  /// Salt and black/white pepper: bought by the box/large grinder (~50 tsp), so 0.02/tsp. 1 tsp of salt in a recipe
  /// takes 2% of the box; it takes ~25-50 recipes to empty.
  final double staplePerTsp;

  /// Cooking oils (olive, vegetable, ...): a 500 ml bottle is ~100 tsp, so 0.01/tsp; 2 tbsp = 0.06.
  final double oilPerTsp;

  /// Spices: the amount is missing or unreadable ("salt to taste", "a few sprigs of thyme" with no number).
  final double minUnknown;

  /// Salt, pepper, oil with an unknown amount ("salt and pepper to taste").
  final double stapleMinUnknown;

  /// Smallest draw for a KNOWN tiny amount (a pinch of a spice works out at 0.005), so the sheet never says 0.
  final double minKnown;

  /// One make never takes more than this (a third of a jar = at most one bar), however big the amount.
  final double capPerMake;

  /// Free-text units in teaspoons.
  final double pinchTsp;
  final double dashTsp;
  final double dropTsp;
  final double smidgenTsp;
  final double sprigTsp;
  final double handfulTsp;
  final double bunchTsp;

  /// Weight to volume for dry spices: ~2.5-3 g per tsp.
  final double gramsPerTsp;

  /// Whole things counted, no unit ("2 bay leaves", "6 whole cloves", "1 cinnamon stick"): a jar holds ~25.
  final double perPiece;

  /// Pantry categories the gauge drains for. Blends file under SPICES (see SpiceStarter). Fridge, produce, baking,
  /// pantry staples and freezer items keep a manual gauge: a recipe's "2 cups flour" against a bag size we don't know
  /// would guess badly, and their "probably low" nudge (uses since restock) still applies.
  final Set<PantryCategory> drainedCategories;

  PantryDrawRates copyWith({
    double? spicePerTsp,
    double? staplePerTsp,
    double? oilPerTsp,
    double? minUnknown,
    double? stapleMinUnknown,
    double? minKnown,
    double? capPerMake,
    double? pinchTsp,
    double? dashTsp,
    double? dropTsp,
    double? smidgenTsp,
    double? sprigTsp,
    double? handfulTsp,
    double? bunchTsp,
    double? gramsPerTsp,
    double? perPiece,
    Set<PantryCategory>? drainedCategories,
  }) =>
      PantryDrawRates(
        spicePerTsp: spicePerTsp ?? this.spicePerTsp,
        staplePerTsp: staplePerTsp ?? this.staplePerTsp,
        oilPerTsp: oilPerTsp ?? this.oilPerTsp,
        minUnknown: minUnknown ?? this.minUnknown,
        stapleMinUnknown: stapleMinUnknown ?? this.stapleMinUnknown,
        minKnown: minKnown ?? this.minKnown,
        capPerMake: capPerMake ?? this.capPerMake,
        pinchTsp: pinchTsp ?? this.pinchTsp,
        dashTsp: dashTsp ?? this.dashTsp,
        dropTsp: dropTsp ?? this.dropTsp,
        smidgenTsp: smidgenTsp ?? this.smidgenTsp,
        sprigTsp: sprigTsp ?? this.sprigTsp,
        handfulTsp: handfulTsp ?? this.handfulTsp,
        bunchTsp: bunchTsp ?? this.bunchTsp,
        gramsPerTsp: gramsPerTsp ?? this.gramsPerTsp,
        perPiece: perPiece ?? this.perPiece,
        drainedCategories: drainedCategories ?? this.drainedCategories,
      );

  List<double> get _doubles => <double>[
        spicePerTsp, staplePerTsp, oilPerTsp, minUnknown, stapleMinUnknown, minKnown, capPerMake, pinchTsp, dashTsp,
        dropTsp, smidgenTsp, sprigTsp, handfulTsp, bunchTsp, gramsPerTsp, perPiece,
      ];

  static const SetEquality<PantryCategory> _categoriesEq = SetEquality<PantryCategory>();

  @override
  bool operator ==(Object other) {
    if (other is! PantryDrawRates) return false;
    final List<double> a = _doubles;
    final List<double> b = other._doubles;
    for (int i = 0; i < a.length; i++) {
      if (!kotlinDoubleEquals(a[i], b[i])) return false;
    }
    return _categoriesEq.equals(drainedCategories, other.drainedCategories);
  }

  @override
  int get hashCode => Object.hash(Object.hashAll(_doubles), _categoriesEq.hash(drainedCategories));

  @override
  String toString() => 'PantryDrawRates(spicePerTsp=${kotlinToString(spicePerTsp)}, '
      'staplePerTsp=${kotlinToString(staplePerTsp)}, oilPerTsp=${kotlinToString(oilPerTsp)}, '
      'minUnknown=${kotlinToString(minUnknown)}, stapleMinUnknown=${kotlinToString(stapleMinUnknown)}, '
      'minKnown=${kotlinToString(minKnown)}, capPerMake=${kotlinToString(capPerMake)}, '
      'pinchTsp=${kotlinToString(pinchTsp)}, dashTsp=${kotlinToString(dashTsp)}, dropTsp=${kotlinToString(dropTsp)}, '
      'smidgenTsp=${kotlinToString(smidgenTsp)}, sprigTsp=${kotlinToString(sprigTsp)}, '
      'handfulTsp=${kotlinToString(handfulTsp)}, bunchTsp=${kotlinToString(bunchTsp)}, '
      'gramsPerTsp=${kotlinToString(gramsPerTsp)}, perPiece=${kotlinToString(perPiece)}, '
      'drainedCategories=${kotlinToString(drainedCategories)})';
}

/// One pantry item a make touched: [before] exactly as it was (Undo restores it), [after] as saved.
@immutable
final class PantryUse {
  const PantryUse(this.before, this.after);

  final PantryItem before;
  final PantryItem after;

  /// The gauge itself went down (herbs/spices/blends/basics/oils); others only count a use.
  bool get drained => after.fraction < before.fraction;

  bool get nowOut => after.level == PantryLevel.out && before.level != PantryLevel.out;

  PantryUse copyWith({PantryItem? before, PantryItem? after}) => PantryUse(before ?? this.before, after ?? this.after);

  @override
  bool operator ==(Object other) => other is PantryUse && other.before == before && other.after == after;

  @override
  int get hashCode => Object.hash(before, after);

  @override
  String toString() => 'PantryUse(before=$before, after=$after)';
}

/// Ingredient name -> the pantry item it draws from. Order-free and plural-aware, keeping words in brackets so
/// "Paprika (smoked)" and "Smoked paprika" are the same thing and "Paprika (sweet)" is not smoked paprika.
abstract final class PantryMatcher {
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

  /// Words that only say how garlic comes ("2 cloves garlic", "1 head garlic"); never the spice Cloves.
  static const Set<String> _garlicForms = <String>{'clove', 'head', 'bulb'};

  /// Each distinct name is read once (bounded). Kotlin `internal`.
  static final BoundedCache<List<String>> cache = BoundedCache<List<String>>(4096);

  /// Kotlin `internal` (PantryDraw uses it). The list is shared through [cache]: unmodifiable.
  static List<String> tokens(String name) => cache.get(name, _workOutTokens);

  static List<String> _workOutTokens(String name) {
    final String unbracketed = name.replaceAll('(', ' ').replaceAll(')', ' ');
    List<String> words = PantryLogic.dropChilePepper(
        GroceryMerger.keyOf(unbracketed).split(' ').where((String it) => it.isNotEmpty).toList());
    if (words.contains('garlic')) words = words.where((String it) => !_garlicForms.contains(it)).toList();
    final String joined = words.join(' ');
    return List<String>.unmodifiable((_aliases[joined] ?? joined).split(' ').where((String it) => it.isNotEmpty));
  }

  static final List<Set<String>> _compounds =
      List<Set<String>>.unmodifiable(PantryLogic.compoundTokens.map((List<String> it) => it.toSet()));

  /// Higher is a better match, null = no match. Same words = 100; the pantry name is the more general one
  /// ("Paprika" for "smoked paprika") = 50+; the pantry name is more specific ("Kosher salt" for "salt") = 20-.
  /// A compound food in one name but not the other ("bell pepper", "garlic salt") never matches. Kotlin `internal`.
  @visibleForTesting
  static int? score(String pantryName, String ingredientName) =>
      _score(tokens(pantryName).toSet(), tokens(ingredientName).toSet());

  static int? _score(Set<String> p, Set<String> i) {
    if (p.isEmpty || i.isEmpty) return null;
    final bool pantryGeneral = i.containsAll(p);
    final bool pantrySpecific = p.containsAll(i);
    if (pantryGeneral && pantrySpecific) return 100; // Kotlin `p == i`
    if (!pantryGeneral && !pantrySpecific) return null;
    final (Set<String> shorter, Set<String> longer) = pantryGeneral ? (p, i) : (i, p);
    if (_compounds.any((Set<String> it) => longer.containsAll(it) && !shorter.containsAll(it))) return null;
    return pantryGeneral ? 50 + p.length : 20 - (p.length - i.length);
  }

  /// The pantry item [ingredientName] draws from: the closest name, or null.
  static PantryItem? bestFor(String ingredientName, List<PantryItem> pantry) {
    final Set<String> wanted = tokens(ingredientName).toSet();
    final List<(PantryItem, int)> scored = <(PantryItem, int)>[
      for (final PantryItem item in pantry)
        if (_score(tokens(item.name).toSet(), wanted) case final int s) (item, s),
    ];
    return maxByOrNull(scored, ((PantryItem, int) it) => it.$2)?.$1;
  }

  static const String _ws = JavaRegex.whitespace;
  static final RegExp _andRx = RegExp('$_ws+[aA][nN][dD]$_ws+|$_ws*&$_ws*|$_ws*\\+$_ws*');
  static final RegExp _orRx = RegExp('$_ws+[oO][rR]$_ws+');

  /// "salt and pepper" draws from both; "butter or margarine" from the first that is in the pantry.
  /// Returns one item per matched part.
  static List<PantryItem> itemsFor(String ingredientName, List<PantryItem> pantry) {
    final String name = ingredientName.substringBefore(',');
    final List<PantryItem> found = <PantryItem>[];
    for (final String part in name.kotlinSplit(_andRx)) {
      for (final String alternative in part.kotlinSplit(_orRx)) {
        final PantryItem? best = bestFor(alternative, pantry);
        if (best != null) {
          found.add(best);
          break;
        }
      }
    }
    return List<PantryItem>.unmodifiable(distinctBy<PantryItem, String>(found, (PantryItem it) => it.id));
  }
}

enum _Kind { spice, staple, oil }

abstract final class PantryDraw {
  static _Kind _kindOf(PantryItem item) {
    final List<String> words = PantryMatcher.tokens(item.name);
    if (words.contains('oil')) return _Kind.oil;
    if (words.contains('salt') && _plainSalt.containsAll(words)) return _Kind.staple;
    if ((words.contains('pepper') || words.contains('peppercorn')) && _plainPepper.containsAll(words)) {
      return _Kind.staple;
    }
    return _Kind.spice; // garlic salt, lemon pepper, red pepper flakes, Sichuan peppercorns: small jars
  }

  static const Set<String> _plainSalt = <String>{
    'salt', 'kosher', 'sea', 'table', 'flaky', 'flake', 'fine', 'coarse', 'iodized', 'himalayan', 'pink', 'maldon',
  };
  static const Set<String> _plainPepper = <String>{'pepper', 'peppercorn', 'black', 'white', 'cracked', 'whole'};

  /// Does making a recipe move this item's gauge? Herbs, spices, blends, basics and cooking oils.
  static bool drains(PantryItem item, {PantryDrawRates rates = PantryDrawRates.defaultRates}) {
    if (rates.drainedCategories.contains(item.category)) return true;
    if (_kindOf(item) == _Kind.oil) return true;
    // Typed in by hand under "Other": go by the name, as the starter would have filed it.
    return item.category == PantryCategory.other && rates.drainedCategories.contains(SpiceStarter.categoryOf(item.name));
  }

  /// The ingredient's amount in teaspoons (already scaled by [factor]), or null when it can't be read. Kotlin
  /// `internal`.
  static double? teaspoons(Ingredient ing, double factor, PantryDrawRates rates) {
    final Amount? amount = ing.amount;
    if (amount == null) {
      // "a pinch of salt", "dash hot sauce": the parser only reads units after a number, so look at the name.
      final String? first = ing.name
          .kotlinLowercase()
          .kotlinSplit(_notLetters)
          .firstWhereOrNull((String it) => it.isNotEmpty && it != 'a' && it != 'an');
      if (first == null) return null;
      final double? perUnit = _freeUnitTsp(_freeUnit(first), rates);
      return perUnit == null ? null : perUnit * factor;
    }
    final double qty = (amount.min + (amount.max ?? amount.min)) / 2.0 * factor;
    if (qty <= 0.0) return null;
    final MeasureUnit? unit = ing.unit;
    if (unit != null) {
      final double tsp = UnitConverter.baseFactor(MeasureUnit.tsp);
      return switch (unit.kind) {
        UnitKind.volume => qty * UnitConverter.baseFactor(unit) / tsp,
        UnitKind.weight => qty * UnitConverter.baseFactor(unit) / rates.gramsPerTsp,
        UnitKind.length => null,
      };
    }
    final String? text = ing.unitText;
    if (text == null) return null;
    final double? perUnit = _freeUnitTsp(_freeUnit(text), rates);
    return perUnit == null ? null : perUnit * qty;
  }

  /// Kotlin `GroceryMerger.keyOf(text).ifBlank { text.lowercase() }`.
  static String _freeUnit(String text) {
    final String key = GroceryMerger.keyOf(text);
    return key.kotlinIsBlank ? text.kotlinLowercase() : key;
  }

  static double? _freeUnitTsp(String unit, PantryDrawRates rates) => switch (unit) {
        'pinch' || 'pinche' => rates.pinchTsp,
        'dash' || 'dashe' || 'splash' => rates.dashTsp,
        'drop' => rates.dropTsp,
        'smidgen' => rates.smidgenTsp,
        'sprig' => rates.sprigTsp,
        'handful' => rates.handfulTsp,
        'bunch' => rates.bunchTsp,
        _ => null,
      };

  /// How much one make takes from [item] for [ing] (scaled by [factor]): rate x amount, min, cap.
  static double amountFor(
    PantryItem item,
    Ingredient ing, {
    double factor = 1.0,
    PantryDrawRates rates = PantryDrawRates.defaultRates,
  }) {
    final _Kind kind = _kindOf(item);
    final double perTsp = switch (kind) {
      _Kind.spice => rates.spicePerTsp,
      _Kind.staple => rates.staplePerTsp,
      _Kind.oil => rates.oilPerTsp,
    };
    final double unknownMin = kind == _Kind.spice ? rates.minUnknown : rates.stapleMinUnknown;
    final double f = factor.isFinite && factor > 0 ? factor : 1.0;
    final double? tsp = teaspoons(ing, f, rates);
    final Amount? amount = ing.amount;
    final double raw;
    if (tsp != null) {
      raw = math.max(tsp * perTsp, rates.minKnown);
    } else if (amount != null && ing.unit == null) {
      // Counted whole things ("2 bay leaves", "1 cinnamon stick") with no measuring unit.
      final double pieces = (amount.min + (amount.max ?? amount.min)) / 2.0 * f;
      raw = pieces > 0 ? math.max(pieces * rates.perPiece, rates.minKnown) : unknownMin;
    } else {
      raw = unknownMin;
    }
    // A NaN amount (bad data) must never reach the gauge: clamp() reads NaN as full. Infinity just hits the cap.
    return math.min(raw.isNaN ? unknownMin : raw, rates.capPerMake);
  }

  /// "1 cup fresh basil", "fresh ginger, grated": fresh produce, not the dried jar. Such an ingredient still counts a
  /// use of a dried herb/spice it matches, but does not drain it (a cup of fresh parsley would otherwise empty a bar of
  /// the dried jar). "fresh ground pepper" / "fresh grated nutmeg" do come from the jar. Kotlin `internal`.
  static bool isFreshFor(PantryItem item, Ingredient ing) {
    final List<String> words =
        ing.name.kotlinLowercase().kotlinSplit(_notLetters).where((String it) => it.isNotEmpty).toList();
    final int i = words.indexOf('fresh');
    if (i < 0 || (i + 1 < words.length && _freshFromJar.contains(words[i + 1]))) return false;
    return _kindOf(item) == _Kind.spice && !item.name.kotlinLowercase().kotlinSplit(_notLetters).contains('fresh');
  }

  static final RegExp _notLetters = RegExp('[^a-z]+');

  static const Set<String> _freshFromJar = <String>{'ground', 'grated', 'cracked', 'crushed'};

  /// After "I made this": every pantry item the recipe used. Drained items (see [drains]) lose [amountFor] per
  /// ingredient (never below 0); every matched item counts a use. Two ingredients on one item add up, still capped
  /// at [PantryDrawRates.capPerMake] in total. Items already out are left alone. [factor] = the cook's servings
  /// scale. Returns only items that changed, in recipe order.
  static List<PantryUse> draw(
    Recipe recipe,
    List<PantryItem> pantry,
    int now, {
    double factor = 1.0,
    PantryDrawRates rates = PantryDrawRates.defaultRates,
  }) {
    final Map<String, double> taken = <String, double>{}; // insertion-ordered, like linkedMapOf
    // Todd's barcode pantry: an item with an exact package size ("500 g pack" in its note, from a scan) loses exactly
    // what the recipe used, whatever its category, and is never capped. Kotlin has no such notes, so parity holds.
    final Map<String, double> exact = <String, double>{};
    final List<Ingredient> used = recipe.ingredients
        .where((Ingredient it) => it.name.kotlinIsNotBlank && !PantryLogic.isAssumed(it.name))
        .toList();
    for (final Ingredient ing in used) {
      for (final PantryItem item in PantryMatcher.itemsFor(ing.name, pantry)) {
        final double? share = PantryPackage.inNote(item.note)?.shareUsedBy(ing, factor: factor);
        if (share != null) {
          taken[item.id] = taken[item.id] ?? 0.0;
          exact[item.id] = (exact[item.id] ?? 0.0) + share;
          continue;
        }
        final double add =
            drains(item, rates: rates) && !isFreshFor(item, ing) ? amountFor(item, ing, factor: factor, rates: rates) : 0.0;
        taken[item.id] = (taken[item.id] ?? 0.0) + add;
      }
    }
    // Kotlin associateBy: the last item with an id wins.
    final Map<String, PantryItem> byId = <String, PantryItem>{for (final PantryItem p in pantry) p.id: p};
    final List<PantryUse> out = <PantryUse>[];
    taken.forEach((String id, double amount) {
      final PantryItem? before = byId[id];
      if (before == null) return;
      final PantryItem current = before.reconciled();
      final double take = math.min(amount, rates.capPerMake) + (exact[id] ?? 0.0);
      final PantryItem after =
          take > 0 && current.fraction > 0 ? current.withFraction(current.fraction - take) : current;
      out.add(PantryUse(before, after.copyWith(usesSinceRestock: toInt32(before.usesSinceRestock + 1), updatedAt: now)));
    });
    return List<PantryUse>.unmodifiable(out);
  }
}
