// Todd's change (1.0.21): "Adapt to my preferences" (was "modify for a diet"; reworded: no diet claims). The `adapt`
// AI kind (one use), its payload, the app's own check of the answer on top of the server's (functions
// lib/aiGuards.js adaptProblem), the before/after review lines and the NEW copy it is saved as. The original recipe is
// never changed.
//
// Unlike Clean up, swaps are the point: ingredients, amounts and steps may all change, and the number of lines too.
// What is still refused, as on the server: an empty rewrite, and any diet or allergy word (FoodClaims) the original
// recipe did not already have, in the title, the lines or the list of changes. The cook's own preferences ("No
// dairy", "Vegetarian swap") are not part of that baseline, so asking for a swap never lets a claim through.
//
// Todd's change (1.0.22): the answer starts with a verdict (adaptable / partly / not, functions lib/aiKinds.js), the
// one-time disclaimer ([disclaimerText], version [disclaimerVersion]) and the banner every saved copy carries: a fixed
// first line of its notes ([bannerText]), so it travels with sync and .coquina exports with no new field.
import 'package:collection/collection.dart';

import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show IngredientParser;
import '../search/diet_tags.dart';
import 'clean_up.dart' show CleanUpLogic, CleanedText, LineChange;
import 'organize.dart';
import 'recipe_text_guard.dart';

/// Todd's change (1.0.22): what the model judged before rewriting.
enum AdaptVerdict { adaptable, partly, not }

/// Todd's change (1.0.22): a checked adapt answer. [text] is empty for [AdaptVerdict.not]; [unmet] = the preferences a
/// "partly" answer could not meet; [saveToken] = what Save sends back so the server charges the one use then.
final class AdaptAnswer {
  const AdaptAnswer(this.verdict, this.text, {this.unmet = const <String>[], this.reason = '', this.saveToken});

  final AdaptVerdict verdict;
  final CleanedText text;
  final List<String> unmet;
  final String reason;
  final String? saveToken;

  /// Paid only when saved (the server gave the use back and holds [saveToken]).
  bool get paysOnSave => verdict == AdaptVerdict.partly;
}

abstract final class AdaptLogic {
  /// Todd's change (1.0.21): the suggestion chips. Plain words; none of them is a diet name with a promise.
  static const List<String> suggestions = <String>[
    'No dairy',
    // Todd's change (1.0.28): "Make these common ones, dairy free gluten free, vegan etc". Worded as swaps, never as
    // a promise about the result (the server still refuses any added diet claim).
    'No gluten',
    'No eggs',
    'Vegetarian swap',
    'Vegan swap',
    'Less spicy',
    'No mushrooms',
    'Use chicken instead of beef',
  ];

  /// Todd's change (1.0.22): Todd's exact words, shown once before the first Adapt (and again when [disclaimerVersion]
  /// changes) and in a box on the review. functions config.js ADAPT_DISCLAIMER holds the same text: change both and
  /// bump the version on both.
  static const String disclaimerText = 'Adapted recipes are created automatically as a convenience. They may miss '
      'ingredients, substitutions or cross-contact. Do not rely on them for food allergies, intolerances or medical '
      'diets. Always check every label and ingredient yourself.';
  static const int disclaimerVersion = 1;

  /// Todd's change (1.0.22): the first line of every saved copy's notes; the recipe page shows it as a banner.
  static const String bannerText = '$bannerBold $bannerRest';
  static const String bannerBold = 'Auto-adapted.';
  static const String bannerRest = 'Not for allergies or medical diets. Check every ingredient.';

  static const String titleSuffix = ' (adapted)';

  /// At most this many preferences, each at most [maxPreferenceChars] long (the rest is cut).
  static const int maxPreferences = 8;
  static const int maxPreferenceChars = 120;

  /// Same limit as Clean up: a longer recipe would likely run out of time on the server.
  static const int maxPayloadChars = CleanUpLogic.maxPayloadChars;

