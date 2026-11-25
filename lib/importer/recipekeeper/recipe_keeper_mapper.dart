// Port of importer/recipekeeper/RecipeKeeperMapper.kt: [RecipeKeeperRecipe] -> domain [Recipe], and re-import
// detection.
//
// **Where the Recipe Keeper id lives.** [Recipe] has no "external id" field, so the id rides in `Recipe.sourceUrl`:
// - source is an http(s) link -> `https://site/page#recipekeeper=<id>`. The link still opens and shares normally (a
//   fragment is ignored by servers), and DuplicateChecker strips `#...` so the same page imported from the web still
//   matches.
// - otherwise -> `recipekeeper:<id>`. The detail screen should not offer that as a link.
// [RecipeKeeperMapper.recipeIdOf] reads both forms back. This is a stored, synced contract: keep it byte for byte.
//
// Nutrition has no field either: it is appended to `Recipe.notes` as one "Nutrition (from Recipe Keeper)" block. Only
// the first photo becomes `Recipe.photo`; the caller copies the bytes and passes the stored path.
import 'package:meta/meta.dart';

import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../file/imported_recipe_mapper.dart';
import '../text_utils.dart';
import 'recipe_keeper_importer.dart';

/// Kotlin `RecipeKeeperMapper.DuplicateReason`.
enum RecipeKeeperMapperDuplicateReason {
  sameRecipeKeeperId('SAME_RECIPE_KEEPER_ID'),
  sameTitle('SAME_TITLE');

  const RecipeKeeperMapperDuplicateReason(this.wire);

  /// The Kotlin enum name.
  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `RecipeKeeperMapper.Duplicate`.
@immutable
final class RecipeKeeperMapperDuplicate {
  const RecipeKeeperMapperDuplicate(this.existing, this.reason);

  final Recipe existing;
  final RecipeKeeperMapperDuplicateReason reason;

  @override
  bool operator ==(Object other) =>
      other is RecipeKeeperMapperDuplicate && other.existing == existing && other.reason == reason;

  @override
  int get hashCode => Object.hash(existing, reason);

  @override
  String toString() => 'Duplicate(existing=$existing, reason=$reason)';
}

/// Kotlin `RecipeKeeperMapper`.
abstract final class RecipeKeeperMapper {
  static const String markerScheme = 'recipekeeper:';
  static const String fragmentKey = 'recipekeeper=';

  static final RegExp _webLink = RegExp('^${JavaRegex.ignoreCase('https?')}://${JavaRegex.nonWhitespace}+\$');

  static String marker(String recipeId, [String? source]) {
    final String s = source?.kotlinTrim() ?? '';
    return s.kotlinMatches(_webLink) ? '${s.substringBefore('#')}#$fragmentKey$recipeId' : '$markerScheme$recipeId';
  }

  /// The Recipe Keeper id stored by [toRecipe], or null for recipes from anywhere else.
  static String? recipeIdOf(Recipe recipe) {
    final String url = recipe.sourceUrl?.kotlinTrim() ?? '';
    if (url.startsWithIgnoreCase(markerScheme)) {
      final String rest = url.substring(markerScheme.length);
      return rest.isEmpty ? null : rest;
    }
    final String frag = url.substringAfter('#', '');
    for (final String part in frag.split('&')) {
      if (part.startsWith(fragmentKey)) {
        final String id = part.removePrefix(fragmentKey);
        return id.isEmpty ? null : id;
      }
    }
    return null;
  }

  /// What the detail screen may open or share for [sourceUrl]: null for blank and for the `recipekeeper:<id>` marker
  /// (not a link), otherwise the url with a `#recipekeeper=<id>` fragment removed (other fragments are kept).
  static String? linkOf(String? sourceUrl) {
    final String? url = ImportMarkers.withoutMarker(sourceUrl)?.kotlinTrim();
    if (url == null || url.isEmpty) return null;
    if (url.startsWithIgnoreCase(markerScheme)) return null;
    final int hash = url.indexOf('#');
    if (hash < 0) return url;
    final List<String> kept = url
        .substring(hash + 1)
        .split('&')
        .where((String it) => !it.startsWith(fragmentKey))
        .where((String it) => it.isNotEmpty)
        .toList();
    final String base = url.substring(0, hash);
    return kept.isEmpty ? base : '$base#${kept.join('&')}';
  }

  /// [photo] is a local file path the caller already wrote, or null for a letter tile.
  static Recipe toRecipe(RecipeKeeperRecipe rk, {String id = '', String? photo, String boxId = myBox}) {
    final RecipeDraft d = rk.draft;
    final List<Ingredient> ingredients = <Ingredient>[
      for (int i = 0; i < d.ingredients.length; i++)
        IngredientParser.parse(d.ingredients[i], i < rk.ingredientSections.length ? rk.ingredientSections[i] : null),
    ];
    final List<Step> steps = <Step>[
      for (int i = 0; i < d.steps.length; i++)
        Step(d.steps[i], section: i < rk.stepSections.length ? rk.stepSections[i] : null),
    ];
    final String? trimmedSource = rk.source?.kotlinTrim();
    final bool sourceIsLink = trimmedSource != null && trimmedSource.kotlinMatches(_webLink);
    return Recipe(
      id,
      d.title,
      photo: photo,
      prepMinutes: d.prepMinutes,
      cookMinutes: d.cookMinutes,
      totalMinutes: d.totalMinutes,
      servings: d.servings,
      yieldText: d.yieldText,
      sourceUrl: marker(rk.recipeId, rk.source),
      // A named source ("Grandma", "Joy of Cooking") is kept as is; a link source shows as its host name.
      sourceName: sourceIsLink ? _hostOf(rk.source!) : (rk.source != null && rk.source!.kotlinIsNotBlank ? rk.source : null),
      ingredients: ingredients,
      steps: StepLinker.link(ingredients, steps),
      tags: tagsOf(rk),
      courses: coursesOf(rk),
      favorite: rk.favourite,
      rating: rk.rating >= 1 && rk.rating <= 5 ? rk.rating : null,
      notes: notesOf(rk),
      boxId: boxId,
    );
  }

