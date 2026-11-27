// Port of domain/tidy/RecipeTextGuard.kt: FoodClaims (diet and allergy words) and RecipeNumbers (every number in a
// line with its unit). The server twin is Claude/firebase/functions/lib/aiGuards.js; both refuse an AI rewrite that
// cannot be shown to keep a recipe's numbers, units and claims.
//
// Regex notes (Kotlin is the source of truth; aiGuards.js is ECMAScript like Dart, and differs from Kotlin in the
// same places, listed here):
// - Java `\s` is ASCII only, so every `\s` is spelled [JavaRegex.whitespace]. A thin space (U+2009) between "1" and
//   "½" keeps them two numbers here and in Kotlin; aiGuards.js reads one 1.5.
// - Kotlin's `Regex(p, RegexOption.IGNORE_CASE)` compiles with CASE_INSENSITIVE | UNICODE_CASE on the JVM (Kotlin adds
//   UNICODE_CASE itself), so an ASCII letter in the pattern also matches 'ſ' (for s), the Kelvin sign (for k) and 'İ'
//   and 'ı' (for i); JDK 21 folds no other code point onto an ASCII letter (checked over all of them). Dart's
//   `caseSensitive: false` cannot do exactly that (non-unicode folds none of the four, unicode folds 'ſ' and the Kelvin
//   sign but not 'İ'/'ı'), so these patterns spell every letter as a class ([_ci], [_letter]) and run case-sensitively
//   on the original text. aiGuards.js (/i without u) folds none of the four.
// - The values read back go through Kotlin's own `lowercase()` (compat [KotlinString.kotlinLowercase]), so "cupſ" stays
//   "cupſ" (no unit) while the Kelvin sign in "Kg" becomes "kg". A number word spelled with 'İ' or 'ı' ("fıve") matches
//   and then is not a key of [RecipeNumbers.words]: Kotlin throws there (getValue / toDouble), and so does this port.
// - Java `\b` is [JavaRegex.wordBoundary] (JDK 19+: ASCII word chars, plus a nonspacing mark after a letter or digit),
//   which needs `unicode: true`. Plain Dart (and JS) `\b` differs only for text with combining marks (NFD, or the
//   "i̇" that lowercasing 'İ' produces).
// - Java `$` (no MULTILINE) is [JavaRegex.dollar]: it also matches before one final line terminator.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';

const String _ws = JavaRegex.whitespace;
const String _wsChars = JavaRegex.whitespaceChars;
const String _wb = JavaRegex.wordBoundary;

/// Kotlin `[a-z]` under IGNORE_CASE: ASCII letters plus 'ſ', the Kelvin sign, 'İ' and 'ı'.
const String _letter = JavaRegex.ignoreCaseLetter;

/// [fragment] (lower-case ASCII letters, `|`, `?`, `(?:`, `)`) with each letter matched as Kotlin's IGNORE_CASE does.
String _ci(String fragment) => JavaRegex.ignoreCase(fragment);

/// The first match of [regex] in [input] at or after [start] (Kotlin `regex.find(input, start)`: lookbehinds and word
/// boundaries still see the text before [start]).
RegExpMatch? _findFrom(RegExp regex, String input, int start) {
  final Iterator<RegExpMatch> it = regex.allMatches(input, start).iterator;
  return it.moveNext() ? it.current : null;
}

/// Diet and allergy words. The AI may never add or remove one. Same list as the server's lib/aiGuards.js.
abstract final class FoodClaims {
  static final RegExp _rx = RegExp(
    '$_wb(?:(?:gluten|dairy|lactose|nuts?|peanut|egg|soy|wheat|sugar|grain|shellfish|fish|milk|allergen|fat|salt|sodium|carb) free'
    r'|free of \w+|vegan|vegetarian|pescatarian|keto\w*|paleo|whole30|halal|kosher|celiac|coeliac|diabetic'
    r'|hypoallergenic|allerg\w*|fodmap|low (?:carb|fat|sodium|sugar|calorie))'
    '$_wb',
    unicode: true,
  );

