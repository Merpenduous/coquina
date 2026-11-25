// Port of domain/parse/Parsing.kt: IngredientParser, TimerDetector, PasteSplitter, StepLinker.
//
// Regex notes (the Kotlin patterns run on java.util.regex, JDK 21; these reproduce them on Dart's engine):
// - Java `\s` is ASCII only, so every `\s` is [JavaRegex.whitespace] (Dart's `\s` also matches U+00A0, U+2028 ...).
// - Java `$` (no MULTILINE) also matches before ONE final line terminator, so `$` is [JavaRegex.dollar]; Java `.` does
//   not match U+0085, so `.` is [JavaRegex.dot].
// - Kotlin's `RegexOption.IGNORE_CASE` compiles with CASE_INSENSITIVE | UNICODE_CASE on the JVM (Kotlin adds
//   UNICODE_CASE itself). A literal then matches every char whose `toLowerCase(toUpperCase(ch))` equals its own: for
//   the ASCII letters that adds 'ſ' (to s), the Kelvin sign (to k) and 'İ'/'ı' (to i), and 'é' matches 'É'. A
//   `[A-Za-z]` class adds the same four. Dart's `caseSensitive: false` cannot reproduce that set (non-unicode folds none
//   of the four, unicode folds 'ſ' and the Kelvin sign but not 'İ'/'ı'), so those patterns spell every letter as a
//   class ([_ci], [_letter]) and run case-sensitively. What a match captured is read back through Kotlin's own
//   `lowercase()` ([KotlinString.kotlinLowercase]), exactly as Kotlin does.
// - Kotlin `internal` members used by other packages (takeInnerParens, StepLinker.tokens) are public;
//   parseDurationSeconds is used only here and by tests, so it is @visibleForTesting.
// - `catch (e: Exception)` becomes a catch of everything: a Dart RangeError or ArgumentError is an Error, while the
//   matching Kotlin failures (StringIndexOutOfBounds, IllegalArgument) are Exceptions.
import 'package:meta/meta.dart';

import '../contracts.dart' show DetectedTimer, RecipeDraft;
import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../units/units.dart' show FreeUnits, Fractions, UnitConverter;

const String _ws = JavaRegex.whitespace;
const String _wsChars = JavaRegex.whitespaceChars;
const String _dollar = JavaRegex.dollar;
const String _dot = JavaRegex.dot;

/// Kotlin `[A-Za-z]` under IGNORE_CASE (UNICODE_CASE): the ASCII letters plus 'ſ', the Kelvin sign, 'İ' and 'ı'.
const String _letter = JavaRegex.ignoreCaseLetter;

/// [fragment] (lower-case ASCII letters, 'é', and regex syntax without escapes: `|`, `?`, `(?:`, `)`, `-`, spaces)
/// with each letter matched as Kotlin's IGNORE_CASE matches it (see the file comment).
String _ci(String fragment) => JavaRegex.ignoreCase(fragment);

/// Java `\s+`.
final RegExp _spacesRx = RegExp('$_ws+');

abstract final class IngredientParser {
  static final RegExp _bulletRx = RegExp('^[$_wsChars•●▪◦·▢□☐✓✔*\\-–—]+');
  static const String _glyphs = '½⅓⅔¼¾⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚';
  static final RegExp _prefixRx = RegExp('^(?:[\\d./\u2044$_glyphs\\-–—]+|$_ws+|to(?=$_ws))*');
  static const String _num =
      '(?:\\d+$_ws+\\d+/\\d+|\\d+$_ws*-$_ws*\\d+/\\d+|\\d+/\\d+|\\d*\\.\\d+|\\d+)';
  static final RegExp _amountRx =
      RegExp('^($_num)(?:(?:$_ws*[-–—]$_ws*|$_ws+to$_ws+|$_ws+or$_ws+)($_num))?(?![\\d/])');
  static final RegExp _parenStartRx = RegExp('^\\(([^)]*)\\)$_ws*');
  static final RegExp _wordRx = RegExp('^([A-Za-z.]+)(?=$_ws|$_dollar|,|\\()');
  static final RegExp _twoWordRx = RegExp('^([A-Za-z.]+$_ws+[A-Za-z.]+)(?=$_ws|$_dollar|,|\\()');

