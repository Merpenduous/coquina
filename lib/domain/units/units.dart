// Port of domain/units/Units.kt: Fractions, UnitConverter, FreeUnits, Scaler, IngredientFormatter.
//
// Every number that reaches a string goes through Kotlin-exact helpers: kitchen fractions and whole numbers are
// built from `roundToLong` results (kotlinRoundToLong, ties toward +infinity), and decimals go through
// `BigDecimal.valueOf(v).setScale(n, HALF_UP)` on the SHORTEST decimal string (bigDecimalHalfUp), never through
// Dart's `toString`/`toStringAsFixed`. A Kotlin `Char` key is a UTF-16 code unit (`int`) here, as in KotlinChar.
//
// Kotlin `Pair<Amount, MeasureUnit>` is the record `(Amount, MeasureUnit)`: `.first` is `.$1`, `.second` is `.$2`, and
// records compare by value like Pair. Kotlin `internal` members that other packages use (Fractions.glyphValues,
// Fractions.glyphText, Fractions.decimal, UnitConverter.baseFactor, FreeUnits, IngredientFormatter.formatAmount) are
// public. Kotlin default arguments are optional positional parameters, because every Kotlin caller passes them
// positionally (`IngredientFormatter.display(ing, factor, system)`).
import '../contracts.dart' show DisplayIngredient;
import '../kotlin_compat.dart';
import '../model/models.dart';

/// Java `\s` (ASCII whitespace), one or more.
final RegExp _spacesRx = RegExp('${JavaRegex.whitespace}+');

/// Kitchen-friendly numbers: ½ ⅓ ¼ ¾ ⅔ ⅛ instead of 0.5 / 0.333.
abstract final class Fractions {
  static const List<(double, String)> _glyphs = <(double, String)>[
    (1.0 / 8, '⅛'), (1.0 / 4, '¼'), (1.0 / 3, '⅓'), (3.0 / 8, '⅜'), (1.0 / 2, '½'),
    (5.0 / 8, '⅝'), (2.0 / 3, '⅔'), (3.0 / 4, '¾'), (7.0 / 8, '⅞'),
  ];

  /// Every unicode vulgar fraction we read, with its value. Keyed by the UTF-16 code unit (a Kotlin `Char`).
  static final Map<int, double> glyphValues = Map<int, double>.unmodifiable(<int, double>{
    for (final (String glyph, double value) in const <(String, double)>[
      ('½', 0.5), ('⅓', 1.0 / 3), ('⅔', 2.0 / 3), ('¼', 0.25), ('¾', 0.75),
      ('⅛', 0.125), ('⅜', 0.375), ('⅝', 0.625), ('⅞', 0.875),
      ('⅕', 0.2), ('⅖', 0.4), ('⅗', 0.6), ('⅘', 0.8), ('⅙', 1.0 / 6), ('⅚', 5.0 / 6),
    ])
      glyph.codeUnitAt(0): value,
  });

  /// Same characters as "n/d" text, for normalising ingredient lines. Keyed by the UTF-16 code unit (a Kotlin `Char`).
  static final Map<int, String> glyphText = Map<int, String>.unmodifiable(<int, String>{
    for (final (String glyph, String text) in const <(String, String)>[
      ('½', '1/2'), ('⅓', '1/3'), ('⅔', '2/3'), ('¼', '1/4'), ('¾', '3/4'),
      ('⅛', '1/8'), ('⅜', '3/8'), ('⅝', '5/8'), ('⅞', '7/8'),
      ('⅕', '1/5'), ('⅖', '2/5'), ('⅗', '3/5'), ('⅘', '4/5'), ('⅙', '1/6'), ('⅚', '5/6'),
    ])
      glyph.codeUnitAt(0): text,
  });

  /// "1-1/2" (Kotlin `(\d)\s*-\s*(\d+/\d+)`, Java's ASCII `\s`).
  static final RegExp _dashFractionRx = RegExp('(\\d)${JavaRegex.whitespace}*-${JavaRegex.whitespace}*(\\d+/\\d+)');

  /// "1½" (a digit right before a glyph).
  static final RegExp _digitGlyphRx = RegExp('(\\d)([½⅓⅔¼¾⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚])');

  static final RegExp _decimalRx = RegExp(r'\d*\.?\d+');

