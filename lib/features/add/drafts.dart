// Port of ui/add/Drafts.kt.
import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../../importer/recipe_importer.dart';

/// Where a draft came from, for the check screen's top note.
enum DraftOrigin { link, written }

/// A recipe on its way to the check screen. Not saved anywhere until the user taps Save.
class PendingRecipe {
  const PendingRecipe(
    this.recipe,
    this.origin, {
    this.method,
    this.missing = const <RecipePart>{},
    this.cleanUpSummary,
    this.editingId,
    this.aiAnswer,
  });

  final Recipe recipe;
  final DraftOrigin origin;
  final ParseMethod? method;
  final Set<RecipePart> missing;

  /// e.g. "Skipped 3 lines of story. Found 9 ingredients and 7 steps." from RecipeAi.cleanUp
  final String? cleanUpSummary;

  /// Set when the check screen is editing a saved recipe: Save writes back under this id.
  final String? editingId;

  /// 1.0.13: the advanced features answer this draft was made from (Snap's handwritten scan), for "Report this answer".
  final String? aiAnswer;
}

/// Hands a draft from the import / write screens to the check screen by key. In-memory only: a draft is lost if the
/// phone kills the app mid-import (as in Kotlin).
abstract final class DraftStore {
  static final Map<String, PendingRecipe> _drafts = <String, PendingRecipe>{};

  static String put(PendingRecipe p) {
    final String key = Ids.newId();
    _drafts[key] = p;
    return key;
  }

  static PendingRecipe? get(String key) => _drafts[key];

  static void update(String key, PendingRecipe p) => _drafts[key] = p;

  static void remove(String key) => _drafts.remove(key);
}

/// Kotlin `RecipeDraft.toRecipe(...)`: (pasted or imported) -> an unsaved Recipe with parsed ingredients and linked
/// steps.
Recipe draftToRecipe(
  RecipeDraft d, {
  List<String?> ingredientSections = const <String?>[],
  List<String?> stepSections = const <String?>[],
}) {
  final List<Ingredient> ingredients = <Ingredient>[
    for (int i = 0; i < d.ingredients.length; i++)
      IngredientParser.parse(d.ingredients[i], i < ingredientSections.length ? ingredientSections[i] : null),
  ];
  final List<Step> steps = <Step>[
    for (int i = 0; i < d.steps.length; i++) Step(d.steps[i], section: i < stepSections.length ? stepSections[i] : null),
  ];
  return Recipe(
    '',
    d.title.kotlinTrim(),
    description: d.description,
    photo: d.photo,
    prepMinutes: d.prepMinutes,
    cookMinutes: d.cookMinutes,
    totalMinutes: d.totalMinutes,
    servings: d.servings,
    yieldText: d.yieldText,
    sourceUrl: d.sourceUrl,
    sourceName: d.sourceName,
    ingredients: ingredients,
    steps: StepLinker.link(ingredients, steps),
    tags: d.tags,
  );
}