  /// The preferences to send: trimmed, blank and repeated ones (any case) left out, at most [maxPreferences].
  static List<String> preferences(Iterable<String> picked) {
    final List<String> out = <String>[];
    final Set<String> seen = <String>{};
    for (final String raw in picked) {
      String p = raw.kotlinTrim().replaceAll(RegExp(r'\s+'), ' ');
      if (p.isEmpty) continue;
      if (p.length > maxPreferenceChars) p = p.substring(0, maxPreferenceChars).kotlinTrim();
      if (!seen.add(p.kotlinLowercase())) continue;
      out.add(p);
      if (out.length == maxPreferences) break;
    }
    return List<String>.unmodifiable(out);
  }

  static bool hasText(Recipe recipe) => CleanUpLogic.hasText(recipe);

  /// `{"title", "ingredients", "steps", "preferences"}` (functions lib/aiKinds.js `adapt`).
  static String payload(Recipe recipe, List<String> preferences) => kotlinJsonEncode(<String, Object?>{
        'title': recipe.title,
        'ingredients': CleanUpLogic.ingredientLines(recipe),
        'steps': CleanUpLogic.stepLines(recipe),
        'preferences': preferences,
      });

  static bool tooLong(Recipe recipe, List<String> preferences) => payload(recipe, preferences).length > maxPayloadChars;

  /// Todd's change (1.0.22): `{"token"}` for the `adaptsave` kind.
  static String savePayload(String token) => kotlinJsonEncode(<String, Object?>{'token': token});

  static AiAnswer<AdaptAnswer> parse(Recipe recipe, String text) {
    final Map<String, Object?>? obj = AiJson.parseObject(text);
    if (obj == null) return const AiAnswerRefused('unreadable');
    if (AiJson.isStub(obj)) return AiAnswer.stub;
    List<String> lines(List<String> l) => <String>[
          for (final String it in l)
            if (it.kotlinTrim() case final String t when t.isNotEmpty) t,
        ];
    // Todd's change (1.0.22): a 1.0.21 server sends no verdict (it charged when asked): read as "adaptable".
    final AdaptVerdict verdict = switch (obj['verdict']) {
      'partly' => AdaptVerdict.partly,
      'not' => AdaptVerdict.not,
      _ => AdaptVerdict.adaptable,
    };
    final String reason = (AiJson.text(obj, 'reason') ?? '').kotlinTrim();
    if (verdict == AdaptVerdict.not) {
      return AiAnswerOk<AdaptAnswer>(
          AdaptAnswer(verdict, const CleanedText('', <String>[], <String>[], <String>[]), reason: reason));
    }
    final String? title = AiJson.text(obj, 'title');
    final List<String>? ingredients = AiJson.texts(obj, 'ingredients');
    final List<String>? steps = AiJson.texts(obj, 'steps');
    final List<String>? changes = AiJson.texts(obj, 'changes');
    if (title == null || ingredients == null || steps == null || changes == null) {
      return const AiAnswerRefused('unreadable');
    }
    final List<String> unmet = lines(AiJson.texts(obj, 'unmetPreferences') ?? const <String>[]);
    final Object? token = obj['saveToken'];
    final AiAnswer<CleanedText> checked =
        check(recipe, CleanedText(title.kotlinTrim(), lines(ingredients), lines(steps), lines(changes)));
    return switch (checked) {
      AiAnswerOk<CleanedText>(:final CleanedText value) => AiAnswerOk<AdaptAnswer>(AdaptAnswer(
          verdict,
          value,
          unmet: List<String>.unmodifiable(unmet),
          reason: reason,
          saveToken: token is String && token.isNotEmpty ? token : null,
        )),
      final AiAnswerRefused r => r,
      final AiAnswerStub s => s,
    };
  }

  /// The app's own check. Swaps are allowed; an empty rewrite or a new diet / allergy word is refused.
  static AiAnswer<CleanedText> check(Recipe recipe, CleanedText answer) {
    if (answer.title.kotlinIsBlank) return const AiAnswerRefused('title');
    if (recipe.ingredients.isNotEmpty && answer.ingredients.isEmpty) return const AiAnswerRefused('ingredients');
    if (recipe.steps.isNotEmpty && answer.steps.isEmpty) return const AiAnswerRefused('steps');
    // " . " keeps the lines apart, so words from two lines never join into one claim ("dairy" / "free").
    final String original =
        <String>[recipe.title, ...CleanUpLogic.ingredientLines(recipe), ...CleanUpLogic.stepLines(recipe)].join(' . ');
    final String rewritten =
        <String>[answer.title, ...answer.ingredients, ...answer.steps, ...answer.changes].join(' . ');
    if (FoodClaims.adds(original, rewritten)) return const AiAnswerRefused('diet or allergy word');
    return AiAnswerOk<CleanedText>(answer);
  }

