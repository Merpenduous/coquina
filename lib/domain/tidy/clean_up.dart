// Port of domain/tidy/CleanUp.kt: "Clean up recipes", the `tidy` AI kind (one recipe per use), its payload, the app's
// own guard on top of the server's, and applying an accepted answer.
//
// Regex notes (Kotlin on JDK 21 is the source of truth, as in recipe_text_guard.dart):
// - The step-numbering pattern is Kotlin IGNORE_CASE, which on the JVM is CASE_INSENSITIVE | UNICODE_CASE: "step"
//   also matches 'ſ' for s and `[a-z]` also matches 'ſ', the Kelvin sign, 'İ' and 'ı'. Dart's `caseSensitive: false`
//   cannot do exactly that, so those letters are spelled as classes ([_ci], [_letter]) and matched case-sensitively.
//   Java `\s` is [JavaRegex.whitespace] (ASCII only).
// - `\p{L}`, `\p{N}` and `\p{M}` need `unicode: true`; both engines then step over code points, so a supplementary
//   letter is one letter. Dart's Unicode tables are newer than JDK 21's (Unicode 15.0): a character assigned or
//   recategorised later could count differently.
// - The apostrophe pattern `(?<=\p{L})['’](?=\p{L})` is applied by hand ([_dropApostrophes]): java.util.regex runs
//   that lookbehind over ONE char, so a supplementary letter before the apostrophe (a surrogate pair) does not count,
//   while Dart's lookbehind would read the whole code point. The lookahead reads a whole code point in both.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show IngredientParser;
import 'organize.dart';
import 'recipe_text_guard.dart';

/// A checked rewrite of one recipe's text. Same number of lines as the original, every number kept.
@immutable
final class CleanedText {
  const CleanedText(this.title, this.ingredients, this.steps, this.changes);

  final String title;
  final List<String> ingredients;
  final List<String> steps;
  final List<String> changes;

  CleanedText copyWith({String? title, List<String>? ingredients, List<String>? steps, List<String>? changes}) =>
      CleanedText(title ?? this.title, ingredients ?? this.ingredients, steps ?? this.steps, changes ?? this.changes);

  @override
  bool operator ==(Object other) =>
      other is CleanedText &&
      other.title == title &&
      const ListEquality<String>().equals(other.ingredients, ingredients) &&
      const ListEquality<String>().equals(other.steps, steps) &&
      const ListEquality<String>().equals(other.changes, changes);

  @override
  int get hashCode => Object.hash(title, const ListEquality<String>().hash(ingredients),
      const ListEquality<String>().hash(steps), const ListEquality<String>().hash(changes));

  @override
  String toString() => 'CleanedText(title=$title, ingredients=${kotlinToString(ingredients)}, '
      'steps=${kotlinToString(steps)}, changes=${kotlinToString(changes)})';
}

/// One line the review shows: what it says now and what it would say.
@immutable
final class LineChange {
  const LineChange(this.before, this.after);

  final String before;
  final String after;

  LineChange copyWith({String? before, String? after}) => LineChange(before ?? this.before, after ?? this.after);

  @override
  bool operator ==(Object other) => other is LineChange && other.before == before && other.after == after;

  @override
  int get hashCode => Object.hash(before, after);

  @override
  String toString() => 'LineChange(before=$before, after=$after)';
}

/// Kotlin `[a-z]` under IGNORE_CASE: ASCII letters plus 'ſ', the Kelvin sign, 'İ' and 'ı'.
const String _letter = JavaRegex.ignoreCaseLetter;

/// [fragment] (lower-case ASCII letters) with each letter matched as Kotlin's IGNORE_CASE does.
String _ci(String fragment) => JavaRegex.ignoreCase(fragment);

/// "Clean up recipes": the `tidy` AI kind (one recipe per use), its payload, the app's own guard, and applying it.
abstract final class CleanUpLogic {
  /// Kotlin `MAX_PAYLOAD_CHARS`. A longer recipe would likely run out of time on the server, so it is left out
  /// before an AI use is spent.
  static const int maxPayloadChars = 12000;

  static List<String> ingredientLines(Recipe recipe) =>
      <String>[for (final Ingredient it in recipe.ingredients) it.raw.kotlinIsBlank ? it.name : it.raw];

  static List<String> stepLines(Recipe recipe) => <String>[for (final Step it in recipe.steps) it.text];

