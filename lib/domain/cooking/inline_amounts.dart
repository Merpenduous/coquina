// Port of domain/cooking/InlineAmounts.kt: cook mode writes each ingredient's amount into the step text.
//
// Notes on the port:
// - tokenRx and the lastWord split carry no regex options in Kotlin: `\d` is ASCII in both engines and the letter
//   class is spelled out, so the patterns port unchanged (no IGNORE_CASE, no `\s`, `$`, `.` or `\b` traps).
// - Lower-casing is Kotlin's `lowercase()` ([KotlinString.kotlinLowercase]), `trim()` / `isBlank()` are the compat
//   ones, `Char.isUpperCase()` is [KotlinChar.isUpperCase] and `replaceFirstChar { it.uppercaseChar() }` is
//   [KotlinString.replaceFirstCharUppercase].
// - `catch (e: Exception)` in [InlineAmounts.build] and `runCatching` around the formatter become a catch of everything:
//   the Dart failures that match Kotlin's exceptions (RangeError from `substring` where Java's
//   `StringBuilder.append(s, start, end)` throws IndexOutOfBounds, ArgumentError from the number helpers) are Errors.
// - Kotlin `const val NBSP = '\u00A0'` (a Char) is the String constant [InlineAmounts.nbsp] (the constant_identifier_names
//   lint refuses SCREAMING_CAPS); Dart code swaps it with `replaceAll(InlineAmounts.nbsp, ' ')`.
// - Kotlin's default arguments are optional positional parameters, because every Kotlin caller passes them
//   positionally (CookingScreen.kt: `build(step.text, ingredients, factor, unitSystem, step.section)`).
// - `Pair<InlineEdit, Int>` is the record `(InlineEdit, int)`. Kotlin sorts are stable, so they use the compat
//   [sortedWith] / [sortedBy] / [sortBy] (merge sort). Nothing here depends on HashMap or HashSet order: the sets are
//   only asked `contains`, and `distinct().size` is a count.
// - Returned lists are unmodifiable (Kotlin hands out read-only `List`s).
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show StepLinker;
import '../units/units.dart' show FreeUnits, IngredientFormatter, UnitConverter;

const ListEquality<Object?> _listEquality = ListEquality<Object?>();

/// One amount written into the step: [start, end) in [InlineStep.text], e.g. "2 cups flour", and which ingredient.
@immutable
final class InlineAmount {
  const InlineAmount(this.start, this.end, this.ingredientIndex);

  final int start;
  final int end;
  final int ingredientIndex;

  InlineAmount copyWith({int? start, int? end, int? ingredientIndex}) =>
      InlineAmount(start ?? this.start, end ?? this.end, ingredientIndex ?? this.ingredientIndex);

  @override
  bool operator ==(Object other) =>
      other is InlineAmount && other.start == start && other.end == end && other.ingredientIndex == ingredientIndex;

  @override
  int get hashCode => Object.hash(start, end, ingredientIndex);

  @override
  String toString() => 'InlineAmount(start=$start, end=$end, ingredientIndex=$ingredientIndex)';
}

/// A change to the ORIGINAL step text: [start, end) replaced by [replacement].
@immutable
final class InlineEdit {
  const InlineEdit(this.start, this.end, this.replacement);

  final int start;
  final int end;
  final String replacement;

  InlineEdit copyWith({int? start, int? end, String? replacement}) =>
      InlineEdit(start ?? this.start, end ?? this.end, replacement ?? this.replacement);

  @override
  bool operator ==(Object other) =>
      other is InlineEdit && other.start == start && other.end == end && other.replacement == replacement;

  @override
  int get hashCode => Object.hash(start, end, replacement);

  @override
  String toString() => 'InlineEdit(start=$start, end=$end, replacement=$replacement)';
}

/// A step with the ingredient amounts written in: "Whisk in the flour and sugar." -> "Whisk in 2 cups flour and
/// ½ cup sugar.". [amounts] are the inserted "amount + ingredient" runs (to style subtly); [mapOffset] moves an offset
/// of the original text (a timer phrase, a highlight) to the same place in [text].
@immutable
final class InlineStep {
  const InlineStep(this.original, this.text, this.amounts, this.edits);