  /// Kotlin `Regex("^of\\s+", IGNORE_CASE)`.
  static final RegExp _ofRx = RegExp('^${_ci('of')}$_ws+');

  /// Kotlin `Regex("\\s+(to taste|...|if desired)$", IGNORE_CASE)`.
  static final RegExp _tailRx = RegExp(
    '$_ws+(${_ci('to taste|as needed|or to taste|for serving|for garnish|for frying|for greasing|optional|if desired')})'
    '$_dollar',
  );
  static const Set<String> _notUnits = <String>{'large', 'small', 'medium', 'extra', 'whole'};

  /// Handles unicode fractions, "1 1/2", "2-3", "2 to 3", "1 (14 oz) can", "salt to taste", "Juice of 1 lemon". Never
  /// throws.
  static Ingredient parse(String raw, [String? section]) => _parse(raw, section, sizedContainers: true);

  /// Kotlin's parse, without Todd's change (1.0.2) ([sizedContainer]). Only the Kotlin parity sweeps call it: they
  /// skip a line whose [parse] differs from this, since Kotlin's answer for it is no longer the spec.
  @visibleForTesting
  static Ingredient parseAsKotlin(String raw, [String? section]) => _parse(raw, section, sizedContainers: false);

  /// True when Todd's change (1.0.2) parses [raw] differently from Kotlin (for the parity sweeps).
  @visibleForTesting
  static bool changedFromKotlin(String raw) => parse(raw) != parseAsKotlin(raw);

  static Ingredient _parse(String raw, String? section, {required bool sizedContainers}) {
    try {
      return _parseInternal(raw, section, sizedContainers);
    } on Object {
      return Ingredient(raw, name: raw.kotlinTrim(), section: section);
    }
  }

  /// Every "(...)" of [s] becomes a space and its words a note. Linear: "((((((" has no end to look for again and
  /// again. Kotlin `internal` (the grocery package uses it).
  static String takeInnerParens(String s, List<String>? notes) {
    if (!s.contains('(')) return s;
    final StringBuffer out = StringBuffer();
    int i = 0;
    while (true) {
      final int open = s.indexOf('(', i);
      final int close = open < 0 ? -1 : s.indexOf(')', open);
      if (close < 0) {
        out.write(s.substring(i));
        return out.toString();
      }
      out
        ..write(s.substring(i, open))
        ..write(' ');
      notes?.add(s.substring(open + 1, close).kotlinTrim());
      i = close + 1;
    }
  }