  /// 0.5 -> "½", 1.333 -> "1⅓", 4.5 -> "4½", 2.0 -> "2", 0.1 -> "0.1".
  static String format(double value) {
    if (value.isNaN || value.isInfinite) return '0';
    if (value < 0) return '-${format(-value)}';
    if (value >= 20) return kotlinRoundToLong(value).toString();
    if (value >= 10) {
      final int halves = kotlinRoundToLong(value * 2);
      final int whole = halves ~/ 2;
      return halves.remainder(2) == 0 ? whole.toString() : '$whole½';
    }
    final (int, int)? snapped = _snap(value);
    if (snapped == null) return decimal(value);
    final (int whole, int glyphIndex) = snapped;
    if (glyphIndex < 0) return whole.toString();
    if (whole == 0) return _glyphs[glyphIndex].$2;
    return '$whole${_glyphs[glyphIndex].$2}';
  }

  /// "1 1/2", "1½", "½", "1.5", "3/4", "1-1/2" -> number, or null.
  static double? parse(String text) {
    String s = text.kotlinTrim().replaceAll('⁄', '/');
    if (s.isEmpty) return null;
    s = s.kotlinReplace(_dashFractionRx, r'$1 $2');
    // "1½" and "1 ½" both read as a whole plus a fraction.
    s = s.kotlinReplace(_digitGlyphRx, r'$1 $2');
    final List<String> tokens = s.kotlinSplit(_spacesRx).where((String t) => t.isNotEmpty).toList();
    switch (tokens.length) {
      case 1:
        return _parseToken(tokens[0]);
      case 2:
        final int? whole = kotlinToLongOrNull(tokens[0]);
        if (whole == null) return null;
        final double? frac = _parseToken(tokens[1]);
        if (frac == null) return null;
        if (tokens[1].contains('/') || tokens[1].length == 1 && glyphValues.containsKey(tokens[1].codeUnitAt(0))) {
          return frac >= 1.0 ? null : whole.toDouble() + frac;
        }
        return null;
      default:
        return null;
    }
  }

  static double? _parseToken(String t) {
    if (t.length == 1 && glyphValues.containsKey(t.codeUnitAt(0))) return glyphValues[t.codeUnitAt(0)];
    if (t.contains('/')) {
      final List<String> parts = t.split('/');
      if (parts.length != 2) return null;
      final int? a = kotlinToLongOrNull(parts[0]);
      if (a == null) return null;
      final int? b = kotlinToLongOrNull(parts[1]);
      if (b == null) return null;
      if (b == 0) return null;
      return a.toDouble() / b.toDouble();
    }
    if (!t.kotlinMatches(_decimalRx)) return null;
    // ASCII digits with at most one dot, so Kotlin's toDoubleOrNull and Dart's parser read the same value.
    return double.tryParse(t);
  }

  /// Snap to the nearest 1/8, 1/4 or 1/3 when within ~4%, else round to 2 decimals.
  static double roundFriendly(double value) {
    if (value.isNaN || value.isInfinite) return 0.0;
    if (value < 0) return -roundFriendly(-value);
    if (value >= 20) return kotlinRoundToLong(value).toDouble();
    if (value >= 10) return kotlinRoundToLong(value * 2) / 2.0;
    final (int, int)? snapped = _snap(value);
    if (snapped == null) return bigDecimalHalfUpToDouble(value, 2);
    final (int whole, int glyphIndex) = snapped;
    return glyphIndex < 0 ? whole.toDouble() : whole.toDouble() + _glyphs[glyphIndex].$1;
  }

  /// (whole part, glyph index or -1 for none) when [value] is within tolerance of a kitchen fraction.
  static (int, int)? _snap(double value) {
    final int whole = kotlinDoubleToLong(value.floorToDouble());
    final double frac = value - whole.toDouble();
    final double tolerance = (value * 0.04).coerceIn(0.015, 0.05);
    (int, int)? best;
    double bestDiff = double.maxFinite;
    void consider(double diff, (int, int) candidate) {
      if (diff < bestDiff) {
        bestDiff = diff;
        best = candidate;
      }
    }

    if (whole > 0) consider(frac, (whole, -1));
    for (int i = 0; i < _glyphs.length; i++) {
      consider((frac - _glyphs[i].$1).abs(), (whole, i));
    }
    consider(1.0 - frac, (whole + 1, -1));
    return bestDiff <= tolerance + 1e-9 ? best : null;
  }

  /// Plain decimal with at most [places] places and no trailing zeros: 0.1, 1.35, 2.
  /// `BigDecimal.valueOf(value).setScale(places, HALF_UP).stripTrailingZeros().toPlainString()`; NaN and infinity
  /// throw (Kotlin throws NumberFormatException, this throws ArgumentError).
  static String decimal(double value, [int places = 2]) =>
      bigDecimalStripTrailingZeros(bigDecimalHalfUp(value, places));
}