  /// Kotlin `InlineStep.unchanged(text)` (a companion function).
  factory InlineStep.unchanged(String text) => InlineStep(text, text, const <InlineAmount>[], const <InlineEdit>[]);

  final String original;
  final String text;
  final List<InlineAmount> amounts;
  final List<InlineEdit> edits;

  /// Kotlin Int arithmetic: the shift and the result wrap at 32 bits like Kotlin's (never reached by real text).
  int mapOffset(int original) {
    int shift = 0;
    for (final InlineEdit e in edits) {
      if (original >= e.end && e.start < original) {
        shift = toInt32(shift + e.replacement.length - (e.end - e.start));
      } else if (original > e.start && original < e.end) {
        return toInt32(e.start + shift);
      }
    }
    return toInt32(original + shift);
  }

  InlineStep copyWith({String? original, String? text, List<InlineAmount>? amounts, List<InlineEdit>? edits}) =>
      InlineStep(original ?? this.original, text ?? this.text, amounts ?? this.amounts, edits ?? this.edits);

  @override
  bool operator ==(Object other) =>
      other is InlineStep &&
      other.original == original &&
      other.text == text &&
      _listEquality.equals(other.amounts, amounts) &&
      _listEquality.equals(other.edits, edits);

  @override
  int get hashCode => Object.hash(original, text, _listEquality.hash(amounts), _listEquality.hash(edits));

  @override
  String toString() =>
      'InlineStep(original=$original, text=$text, amounts=${kotlinToString(amounts)}, edits=${kotlinToString(edits)})';
}

enum _Kind { word, num, punct }

final class _Tok {
  factory _Tok(_Kind kind, int start, int end, String surface) {
    final String lower = surface.kotlinLowercase();
    return _Tok._(kind, start, end, surface, lower, kind == _Kind.word ? GroceryMerger.singular(lower) : lower);
  }

  _Tok._(this.kind, this.start, this.end, this.surface, this.lower, this.norm);

  final _Kind kind;
  final int start;
  final int end;
  final String surface;
  final String lower;
  final String norm;
}

final class _Candidate {
  _Candidate(this.index, this.keyTokens, this.matched, this.sameSection, this.trimmed);

  final int index;
  final int keyTokens;
  final int matched;
  final bool sameSection;
  final bool trimmed;
}

final class _Mention {
  _Mention(this.headTok, this.firstTok, this.candidates);

  final int headTok;
  final int firstTok;
  final List<_Candidate> candidates;
}

/// Cook mode: writes each mentioned ingredient's amount into the step, right before the ingredient word, scaled by the
/// servings `factor` and shown in `system` with kitchen fractions (IngredientFormatter). Rules:
/// - Mentions are matched like [StepLinker] (plural aware, descriptors ignored, "garlic" for "garlic cloves"), and the
///   most specific ingredient wins: "olive oil" over "oil", "bell pepper" over "black pepper", "pepper" over "bell pepper".
/// - A leading article goes ("the flour" -> "2 cups flour"); descriptors the step wrote stay ("3 cloves minced garlic").
/// - Never doubles an amount the step already gives ("add 2 cups flour", "1 tbsp of the butter").
/// - Nothing for ingredients without a quantity ("salt to taste"), and nothing for "half / the remaining / the rest of /
///   more / some" (the recipe does not say how it splits), nor for a mention that is not an addition: "until the
///   tomatoes collapse", "the egg mixture", "taste for salt", "a pot of water".
/// - Each ingredient at most once per step (its first mention). Every step shows the full recipe amount.
/// Never throws: on any error the step comes back unchanged.
abstract final class InlineAmounts {
  static InlineStep build(
    String stepText,
    List<Ingredient> ingredients, [
    double factor = 1.0,
    UnitSystem system = UnitSystem.us,
    String? section,
  ]) {
    try {
      return _buildInternal(stepText, ingredients, factor, system, section);
    } on Object {
      return InlineStep.unchanged(stepText);
    }
  }

