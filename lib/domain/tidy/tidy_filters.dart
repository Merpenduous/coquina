// Todd's change (1.0.25): the app's half of the Clean up / Organize repair (the server's half is repairAnswer in
// functions/lib/aiGuards.js). Kept apart from CleanUpLogic and OrganizeLogic on purpose: those stay a line-for-line
// port of the frozen Kotlin code (tidy_parity_test.dart compares them with it), and these run around them.
//
// - Clean up: a line whose rewrite only changes case, spacing, punctuation or how a number or unit is spelled
//   ("1 1/2" / "1½", "T" / "tbsp") keeps its original text, so the review never offers a change that is not one.
// - Organize: one tag that reads as a diet or allergy claim, a junk tag ("If", "a", "12") or an unknown course is
//   dropped from that recipe before the answer is read, instead of refusing all 20 recipes of the batch; and a junk
//   tag the recipe already has goes when a suggestion is applied.
import 'dart:convert';

import '../model/course.dart';
import '../model/models.dart';
import 'clean_up.dart';
import 'organize.dart';
import 'recipe_text_guard.dart';

abstract final class TidyFilters {
  /// Mirrors STOP_WORDS in functions/lib/aiGuards.js.
  static const Set<String> stopWords = <String>{
    'a', 'an', 'and', 'are', 'as', 'at', 'be', 'but', 'by', 'can', 'for', 'from', 'has', 'have', 'how', 'i', 'if', //
    'in', 'into', 'is', 'it', 'its', 'no', 'not', 'of', 'on', 'or', 'so', 'than', 'that', 'the', 'then', 'this', 'to',
    'too', 'us', 'we', 'what', 'when', 'with', 'you', 'your', 'yours', 'our', 'very', 'just', 'only', 'also', 'more',
    'most', 'some', 'any', 'all', 'each', 'per', 'via', 'etc', 'misc', 'other', 'others', 'none', 'recipe', 'recipes',
  };
  static final RegExp _notLetter = RegExp(r'[^\p{L}]', unicode: true);
  static final RegExp _wordSplit = RegExp(r"[^\p{L}\p{N}']+", unicode: true);
  static final RegExp _aLetter = RegExp(r'\p{L}', unicode: true);

  /// A stop-word, a single letter, a number, an amount or punctuation: never worth keeping as a tag.
  static bool isJunkTag(String tag) {
    final String t = tag.trim();
    if (t.isEmpty) return true;
    if (t.replaceAll(_notLetter, '').length < 2) return true; // "A", "12", "1/2", "--", "3 C"
    final List<String> words = t.toLowerCase().split(_wordSplit).where((String w) => w.isNotEmpty).toList();
    return words.isNotEmpty && words.every((String w) => stopWords.contains(w) || !_aLetter.hasMatch(w));
  }

  // ------------------------------------------------------------------------------------------------- Clean up

  /// [cleaned] with every trivially edited line (and title) put back as it was. The model's list of changes is
  /// passed on only when no line was put back, since it may describe one that was.
  static CleanedText dropTrivial(Recipe recipe, CleanedText cleaned) {
    final List<String> ing = CleanUpLogic.ingredientLines(recipe);
    final List<String> steps = CleanUpLogic.stepLines(recipe);
    List<String> keep(List<String> before, List<String> after) => <String>[
          for (int i = 0; i < after.length; i++)
            i < before.length && RecipeNumbers.isTrivialEdit(before[i], after[i]) ? before[i] : after[i],
        ];
    final String title = RecipeNumbers.isTrivialEdit(recipe.title, cleaned.title) ? recipe.title : cleaned.title;
    final List<String> keptIng = keep(ing, cleaned.ingredients);
    final List<String> keptSteps = keep(steps, cleaned.steps);
    bool same(List<String> a, List<String> b) => a.length == b.length && <bool>[
          for (int i = 0; i < a.length; i++) a[i] == b[i],
        ].every((bool x) => x);
    final bool undone = title != cleaned.title || !same(keptIng, cleaned.ingredients) || !same(keptSteps, cleaned.steps);
    return CleanedText(title, keptIng, keptSteps, undone ? const <String>[] : cleaned.changes);
  }