  static Ingredient _parseInternal(String raw, String? section, bool sizedContainers) {
    String s = raw.replaceAll('\u00A0', ' ').replaceAll(_bulletRx, '').replaceAll(_spacesRx, ' ').kotlinTrim();
    if (s.isEmpty) return Ingredient(raw, name: '', section: section);
    final String prefix = _prefixRx.firstMatch(s)?.group(0) ?? '';
    s = (_normaliseFractions(prefix) + s.substring(prefix.length)).replaceAll(_spacesRx, ' ').kotlinTrim();

    Amount? amount;
    String rest = s;
    final RegExpMatch? m = _amountRx.firstMatch(s);
    if (m != null) {
      final double? min = Fractions.parse(m.group(1)!);
      final String? maxText = m.group(2);
      final double? max = maxText == null ? null : Fractions.parse(maxText);
      if (min != null) {
        amount = Amount(min, max != null && max != min ? max : null);
        rest = s.substring(m.end);
      }
    }
    rest = rest.kotlinTrim().trimStartChars('-–').kotlinTrim();

    final List<String> notes = <String>[];
    MeasureUnit? unit;
    String? unitText;
    if (amount != null) {
      rest = _takeParen(rest, notes);
      // Todd's change (1.0.2): "1 15-oz can black beans" / "2 8 oz packages cream cheese" / "1 x 400g tin tomatoes"
      // count containers, like "1 (15 oz) can" already did: the size becomes a note and the container the unit.
      // Kotlin left "15-oz can black beans" as the name, so cook mode wrote "1 black bean" into the step.
      final ({String size, String container, int end})? sized = sizedContainers ? sizedContainer(rest) : null;
      if (sized != null) {
        notes.add(sized.size);
        unitText = sized.container;
        rest = rest.substring(sized.end);
      }
      final String? two = sized != null ? null : _twoWordRx.firstMatch(rest)?.group(1);
      final MeasureUnit? twoUnit = two == null ? null : UnitConverter.parseUnit(two);
      if (sized != null) {
        // The container is the unit (taken above).
      } else if (two != null && twoUnit != null) {
        unit = twoUnit;
        rest = rest.substring(two.length);
      } else {
        final String? word = _wordRx.firstMatch(rest)?.group(1);
        if (word != null && !_notUnits.contains(word.kotlinLowercase().trimEndChars('.'))) {
          final MeasureUnit? u = UnitConverter.parseUnit(word);
          if (u != null) {
            unit = u;
            rest = rest.substring(word.length);
          } else if (FreeUnits.isFreeUnit(word)) {
            unitText = word.kotlinLowercase().trimEndChars('.');
            rest = rest.substring(word.length);
          }
        }
      }
      if (unit != null || unitText != null) {
        rest = rest.kotlinTrim();
        rest = _takeParen(rest, notes);
        rest = rest.replaceAll(_ofRx, '');
      }
    }

    String name = rest.kotlinTrim();
    String? commaNote;
    final int comma = name.indexOf(',');
    if (comma >= 0) {
      commaNote = name.substring(comma + 1).kotlinTrim();
      name = name.substring(0, comma);
    }
    name = takeInnerParens(name, notes).replaceAll(_spacesRx, ' ').kotlinTrim().trimEndChars('.;:').kotlinTrim();
    String? tailNote;
    final RegExpMatch? tail = _tailRx.firstMatch(name);
    if (tail != null) {
      tailNote = tail.group(1);
      name = name.substring(0, tail.start).kotlinTrim();
    }
    if (commaNote != null) notes.add(commaNote);
    if (tailNote != null) notes.add(tailNote);
    if (name.isEmpty) name = amount == null ? s.trimEndChars('.') : s;
    final String joined = notes
        .map((String it) => it.kotlinTrim().trimEndChars('.').kotlinTrim())
        .where((String it) => it.isNotEmpty)
        .join(', ');
    final String? note = joined.isNotEmpty ? joined : null;
    return Ingredient(raw, amount: amount, unit: unit, unitText: unitText, name: name, note: note, section: section);
  }

  /// "15-oz can ...", "15 oz cans ...", "14.5 ounce can ...", "x 400g tin ...": groups 1 = size number, 2 = size
  /// unit, 3 = container word.
  static final RegExp _sizedContainerRx = RegExp(
    '^(?:[xX]$_ws+)?(\\d+(?:\\.\\d+)?)$_ws*-?$_ws*([A-Za-z]+\\.?)$_ws+([A-Za-z]+\\.?)(?=$_ws|$_dollar|,|\\()',
  );

  /// Sizes that say how big a container is (weight or volume; never inches).
  static const Set<MeasureUnit> _sizeUnits = <MeasureUnit>{
    MeasureUnit.oz, MeasureUnit.lb, MeasureUnit.g, MeasureUnit.kg, MeasureUnit.ml, MeasureUnit.l, MeasureUnit.flOz,
  };

  /// Todd's change (1.0.2): a size then a container word at the start of [rest] (what follows the amount), e.g.
  /// "15-oz can black beans" -> size "15-oz", container "can", end = where "black beans" starts. Null otherwise.
  static ({String size, String container, int end})? sizedContainer(String rest) {
    final RegExpMatch? m = _sizedContainerRx.firstMatch(rest);
    if (m == null) return null;
    final MeasureUnit? size = UnitConverter.parseUnit(m.group(2)!);
    if (size == null || !_sizeUnits.contains(size) || !FreeUnits.isFreeUnit(m.group(3)!)) return null;
    final String full = m.group(0)!;
    final int from = full.indexOf(m.group(1)!);
    final int to = full.indexOf(m.group(2)!, from + m.group(1)!.length) + m.group(2)!.length;
    final String sizeText = full.substring(from, to).replaceAll(_spacesRx, ' ');
    return (size: sizeText, container: m.group(3)!.kotlinLowercase().trimEndChars('.'), end: m.end);
  }