  /// The review, line by line: the title, then ingredients and steps paired by position. A line only on one side
  /// shows against "(none)". Unchanged lines are left out.
  static List<LineChange> diff(Recipe recipe, CleanedText adapted) {
    final List<LineChange> out = <LineChange>[];
    void pair(List<String> a, List<String> b) {
      for (int i = 0; i < a.length || i < b.length; i++) {
        final String before = i < a.length ? a[i] : '';
        final String after = i < b.length ? b[i] : '';
        if (before != after) out.add(LineChange(before, after));
      }
    }

    if (recipe.title != adapted.title) out.add(LineChange(recipe.title, adapted.title));
    pair(CleanUpLogic.ingredientLines(recipe), adapted.ingredients);
    pair(CleanUpLogic.stepLines(recipe), adapted.steps);
    return List<LineChange>.unmodifiable(out);
  }

  static String copyTitle(String title) {
    final String t = title.kotlinTrim();
    return t.endsWith(titleSuffix.kotlinTrim()) ? t : '$t$titleSuffix';
  }

  /// The notes of the saved copy: Todd's change (1.0.22) the banner line first, then what was asked (a record of the
  /// request, never a promise about the result), what could not be changed, what changed, then the original's notes.
  static String copyNotes(Recipe original, List<String> preferences, CleanedText adapted,
          {List<String> unmet = const <String>[]}) =>
      <String>[
        bannerText,
        <String>[
          'Made from "${original.title}". You asked for: ${preferences.join(', ')}.',
          if (unmet.isNotEmpty) 'Not changed: ${unmet.join(', ')}.',
        ].join('\n'),
        if (adapted.changes.isNotEmpty) <String>['What changed:', for (final String c in adapted.changes) '- $c'].join('\n'),
        if (original.notes.kotlinIsNotBlank) notesWithoutBanner(original.notes),
      ].join('\n\n');

  /// Todd's change (1.0.22): the notes start with the banner line (an adapted copy, wherever it was made).
  static bool hasBanner(String notes) {
    final String first = notes.trimLeft().split('\n').first.trim();
    return first == bannerText;
  }

  /// The notes without the banner line (and the blank lines after it); unchanged when there is none.
  static String notesWithoutBanner(String notes) {
    if (!hasBanner(notes)) return notes;
    final List<String> lines = notes.trimLeft().split('\n');
    return lines.skip(1).join('\n').trimLeft();
  }

  /// A NEW recipe (blank id: the repository gives it one): never the original overwritten. Its own rating, favorite,
  /// cook count and Simplify version start empty, and the original's diet tags are not carried over (the copy's
  /// ingredients changed, and a tag must never read as a promise about it). Photo and source stay.
  static Recipe copy(Recipe original, List<String> preferences, CleanedText adapted,
          {List<String> unmet = const <String>[]}) =>
      Recipe(
        '',
        copyTitle(adapted.title),
        description: original.description,
        photo: original.photo,
        photoRef: original.photoRef,
        prepMinutes: original.prepMinutes,
        cookMinutes: original.cookMinutes,
        totalMinutes: original.totalMinutes,
        servings: original.servings,
        yieldText: original.yieldText,
        sourceUrl: original.sourceUrl,
        sourceName: original.sourceName,
        ingredients: List<Ingredient>.unmodifiable(
            <Ingredient>[for (final String line in adapted.ingredients) IngredientParser.parse(line)]),
        steps: List<Step>.unmodifiable(<Step>[for (final String line in adapted.steps) Step(line)]),
        tags: List<String>.unmodifiable(original.tags.whereNot(DietTags.isDiet)),
        courses: original.courses,
        notes: copyNotes(original, preferences, adapted, unmet: unmet),
        boxId: original.boxId,
      );
}