  /// Kotlin `Regex("[-‐‑–]")`: hyphen-minus, U+2010, U+2011, U+2013.
  static final RegExp _dashes = RegExp('[-\u2010\u2011\u2013]');
  static final RegExp _spaces = RegExp('$_ws+');

  /// The claims in [text], in order of first appearance (a Kotlin `LinkedHashSet`).
  static Set<String> of(String text) => <String>{
        for (final RegExpMatch m in _rx.allMatches(
          RecipeNumbers.plain(text).kotlinLowercase().replaceAll(_dashes, ' ').replaceAll(_spaces, ' '),
        ))
          m[0]!,
      };

  static bool adds(String original, String rewritten) => of(rewritten).difference(of(original)).isNotEmpty;

  static bool same(String a, String b) => const SetEquality<String>().equals(of(a), of(b));
}

/// Kotlin `RecipeNumbers.Num`: one number found in a line, the unit after it (null when the next word is not a unit
/// we know) and that next word ("" when there is none or the unit is a symbol).
@immutable
final class RecipeNumbersNum {
  const RecipeNumbersNum(this.value, this.unit, this.word);

  final double value;
  final String? unit;
  final String word;

  RecipeNumbersNum copyWith({double? value, Object? unit = unset, String? word}) =>
      RecipeNumbersNum(value ?? this.value, copyArg<String?>(unit, this.unit), word ?? this.word);

  @override
  bool operator ==(Object other) =>
      other is RecipeNumbersNum && kotlinDoubleEquals(other.value, value) && other.unit == unit && other.word == word;

  @override
  int get hashCode => Object.hash(value, unit, word);

  @override
  String toString() => 'Num(value=${kotlinDoubleToString(value)}, unit=$unit, word=$word)';
}

/// Every number in a line, in order, with the unit after it, so "1/2 c. flour" and "½ cup flour" compare equal and
/// "350°F" and "350°C" do not. Mirrors lib/aiGuards.js; when it cannot show two lines agree, they count as different.
abstract final class RecipeNumbers {
  static const Map<String, String> _named = <String, String>{
    'amp': '&', 'nbsp': ' ', 'deg': '°', 'quot': '"', 'apos': "'", 'lt': '<', 'gt': '>', 'ndash': '\u2013', //
    'mdash': '\u2014', 'times': '×', 'frasl': '/', 'frac12': '½', 'frac14': '¼', 'frac34': '¾', 'frac13': '⅓',
    'frac23': '⅔', 'frac18': '⅛', 'frac38': '⅜', 'frac58': '⅝', 'frac78': '⅞',
  };

  // Kotlin IGNORE_CASE spelled out (no code point outside ASCII folds onto 'x' or a hex digit).
  static final RegExp _tagRx = RegExp('</?$_letter[^>]*>');
  static final RegExp _hexRx = RegExp('&#[xX]([0-9a-fA-F]{1,6});');
  static final RegExp _decRx = RegExp(r'&#(\d{1,7});');
  static final RegExp _nameRx = RegExp('&($_letter+\\d*);');

  /// Kotlin `String(Character.toChars(n!!))`, or a space when [n] is not a code point. A surrogate code point gives a
  /// lone surrogate, as in Java.
  static String _codePoint(int? n) => (n == null || n < 0 || n > 0x10FFFF) ? ' ' : String.fromCharCode(n);

  /// Entities decoded and HTML tags dropped, so markup numbers are not recipe numbers.
  static String plain(String text) => text
      .replaceAll(_tagRx, ' ')
      .replaceAllMapped(_hexRx, (Match m) => _codePoint(int.tryParse(m[1]!, radix: 16)))
      .replaceAllMapped(_decRx, (Match m) => _codePoint(int.tryParse(m[1]!)))
      .replaceAllMapped(_nameRx, (Match m) => _named[m[1]!.kotlinLowercase()] ?? m[0]!)
      .replaceAll(_tagRx, ' ')
      .replaceAll('\u2044', '/') // fraction slash
      .replaceAll('\u2212', '-') // minus sign
      .replaceAll('\u02DA', '°') // ring above
      .replaceAll('\u00BA', '°') // masculine ordinal
      .replaceAll('\u00A0', ' '); // no-break space