  static String _takeParen(String text, List<String> notes) {
    final RegExpMatch? p = _parenStartRx.firstMatch(text);
    if (p == null) return text;
    notes.add(p.group(1)!.kotlinTrim());
    return text.substring(p.end).kotlinTrim();
  }

  static String _normaliseFractions(String prefix) {
    final StringBuffer sb = StringBuffer();
    int last = -1;
    for (final int c in prefix.codeUnits) {
      final String? text = Fractions.glyphText[c];
      if (text != null) {
        if (last >= 0 && KotlinChar.isDigit(last)) sb.write(' ');
        sb.write(text);
        last = text.codeUnitAt(text.length - 1);
      } else if (c == 0x2044) {
        // '⁄' (fraction slash)
        sb.write('/');
        last = 0x2F;
      } else {
        sb.writeCharCode(c);
        last = c;
      }
    }
    return sb.toString();
  }
}

/// Kotlin `TimerDetector.Verb`.
final class _Verb {
  const _Verb(this.label, this.pattern);

  final String label;
  final String pattern;
}

abstract final class TimerDetector {
  static const Map<String, double> _words = <String, double>{
    'a': 1.0, 'an': 1.0, 'one': 1.0, 'two': 2.0, 'three': 3.0, 'four': 4.0, 'five': 5.0,
    'six': 6.0, 'seven': 7.0, 'eight': 8.0, 'nine': 9.0, 'ten': 10.0, 'eleven': 11.0,
    'twelve': 12.0, 'fifteen': 15.0, 'twenty': 20.0, 'thirty': 30.0, 'forty': 40.0,
    'forty-five': 45.0, 'sixty': 60.0,
  };
  static const String _g = '½¼¾⅓⅔⅛';
  static final String _num = '(?:\\d+$_ws+\\d+/\\d+|\\d+/\\d+|\\d+(?:\\.\\d+)?(?:$_ws?[$_g])?|[$_g]|'
      '${_ci('forty-five|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|sixty|an|a')})';
  static final String _unit = '(${_ci(r'hours?|hrs?\.?|minutes?|mins?\.?|seconds?|secs?\.?')})';

  /// Kotlin `rx` (IGNORE_CASE): groups 1 = number, 2 = range end, 3 = unit, 4 = extra number, 5 = extra unit.
  static final RegExp _rx = RegExp(
    '(?<![\\w.])($_num)(?:$_ws*(?:-|–|—|${_ci('to|or')})$_ws*($_num))?$_ws*-?$_ws*$_unit(?!$_letter)'
    '(?:$_ws+(?:${_ci('and')}$_ws+)?($_num)$_ws*-?$_ws*$_unit(?!$_letter))?',
  );

  // Kotlin patterns, IGNORE_CASE: "let\s+(?:it\s+)?sit", "bak(?:e|es|ed|ing)", ...
  static final List<_Verb> _verbs = <_Verb>[
    _Verb('Let it sit', '${_ci('let')}$_ws+(?:${_ci('it')}$_ws+)?${_ci('sit')}'),
    _Verb('Bake', _ci('bak(?:e|es|ed|ing)')), _Verb('Roast', _ci('roast(?:s|ed|ing)?')),
    _Verb('Simmer', _ci('simmer(?:s|ed|ing)?')), _Verb('Boil', _ci('boil(?:s|ed|ing)?')),
    _Verb('Cook', _ci('cook(?:s|ed|ing)?')), _Verb('Rest', _ci('rest(?:s|ed|ing)?')),
    _Verb('Chill', _ci('chill(?:s|ed|ing)?')), _Verb('Refrigerate', _ci('refrigerat(?:e|es|ed|ing)')),
    _Verb('Freeze', _ci('freez(?:e|es|ing)|frozen')), _Verb('Rise', _ci('ris(?:e|es|ing)')),
    _Verb('Proof', _ci('proof(?:s|ed|ing)?')), _Verb('Marinate', _ci('marinat(?:e|es|ed|ing)')),
    _Verb('Fry', _ci('fr(?:y|ies|ied|ying)')), _Verb('Sauté', _ci('saut(?:e|é)(?:s|ed|ing|éed)?')),
    _Verb('Grill', _ci('grill(?:s|ed|ing)?')), _Verb('Steam', _ci('steam(?:s|ed|ing)?')),
    _Verb('Toast', _ci('toast(?:s|ed|ing)?')), _Verb('Broil', _ci('broil(?:s|ed|ing)?')),
    _Verb('Knead', _ci('knead(?:s|ed|ing)?')), _Verb('Cool', _ci('cool(?:s|ed|ing)?')),
    _Verb('Soak', _ci('soak(?:s|ed|ing)?')), _Verb('Stand', _ci('stand(?:s|ing)?')),
  ];

