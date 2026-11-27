// Port of domain/ai/FakeRecipeAi.kt: FakeRecipeAi (the offline, rule-based RecipeAi) and Simplifier (the rules behind
// FakeRecipeAi.simplify, the fallback used in production whenever the server AI can't help).
//
// Regex notes (the Kotlin patterns run on java.util.regex, JDK 21; these reproduce them on Dart's engine):
// - Java `\s` is ASCII only, so every `\s` is [JavaRegex.whitespace]; Java `.` (no DOTALL) is [JavaRegex.dot].
// - Java `\b` is [JavaRegex.wordBoundary] (JDK 19+: ASCII word chars, plus a nonspacing mark after a letter or digit),
//   which needs `unicode: true`.
// - Kotlin's `RegexOption.IGNORE_CASE` compiles with CASE_INSENSITIVE | UNICODE_CASE on the JVM (Kotlin adds
//   UNICODE_CASE itself). An ASCII letter then also matches 'ſ' (for s), the Kelvin sign (for k) and 'İ'/'ı' (for i),
//   'é' matches 'É', and `[A-Za-z]` adds the same four. Dart's `caseSensitive: false` cannot reproduce that set, so
//   those patterns spell every letter as a class ([_ci], [_letter]) and run case-sensitively. Kotlin's inline
//   `(?-i:[a-z])` (case-sensitive inside an IGNORE_CASE pattern) is then simply `[a-z]`.
// - Kotlin `internal` members are public: Simplifier and FakeRecipeAi.isJunk / collapse / tokens are
//   @visibleForTesting (only this file and the tests use them). MAX_CHARS / MAX_SENTENCES are maxChars /
//   maxSentences (the constant_identifier_names lint).
// - `suspend fun` is a Future; the work itself is synchronous, as in Kotlin.
import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../contracts.dart' show CleanUpResult, DetectedTimer, RecipeAi;
import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../pantry/pantry.dart' show PantryLogic;
import '../parse/parsing.dart' show StepLinker, TimerDetector;

const String _ws = JavaRegex.whitespace;
const String _wb = JavaRegex.wordBoundary;
const String _dot = JavaRegex.dot;

/// Kotlin `[A-Za-z]` under IGNORE_CASE (UNICODE_CASE): the ASCII letters plus 'ſ', the Kelvin sign, 'İ' and 'ı'.
const String _letter = JavaRegex.ignoreCaseLetter;

/// [fragment] (lower-case ASCII letters, 'é', and regex syntax without escapes or classes: `|`, `?`, `(?:`, `)`, `'`,
/// spaces) with each letter matched as Kotlin's IGNORE_CASE matches it (see the file comment).
String _ci(String fragment) => JavaRegex.ignoreCase(fragment);

/// Java `\s+`.
final RegExp _spacesRx = RegExp('$_ws+');

/// Offline, rule-based stand-in for the real AI (milestone 2+). Deterministic so it can be unit tested.
/// simplify(): rewrites the method as fewer, shorter, still separate steps (about half the count), keeping every
/// amount, time and temperature; see [Simplifier].
final class FakeRecipeAi implements RecipeAi {
  const FakeRecipeAi();

  @override
  Future<List<Step>> simplify(Recipe recipe) async => Simplifier.simplify(recipe);

  /// Todd's change (1.0.26): the kitchen rules on this phone have no bolder pass.
  @override
  Future<List<Step>?> simplifyFurther(Recipe recipe, List<Step> current, int pass) async => null;