  /// Between the number and its unit in an inserted amount ("2\u00A0cups flour"). Kotlin `NBSP` (a Char).
  static const String nbsp = '\u00A0';

  static const String _glyphs = '½⅓⅔¼¾⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚';
  static final RegExp _tokenRx =
      RegExp('(\\d+(?:[./]\\d+)?[$_glyphs]?|[$_glyphs])|([A-Za-zÀ-ÖØ-öø-ÿ]+)|([.;:!?,()–—-])');

  static const Set<String> _articles = <String>{'the', 'a', 'an', 'your'};

  /// Words a step puts between the article and the ingredient: "the minced garlic", "the softened butter".
  static const Set<String> _descriptors = <String>{
    'large', 'small', 'medium', 'fresh', 'freshly', 'ripe', 'chopped', 'minced', 'diced', 'sliced', 'softened',
    'melted', 'cold', 'warm', 'hot', 'unsalted', 'salted', 'grated', 'shredded', 'peeled', 'packed', 'beaten',
    'cubed', 'crushed', 'toasted', 'cooked', 'dried', 'whole', 'extra', 'virgin', 'finely', 'roughly', 'thinly',
    'lightly', 'sifted', 'drained', 'rinsed', 'halved', 'quartered', 'prepared', 'room', 'temperature',
  };

  static const Set<String> _numberWords = <String>{
    'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve', 'dozen',
    'both',
  };

  /// "half the flour", "the remaining butter", "the rest of the sugar": a part, so no number.
  static const Set<String> _partWords = <String>{
    'half', 'remaining', 'rest', 'remainder', 'reserved', 'leftover', 'another', 'more', 'some', 'third',
    'quarter', 'portion', 'other', 'each',
  };

  /// "until the tomatoes collapse", "when the butter foams": describing, not adding.
  static const Set<String> _conditionWords = <String>{
    'until', 'when', 'once', 'while', 'if', 'after', 'before', 'unless', 'as',
  };

  /// Right before the mention: "taste for salt", "adjust the salt", "without the cream".
  static const Set<String> _notAddingBefore = <String>{'for', 'adjust', 'taste', 'without', 'no', 'extra'};

  /// Right after the mention: it is something made from the ingredient.
  static const Set<String> _notAddingAfter = <String>{
    'mixture', 'batter', 'dough', 'mix', 'juice', 'zest', 'liquid', 'dripping', 'fat', 'skin', 'edge', 'water',
    'seed', 'shell', 'peel', 'rind', 'pit', 'core', 'stem',
    // Review 0.2.10: a compound the recipe does not list ("the egg whites" with "3 eggs" read "3 eggs whites",
    // "the tomato paste" with "3 tomatoes", "the garlic powder" with garlic cloves, "the bread crumbs").
    'white', 'yolk', 'wash', 'paste', 'powder', 'crumb', 'flake', 'sauce', 'cheese', 'stock', 'broth', 'oil',
    'salt', 'pepper', 'cream', 'sugar', 'puree', 'purée',
  };

  /// Seasonings a step names bare ("season with salt and pepper") that an ingredient with one of these words in front
  /// is NOT: "garlic salt", "1 red bell pepper", "1 jalapeño pepper". Unlike "olive oil" for "the oil", the bare word
  /// never stands for them (it means the salt / black pepper, usually listed "to taste").
  static const Map<String, Set<String>> _kindQualifiers = <String, Set<String>>{
    'pepper': <String>{
      'bell', 'cayenne', 'chili', 'chile', 'jalapeno', 'jalapeño', 'poblano', 'serrano', 'habanero', 'sweet', 'banana',
    },
    'salt': <String>{'garlic', 'onion', 'celery', 'seasoned', 'seasoning'},
  };