abstract final class UnitConverter {
  static const Map<MeasureUnit, double> _factors = <MeasureUnit, double>{
    MeasureUnit.tsp: 4.92892, MeasureUnit.tbsp: 14.7868, MeasureUnit.cup: 236.588,
    MeasureUnit.flOz: 29.5735, MeasureUnit.pint: 473.176, MeasureUnit.quart: 946.353,
    MeasureUnit.gallon: 3785.41, MeasureUnit.ml: 1.0, MeasureUnit.l: 1000.0,
    MeasureUnit.oz: 28.3495, MeasureUnit.lb: 453.592, MeasureUnit.g: 1.0, MeasureUnit.kg: 1000.0,
    MeasureUnit.inch: 2.54, MeasureUnit.cm: 1.0,
  };

  /// Size of one [unit] in its kind's base unit (ml, g or cm).
  static double baseFactor(MeasureUnit unit) => _factors[unit]!;

  static final Map<String, MeasureUnit> _table = () {
    final Map<String, MeasureUnit> map = <String, MeasureUnit>{};
    void put(MeasureUnit unit, List<String> names) {
      for (final String name in names) {
        map[name] = unit;
      }
    }

    put(MeasureUnit.tsp, <String>['tsp', 'tsps', 'teaspoon', 'teaspoons', 'tspn']);
    put(MeasureUnit.tbsp, <String>['tbsp', 'tbsps', 'tbs', 'tbl', 'tbls', 'tblsp', 'tablespoon', 'tablespoons']);
    put(MeasureUnit.cup, <String>['cup', 'cups', 'c']);
    put(MeasureUnit.flOz, <String>['fl oz', 'floz', 'fl ozs', 'fluid ounce', 'fluid ounces', 'fl ounce', 'fl ounces']);
    put(MeasureUnit.pint, <String>['pt', 'pts', 'pint', 'pints']);
    put(MeasureUnit.quart, <String>['qt', 'qts', 'quart', 'quarts']);
    put(MeasureUnit.gallon, <String>['gal', 'gals', 'gallon', 'gallons']);
    put(MeasureUnit.ml, <String>['ml', 'mls', 'milliliter', 'milliliters', 'millilitre', 'millilitres']);
    put(MeasureUnit.l, <String>['l', 'liter', 'liters', 'litre', 'litres', 'lt']);
    put(MeasureUnit.oz, <String>['oz', 'ozs', 'ounce', 'ounces']);
    put(MeasureUnit.lb, <String>['lb', 'lbs', 'pound', 'pounds']);
    put(MeasureUnit.g, <String>['g', 'gr', 'gram', 'grams', 'gramme', 'grammes']);
    put(MeasureUnit.kg, <String>['kg', 'kgs', 'kilogram', 'kilograms', 'kilo', 'kilos']);
    put(MeasureUnit.inch, <String>['in', 'inch', 'inches']);
    put(MeasureUnit.cm, <String>['cm', 'cms', 'centimeter', 'centimeters', 'centimetre', 'centimetres']);
    return Map<String, MeasureUnit>.unmodifiable(map);
  }();

  /// Converts to the other system's natural unit (cups -> ml, lb -> g/kg, g -> oz/lb, ml -> cups/tbsp/tsp).
  /// Same-system input is returned unchanged.
  static (Amount, MeasureUnit) convert(Amount amount, MeasureUnit from, UnitSystem to) {
    final bool targetUs = to == UnitSystem.us;
    if (from.us == targetUs) return (amount, from);
    final double base = amount.min * baseFactor(from);
    final double? max = amount.max;
    final double? baseMax = max == null ? null : max * baseFactor(from);
    final MeasureUnit target;
    if (targetUs) {
      target = switch (from.kind) {
        UnitKind.volume => base < 15
            ? MeasureUnit.tsp
            : base < 60
                ? MeasureUnit.tbsp
                : MeasureUnit.cup,
        UnitKind.weight => base < 454 ? MeasureUnit.oz : MeasureUnit.lb,
        UnitKind.length => MeasureUnit.inch,
      };
    } else {
      target = switch (from.kind) {
        UnitKind.volume => base >= 1000 ? MeasureUnit.l : MeasureUnit.ml,
        UnitKind.weight => base >= 1000 ? MeasureUnit.kg : MeasureUnit.g,
        UnitKind.length => MeasureUnit.cm,
      };
    }
    double conv(double b) => _roundFor(target, b / baseFactor(target));
    return (Amount(conv(base), baseMax == null ? null : conv(baseMax)), target);
  }