  /// `{"title":...,"ingredients":[...],"steps":[...]}` exactly as kotlinx prints it.
  static String payload(Recipe recipe) => kotlinJsonEncode(<String, Object?>{
        'title': recipe.title,
        'ingredients': ingredientLines(recipe),
        'steps': stepLines(recipe),
      });

  /// Todd's change (1.0.38): batch Clean up (`tidybatch`): `{"recipes":[{"id":"r0","title",...},...]}`. The ids are
  /// the recipes' places in [recipes] ("r0", "r1", ...), so no recipe id leaves the phone.
  static String batchPayload(List<Recipe> recipes) => kotlinJsonEncode(<String, Object?>{
        'recipes': <Object?>[
          for (int i = 0; i < recipes.length; i++)
            <String, Object?>{
              'id': 'r$i',
              'title': recipes[i].title,
              'ingredients': ingredientLines(recipes[i]),
              'steps': stepLines(recipes[i]),
            },
        ],
      });

  static bool hasText(Recipe recipe) => recipe.ingredients.isNotEmpty || recipe.steps.isNotEmpty;

  static bool tooLong(Recipe recipe) => payload(recipe).length > maxPayloadChars;

  static AiAnswer<CleanedText> parse(Recipe recipe, String text) {
    final Map<String, Object?>? obj = AiJson.parseObject(text);
    if (obj == null) return const AiAnswerRefused('unreadable');
    if (AiJson.isStub(obj)) return AiAnswer.stub;
    final String? title = AiJson.text(obj, 'title');
    if (title == null) return const AiAnswerRefused('unreadable');
    final List<String>? ingredients = AiJson.texts(obj, 'ingredients');
    if (ingredients == null) return const AiAnswerRefused('unreadable');
    final List<String>? steps = AiJson.texts(obj, 'steps');
    if (steps == null) return const AiAnswerRefused('unreadable');
    final List<String>? changes = AiJson.texts(obj, 'changes');
    if (changes == null) return const AiAnswerRefused('unreadable');
    return check(
      recipe,
      CleanedText(
        title.kotlinTrim(),
        <String>[for (final String it in ingredients) it.kotlinTrim()],
        <String>[for (final String it in steps) it.kotlinTrim()],
        <String>[
          for (final String it in changes)
            if (it.kotlinTrim() case final String t when t.isNotEmpty) t,
        ],
      ),
    );
  }

  /// The app's own guard, on top of the server's. Refuses the whole answer when a line or a number went missing. An
  /// ingredient line that gained or lost a food word ("salt" -> "salt and pepper", baking soda -> baking powder), or
  /// a step that says something else ([sameStep]), keeps its original text. The model's own list of changes is only
  /// passed on when every line of it was kept. Throws where [RecipeNumbers] throws (Kotlin does too).
  static AiAnswer<CleanedText> check(Recipe recipe, CleanedText answer) {
    if (recipe.title.kotlinIsBlank != answer.title.kotlinIsBlank) return const AiAnswerRefused('title');
    if (!RecipeNumbers.same(recipe.title, answer.title) || !FoodClaims.same(recipe.title, answer.title)) {
      return const AiAnswerRefused('title');
    }
    final List<String> ing = ingredientLines(recipe);
    final List<String> steps = stepLines(recipe);
    final String? ingredientProblem = _problem(ing, answer.ingredients, false);
    if (ingredientProblem != null) return AiAnswerRefused(ingredientProblem);
    final String? stepProblem = _problem(steps, answer.steps, true);
    if (stepProblem != null) return AiAnswerRefused(stepProblem);
    final String original = <String>[recipe.title, ...ing, ...steps].join(' . ');
    if (FoodClaims.adds(original, answer.changes.join(' . '))) return const AiAnswerRefused('diet or allergy word');
    final Set<String> foods = <String>{for (final String line in ing) ..._foodWords(line)};
    final List<String> kept = <String>[
      for (int i = 0; i < answer.ingredients.length; i++)
        sameFood(ing[i], answer.ingredients[i]) ? answer.ingredients[i] : ing[i],
    ];
    final List<String> keptSteps = <String>[
      for (int i = 0; i < answer.steps.length; i++)
        sameStep(steps[i], answer.steps[i], foods) ? answer.steps[i] : steps[i],
    ];
    final List<String> changes = const ListEquality<String>().equals(kept, answer.ingredients) &&
            const ListEquality<String>().equals(keptSteps, answer.steps)
        ? answer.changes
        : const <String>[];
    return AiAnswerOk<CleanedText>(answer.copyWith(ingredients: kept, steps: keptSteps, changes: changes));
  }