  /// Group i + 1 is verb i.
  static final RegExp _verbRx = RegExp(
    '(?<!$_letter)(?:${_verbs.map((_Verb it) => '(${it.pattern})').join('|')})(?!$_letter)',
  );

  /// "Roast for 35 minutes" -> [Roast, 2100 s]; "bake 10 to 12 min" -> [Bake, 720 s] (upper bound); "1 hour 15
  /// minutes"; "30 seconds".
  static List<DetectedTimer> find(String stepText) {
    try {
      final List<DetectedTimer> out = <DetectedTimer>[];
      for (final RegExpMatch m in _rx.allMatches(stepText)) {
        final double? min = _number(m.group(1) ?? '');
        if (min == null) continue;
        final String? maxText = m.group(2);
        final double? max = maxText == null ? null : _number(maxText);
        double seconds = (max ?? min) * _unitSeconds(m.group(3) ?? '');
        final String? extraText = m.group(4);
        final double? extra = extraText == null ? null : _number(extraText);
        if (extra != null) seconds += extra * _unitSeconds(m.group(5) ?? '');
        final int total = kotlinRoundToInt(seconds);
        if (total <= 0) continue;
        out.add(DetectedTimer(_labelFor(stepText, m.start), total, m.start, m.end));
      }
      return List<DetectedTimer>.unmodifiable(out);
    } on Object {
      return const <DetectedTimer>[];
    }
  }

  /// Whole duration text like "1 hr 15 mins" -> seconds, or null when it is not only a duration. Kotlin `internal`.
  @visibleForTesting
  static int? parseDurationSeconds(String text) {
    final String t = text.kotlinTrim();
    final List<DetectedTimer> found = find(t);
    if (found.isEmpty) return null;
    String leftover = t;
    for (final DetectedTimer timer in found) {
      leftover = leftover.replaceAll(t.substring(timer.start, timer.endExclusive), ' ');
    }
    for (int i = 0; i < leftover.length; i++) {
      if (KotlinChar.isLetterOrDigit(leftover.codeUnitAt(i))) return null;
    }
    // Kotlin `sumOf { it.seconds }` is an Int sum: it wraps at 32 bits.
    int sum = 0;
    for (final DetectedTimer timer in found) {
      sum = toInt32(sum + timer.seconds);
    }
    return sum;
  }

  static double? _number(String text) {
    final String t = text.kotlinTrim().kotlinLowercase();
    return _words[t] ?? Fractions.parse(t);
  }

  static double _unitSeconds(String unit) {
    final String u = unit.kotlinLowercase();
    if (u.startsWith('h')) return 3600.0;
    if (u.startsWith('m')) return 60.0;
    return 1.0;
  }

  static String _labelFor(String text, int start) {
    int sentenceStart = 0;
    for (int i = start - 1; i >= 0; i--) {
      final int c = text.codeUnitAt(i);
      final bool boundary = c == 0x21 || // !
          c == 0x3F || // ?
          c == 0x3B || // ;
          c == 0x0A || // \n
          (c == 0x2E && (i + 1 >= text.length || KotlinChar.isWhitespace(text.codeUnitAt(i + 1))));
      if (boundary) {
        sentenceStart = i + 1;
        break;
      }
    }
    final String before = text.substring(sentenceStart, start);
    final RegExpMatch? last = _verbRx.allMatches(before).lastOrNull;
    if (last == null) return 'Timer';
    for (int idx = 1; idx <= _verbs.length; idx++) {
      if (last.group(idx) != null) return _verbs[idx - 1].label;
    }
    return 'Timer';
  }
}