  static double _roundFor(MeasureUnit unit, double v) => switch (unit) {
        MeasureUnit.ml || MeasureUnit.g => _roundMetric(v),
        MeasureUnit.l || MeasureUnit.kg => kotlinRoundToLong(v * 20) / 20.0,
        MeasureUnit.cm => v >= 5 ? kotlinRoundToLong(v).toDouble() : kotlinRoundToLong(v * 2) / 2.0,
        _ => _kitchenSnap(v),
      };

  /// Converted US amounts always land on an eighth or a third (250 ml reads "1 cup", not "1.06 cups").
  static double _kitchenSnap(double v) {
    if (v >= 20) return kotlinRoundToLong(v).toDouble();
    if (v >= 10) return kotlinRoundToLong(v * 2) / 2.0;
    final double eighth = kotlinRoundToLong(v * 8) / 8.0;
    final double third = kotlinRoundToLong(v * 3) / 3.0;
    final double best = (third - v).abs() < (eighth - v).abs() ? third : eighth;
    return best.coerceAtLeast(0.125);
  }

  static double _roundMetric(double v) {
    if (v < 1) return (kotlinRoundToLong(v * 10) / 10.0).coerceAtLeast(0.1);
    if (v <= 50) return kotlinRoundToLong(v).toDouble();
    if (v <= 250) return (kotlinRoundToLong(v / 5) * 5).toDouble();
    return (kotlinRoundToLong(v / 10) * 10).toDouble();
  }

  /// "cups", "c.", "Tbsp", "T", "tsp", "t", "lbs", "pounds", "grams", "ml", "fl oz" ... -> unit, or null.
  static MeasureUnit? parseUnit(String token) {
    final String t = token.kotlinTrim();
    if (t.isEmpty) return null;
    final String stripped = t.trimEndChars('.');
    switch (stripped) {
      case 'T' || 'Tb' || 'TB' || 'Tbs' || 'TBS':
        return MeasureUnit.tbsp;
      case 't':
        return MeasureUnit.tsp;
    }
    final String key = stripped.kotlinLowercase().replaceAll('.', ' ').replaceAll(_spacesRx, ' ').kotlinTrim();
    return _table[key];
  }

  /// CUP -> "cup"/"cups", TBSP -> "tbsp", G -> "g".
  static String label(MeasureUnit unit, bool plural) => switch (unit) {
        MeasureUnit.tsp => 'tsp',
        MeasureUnit.tbsp => 'tbsp',
        MeasureUnit.cup => plural ? 'cups' : 'cup',
        MeasureUnit.flOz => 'fl oz',
        MeasureUnit.pint => plural ? 'pints' : 'pint',
        MeasureUnit.quart => plural ? 'quarts' : 'quart',
        MeasureUnit.gallon => plural ? 'gallons' : 'gallon',
        MeasureUnit.ml => 'ml',
        MeasureUnit.l => 'L',
        MeasureUnit.oz => 'oz',
        MeasureUnit.lb => 'lb',
        MeasureUnit.g => 'g',
        MeasureUnit.kg => 'kg',
        MeasureUnit.inch => plural ? 'inches' : 'inch',
        MeasureUnit.cm => 'cm',
      };
}

/// Units we keep as text (clove, can, pinch...): recognition and singular/plural forms. Kotlin `internal object`.
abstract final class FreeUnits {
  static const Map<String, String> _forms = <String, String>{
    'clove': 'cloves', 'can': 'cans', 'jar': 'jars', 'package': 'packages', 'pkg': 'pkgs',
    'bunch': 'bunches', 'sprig': 'sprigs', 'pinch': 'pinches', 'dash': 'dashes',
    'slice': 'slices', 'stick': 'sticks', 'head': 'heads', 'stalk': 'stalks',
    'handful': 'handfuls', 'piece': 'pieces', 'box': 'boxes', 'bag': 'bags', 'bottle': 'bottles',
    'container': 'containers', 'packet': 'packets', 'envelope': 'envelopes', 'loaf': 'loaves',
    'sheet': 'sheets', 'strip': 'strips', 'fillet': 'fillets', 'drop': 'drops', 'splash': 'splashes',
    'knob': 'knobs', 'cube': 'cubes', 'ear': 'ears', 'rib': 'ribs', 'tin': 'tins', 'carton': 'cartons',
  };

  /// Kotlin `forms.entries.associate { (s, p) -> p to s } + forms.keys.associateWith { it }` (the right side wins).
  static final Map<String, String> _singularOf = Map<String, String>.unmodifiable(<String, String>{
    for (final MapEntry<String, String> e in _forms.entries) e.value: e.key,
    for (final String s in _forms.keys) s: s,
  });

  static bool isFreeUnit(String word) => _singularOf.containsKey(word.kotlinLowercase().trimEndChars('.'));