  static const Map<String, double> _glyphs = <String, double>{
    '½': 1.0 / 2, '⅓': 1.0 / 3, '⅔': 2.0 / 3, '¼': 1.0 / 4, '¾': 3.0 / 4, '⅕': 1.0 / 5, '⅖': 2.0 / 5, //
    '⅗': 3.0 / 5, '⅘': 4.0 / 5, '⅙': 1.0 / 6, '⅚': 5.0 / 6, '⅛': 1.0 / 8, '⅜': 3.0 / 8, '⅝': 5.0 / 8, '⅞': 7.0 / 8,
  };
  static final String _g = _glyphs.keys.join();

  /// Number words (Kotlin `internal val words`; CleanUp reads it). Insertion order is the regex alternation order.
  static const Map<String, double> words = <String, double>{
    'one': 1.0, 'two': 2.0, 'three': 3.0, 'four': 4.0, 'five': 5.0, 'six': 6.0, 'seven': 7.0, 'eight': 8.0, //
    'nine': 9.0, 'ten': 10.0, 'eleven': 11.0, 'twelve': 12.0, 'thirteen': 13.0, 'fourteen': 14.0, 'fifteen': 15.0,
    'sixteen': 16.0, 'seventeen': 17.0, 'eighteen': 18.0, 'nineteen': 19.0, 'twenty': 20.0, 'thirty': 30.0,
    'forty': 40.0, 'fifty': 50.0, 'sixty': 60.0, 'seventy': 70.0, 'eighty': 80.0, 'ninety': 90.0, 'hundred': 100.0,
    'dozen': 12.0, 'half': 0.5, 'quarter': 0.25, 'third': 1.0 / 3, 'fourth': 0.25, 'fifth': 0.2, 'sixth': 1.0 / 6,
    'eighth': 1.0 / 8, 'halves': 0.5, 'quarters': 0.25, 'thirds': 1.0 / 3, 'fourths': 0.25, 'fifths': 0.2,
    'sixths': 1.0 / 6, 'eighths': 1.0 / 8,
  };

  /// "one third", "2 thirds": a counted fraction.
  static const String _counts = 'one|two|three|four|five|six|seven|eight|nine|ten';
  static const String _parts = 'hal(?:f|ves)|thirds?|quarters?|fourths?|fifths?|sixths?|eighths?';

  /// Kotlin IGNORE_CASE. Groups: 1-3 mixed number, 4-5 number + glyph, 6-7 fraction, 8 glyph, 9-10 counted fraction,
  /// 11 plain number, 12 number word.
  static final RegExp _rx = RegExp(
    '(\\d+)(?:$_ws+|-|$_ws*(?:${_ci('and')}|&)$_ws*)(\\d+)$_ws*/$_ws*(\\d+)(?![\\d.])'
    '|(\\d+)(?:$_ws*|-|$_ws*(?:${_ci('and')}|&)$_ws*)([$_g])'
    '|(\\d+)$_ws*/$_ws*(\\d+)(?![\\d.])'
    '|([$_g])'
    '|$_wb(\\d+|${_ci(_counts)})[$_wsChars-]+(${_ci(_parts)})$_wb'
    '|(\\d{1,3}(?:,\\d{3})+(?!\\d)(?:\\.\\d+)?|\\d+(?:\\.\\d+)?|\\.\\d+)'
    '|$_wb(${_ci(words.keys.join('|'))})$_wb',
    unicode: true,
  );