  @override
  Future<CleanUpResult> cleanUp(Recipe recipe) async {
    final List<Ingredient> keptIngredients = List<Ingredient>.unmodifiable(<Ingredient>[
      for (final Ingredient ing in recipe.ingredients)
        if (!isJunk(ing.raw.kotlinIsBlank ? ing.name : ing.raw) && ing.name.kotlinIsNotBlank)
          ing.copyWith(
            raw: collapse(ing.raw),
            name: collapse(ing.name).trimEndChars('. ').kotlinTrim(),
            note: _nonEmpty(ing.note == null ? null : collapse(ing.note!)),
            unitText: _nonEmpty(ing.unitText == null ? null : collapse(ing.unitText!)),
          ),
    ]);
    final List<Step> keptSteps = <Step>[
      for (final Step step in recipe.steps)
        if (!isJunk(step.text)) step.copyWith(text: collapse(step.text).replaceFirstCharUppercase()),
    ];
    // Kotlin Int arithmetic (sizes never come near the 32-bit limit).
    final int removed = (recipe.ingredients.length - keptIngredients.length) + (recipe.steps.length - keptSteps.length);
    final Recipe cleaned = recipe.copyWith(
      title: collapse(recipe.title),
      description: collapse(recipe.description),
      ingredients: keptIngredients,
      steps: StepLinker.link(keptIngredients, keptSteps),
    );
    final String found =
        'Found ${_count(keptIngredients.length, 'ingredient')} and ${_count(keptSteps.length, 'step')}.';
    final String summary = removed > 0 ? 'Skipped ${_count(removed, 'line')} of ads and clutter. $found' : found;
    return CleanUpResult(cleaned, removed, summary);
  }

  @override
  Future<List<String>> suggestTags(Recipe recipe) async {
    final Set<String> have = <String>{for (final String t in recipe.tags) t.kotlinTrim().kotlinLowercase()};
    final String title = recipe.title.kotlinLowercase();
    final List<List<String>> keys = <List<String>>[
      for (final Ingredient ing in recipe.ingredients) tokens(GroceryMerger.keyOf(ing.name)),
    ];
    final String steps = recipe.steps.map((Step it) => it.text).join(' ').kotlinLowercase();
    bool anyKey(Set<String> words) => keys.any((List<String> k) => k.any(words.contains));
    bool titleHas(List<String> words) => words.any((String w) => _titleWordRx(w).hasMatch(title));
    final bool hasMeat = anyKey(_meat);
    final List<String> out = <String>[];
    if (anyKey(const <String>{'flour'}) && (_bakeRx.hasMatch(steps) || titleHas(const <String>['bake']))) {
      out.add('Baking');
    }
    if (titleHas(const <String>['soup', 'stew'])) out.add('Soups');
    if (titleHas(const <String>['cookie', 'cake', 'brownie', 'bread pudding', 'chocolate', 'pie', 'cupcake']) ||
        anyKey(const <String>{'chocolate'})) {
      out.add('Dessert');
    }
    final int? total = recipe.effectiveTotalMinutes;
    if (total != null && total <= 30) out.add('Under 30');
    if (recipe.ingredients.isNotEmpty && !hasMeat) out.add('Vegetarian');
    if (hasMeat) out.add('Dinner');
    if (titleHas(const <String>[
      'breakfast', 'pancake', 'waffle', 'omelet', 'omelette', 'frittata', 'scramble', 'french toast', 'granola', 'egg',
    ])) {
      out.add('Breakfast');
    }
    // filter, then distinct() (a LinkedHashSet keeps the first of each), then take(3).
    return List<String>.unmodifiable(
      <String>{for (final String it in out) if (!have.contains(it.kotlinLowercase())) it}.take(3),
    );
  }

  @override
  Future<String?> substitute(String ingredientName) async {
    final String lower = ingredientName.kotlinLowercase();
    if (_freshRx.hasMatch(lower) && _herbRxs.any((RegExp rx) => rx.hasMatch(lower))) {
      return 'Use 1 tsp dried for each 1 tbsp fresh.';
    }
    for (final (String key, String text) in _substitutes) {
      if (PantryLogic.matches(key, ingredientName)) return text;
    }
    return null;
  }

  static String _count(int n, String word) => n == 1 ? '1 $word' : '$n ${word}s';

  /// Kotlin `?.takeIf { it.isNotEmpty() }`.
  static String? _nonEmpty(String? s) => s == null || s.isEmpty ? null : s;