  static String? _hostOf(String url) {
    final String h = url
        .kotlinTrim()
        .substringAfter('://')
        .substringBefore('/')
        .substringBefore('?')
        .substringBefore('#')
        .substringAfterLast('@')
        .substringBefore(':')
        .kotlinLowercase()
        .removePrefix('www.');
    return h.isEmpty ? null : h;
  }

  /// Course then categories, title case, no blanks, no repeats (ignoring case). Values that are one of our [Course]s
  /// (see [courseOf]) go to [coursesOf] instead and are NOT repeated here as tags.
  static List<String> tagsOf(RecipeKeeperRecipe rk) {
    final Set<String> seen = <String>{};
    final List<String> out = <String>[];
    for (final String it in <String>[if (rk.course != null) rk.course!, ...rk.categories]) {
      if (courseOf(it) != null) continue;
      final String t = titleCase(it.kotlinTrim());
      if (t.isNotEmpty && seen.add(t.kotlinLowercase())) out.add(t);
    }
    return out;
  }

  /// recipeCourse + recipeCategory values that name one of our courses, in [Course] order.
  static List<Course> coursesOf(RecipeKeeperRecipe rk) => Course.normalize(<Course>[
        for (final String it in <String>[if (rk.course != null) rk.course!, ...rk.categories])
          if (courseOf(it) case final Course c) c,
      ]);

  static final Map<String, Course> _courseWords = <String, Course>{
    'breakfast': Course.breakfast,
    'lunch': Course.lunch,
    for (final String it in const <String>['dinner', 'main', 'main dish', 'main course', 'entree', 'entrée']) it: Course.dinner,
    for (final String it in const <String>['snack', 'snacks', 'appetizer', 'appetizers']) it: Course.snacks,
  };

  static final RegExp _spaces = RegExp('${JavaRegex.whitespace}+');

  /// Recipe Keeper's course / category text -> our [Course], ignoring case and extra spaces: breakfast; lunch;
  /// dinner / main / main dish / main course / entree / entrée -> Dinner; snack(s) / appetizer(s) -> Snacks.
  /// Anything else (dessert, side dish, brunch...) is not a course and stays a tag.
  static Course? courseOf(String value) =>
      _courseWords[value.kotlinTrim().kotlinSplit(_spaces).join(' ').kotlinLowercase()];

  @visibleForTesting
  static String titleCase(String text) => text
      .kotlinSplit(_spaces)
      .where((String it) => it.isNotEmpty)
      .map((String word) => word
          .split('-')
          .map((String part) => TextUtils.replaceFirstCharTitlecase(part.kotlinLowercase()))
          .join('-'))
      .join(' ');

  static const Map<String, String> _nutritionLabels = <String, String>{
    'ServingSize': 'Serving size',
    'Calories': 'Calories',
    'TotalFat': 'Total fat',
    'SaturatedFat': 'Saturated fat',
    'Cholesterol': 'Cholesterol',
    'Sodium': 'Sodium',
    'TotalCarbohydrate': 'Carbohydrate',
    'DietaryFiber': 'Fiber',
    'Sugars': 'Sugars',
    'Protein': 'Protein',
  };

  static String notesOf(RecipeKeeperRecipe rk) {
    final String? nutrition = nutritionLine(rk.nutrition);
    return <String>[rk.notes.kotlinTrim(), nutrition ?? ''].where((String it) => it.isNotEmpty).join('\n\n');
  }

  @visibleForTesting
  static String? nutritionLine(Map<String, String> nutrition) {
    if (nutrition.isEmpty) return null;
    final List<String> known = <String>[
      for (final MapEntry<String, String> e in _nutritionLabels.entries)
        if (nutrition[e.key] case final String v) '${e.value} $v',
    ];
    final List<String> other = <String>[
      for (final MapEntry<String, String> e in nutrition.entries)
        if (!_nutritionLabels.containsKey(e.key)) '${e.key} ${e.value}',
    ];
    final List<String> parts = <String>[...known, ...other].where((String it) => it.kotlinIsNotBlank).toList();
    return parts.isEmpty ? null : 'Nutrition (from Recipe Keeper): ${parts.join(' · ')}';
  }

  // --- re-imports -----------------------------------------------------------------------------------

  /// Same Recipe Keeper id first (a re-import), then the same normalised title (made by hand or from the web).
  static RecipeKeeperMapperDuplicate? findDuplicate(RecipeKeeperRecipe rk, List<Recipe> existing) {
    for (final Recipe it in existing) {
      if (recipeIdOf(it) == rk.recipeId) {
        return RecipeKeeperMapperDuplicate(it, RecipeKeeperMapperDuplicateReason.sameRecipeKeeperId);
      }
    }
    final String title = normaliseTitle(rk.title);
    if (title.isEmpty) return null;
    for (final Recipe it in existing) {
      if (normaliseTitle(it.title) == title) {
        return RecipeKeeperMapperDuplicate(it, RecipeKeeperMapperDuplicateReason.sameTitle);
      }
    }
    return null;
  }

  static final RegExp _notWord = RegExp('[^a-z0-9à-ÿ]+');

  /// Same rule as DuplicateChecker.normaliseTitle (internal to :domain): lower case, punctuation to spaces.
  @visibleForTesting
  static String normaliseTitle(String title) => title.kotlinLowercase().replaceAll(_notWord, ' ').kotlinTrim();
}