  /// Unit spellings by unit (Kotlin `internal val unitAliases`).
  static const Map<String, List<String>> unitAliases = <String, List<String>>{
    'cup': <String>['cup', 'cups', 'c'],
    'tbsp': <String>['tbsp', 'tbsps', 'tbs', 'tbl', 'tablespoon', 'tablespoons'],
    'tsp': <String>['tsp', 'tsps', 'teaspoon', 'teaspoons'],
    'oz': <String>['oz', 'ounce', 'ounces'],
    'lb': <String>['lb', 'lbs', 'pound', 'pounds'],
    'pint': <String>['pint', 'pints', 'pt'],
    'quart': <String>['quart', 'quarts', 'qt', 'qts'],
    'gallon': <String>['gallon', 'gallons', 'gal'],
    'g': <String>['g', 'gram', 'grams', 'gr', 'gm'],
    'kg': <String>['kg', 'kgs', 'kilo', 'kilos', 'kilogram', 'kilograms'],
    'mg': <String>['mg'],
    'ml': <String>['ml', 'milliliter', 'milliliters', 'millilitre', 'millilitres'],
    'l': <String>['l', 'liter', 'liters', 'litre', 'litres'],
    'min': <String>['min', 'mins', 'minute', 'minutes'],
    'hour': <String>['h', 'hr', 'hrs', 'hour', 'hours'],
    'sec': <String>['sec', 'secs', 'second', 'seconds'],
    'day': <String>['day', 'days'],
    'week': <String>['week', 'weeks'],
    'month': <String>['month', 'months'],
    'inch': <String>['inch', 'inches'],
    'cm': <String>['cm', 'centimeter', 'centimeters', 'centimetre', 'centimetres'],
    'mm': <String>['mm'],
    'pct': <String>['percent'],
    'degF': <String>['fahrenheit', 'farenheit', 'fahrenhiet', 'farenheight'],
    'degC': <String>['celsius', 'celcius', 'centigrade'],
  };

  /// Spelling -> unit (Kotlin `internal val unitOf`; a later duplicate would win, as with `toMap`).
  static final Map<String, String> unitOf = <String, String>{
    for (final MapEntry<String, List<String>> e in unitAliases.entries)
      for (final String name in e.value) name: e.key,
  };

  // Kotlin IGNORE_CASE on all but the two with no letters.
  static final RegExp _degRx = RegExp(
    '^$_ws*(?:°|${_ci('degrees?')}(?!$_letter)|${_ci('deg')}$_wb\\.?)$_ws*($_letter*)',
    unicode: true,
  );
  static final RegExp _unitRx = RegExp(
    "(?:°|(?<!$_letter)(?:${_ci('degrees?')}|${_ci('deg')}$_wb\\.?))$_ws*($_letter*)|%|$_letter+(?:['\u2019]$_letter+)*",
    unicode: true,
  );
  static final RegExp _pctRx = RegExp('^$_ws*%');
  static final RegExp _inchMarkRx = RegExp('^$_ws?["\u201D\u2033]');
  static final RegExp _wordRx = RegExp('^[$_wsChars-]*(?:(?:${_ci('an?')}|${_ci('of')})$_ws+)*($_letter+)');
  static final RegExp _negativeRx = RegExp('[^\\d$_wsChars]$_ws+-${JavaRegex.dollar}');

  /// Kotlin `words.getValue(raw.lowercase())`: throws for a word the regex matched but the map does not hold ("fıve").
  static double _wordValue(String raw) {
    final String key = raw.kotlinLowercase();
    return words[key] ?? (throw StateError('Key $key is missing in the map.'));
  }

  /// The word after a degree sign: "F", "celsius", "Farenheit"; plain "deg" when it is neither.
  static String _degreeUnit(String word) {
    final String w = word.kotlinLowercase();
    if (w == 'f' || w == 'c') return 'deg${w.kotlinUppercase()}';
    final String? known = unitOf[w];
    if (known == 'degF' || known == 'degC') return known!;
    for (final String u in const <String>['degF', 'degC']) {
      if (w.length >= 6 && misspelled(w, u)) return u;
    }
    return 'deg';
  }