/// Kotlin `PasteSplitter.Line`.
final class _Line {
  const _Line(this.text, this.numbered, this.bulleted);

  final String text;
  final bool numbered;
  final bool bulleted;

  _Line copyWith({String? text}) => _Line(text ?? this.text, numbered, bulleted);
}

enum _Mode { header, ingredients, steps }

abstract final class PasteSplitter {
  static final RegExp _bulletRx = RegExp('^[•●▪◦·▢□☐✓✔*\\-–—]+$_ws*');

  /// Kotlin `^(?:step\s*\d+\s*[:.)\-–]?|\d+\s*[.)](?!\d))\s*`, IGNORE_CASE.
  static final RegExp _numberRx = RegExp('^(?:${_ci('step')}$_ws*\\d+$_ws*[:.)\\-–]?|\\d+$_ws*[.)](?!\\d))$_ws*');
  static const Set<String> _ingredientHeadings = <String>{
    'ingredients', 'ingredient list', 'you will need', "you'll need", "what you'll need", 'what you need',
  };
  static const Set<String> _stepHeadings = <String>{
    'directions', 'instructions', 'method', 'steps', 'preparation', 'how to make it', 'how to make',
  };
  static const Set<String> _junk = <String>{
    'print', 'print recipe', 'jump to recipe', 'jump to video', 'pin', 'pin recipe', 'pin it', 'save',
    'save recipe', 'share', 'rate this recipe', 'advertisement', 'ad', 'watch the video', 'skip to content',
  };

  /// Kotlin `^(serves|servings|serving|yield|yields|makes)\s*:?\s*(\d.*)$`, IGNORE_CASE.
  static final RegExp _servingsRx = RegExp(
    '^(${_ci('serves|servings|serving|yield|yields|makes')})$_ws*:?$_ws*(\\d$_dot*)$_dollar',
  );

  /// Kotlin `^(prep|preparation|cook|cooking|bake|baking|total)(?:\s+time)?\s*:?\s*(\d.*)$`, IGNORE_CASE.
  static final RegExp _timeRx = RegExp(
    '^(${_ci('prep|preparation|cook|cooking|bake|baking|total')})(?:$_ws+${_ci('time')})?$_ws*:?$_ws*(\\d$_dot*)$_dollar',
  );

  /// Kotlin `^\d+\s*(servings?|people|portions?)?$`, IGNORE_CASE, used with `matches`.
  static final RegExp _plainYieldRx = RegExp('^\\d+$_ws*(${_ci('servings?|people|portions?')})?$_dollar');
  static final RegExp _leadingNumberRx = RegExp(r'^(\d+)');
  static final RegExp _quantityStartRx = RegExp('^(?:\\d|[½⅓⅔¼¾⅛⅜⅝⅞])');