  // ------------------------------------------------------------------------------------------------- Organize

  /// The Organize answer [text] for [batch] (ids "1".."n" by position) with claim tags, junk tags and unknown courses
  /// taken out, so OrganizeLogic.parse refuses only what cannot be repaired (ids, a missing recipe). Text that is not
  /// a JSON object with a "recipes" list is returned as it is, for parse to judge.
  static String scrubOrganizeAnswer(List<Recipe> batch, String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return text;
    }
    if (decoded is! Map<String, Object?> || decoded['recipes'] is! List<Object?>) return text;
    final Set<String> courses = <String>{for (final Course c in Course.values) c.label};
    // Todd's feedback (1.0.35): "Organize keeps stopping early". The parse (Kotlin parity) refuses a whole batch of 20
    // for one slip: an id it does not know, an id twice, or a recipe left out; two such batches in a row stop the run.
    // So the answer is repaired here first: unknown and repeated ids are dropped, and a recipe left out goes in with no
    // suggestion (it shows as nothing to change, and the next run offers it again).
    final Set<String> seen = <String>{};
    final List<Object?> recipes = <Object?>[];
    for (final Object? el in decoded['recipes']! as List<Object?>) {
      if (el is! Map<String, Object?>) continue;
      final Object? rawId = el['id'];
      final String? id = rawId is String ? rawId.trim() : (rawId is int ? '$rawId' : null);
      final int? at = id == null ? null : int.tryParse(id);
      if (at == null || at < 1 || at > batch.length || !seen.add('$at')) continue;
      final Map<String, Object?> one = _scrubOne(batch, courses, <String, Object?>{...el, 'id': '$at'});
      if (one['courses'] is! List<Object?>) one['courses'] = <Object?>[];
      if (one['tags'] is! List<Object?>) one['tags'] = <Object?>[];
      recipes.add(one);
    }
    for (int i = 1; i <= batch.length; i++) {
      if (!seen.contains('$i')) {
        recipes.add(<String, Object?>{'id': '$i', 'courses': <Object?>[], 'tags': <Object?>[], 'cuisine': ''});
      }
    }
    return jsonEncode(<String, Object?>{...decoded, 'recipes': recipes});
  }

  static Map<String, Object?> _scrubOne(List<Recipe> batch, Set<String> courses, Map<String, Object?> o) {
    final int? at = o['id'] is String ? int.tryParse(o['id']! as String) : null;
    if (at == null || at < 1 || at > batch.length) return o; // parse refuses an unknown id
    final Recipe recipe = batch[at - 1];
    final String stated = <String>[
      recipe.title,
      ...recipe.tags,
      for (final Ingredient it in recipe.ingredients) '${it.raw} . ${it.name}',
    ].join(' . ');
    bool keepTag(Object? t) => t is String && !isJunkTag(t) && !FoodClaims.adds(stated, t);
    final Map<String, Object?> out = <String, Object?>{...o};
    if (o['tags'] case final List<Object?> tags) out['tags'] = <Object?>[for (final Object? t in tags) if (keepTag(t)) t];
    if (o['cuisine'] case final String c when c.trim().isNotEmpty && !keepTag(c)) out['cuisine'] = '';
    if (o['courses'] case final List<Object?> cs) {
      out['courses'] = <Object?>[for (final Object? c in cs) if (c is String && courses.contains(c)) c];
    }
    return out;
  }

  /// OrganizeLogic.apply, then without the junk tags the recipe already had ("If").
  static Recipe applyOrganize(Recipe recipe, OrganizeSuggestion s, bool replace) {
    final Recipe next = OrganizeLogic.apply(recipe, s, replace);
    final List<String> tags = <String>[for (final String t in next.tags) if (!isJunkTag(t)) t];
    return tags.length == next.tags.length ? next : next.copyWith(tags: tags);
  }
}