  /// Words that, written in the STEP right before an ingredient word and not part of the matched name, name a different
  /// ingredient: "stir in brown sugar" with only "1 cup sugar" must not become "brown 1 cup sugar".
  static const Set<String> _foodModifiers = <String>{
    'brown', 'powdered', 'granulated', 'confectioner', 'sweet', 'sour', 'ice', 'bell', 'garlic', 'onion', 'celery',
    'cream', 'peanut', 'almond', 'coconut', 'sesame', 'olive', 'vegetable', 'canola', 'heavy', 'whipping', 'kosher',
    'sea', 'black', 'white', 'red', 'green', 'yellow', 'light', 'dark', 'baby', 'cherry', 'plum', 'roma', 'cheddar',
    'parmesan', 'mozzarella', 'chicken', 'beef', 'pork', 'tomato', 'lemon', 'lime', 'orange', 'apple', 'maple',
    'cayenne', 'chili', 'chile', 'jalapeno', 'jalapeño', 'smoked', 'sharp', 'evaporated', 'condensed', 'skim',
    'buttermilk', 'rice', 'wine', 'cider', 'balsamic', 'soy', 'fish', 'corn', 'potato', 'cake', 'bread', 'pastry',
    'whole', 'wheat', 'egg', 'goat', 'feta', 'ricotta', 'cottage', 'swiss', 'monterey', 'jack', 'blue',
  };

  /// Heads too generic to stand for one ingredient when the step names them bare: "simmer the sauce".
  static const Set<String> _ambiguousHeads = <String>{
    'sauce', 'mixture', 'paste', 'powder', 'seasoning', 'dressing', 'glaze', 'juice',
  };

  /// After an ingredient word used as a verb: "flour the pan", "salt the water", "butter a dish".
  // Not "a" / "an": "whisk in the flour and sugar a little at a time" is an addition, not a verb.
  static const Set<String> _verbObjects = <String>{'the', 'your', 'each', 'both', 'it', 'them'};

  static const Set<String> _clauseEnds = <String>{'.', ';', ':', '!', '?'};

  /// Container-ish last words: "garlic cloves" is mentioned as "garlic" (same idea as StepLinker).
  static const Set<String> _genericHeads = <String>{
    'extract', 'clove', 'leaf', 'sprig', 'stalk', 'fillet', 'piece', 'slice',
  };
  static const Set<String> _stopHeads = <String>{'and', 'or', 'of', 'the', 'a', 'with', 'for', 'to', 'in'};

  static Set<String> _qualifiersOf(String head) => _kindQualifiers[head] ?? const <String>{};