  static final RegExp _numberingRx = RegExp(
    '^(?:${_ci('step')}${JavaRegex.whitespace}*(\\d{1,3})${JavaRegex.whitespace}*[.):-]?'
    '|(\\d{1,3})${JavaRegex.whitespace}*[.):])(?:${JavaRegex.whitespace}+|(?=$_letter))',
  );

  /// "2. Mix" as the second line, without its numbering; null when the line carries none. Kotlin `internal`.
  @visibleForTesting
  static String? withoutNumbering(String line, int index) {
    final String s = RecipeNumbers.plain(line).kotlinTrim();
    final RegExpMatch? m = _numberingRx.firstMatch(s);
    if (m == null) return null;
    final String g1 = m[1] ?? '';
    final int? n = int.tryParse(g1.isEmpty ? (m[2] ?? '') : g1);
    return n == index + 1 ? s.substring(m.end) : null;
  }

  static final RegExp _notNormWord = RegExp('[^\\p{L}\\p{N}½⅓⅔¼¾⅛⅜⅝⅞]+', unicode: true);

  static String _norm(String s) =>
      RecipeNumbers.plain(s).kotlinLowercase().replaceAll(_notNormWord, ' ').kotlinTrim();

  static String? _problem(List<String> before, List<String> after, bool steps) {
    if (before.length != after.length) return 'line count';
    bool allNumbered = before.length > 1;
    for (int i = 0; allNumbered && i < before.length; i++) {
      if (withoutNumbering(before[i], i) == null) allNumbered = false;
    }
    final List<String> originals = <String>[for (final String it in before) _norm(it)];
    for (int i = 0; i < before.length; i++) {
      if (before[i].kotlinIsBlank != after[i].kotlinIsBlank) return 'blank line';
      final String? bare = (steps || allNumbered) ? withoutNumbering(before[i], i) : null;
      if (!RecipeNumbers.same(before[i], after[i]) && !(bare != null && RecipeNumbers.same(bare, after[i]))) {
        return 'number';
      }
      if (!FoodClaims.same(before[i], after[i])) return 'diet or allergy word';
      final String now = _norm(after[i]);
      if (now.isNotEmpty && now != originals[i]) {
        for (int j = 0; j < originals.length; j++) {
          if (j != i && originals[j] == now) return 'moved line';
        }
      }
    }
    return null;
  }

  /// Words that say nothing about which food it is. ("or" does: butter or oil is not butter and oil.)
  static const Set<String> _filler = <String>{
    'a', 'an', 'the', 'of', 'and', 'about', 'approximately', 'approx', 'plus', 'to', 'for', 'in', 'with', 'into', //
    'step', 'then', 'it', 'is', 'are', 'be', 'at',
  };

  /// Short forms and what they stand for. Anything else that merely starts alike (egg / eggplant) is another food.
  static const Map<String, String> _abbreviations = <String, String>{
    'choc': 'chocolate', 'pkg': 'package', 'pkgs': 'package', 'pkt': 'packet', 'lg': 'large', 'lrg': 'large', //
    'sm': 'small', 'med': 'medium', 'veg': 'vegetable', 'marg': 'margarine', 'parm': 'parmesan', 'mozz': 'mozzarella',
    'worc': 'worcestershire', 'conf': 'confectioner', 'powd': 'powdered', 'gran': 'granulated', 'mayo': 'mayonnaise',
    'chix': 'chicken', 'env': 'envelope', 'ctn': 'carton', 'btl': 'bottle', 'evap': 'evaporated', 'cond': 'condensed',
    'refrig': 'refrigerated', 'reg': 'regular', 'temp': 'temperature', 'opt': 'optional', 'till': 'until',
    'til': 'until', 'xtra': 'extra',
  };

  /// Real words one typo apart: swapping one for another is never a spelling fix.
  static const Set<String> _realWords = <String>{
    'butter', 'batter', 'bitter', 'custard', 'mustard', 'sherry', 'cherry', 'berry', 'pasta', 'paste', 'chive', //
    'chile', 'boiled', 'broiled', 'boil', 'broil', 'roast', 'toast', 'roasted', 'toasted', 'steak', 'steam',
    'steamed', 'shallot', 'scallop', 'riced', 'diced', 'sliced', 'peach', 'bread', 'breaded', 'cream', 'creamed',
    'beans', 'beats', 'bacon', 'baked', 'flour', 'floured', 'flower', 'walnut', 'chestnut', 'grated', 'stewed',
    'stirred', 'clove', 'olive', 'onion', 'lemon', 'melon', 'grape', 'grate', 'sweet', 'wheat', 'white', 'whole',
    'heavy', 'light',
  };