  // ---- companion object ----

  static const Set<String> _junk = <String>{
    'advertisement', 'ad', 'ads', 'jump to recipe', 'jump to video', 'print recipe', 'print', 'pin', 'pin it',
    'pin recipe', 'rate this recipe', 'watch the video', 'save recipe', 'save', 'share', 'skip to content',
  };

  /// Kotlin `internal`.
  @visibleForTesting
  static bool isJunk(String text) {
    final String k = collapse(text).kotlinLowercase().trimEndChars('.!: ').kotlinTrim();
    return k.isEmpty || _junk.contains(k) || k.startsWith('advertisement');
  }

  /// Kotlin `internal`: no-break spaces become spaces, runs of Java `\s` one space, then Kotlin `trim()`.
  @visibleForTesting
  static String collapse(String text) => text.replaceAll('\u00A0', ' ').replaceAll(_spacesRx, ' ').kotlinTrim();

  /// Kotlin `internal`: lower-cased words of [text] (letters a-z and à-ÿ only). Unlike StepLinker.tokens, no
  /// singular.
  @visibleForTesting
  static List<String> tokens(String text) => List<String>.unmodifiable(
        text.kotlinLowercase().kotlinSplit(_notWordRx).where((String it) => it.isNotEmpty),
      );

  static final RegExp _notWordRx = RegExp('[^a-zà-ÿ]+');

  static const Set<String> _meat = <String>{
    'chicken', 'beef', 'pork', 'sausage', 'bacon', 'turkey', 'ham', 'lamb', 'fish', 'salmon', 'tuna',
    'shrimp', 'anchovy', 'steak', 'prosciutto', 'pancetta', 'chorizo', 'cod', 'tilapia', 'veal', 'crab',
    'lobster', 'scallop', 'clam', 'mussel',
  };
  static const List<String> _herbs = <String>[
    'basil', 'parsley', 'thyme', 'rosemary', 'oregano', 'dill', 'cilantro', 'sage', 'mint', 'tarragon', 'herb',
  ];
  static const List<(String, String)> _substitutes = <(String, String)>[
    ('self-rising flour', 'Use 1 cup all-purpose flour plus 1½ tsp baking powder and ¼ tsp salt for each cup.'),
    ('cake flour', 'Use 1 cup all-purpose flour minus 2 tbsp, plus 2 tbsp cornstarch, for each cup.'),
    ('brown sugar', 'Use 1 cup white sugar plus 1 tbsp molasses for each cup.'),
    ('buttermilk', 'Stir 1 tbsp lemon juice into 1 cup milk and let it stand 5 minutes.'),
    ('heavy cream', 'Melt ¼ cup butter into ¾ cup milk for each cup (for cooking, not whipping).'),
    ('sour cream', 'Use the same amount of plain yogurt.'),
    ('baking powder', 'Use ¼ tsp baking soda plus ½ tsp cream of tartar for each tsp.'),
    ('butter', 'Use ¾ cup oil for each cup of butter, or the same amount of margarine.'),
    ('egg', 'Use 1 tbsp ground flax plus 3 tbsp water for each egg; let it sit 5 minutes.'),
    ('honey', 'Use the same amount of maple syrup.'),
    ('wine', 'Use the same amount of broth plus a splash of vinegar.'),
  ];

  /// Kotlin `Regex("\\bbak(e|es|ed|ing)\\b|\\boven\\b")`.
  static final RegExp _bakeRx = RegExp('${_wb}bak(e|es|ed|ing)$_wb|${_wb}oven$_wb', unicode: true);

  /// Kotlin `Regex("\\bfresh\\b")`.
  static final RegExp _freshRx = RegExp('${_wb}fresh$_wb', unicode: true);

  /// Kotlin `Regex("\\b$it")` for each herb.
  static final List<RegExp> _herbRxs = <RegExp>[for (final String h in _herbs) RegExp('$_wb$h', unicode: true)];