  static InlineStep _buildInternal(
    String text,
    List<Ingredient> ingredients,
    double factor,
    UnitSystem system,
    String? section,
  ) {
    if (text.kotlinIsBlank || ingredients.isEmpty) return InlineStep.unchanged(text);
    final List<_Tok> toks = <_Tok>[
      for (final RegExpMatch m in _tokenRx.allMatches(text))
        _Tok(
          m.group(1) != null
              ? _Kind.num
              : m.group(2) != null
                  ? _Kind.word
                  : _Kind.punct,
          m.start,
          m.end,
          m.group(0)!,
        ),
    ];
    if (toks.isEmpty) return InlineStep.unchanged(text);

    // Key forms per ingredient: the full key, plus the key without a generic last word ("garlic clove" -> "garlic").
    final List<List<List<String>>> keys = <List<List<String>>>[
      for (final Ingredient ing in ingredients) _keyForms(StepLinker.tokens(GroceryMerger.keyOf(ing.name))),
    ];
    final List<String> amountTexts = <String>[
      for (final Ingredient ing in ingredients) ing.amount == null ? '' : _amountText(ing, factor, system),
    ];

    // 1. Every place an ingredient's head word appears, with how much of its name matched just before it.
    final List<_Mention> mentions = <_Mention>[];
    for (int p = 0; p < toks.length; p++) {
      final _Tok t = toks[p];
      if (t.kind != _Kind.word) continue;
      final List<_Candidate> cands = <_Candidate>[];
      int longest = 0;
      for (int i = 0; i < ingredients.length; i++) {
        _Candidate? best;
        final List<List<String>> forms = keys[i];
        for (int k = 0; k < forms.length; k++) {
          final List<String> key = forms[k];
          if (key.last != t.norm) continue;
          int l = 1;
          while (l < key.length &&
              p - l >= 0 &&
              toks[p - l].kind == _Kind.word &&
              toks[p - l].norm == key[key.length - 1 - l]) {
            l++;
          }
          // Hyphenated words ("all-purpose") tokenise as words separated by "-": walk over the hyphen too.
          l = _extendOverHyphens(toks, p, key, l);
          final _Candidate c =
              _Candidate(i, key.length, l, section != null && ingredients[i].section == section, k > 0);
          // "salt" is not "garlic salt", "the sauce" is not "tomato sauce" (review 0.2.10).
          if (l < key.length &&
              (key.take(key.length - l).any(_qualifiersOf(key.last).contains) || _ambiguousHeads.contains(key.last))) {
            continue;
          }
          if (best == null || _better(c, best)) best = c;
        }
        if (best != null) {
          cands.add(best);
          longest = math.max(longest, best.matched);
        }
      }
      if (cands.isEmpty) continue;
      final int first = _firstTokenOf(toks, p, longest);
      mentions.add(_Mention(p, first, cands));
    }
    if (mentions.isEmpty) return InlineStep.unchanged(text);

    // 2. Longer matches own their words: "chicken broth" hides the "chicken" inside it.
    final List<_Mention> accepted = <_Mention>[];
    final Comparator<_Mention> byLength =
        compareByDescending<_Mention>((_Mention it) => it.headTok - it.firstTok).thenBy((_Mention it) => it.headTok);
    for (final _Mention m in sortedWith(mentions, byLength)) {
      if (!accepted.any((_Mention a) => m.firstTok <= a.headTok && a.firstTok <= m.headTok)) accepted.add(m);
    }
    sortBy(accepted, (_Mention it) => it.headTok);

    // 3. Write the amounts in, first mention of each ingredient only.
    final Set<int> consumed = <int>{};
    final Set<int> partHeads = <int>{};
    final Set<int> verbHeads = <int>{};
    final List<(InlineEdit, int)> edits = <(InlineEdit, int)>[];
    for (final _Mention m in accepted) {
      final List<_Candidate> ranked = sortedWith(
        m.candidates,
        (_Candidate a, _Candidate b) => _better(a, b)
            ? -1
            : _better(b, a)
                ? 1
                : 0,
      );
      final _Candidate top = ranked.first;
      final Iterable<_Candidate> tied = ranked.where((_Candidate it) => !_better(top, it) && !_better(it, top));
      if (tied.map((_Candidate it) => amountTexts[it.index]).toSet().length > 1) continue; // "the oil" with olive and sesame oil
      final int idx = top.index;
      if (consumed.contains(idx)) continue;
      final String amountText = amountTexts[idx];

      final _Tok? after = _getOrNull(toks, m.headTok + 1);
      if (after != null && after.kind == _Kind.word && _notAddingAfter.contains(after.norm)) continue;

      // Walk left over descriptors, then an article.
      int j = m.firstTok - 1;
      int insertTok = m.firstTok;
      while (j >= 0 && toks[j].kind == _Kind.word && _descriptors.contains(toks[j].lower)) {
        insertTok = j;
        j--;
      }
      int articleTok = -1;
      if (j >= 0 && toks[j].kind == _Kind.word && _articles.contains(toks[j].lower)) {
        articleTok = j;
        j--;
      }

      if (_alreadyHasAmount(toks, j)) {
        consumed.add(idx);
        continue;
      }
      if (j >= 0 && toks[j].kind == _Kind.word && toks[j].lower == 'of' && articleTok < 0) continue; // "a pot of water"
      if (j >= 0 && toks[j].kind == _Kind.word && _notAddingBefore.contains(toks[j].lower)) continue;
      // "half the flour", "the remaining butter", "the rest of the sugar", "another egg": a part, so no number.
      // Only inside this ingredient's own phrase ("In another bowl, whisk the eggs" still gets "2 eggs"), and a
      // bare item joined on ("half the flour and sugar") shares it.
      final bool isPart = _isPartBefore(toks, j) ||
          (articleTok < 0 && insertTok == m.firstTok && _joinedToOneOf(toks, j, partHeads));
      if (isPart) {
        partHeads.add(m.headTok);
        consumed.add(idx);
        continue;
      }
      // A word of the step's that is not part of the ingredient's name sits in front: "the brown sugar" with
      // "1 cup sugar", "the sweet potatoes" with "3 potatoes", "Parmesan cheese". Writing the amount in would split
      // the name ("the brown 1 cup sugar"), and it is a different ingredient anyway.
      if (articleTok < 0 &&
          j >= 0 &&
          toks[j].kind == _Kind.word &&
          (_qualifiersOf(toks[m.headTok].norm).contains(toks[j].norm) ||
              _foodModifiers.contains(toks[j].norm) ||
              (j - 1 >= 0 && toks[j - 1].kind == _Kind.word && _articles.contains(toks[j - 1].lower)) ||
              (KotlinChar.isUpperCase(toks[j].surface.codeUnitAt(0)) &&
                  j - 1 >= 0 &&
                  !(toks[j - 1].kind == _Kind.punct && _clauseEnds.contains(toks[j - 1].surface))))) {
        continue;
      }
      // The ingredient used as a verb: "Flour the pan", "Butter and flour a dish", "Salt the water".
      if (articleTok < 0 && insertTok == m.firstTok) {
        final bool clauseStart = j < 0 || (toks[j].kind == _Kind.punct && _clauseEnds.contains(toks[j].surface));
        final _Tok? next = _getOrNull(toks, m.headTok + 1);
        final bool objectNext = next != null && next.kind == _Kind.word && _verbObjects.contains(next.lower);
        // "Butter and flour a pan": the second verb is joined to the first.
        final bool joinedVerb = _joinedToOneOf(toks, j, verbHeads);
        if (clauseStart || objectNext || joinedVerb) {
          verbHeads.add(m.headTok);
          continue;
        }
      }
      if (_lookBack(toks, j, _conditionWords, stopAtComma: true)) continue;
      if (amountText.isEmpty) continue;

      consumed.add(idx);
      final int start = articleTok >= 0 ? toks[articleTok].start : toks[insertTok].start;
      final _Tok head = toks[m.headTok];
      final Ingredient ing = ingredients[idx];
      // "Add the garlic" with "4 garlic cloves": the count is of cloves, so say so ("4 garlic cloves").
      final String headWord = top.trimmed && ing.unit == null && _isNullOrBlank(ing.unitText)
          ? '${head.surface} ${_lastWord(ing.name) ?? ''}'
          : _agreeingHead(head.surface, ing, factor);
      final String middle = text.substring(toks[insertTok].start, head.start);
      // A no-break space keeps "½ cup" together, so the big text never wraps between the number and its unit.
      edits.add((InlineEdit(start, head.end, '${amountText.replaceAll(' ', nbsp)} $middle$headWord'), idx));
    }
    if (edits.isEmpty) return InlineStep.unchanged(text);

    final StringBuffer sb = StringBuffer();
    final List<InlineAmount> amounts = <InlineAmount>[];
    int pos = 0;
    for (final (InlineEdit e, int idx) in sortedBy<(InlineEdit, int)>(edits, ((InlineEdit, int) it) => it.$1.start)) {
      // Java's StringBuilder.append(text, pos, e.start) throws when pos > e.start; substring throws a RangeError.
      sb.write(text.substring(pos, e.start));
      final int s = sb.length;
      sb.write(e.replacement);
      amounts.add(InlineAmount(s, sb.length, idx));
      pos = e.end;
    }
    sb.write(text.substring(pos, text.length));
    return InlineStep(
      text,
      sb.toString(),
      List<InlineAmount>.unmodifiable(amounts),
      List<InlineEdit>.unmodifiable(
        sortedBy<InlineEdit>(edits.map(((InlineEdit, int) it) => it.$1), (InlineEdit it) => it.start),
      ),
    );
  }