  /// Singular for the merge key, e.g. "Cloves" -> "clove". Unknown text is lowercased as is.
  static String singular(String text) {
    final String lower = text.kotlinTrim().kotlinLowercase().trimEndChars('.');
    return _singularOf[lower] ?? lower;
  }

  /// "clove" + plural -> "cloves"; "cans" + singular -> "can". Unknown text: adds "s" when plural.
  static String inflect(String text, bool plural) {
    final String lower = text.kotlinTrim().kotlinLowercase().trimEndChars('.');
    final String? sing = _singularOf[lower];
    if (sing != null) return plural ? _forms[sing]! : sing;
    if (plural && !lower.endsWith('s')) return '${lower}s';
    return lower;
  }
}

abstract final class Scaler {
  /// target / base; base null or 0 -> 1.0.
  static double factor(int? baseServings, int targetServings) =>
      baseServings == null || baseServings <= 0 ? 1.0 : targetServings.toDouble() / baseServings.toDouble();

  /// Multiplies the amount; unit unchanged (display handles promotion).
  static Ingredient scale(Ingredient ingredient, double factor) =>
      ingredient.copyWith(amount: ingredient.amount?.times(factor));
}

abstract final class IngredientFormatter {
  /// Scales, converts and rounds for display: "4½ lb" + "ripe tomatoes"; "9 cloves" + "garlic"; no amount ->
  /// amountText "".
  static DisplayIngredient display(Ingredient ingredient, [double factor = 1.0, UnitSystem system = UnitSystem.us]) {
    final String rest = _buildRest(ingredient);
    final Amount? scaled = ingredient.amount?.times(factor);
    if (scaled == null) return DisplayIngredient('', rest);
    final MeasureUnit? unit = ingredient.unit;
    if (unit != null) {
      final (Amount amount, MeasureUnit shownUnit) =
          unit.us != (system == UnitSystem.us) ? UnitConverter.convert(scaled, unit, system) : _promote(scaled, unit);
      final bool plural = _isPlural(amount);
      return DisplayIngredient('${formatAmount(amount, shownUnit)} ${UnitConverter.label(shownUnit, plural)}', rest);
    }
    final String number = formatAmount(scaled, null);
    final String? unitText = _nonEmpty(ingredient.unitText?.kotlinTrim());
    final String amountText = unitText != null ? '$number ${FreeUnits.inflect(unitText, _isPlural(scaled))}' : number;
    return DisplayIngredient(amountText, rest);
  }

  static String? _nonEmpty(String? s) => s == null || s.isEmpty ? null : s;

  static String _buildRest(Ingredient ingredient) {
    final String name = ingredient.name.kotlinTrim();
    final String? note = _nonEmpty(ingredient.note?.kotlinTrim());
    if (note == null) return name;
    if (name.isEmpty) return note;
    return '$name, $note';
  }

  static bool _isPlural(Amount amount) => Fractions.roundFriendly(amount.max ?? amount.min) > 1.0 + 1e-9;

  /// "1½", "2–3" (en dash); metric units get plain decimals ("1.35"), US units and counts get kitchen fractions.
  static String formatAmount(Amount amount, MeasureUnit? unit) {
    final String Function(double) fmt =
        unit != null && !unit.us ? (double v) => Fractions.decimal(v) : Fractions.format;
    final double? max = amount.max;
    return max != null && amount.isRange ? '${fmt(amount.min)}–${fmt(max)}' : fmt(amount.min);
  }

  /// US volumes only: 3 tsp -> 1 tbsp, 16 tbsp -> 1 cup, but only when the result is a friendly number.
  static (Amount, MeasureUnit) _promote(Amount amount, MeasureUnit unit) {
    Amount a = amount;
    MeasureUnit u = unit;
    if (u == MeasureUnit.tsp && a.min >= 3.0 - 1e-6 && _isMultiple(a.min / 3, 0.5)) {
      final double? max = a.max;
      a = Amount(a.min / 3, max == null ? null : max / 3);
      u = MeasureUnit.tbsp;
    }
    if (u == MeasureUnit.tbsp && a.min >= 4.0 - 1e-6) {
      final double cups = a.min / 16;
      if (_isMultiple(cups, 0.125) || _isMultiple(cups, 1.0 / 3)) {
        final double? max = a.max;
        a = Amount(cups, max == null ? null : max / 16);
        u = MeasureUnit.cup;
      }
    }
    return (a, u);
  }

  static bool _isMultiple(double v, double step) {
    final double q = v / step;
    return (q - kotlinRoundToLong(q).toDouble()).abs() < 0.02;
  }
}