  /// Kotlin `Regex("(?<![a-z])$it")` (built per call there; cached here, the words are fixed literals).
  static final Map<String, RegExp> _titleRxs = <String, RegExp>{};
  static RegExp _titleWordRx(String word) => _titleRxs[word] ??= RegExp('(?<![a-z])$word');
}

/// Kotlin `Simplifier.Kind`.
enum _Kind { prep, add, cook, finish, other }

/// Kotlin `Simplifier.Out`.
final class _Out {
  const _Out(this.text, this.section, this.kind, [this.detail, this.highlights = const <String>[]]);

  final String text;
  final String? section;
  final _Kind kind;
  final String? detail;
  final List<String> highlights;
}

/// The rules behind [FakeRecipeAi.simplify], used whenever the server AI can't help. Same idea as the server prompt
/// (Todd 2026-11-23: "take all the steps and rewrite them, and reduce the number of steps... I don't want 11 long
/// winded steps just being 11 short ones"), done deterministically:
///
/// 1. Shorten every step: drop filler ("Next,", "Make sure to", "(see note)"), standardise temperatures
///    ("350 degrees F" -> "350°F") and times ("10 minutes" -> "10 min"). Numbers are never removed.
/// 2. Combine adjacent closely related steps (preheat + first prep, consecutive additions/mixing, consecutive cooking,
///    consecutive finishing), then any short neighbours, until the count is about half ([targetCount]).
///
/// Each combined step stays short ([maxChars], [maxSentences]); a combination that would exceed that is skipped.
/// Never more steps than the original, never fewer than 2 when the original has 4+, never across sections, and the
/// order and every word of cooking content (amounts, temperatures, times, food-safety lines) is kept.
///
/// Kotlin `internal object`: public here, for the tests.
@visibleForTesting
abstract final class Simplifier {
  /// Kotlin `MAX_CHARS`.
  static const int maxChars = 200;

  /// Kotlin `MAX_SENTENCES`.
  static const int maxSentences = 2;

  /// About half, rounded up; at least 2 once the original has 4+ steps; 1-2 step recipes keep their count.
  static int targetCount(int n) {
    if (n <= 2) return n;
    if (n == 3) return 2;
    // Kotlin Int: `n + 1` wraps at Int.MAX_VALUE.
    return math.max(2, toInt32(n + 1) ~/ 2);
  }

  static List<Step> simplify(Recipe recipe) {
    final List<Ingredient> ings = recipe.ingredients;
    final List<_Out> outs = <_Out>[];
    for (final Step s in recipe.steps) {
      final String text = shorten(s.text);
      if (text.isEmpty) continue;
      outs.add(_Out(text, s.section, _kindOf(text), s.detail, s.highlights.where(text.contains).toList()));
    }
    if (outs.isEmpty) return const <Step>[];
    final int target = targetCount(recipe.steps.length);
    // Pass 1: only closely related neighbours. Pass 2: any short neighbours in the same section.
    for (final bool strict in const <bool>[true, false]) {
      while (outs.length > target) {
        int best = -1;
        int bestLen = intMaxValue;
        for (int i = 0; i < outs.length - 1; i++) {
          final _Out a = outs[i];
          final _Out b = outs[i + 1];
          if (a.section != b.section || (strict && !_related(a.kind, b.kind))) continue;
          final String joined = join(a.text, b.text);
          if (joined.length > maxChars || sentences(joined) > maxSentences) continue;
          if (joined.length < bestLen) {
            best = i;
            bestLen = joined.length;
          }
        }
        if (best < 0) break;
        final _Out a = outs[best];
        final _Out b = outs[best + 1];
        // listOfNotNull(a.detail, b.detail).flatMap { split(", ") }.map { trim() }.filter { isNotEmpty() }
        //     .distinct().joinToString(", ").takeIf { isNotEmpty() }
        final String detail = <String>{
          for (final String? d in <String?>[a.detail, b.detail])
            if (d != null)
              for (final String part in d.kotlinSplit(', '))
                if (part.kotlinTrim() case final String t when t.isNotEmpty) t,
        }.join(', ');
        outs[best] = _Out(
          join(a.text, b.text),
          a.section,
          a.kind == _Kind.prep ? b.kind : a.kind,
          detail.isNotEmpty ? detail : null,
          <String>[...a.highlights, ...b.highlights],
        );
        outs.removeAt(best + 1);
      }
    }

    final List<Step> finalSteps = <Step>[
      for (final _Out out in outs)
        Step(
          out.text,
          section: out.section,
          detail: out.detail,
          // (out.highlights + timers).filter { out.text.contains(it) }.distinct()
          highlights: List<String>.unmodifiable(<String>{
            for (final String h in <String>[
              ...out.highlights,
              for (final DetectedTimer t in TimerDetector.find(out.text)) out.text.substring(t.start, t.endExclusive),
            ])
              if (out.text.contains(h)) h,
          }),
        ),
    ];
    final List<Step> linked = StepLinker.link(ings, <Step>[
      for (final Step it in finalSteps) it.copyWith(text: '${it.text} ${it.detail ?? ''}'),
    ]);
    return List<Step>.unmodifiable(<Step>[
      for (int idx = 0; idx < finalSteps.length; idx++)
        finalSteps[idx].copyWith(ingredientRefs: linked[idx].ingredientRefs),
    ]);
  }