  /// Kotlin `unitAfter(rest, value)`.
  static (String?, String) _unitAfter(String rest, double value) {
    final RegExpMatch? deg = _degRx.firstMatch(rest);
    if (deg != null) return (_degreeUnit(deg[1]!), '');
    if (_pctRx.hasMatch(rest)) return ('pct', '');
    if (_inchMarkRx.hasMatch(rest)) return ('inch', '');
    final RegExpMatch? m = _wordRx.firstMatch(rest);
    if (m == null) return (null, '');
    final String raw = m[1]!;
    if (raw == 'T') return ('tbsp', raw);
    if (raw == 't') return ('tsp', raw);
    if (raw == 'F') return ('degF', raw);
    if (raw.equalsIgnoreCase('c') && (value < 0 || value >= 30)) return ('degC', raw);
    final String w = raw.kotlinLowercase();
    return (unitOf[w], w);
  }

  static List<RecipeNumbersNum> of(String text) =>
      <RecipeNumbersNum>[for (final (int, RecipeNumbersNum) e in _withEnds(text)) e.$2];

  /// Each number with the index just after it.
  static List<(int, RecipeNumbersNum)> _withEnds(String text) {
    final String s = plain(text);
    return <(int, RecipeNumbersNum)>[
      for (final RegExpMatch m in _rx.allMatches(s)) (m.end, _numberAt(m, s)),
    ];
  }

  static RecipeNumbersNum _numberAt(RegExpMatch m, String s) {
    String v(int i) => m[i] ?? '';
    double num(int i) => double.parse(v(i));
    double value;
    if (v(1).isNotEmpty) {
      value = num(1) + num(2) / num(3);
    } else if (v(4).isNotEmpty) {
      value = num(4) + _glyphs[v(5)]!;
    } else if (v(6).isNotEmpty) {
      value = num(6) / num(7);
    } else if (v(8).isNotEmpty) {
      value = _glyphs[v(8)]!;
    } else if (v(9).isNotEmpty) {
      // Kotlin `(words[v[9].lowercase()] ?: num(9)) * words.getValue(v[10].lowercase())`: num(9) throws for "fıve".
      value = (words[v(9).kotlinLowercase()] ?? num(9)) * _wordValue(v(10));
    } else if (v(11).isNotEmpty) {
      value = double.parse(v(11).replaceAll(',', ''));
    } else {
      value = _wordValue(v(12));
    }
    if (_negativeRx.hasMatch(s.substring(0, m.start))) value = -value;
    final (String? unit, String word) = _unitAfter(s.substring(m.end), value);
    return RecipeNumbersNum(value, unit, word);
  }

  /// Every unit, time and temperature word in the text, in order, wherever it stands ("1 heaping tablespoon",
  /// "20 (minutes)"), as (unit, "") for one we know and (null, word) for any other word. Inches are left to the
  /// per-number check.
  static List<(String?, String)> _unitsIn(String text) {
    final String s = plain(text);
    final List<(int, RecipeNumbersNum)> numbers = _withEnds(text);
    final List<(String?, String)> out = <(String?, String)>[];
    int from = 0;
    while (true) {
      final RegExpMatch? m = _findFrom(_unitRx, s, from);
      if (m == null) return out;
      from = m.end;
      final String? after = m[1];
      if (after != null) {
        final String unit = _degreeUnit(after);
        out.add((unit, ''));
        if (unit == 'deg') from -= after.length;
        continue;
      }
      final String raw = m[0]!;
      final String word = raw.kotlinLowercase();
      String? unit = unitOf[word];
      if (raw == '%') {
        unit = 'pct';
      } else if (raw == 'T') {
        unit = 'tbsp';
      } else if (raw == 't') {
        unit = 'tsp';
      } else if (raw == 'F') {
        unit = 'degF';
      } else if (word == 'c') {
        RecipeNumbersNum? before;
        for (final (int, RecipeNumbersNum) n in numbers) {
          if (n.$1 <= m.start) before = n.$2;
        }
        if (before != null && (before.value < 0 || before.value >= 30)) unit = 'degC';
      }
      if (unit != 'inch') out.add(unit != null ? (unit, '') : (null, word));
    }
  }