  /// Kotlin's `buildList { ... }` of key forms for one ingredient.
  static List<List<String>> _keyForms(List<String> full) {
    final List<List<String>> out = <List<String>>[];
    if (full.isNotEmpty && !_stopHeads.contains(full.last)) out.add(full);
    if (full.length > 1 && _genericHeads.contains(full.last) && !_stopHeads.contains(full[full.length - 2])) {
      out.add(full.dropLast(1));
    }
    return out;
  }

  /// `runCatching { IngredientFormatter.display(ing, factor, system).amountText.trim() }.getOrDefault("")`.
  static String _amountText(Ingredient ing, double factor, UnitSystem system) {
    try {
      return IngredientFormatter.display(ing, factor, system).amountText.kotlinTrim();
    } on Object {
      return '';
    }
  }

  static _Tok? _getOrNull(List<_Tok> toks, int index) => index >= 0 && index < toks.length ? toks[index] : null;

  static bool _isNullOrBlank(String? s) => s == null || s.kotlinIsBlank;

  /// More name matched first, then the step's own section, then fewer unmatched name words ("pepper" over "bell pepper").
  static bool _better(_Candidate a, _Candidate b) {
    if (a.matched != b.matched) return a.matched > b.matched;
    if (a.sameSection != b.sameSection) return a.sameSection;
    final int ua = a.keyTokens - a.matched;
    final int ub = b.keyTokens - b.matched;
    return ua < ub;
  }