  static final RegExp _letters = RegExp(r'\p{L}+', unicode: true);

  static Iterable<String> _letterRuns(String s) => _letters.allMatches(s).map((RegExpMatch m) => m[0]!);

  static List<String> _foodWords(String line) => <String>[
        for (final String it in _letterRuns(RecipeNumbers.plain(line).kotlinLowercase()))
          if (it.length > 1 &&
              !_filler.contains(it) &&
              !RecipeNumbers.unitOf.containsKey(it) &&
              !RecipeNumbers.words.containsKey(it))
            GroceryMerger.singular(it),
      ];

  /// Nearly the same word: a fixed spelling, or the long form of an abbreviation ("choc" / "chocolate").
  static bool _sameWord(String a, String b) {
    if (a == b) return true;
    if ((_abbreviations[a] ?? a) == (_abbreviations[b] ?? b)) return true;
    if (_realWords.contains(a) && _realWords.contains(b)) return false;
    final (String short, String long) = a.length <= b.length ? (a, b) : (b, a);
    // Salted and unsalted, sweetened and unsweetened, bone and boneless: alike in letters, not the same food.
    if (long.startsWith('un') && long.removePrefix('un') == short) return false;
    if (long.endsWith('less') && long.removeSuffix('less') == short) return false;
    final int allowed = long.length >= 8
        ? 2
        : long.length >= 5
            ? 1
            : 0;
    return RecipeNumbers.editDistance(short, long) <= allowed;
  }

  static List<String> _units(String line) => <String>[
        for (final String it in _letterRuns(RecipeNumbers.plain(line).kotlinLowercase()))
          if (RecipeNumbers.unitOf[it] case final String unit) unit,
      ];

  /// The same food words in the same order ("salt ... sugar" is not "sugar ... salt"). Kotlin `internal`.
  @visibleForTesting
  static bool sameFood(String before, String after) {
    final List<String> b = _foodWords(after);
    // A misspelled unit ("tabelspoons") reads as a food word on one side only: it is a unit the new line gained.
    final List<String> gained = _units(after);
    for (final String it in _units(before)) {
      gained.remove(it);
    }
    int at = 0;
    for (final String w in _foodWords(before)) {
      if (at < b.length && _sameWord(w, b[at])) {
        at++;
      } else {
        final String? unit = gained.firstWhereOrNull((String it) => RecipeNumbers.misspelled(w, it));
        if (unit == null) return false;
        gained.remove(unit);
      }
    }
    return at == b.length;
  }

  /// Words that decide how a step is cooked. Their forms ("boiling", "don't") are brought together by [_cookingWord].
  static const Set<String> _cooking = <String>{
    'no', 'not', 'never', 'without', 'until', 'unless', 'before', 'after', 'low', 'medium', 'high', 'warm', 'cold', //
    'hot', 'boil', 'simmer', 'broil', 'bake', 'roast', 'fry', 'grill', 'saute', 'steam', 'poach', 'raw', 'cooked',
    'pink', 'cover', 'uncover', 'drain', 'chill', 'freeze', 'refrigerate', 'preheat', 'optional', 'or',
  };

  static String? _cookingWord(String word) {
    final String w = switch (word) {
      'dont' || 'cannot' || 'cant' || 'wont' || 'shouldnt' || 'isnt' => 'not',
      'till' || 'til' || 'untill' || 'untl' => 'until',
      'med' => 'medium',
      'sauté' || 'sautéed' || 'sautéing' => 'saute',
      'opt' => 'optional',
      'fried' => 'fry',
      'frozen' || 'froze' => 'freeze',
      _ => word,
    };
    if (_cooking.contains(w)) return w;
    final List<String> stems = <String>[
      w.removeSuffix('ing'),
      w.removeSuffix('ed'),
      w.removeSuffix('s'),
      '${w.removeSuffix('ing')}e',
      '${w.removeSuffix('ed')}e',
      w.removeSuffix('d'),
    ];
    return stems.firstWhereOrNull(_cooking.contains);
  }