  /// The same units in the same order; only a misspelled one ("tabelspoons") may turn into a unit.
  static bool _sameUnits(String original, String rewritten) {
    final List<String> after = <String>[
      for (final (String?, String) u in _unitsIn(rewritten))
        if (u.$1 != null) u.$1!,
    ];
    Set<int> reach = <int>{0};
    for (final (String? unit, String word) in _unitsIn(original)) {
      final Set<int> next = <int>{};
      for (final int at in reach) {
        if (unit != null) {
          if (at < after.length && after[at] == unit) next.add(at + 1);
        } else {
          next.add(at);
          if (at < after.length && misspelled(word, after[at])) next.add(at + 1);
        }
      }
      reach = next;
    }
    return reach.contains(after.length);
  }

  /// Levenshtein distance over UTF-16 code units (Kotlin `internal fun editDistance`).
  static int editDistance(String a, String b) {
    List<int> prev = List<int>.generate(b.length + 1, (int i) => i);
    for (int i = 1; i <= a.length; i++) {
      final List<int> row = List<int>.filled(b.length + 1, 0);
      row[0] = i;
      for (int j = 1; j <= b.length; j++) {
        final int replace = prev[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1);
        int best = prev[j] + 1;
        if (row[j - 1] + 1 < best) best = row[j - 1] + 1;
        if (replace < best) best = replace;
        row[j] = best;
      }
      prev = row;
    }
    return prev[b.length];
  }

  /// "tabelspoons" may become "tablespoons"; a unit that was not there may not be invented.
  static bool misspelled(String word, String unit) {
    if (word.length < 4) return false;
    final int allowed = word.length < 7 ? 1 : 2;
    return (unitAliases[unit] ?? const <String>[]).any((String it) => it.length >= 3 && editDistance(word, it) <= allowed);
  }

  static bool _sameUnit(RecipeNumbersNum a, RecipeNumbersNum b) {
    if (a.unit == b.unit) return true;
    if (a.unit == null) return (b.unit == 'inch' && a.word == 'in') || misspelled(a.word, b.unit!);
    return a.unit == 'inch' && b.unit == null && b.word == 'in';
  }

  static bool _sameValue(double a, double b) => a.isFinite && b.isFinite && (a - b).abs() <= 0.006;

  // Todd's change (1.0.25), mirrors trivialKey in lib/aiGuards.js: a line's identity for "is this edit trivial?".
  // Case, spacing, punctuation and how a number or unit is spelled ("1 1/2" / "1½", "T" / "tbsp", "2 to 3" / "2–3")
  // are ignored; HTML, entities and words are not, so removing markup or fixing a spelling is a real change.
  static final RegExp _bigT = RegExp(r'(?<=\d\s*)T\b\.?');
  static final RegExp _smallT = RegExp(r'(?<=\d\s*)t\b\.?');
  static final RegExp _range = RegExp(r'(n\d+)\s*(?:to|-|\u2013|\u2014)\s*(?=n\d)');
  static final RegExp _asciiWord = RegExp('[a-z]+');
  static final RegExp _notKey = RegExp(r'[^\p{L}\p{N}<>&]+', unicode: true);

  static String trivialKey(String text) {
    final String s = text.replaceAll('\u2044', '/').replaceAll(_bigT, ' tbsp ').replaceAll(_smallT, ' tsp ');
    final String numbered =
        s.replaceAllMapped(_rx, (Match m) => ' n${(_numberAt(m as RegExpMatch, s).value * 1000).round()} ');
    return numbered
        .toLowerCase()
        .replaceAllMapped(_range, (Match m) => '${m[1]} ')
        .replaceAllMapped(_asciiWord, (Match m) => unitOf[m[0]!] ?? m[0]!)
        .replaceAll(_notKey, '');
  }

  /// True when [after] differs from [before] only in a way [trivialKey] ignores.
  static bool isTrivialEdit(String before, String after) => before != after && trivialKey(before) == trivialKey(after);

  static bool same(String original, String rewritten) {
    final List<RecipeNumbersNum> a = of(original);
    final List<RecipeNumbersNum> b = of(rewritten);
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_sameValue(a[i].value, b[i].value) || !_sameUnit(a[i], b[i])) return false;
    }
    return _sameUnits(original, rewritten);
  }
}