  /// Words matched so far count tokens; a hyphen between two key words ("all-purpose") is skipped over.
  static int _extendOverHyphens(List<_Tok> toks, int p, List<String> key, int matched) {
    int l = matched;
    int q = _firstTokenOf(toks, p, l) - 1;
    while (l < key.length &&
        q - 1 >= 0 &&
        toks[q].kind == _Kind.punct &&
        toks[q].surface == '-' &&
        toks[q - 1].kind == _Kind.word &&
        toks[q - 1].norm == key[key.length - 1 - l]) {
      l++;
      q -= 2;
      while (l < key.length && q >= 0 && toks[q].kind == _Kind.word && toks[q].norm == key[key.length - 1 - l]) {
        l++;
        q--;
      }
    }
    return l;
  }

  /// Token index of the first word of a match [matched] words long ending at [p] (hyphens in between allowed).
  static int _firstTokenOf(List<_Tok> toks, int p, int matched) {
    int words = 1;
    int q = p;
    while (words < matched && q - 1 >= 0) {
      q--;
      if (toks[q].kind == _Kind.word) words++;
    }
    return q;
  }

  /// "2 cups (of) flour", "the 2 eggs", "1 tbsp of the butter", "two eggs": the step already says how much.
  static bool _alreadyHasAmount(List<_Tok> toks, int from) {
    int j = from;
    if (j >= 0 && toks[j].kind == _Kind.word && toks[j].lower == 'of') j--;
    // "1 (14 oz) can": skip a closed parenthesis.
    if (j >= 0 && toks[j].surface == ')') {
      while (j >= 0 && toks[j].surface != '(') {
        j--;
      }
      j--;
    }
    bool sawUnit = false;
    if (j >= 0 && toks[j].kind == _Kind.word && _isUnit(toks[j].surface)) {
      sawUnit = true;
      j--;
      if (j >= 0 && toks[j].surface == ')') {
        while (j >= 0 && toks[j].surface != '(') {
          j--;
        }
        j--;
      }
    }
    if (j < 0) return false;
    final _Tok t = toks[j];
    // "a cup of the flour", "an ounce of the cheese": "a" counts as one only in front of a unit.
    return t.kind == _Kind.num ||
        (t.kind == _Kind.word && (_numberWords.contains(t.lower) || sawUnit && (t.lower == 'a' || t.lower == 'an')));
  }

  /// "half [the]", "the remaining", "the rest of [the]", "some of", "another", "more" right in front of the mention.
  static bool _isPartBefore(List<_Tok> toks, int j) {
    if (j < 0 || toks[j].kind != _Kind.word) return false;
    if (_partWords.contains(toks[j].lower)) return true;
    return toks[j].lower == 'of' && j - 1 >= 0 && toks[j - 1].kind == _Kind.word && _partWords.contains(toks[j - 1].lower);
  }