  /// An apostrophe (' or U+2019) with a letter on each side, as java.util.regex sees `(?<=\p{L})['’](?=\p{L})`.
  static final RegExp _apostropheBeforeLetter = RegExp("['\u2019](?=\\p{L})", unicode: true);
  static final RegExp _oneLetter = RegExp(r'^\p{L}$', unicode: true);

  /// Kotlin `s.replace(apostrophes, "")`. The lookbehind looks at the single UTF-16 char before the apostrophe (a
  /// surrogate is never a letter), exactly as java.util.regex does for this pattern.
  static String _dropApostrophes(String s) => s.replaceAllMapped(_apostropheBeforeLetter, (Match m) {
        final int i = m.start;
        final bool letterBefore = i > 0 && _oneLetter.hasMatch(s[i - 1]);
        return letterBefore ? '' : m[0]!;
      });

  static List<String> _cookingWords(String line) => <String>[
        for (final String it in _letterRuns(_dropApostrophes(RecipeNumbers.plain(line).kotlinLowercase())))
          if (_cookingWord(it) case final String w) w,
      ];

  /// A tidied step may lose stray text (an ad), but never gains a word, keeps its order, its cooking words (not,
  /// until, low, boil...) and every food of this recipe, and keeps at least half of what it said. Kotlin `internal`.
  @visibleForTesting
  static bool sameStep(String before, String after, Set<String> foods) {
    if (!const ListEquality<String>().equals(_cookingWords(before), _cookingWords(after))) return false;
    final List<String> a = _foodWords(_dropApostrophes(before));
    final List<String> b = _foodWords(_dropApostrophes(after));
    int at = 0;
    for (final String w in a) {
      if (at < b.length && _sameWord(w, b[at])) {
        at++;
      } else if (foods.contains(w)) {
        return false;
      }
    }
    return at == b.length && b.length * 2 >= a.length;
  }

  /// What would change, line by line, in reading order. Empty = nothing to fix.
  static List<LineChange> diff(Recipe recipe, CleanedText cleaned) {
    final List<(String, String)> pairs = <(String, String)>[
      (recipe.title, cleaned.title),
      ..._zip(ingredientLines(recipe), cleaned.ingredients),
      ..._zip(stepLines(recipe), cleaned.steps),
    ];
    return List<LineChange>.unmodifiable(<LineChange>[
      for (final (String a, String b) in pairs)
        if (a != b) LineChange(a, b),
    ]);
  }

  /// Kotlin `zip`: as long as the shorter list.
  static Iterable<(String, String)> _zip(List<String> a, List<String> b) sync* {
    for (int i = 0; i < a.length && i < b.length; i++) {
      yield (a[i], b[i]);
    }
  }

  /// Only the lines that changed are re-read; sections, step links, photo, rating and everything else stay. A
  /// Simplify version of steps that changed is dropped, as the editor does. Throws [RangeError] when [cleaned] has
  /// fewer lines than [recipe] (Kotlin throws IndexOutOfBoundsException).
  static Recipe apply(Recipe recipe, CleanedText cleaned) => recipe.copyWith(
        simplifiedSteps:
            const ListEquality<String>().equals(cleaned.steps, stepLines(recipe)) ? recipe.simplifiedSteps : null,
        title: cleaned.title.kotlinIsBlank ? recipe.title : cleaned.title,
        ingredients: List<Ingredient>.unmodifiable(<Ingredient>[
          for (int i = 0; i < recipe.ingredients.length; i++)
            _applyIngredient(recipe.ingredients[i], cleaned.ingredients[i]),
        ]),
        steps: List<Step>.unmodifiable(<Step>[
          for (int i = 0; i < recipe.steps.length; i++) _applyStep(recipe.steps[i], cleaned.steps[i]),
        ]),
      );

  static Ingredient _applyIngredient(Ingredient old, String line) =>
      line == (old.raw.kotlinIsBlank ? old.name : old.raw) ? old : IngredientParser.parse(line, old.section);

  static Step _applyStep(Step old, String line) => line == old.text
      ? old
      : old.copyWith(text: line, highlights: <String>[for (final String it in old.highlights) if (line.contains(it)) it]);

  /// The same text that was sent: false = the recipe was edited (here or on another phone) since.
  static bool sameText(Recipe a, Recipe b) =>
      a.title == b.title &&
      const ListEquality<Ingredient>().equals(a.ingredients, b.ingredients) &&
      const ListEquality<Step>().equals(a.steps, b.steps);
}