  /// A whole pasted recipe -> title, servings, times, ingredient lines and step lines.
  static RecipeDraft split(String text) {
    final List<_Line> lines = _cleanAll(text);
    if (lines.isEmpty) return const RecipeDraft();
    _Mode mode = _Mode.header;
    bool hasHeadings = false;
    final List<_Line> header = <_Line>[];
    final List<_Line> ingredients = <_Line>[];
    final List<_Line> steps = <_Line>[];
    int? servings;
    String? yieldText;
    int? prep;
    int? cook;
    int? total;

    for (final _Line line in lines) {
      if (_isJunk(line.text)) continue;
      final String key = line.text.trimEndChars(':').kotlinTrim().kotlinLowercase();
      if (_ingredientHeadings.contains(key)) {
        mode = _Mode.ingredients;
        hasHeadings = true;
        continue;
      }
      if (_stepHeadings.contains(key)) {
        mode = _Mode.steps;
        hasHeadings = true;
        continue;
      }
      final RegExpMatch? sm = _servingsRx.firstMatch(line.text);
      if (sm != null && !line.numbered) {
        final String word = (sm.group(1) ?? '').kotlinLowercase();
        final String value = (sm.group(2) ?? '').kotlinTrim();
        final String? digits = _leadingNumberRx.firstMatch(value)?.group(1);
        final int? n = digits == null ? null : _toIntOrNull(digits);
        if (word == 'makes') {
          yieldText = line.text;
        } else if (word.startsWith('yield') && !value.kotlinMatches(_plainYieldRx)) {
          yieldText = line.text;
        } else {
          servings = n;
        }
        continue;
      }
      final RegExpMatch? tm = line.numbered || mode == _Mode.steps ? null : _timeRx.firstMatch(line.text);
      if (tm != null) {
        final int? secs = TimerDetector.parseDurationSeconds(tm.group(2) ?? '');
        if (secs != null) {
          final int minutes = kotlinRoundToInt(secs / 60.0);
          switch ((tm.group(1) ?? '').kotlinLowercase()) {
            case 'prep' || 'preparation':
              prep = minutes;
            case 'total':
              total = minutes;
            default:
              cook = minutes;
          }
          continue;
        }
      }
      final bool isSubheading = line.text.endsWith(':') && !line.text.codeUnits.any(KotlinChar.isDigit);
      switch (mode) {
        case _Mode.header:
          header.add(line);
        case _Mode.ingredients:
          if (!isSubheading) ingredients.add(line);
        case _Mode.steps:
          if (!isSubheading) steps.add(line);
      }
    }

    String title = '';
    String description = '';
    final List<String> ingOut;
    final List<String> stepOut;
    if (hasHeadings) {
      final List<_Line> head = _join(header);
      title = head.isEmpty ? '' : head.first.text;
      description = head.skip(1).map((_Line it) => it.text).join(' ');
      ingOut = _join(ingredients).map((_Line it) => it.text).toList();
      stepOut = _join(steps).map((_Line it) => it.text).toList();
    } else {
      final List<_Line> all = _join(header);
      final _Line? first = all.isEmpty ? null : all.first;
      if (first != null &&
          !first.numbered &&
          !_quantityStartRx.hasMatch(first.text) &&
          first.text.length <= 80 &&
          !first.text.endsWith('.')) {
        title = first.text;
        all.removeAt(0);
      }
      final List<String> ing = <String>[];
      final List<String> st = <String>[];
      for (final _Line line in all) {
        if (_looksLikeIngredient(line)) {
          ing.add(line.text);
        } else {
          st.add(line.text);
        }
      }
      ingOut = ing;
      stepOut = st;
    }
    return RecipeDraft(
      title: title,
      description: description,
      servings: servings,
      yieldText: yieldText,
      prepMinutes: prep,
      cookMinutes: cook,
      totalMinutes: total,
      ingredients: List<String>.unmodifiable(ingOut),
      steps: List<String>.unmodifiable(stepOut),
    );
  }

  /// One item per line: strips bullets and leading numbers ("1.", "Step 2:"), drops blanks.
  static List<String> splitLines(String text) =>
      List<String>.unmodifiable(_join(_cleanAll(text)).map((_Line it) => it.text));

  /// Kotlin `text.lines().mapNotNull(::clean)`.
  static List<_Line> _cleanAll(String text) => <_Line>[
        for (final String rawLine in text.kotlinLines())
          if (_clean(rawLine) case final _Line line) line,
      ];

  /// Kotlin `String.toIntOrNull()` for ASCII digits (null past Int.MAX_VALUE).
  static int? _toIntOrNull(String digits) {
    final int? v = kotlinToLongOrNull(digits);
    return v == null || v > intMaxValue || v < intMinValue ? null : v;
  }

  static _Line? _clean(String rawLine) {
    String t = rawLine.replaceAll('\u00A0', ' ').kotlinTrim();
    bool bulleted = false;
    bool numbered = false;
    final RegExpMatch? b = _bulletRx.firstMatch(t);
    if (b != null) {
      t = t.substring(b.end);
      bulleted = true;
    }
    final RegExpMatch? n = _numberRx.firstMatch(t);
    if (n != null) {
      t = t.substring(n.end);
      numbered = true;
    }
    t = t.replaceAll(_spacesRx, ' ').kotlinTrim();
    return t.isEmpty ? null : _Line(t, numbered, bulleted);
  }