  // ---- 1. shorten ----

  /// Kotlin IGNORE_CASE: `^(?:(?:next|then|...|once that'?s done)\s*,?\s+)+`.
  static final RegExp _leadingFillerRx = RegExp(
    "^(?:(?:${_ci("next|then|now|finally|first|lastly|after that|afterwards|to begin|to start|once done|"
        "when done|once that'?s done")})$_ws*,?$_ws+)+",
  );

  /// Kotlin IGNORE_CASE: `\b(?:be sure to|make sure (?:to|you)|...|simply|please)\s+`.
  static final RegExp _fillerRx = RegExp(
    "$_wb(?:${_ci("be sure to|make sure (?:to|you)|don'?t forget to|you(?:'ll| will) want to|go ahead and|simply|"
        "please")})$_ws+",
    unicode: true,
  );

  /// Kotlin IGNORE_CASE: `\s*\((?:see|check)\s+(?:the\s+)?(?:recipe\s+)?notes?(?:\s+(?:above|below))?\)`.
  static final RegExp _seeNoteRx = RegExp(
    '$_ws*\\((?:${_ci('see|check')})$_ws+(?:${_ci('the')}$_ws+)?(?:${_ci('recipe')}$_ws+)?${_ci('notes?')}'
    '(?:$_ws+(?:${_ci('above|below')}))?\\)',
  );

  /// Kotlin IGNORE_CASE: `(\d)\s*(?:°\s*|degrees?\s+|deg\.?\s+)`, the part the two scales share.
  static final String _degrees = '(\\d)$_ws*(?:°$_ws*|${_ci('degrees?')}$_ws+|${_ci('deg')}\\.?$_ws+)';

  /// Kotlin IGNORE_CASE: `...(?:F\b|fahrenheit\b)`.
  static final RegExp _fahrenheitRx = RegExp(
    '$_degrees(?:${_ci('f')}$_wb|${_ci('fahrenheit')}$_wb)',
    unicode: true,
  );

  /// Kotlin IGNORE_CASE: `...(?:C\b|celsius\b|centigrade\b)`.
  static final RegExp _celsiusRx = RegExp(
    '$_degrees(?:${_ci('c')}$_wb|${_ci('celsius')}$_wb|${_ci('centigrade')}$_wb)',
    unicode: true,
  );

  /// Kotlin `\b(\d{3})\s?F\b` (case-sensitive).
  static final RegExp _bareFRx = RegExp('$_wb(\\d{3})$_ws?F$_wb', unicode: true);

  /// Kotlin IGNORE_CASE: `(\d)\s*degrees?\b(?!\s*[FC])` (`[FC]` folds to f, F, c, C only).
  static final RegExp _bareDegreesRx = RegExp('(\\d)$_ws*${_ci('degrees?')}$_wb(?!$_ws*[fFcC])', unicode: true);

  /// Kotlin `TIME_NUM`.
  static const String _timeNum = '(\\d|[½¼¾⅓⅔⅛])';

  // An abbreviation's dot is dropped only mid-sentence ("20 min. or until golden"); when it also ends the sentence
  // ("Bake 25 mins. Let cool.") it is kept, or the two sentences would run together.
  /// Kotlin `ABBR_DOT`, `(?:\.(?=\s+(?-i:[a-z])))?`: the `(?-i:...)` part is case-sensitive, so plain `[a-z]`.
  static const String _abbrDot = '(?:\\.(?=$_ws+[a-z]))?';

  /// Kotlin IGNORE_CASE: `TIME_NUM\s*-?\s*(?:minutes?|mins?ABBR_DOT)(?![A-Za-z])`.
  static final RegExp _minutesRx =
      RegExp('$_timeNum$_ws*-?$_ws*(?:${_ci('minutes?')}|${_ci('mins?')}$_abbrDot)(?!$_letter)');

  /// Kotlin IGNORE_CASE: `TIME_NUM\s*-?\s*(?:hours?|hrs?ABBR_DOT)(?![A-Za-z])`.
  static final RegExp _hoursRx =
      RegExp('$_timeNum$_ws*-?$_ws*(?:${_ci('hours?')}|${_ci('hrs?')}$_abbrDot)(?!$_letter)');

  /// Kotlin IGNORE_CASE: `TIME_NUM\s*-?\s*(?:seconds?|secs?ABBR_DOT)(?![A-Za-z])`.
  static final RegExp _secondsRx =
      RegExp('$_timeNum$_ws*-?$_ws*(?:${_ci('seconds?')}|${_ci('secs?')}$_abbrDot)(?!$_letter)');

  /// Same cooking content in fewer words. Never removes a number.
  static String shorten(String raw) {
    String s = FakeRecipeAi.collapse(raw);
    if (s.isEmpty) return s;
    s = s.kotlinReplace(_seeNoteRx, '');
    s = s.kotlinReplace(_leadingFillerRx, '');
    s = s.kotlinReplace(_fillerRx, '');
    s = s
        .kotlinReplace(_fahrenheitRx, r'$1°F')
        .kotlinReplace(_celsiusRx, r'$1°C')
        .kotlinReplace(_bareFRx, r'$1°F')
        .kotlinReplace(_bareDegreesRx, r'$1°');
    s = s.kotlinReplace(_minutesRx, r'$1 min').kotlinReplace(_hoursRx, r'$1 hr').kotlinReplace(_secondsRx, r'$1 sec');
    s = FakeRecipeAi.collapse(s).replaceAll(' ,', ',').replaceAll(' .', '.');
    if (s.isEmpty) return s;
    s = s.replaceFirstCharUppercase();
    final int last = s.codeUnitAt(s.length - 1);
    if (KotlinChar.isLetterOrDigit(last) || last == 0x29 /* ) */ || last == 0xB0 /* ° */) s += '.';
    return s;
  }

  // ---- 2. combine ----

  /// Kotlin IGNORE_CASE: `^(?:preheat|heat the oven|...|set (?:out|aside)|bring .* to room temperature)\b`.
  static final RegExp _prepRx = RegExp(
    '^(?:${_ci('preheat|heat the oven|line|grease|lightly grease|butter|spray|oil|coat|set (?:out|aside)')}|'
    '${_ci('bring ')}$_dot*${_ci(' to room temperature')})$_wb',
    unicode: true,
  );

  /// Kotlin IGNORE_CASE: `^(?:add|stir in|...|put|in a\b|in another\b|in the bowl|chop|...|mash)\b`.
  static final RegExp _addRx = RegExp(
    '^(?:${_ci('add|stir in|whisk|mix|beat|combine|fold|pour|cream|sift|toss|place|put|in a')}$_wb|'
    '${_ci('in another')}$_wb|'
    '${_ci('in the bowl|chop|dice|mince|slice|cut|peel|grate|measure|melt|mash')})$_wb',
    unicode: true,
  );

  /// Kotlin IGNORE_CASE: `^(?:stir|season|...|let (?:it |them )?(?:cool|rest|stand|sit)|cool|...|adjust)\b`.
  static final RegExp _finishRx = RegExp(
    '^(?:${_ci('stir|season|serve|garnish|taste|sprinkle|top|drizzle|let (?:it |them )?(?:cool|rest|stand|sit)|cool|'
        'remove|transfer|enjoy|squeeze|adjust')})$_wb',
    unicode: true,
  );

  /// Kotlin IGNORE_CASE: `\b(?:bake|...|saut[eé]|cook|...|bring\b.*\bboil|reduce the heat|heat)\b` (`[eé]` folds to
  /// e, E, é, É).
  static final RegExp _cookRx = RegExp(
    '$_wb(?:${_ci('bake|simmer|boil|roast|fry|saut')}[eEéÉ]|${_ci('cook|grill|broil|sear|brown|bring')}$_wb$_dot*$_wb'
    '${_ci('boil|reduce the heat|heat')})$_wb',
    unicode: true,
  );

  /// Kotlin `\d\s*°`.
  static final RegExp _tempRx = RegExp('\\d$_ws*°');

  static _Kind _kindOf(String text) {
    final String t = text.kotlinTrim();
    if (t.containsIgnoreCase('preheat') || _prepRx.hasMatch(t)) return _Kind.prep;
    if (_addRx.hasMatch(t) && TimerDetector.find(t).isEmpty && !_tempRx.hasMatch(t)) return _Kind.add;
    if (_finishRx.hasMatch(t) && TimerDetector.find(t).isEmpty) return _Kind.finish;
    if (_cookRx.hasMatch(t) || TimerDetector.find(t).isNotEmpty || _tempRx.hasMatch(t)) return _Kind.cook;
    if (_addRx.hasMatch(t)) return _Kind.add;
    return _Kind.other;
  }

  /// Preheat + the first prep; consecutive additions/mixing; consecutive cooking; consecutive finishing.
  static bool _related(_Kind a, _Kind b) => switch (a) {
        _Kind.prep => b == _Kind.prep || b == _Kind.add,
        _Kind.add => b == _Kind.add,
        _Kind.cook => b == _Kind.cook,
        _Kind.finish => b == _Kind.finish,
        _Kind.other => false,
      };

  /// Kotlin `[.!?](?=\s+[A-Z0-9("“])`.
  static final RegExp _sentenceEndRx = RegExp('[.!?](?=$_ws+[A-Z0-9("\u201C])');

  static int sentences(String text) => _sentenceEndRx.allMatches(text.kotlinTrim()).length + 1;

  /// "Beat in the eggs." + "Stir in the vanilla." -> "Beat in the eggs, then stir in the vanilla." when both are one
  /// plain sentence; otherwise the two are kept as consecutive sentences.
  static String join(String a, String b) {
    final String first = a.kotlinTrimEnd();
    final String second = b.kotlinTrim();
    final bool canChain = first.endsWith('.') &&
        sentences(first) == 1 &&
        sentences(second) == 1 &&
        !first.contains(', then ') &&
        !second.contains(', then ') &&
        second.length > 1 &&
        KotlinChar.isLowerCase(second.codeUnitAt(1));
    if (canChain) return '${first.dropLast(1)}, then ${second.replaceFirstCharLowercase()}';
    final String ended = first.endsWith('.') || first.endsWith('!') || first.endsWith('?') ? first : '$first.';
    return '$ended $second';
  }
}