  /// For a bare mention after "and" / "or" / "," / ", and": the head token of the item it is joined to.
  static int? _joinedTo(List<_Tok> toks, int j) {
    if (j < 0) return null;
    final _Tok t = toks[j];
    final bool joiner =
        (t.kind == _Kind.word && (t.lower == 'and' || t.lower == 'or')) || (t.kind == _Kind.punct && t.surface == ',');
    if (!joiner) return null;
    int k = j - 1;
    if (k >= 0 && toks[k].kind == _Kind.punct && toks[k].surface == ',') k--;
    return k >= 0 && toks[k].kind == _Kind.word ? k : null;
  }

  /// Kotlin `joinedTo(toks, j)?.let { it in heads } == true`.
  static bool _joinedToOneOf(List<_Tok> toks, int j, Set<int> heads) {
    final int? k = _joinedTo(toks, j);
    return k != null && heads.contains(k);
  }

  static bool _isUnit(String word) =>
      (UnitConverter.parseUnit(word) != null && word.length > 1) || FreeUnits.isFreeUnit(word);

  /// Any of [words] earlier in the same clause (up to 8 tokens back). Clauses end at . ; : ! ? and "then".
  static bool _lookBack(List<_Tok> toks, int from, Set<String> words, {required bool stopAtComma}) {
    int j = from;
    int seen = 0;
    while (j >= 0 && seen < 8) {
      final _Tok t = toks[j];
      if (t.kind == _Kind.punct && (_clauseEnds.contains(t.surface) || stopAtComma && t.surface == ',')) return false;
      if (t.kind == _Kind.word) {
        if (t.lower == 'then') return false;
        if (stopAtComma && t.lower == 'and') return false;
        if (words.contains(t.lower)) return true;
      }
      seen++;
      j--;
    }
    return false;
  }

  /// Count nouns without a unit follow the number: "the tomato" with "3 tomatoes" -> "3 tomatoes", "the eggs" with
  /// "1 egg" -> "1 egg". Unit amounts ("3 lb tomatoes", "2 cups flour") keep the step's word.
  static String _agreeingHead(String stepWord, Ingredient ing, double factor) {
    if (ing.unit != null || !_isNullOrBlank(ing.unitText)) return stepWord;
    final Amount? amount = ing.amount;
    if (amount == null) return stepWord;
    final double value = (amount.max ?? amount.min) * factor;
    final bool plural = value > 1.0 + 1e-6;
    final String lower = stepWord.kotlinLowercase();
    final String sing = GroceryMerger.singular(lower);
    final bool stepIsPlural = sing != lower;
    if (plural == stepIsPlural) return stepWord;
    final String? ingWord = _lastWord(ing.name);
    final String? ingLower = ingWord?.kotlinLowercase();
    final String replacement;
    if (ingLower != null &&
        GroceryMerger.singular(ingLower) == sing &&
        (GroceryMerger.singular(ingLower) != ingLower) == plural) {
      replacement = ingLower;
    } else if (plural) {
      replacement = _pluralOf(sing);
    } else {
      replacement = sing;
    }
    return KotlinChar.isUpperCase(stepWord.codeUnitAt(0)) ? replacement.replaceFirstCharUppercase() : replacement;
  }

  static final RegExp _notNameLetter = RegExp('[^A-Za-zÀ-ÖØ-öø-ÿ]+');

  static String? _lastWord(String name) =>
      name.kotlinTrim().kotlinSplit(_notNameLetter).lastWhereOrNull((String it) => it.isNotEmpty)?.kotlinLowercase();

  static String _pluralOf(String word) {
    if (word.endsWith('s') || word.endsWith('x') || word.endsWith('ch') || word.endsWith('sh') || word.endsWith('o')) {
      return '${word}es';
    }
    if (word.endsWith('y') && word.length > 1 && !'aeiou'.contains(word[word.length - 2])) {
      return '${word.dropLast(1)}ies';
    }
    return '${word}s';
  }
}