  /// Joins a line that is clearly a wrapped continuation (starts lowercase, previous line long and unfinished).
  static List<_Line> _join(List<_Line> lines) {
    final List<_Line> out = <_Line>[];
    for (final _Line line in lines) {
      final _Line? prev = out.isEmpty ? null : out.last;
      if (prev != null &&
          !line.numbered &&
          !line.bulleted &&
          KotlinChar.isLowerCase(line.text.codeUnitAt(0)) &&
          prev.text.length >= 40 &&
          !'.!?:'.contains(prev.text[prev.text.length - 1])) {
        out[out.length - 1] = prev.copyWith(text: '${prev.text} ${line.text}');
      } else {
        out.add(line);
      }
    }
    return out;
  }

  static bool _isJunk(String text) {
    final String k = text.kotlinLowercase().kotlinTrim().trimEndChars('.!:').kotlinTrim();
    return _junk.contains(k) || k.startsWith('advertisement');
  }

  static bool _looksLikeIngredient(_Line line) {
    if (line.numbered) return false;
    final String t = line.text;
    if (_quantityStartRx.hasMatch(t)) return t.length < 100 && !t.endsWith('.');
    final List<String> parts = t.kotlinSplit(' ');
    final String first = parts.first;
    if (UnitConverter.parseUnit(first) != null && first.length > 1 || FreeUnits.isFreeUnit(first)) return true;
    final int words = parts.length;
    return words <= 6 && !t.endsWith('.');
  }
}

abstract final class StepLinker {
  static const Set<String> _stopHeads = <String>{'and', 'or', 'of', 'the', 'a', 'with', 'for', 'to', 'in'};

  /// Container-ish last words: "vanilla extract" is mentioned as "vanilla", "garlic cloves" as "garlic".
  static const Set<String> _genericHeads = <String>{
    'extract', 'clove', 'leaf', 'sprig', 'stalk', 'fillet', 'piece', 'slice',
  };

  static final RegExp _notWord = RegExp('[^a-zà-ÿ]+');

  static List<String> _heads(List<String> key) {
    if (key.isEmpty) return const <String>[];
    final String last = key.last;
    final List<String> out = <String>[];
    if (!_stopHeads.contains(last)) out.add(last);
    if (_genericHeads.contains(last) && key.length > 1 && !_stopHeads.contains(key[key.length - 2])) {
      out.add(key[key.length - 2]);
    }
    return out;
  }

  /// Fills Step.ingredientRefs by matching ingredient names mentioned in each step.
  static List<Step> link(List<Ingredient> ingredients, List<Step> steps) {
    final List<List<String>> keys = <List<String>>[
      for (final Ingredient it in ingredients) tokens(GroceryMerger.keyOf(it.name)),
    ];
    return List<Step>.unmodifiable(steps.map((Step step) {
      final List<String> text = tokens(step.text);
      final List<int> full = <int>[
        for (int i = 0; i < keys.length; i++)
          if (keys[i].isNotEmpty && _indexOfSubList(text, keys[i]) >= 0) i,
      ];
      final Set<String> covered = <String>{for (final int i in full) ...keys[i]};
      final List<int> byHead = <int>[
        for (int i = 0; i < keys.length; i++)
          if (!full.contains(i) && _heads(keys[i]).any((String h) => text.contains(h) && !covered.contains(h))) i,
      ];
      final List<int> refs = <int>[...full, ...byHead]..sort();
      return step.copyWith(ingredientRefs: List<int>.unmodifiable(refs));
    }));
  }

  /// Kotlin `internal` (the cooking package uses it): lower-cased words of [text] (letters a-z and à-ÿ only), each
  /// made singular.
  static List<String> tokens(String text) => List<String>.unmodifiable(text
      .kotlinLowercase()
      .kotlinSplit(_notWord)
      .where((String it) => it.isNotEmpty)
      .map(GroceryMerger.singular));

  /// `java.util.Collections.indexOfSubList` (both non-empty here).
  static int _indexOfSubList(List<String> source, List<String> target) {
    final int max = source.length - target.length;
    outer:
    for (int i = 0; i <= max; i++) {
      for (int j = 0; j < target.length; j++) {
        if (source[i + j] != target[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}
