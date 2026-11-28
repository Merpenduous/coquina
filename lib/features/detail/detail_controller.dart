// Port of ui/detail/DetailViewModel.kt.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/contracts.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry.dart';
import '../../domain/pantry/pantry_index.dart';
import '../../domain/search/diet_tags.dart';
import '../../services/cloud_services.dart';
import 'ingredient_grocery.dart';
import 'recipe_text.dart';

/// One ingredient line, ready to draw. [index] is the position in Recipe.ingredients.
@immutable
class IngredientRow {
  const IngredientRow(this.index, this.section, this.display, this.mark);

  final int index;
  final String? section;
  final DisplayIngredient display;
  final PantryMark mark;

  @override
  bool operator ==(Object other) =>
      other is IngredientRow &&
      other.index == index &&
      other.section == section &&
      other.display == display &&
      other.mark == mark;

  @override
  int get hashCode => Object.hash(index, section, display, mark);
}

@immutable
class DetailUiState {
  const DetailUiState({
    this.loaded = false,
    this.recipe,
    this.count,
    this.baseCount,
    this.usesYield = false,
    this.factor = 1.0,
    this.unitSystem = UnitSystem.us,
    this.rows = const <IngredientRow>[],
    this.hasSections = false,
    this.checked = const <int>{},
    this.simplifyOn = false,
    this.simplifying = false,
    this.furtherPasses = 0,
    this.furtherDone = false,
    this.substitution,
    this.message,
    this.messageId = 0,
    this.offerAddAgain = false,
  });

  /// Todd's change (1.0.26): "Go further" passes made on this visit (at most [maxFurtherPasses]), and whether the
  /// last one could not go further (the button then goes away).
  final int furtherPasses;
  final bool furtherDone;

  /// "Go further" is offered while the simplified steps show, with passes left.
  bool get canGoFurther => simplifyOn && !simplifying && !furtherDone && furtherPasses < maxFurtherPasses &&
      (recipe?.simplifiedSteps?.isNotEmpty ?? false);

  /// False until the recipe flow first emits: draw nothing heavy.
  final bool loaded;
  final Recipe? recipe;

  /// The count shown in the stepper, or null when the recipe has no servings/yield number.
  final int? count;
  final int? baseCount;
  final bool usesYield;
  final double factor;
  final UnitSystem unitSystem;
  final List<IngredientRow> rows;
  final bool hasSections;
  final Set<int> checked;
  final bool simplifyOn;
  final bool simplifying;

  /// Ingredient name to its substitution line, for the first NEED ingredient that has one.
  final (String, String)? substitution;
  final String? message;

  /// Bumped with every new message, so the same words twice are shown twice.
  final int messageId;

  /// The message is "Already on your list": offer "Add again".
  final bool offerAddAgain;

  bool get isScaled => count != null && baseCount != null && count != baseCount;
}

/// Todd's change (1.0.26): at most two "Go further" passes after the first Simplify.
const int maxFurtherPasses = 2;

class _LocalUi {
  const _LocalUi({
    this.count,
    this.checked = const <int>{},
    this.simplifyOn = false,
    this.simplifying = false,
    this.furtherPasses = 0,
    this.furtherDone = false,
    this.substitution,
    this.message,
    this.messageId = 0,
    this.offerAddAgain = false,
  });

  final int? count;
  final Set<int> checked;
  final bool simplifyOn;
  final bool simplifying;
  final int furtherPasses;
  final bool furtherDone;
  final (String, String)? substitution;
  final String? message;
  final int messageId;
  final bool offerAddAgain;

  _LocalUi copyWith({
    Object? count = unset,
    Set<int>? checked,
    bool? simplifyOn,
    bool? simplifying,
    int? furtherPasses,
    bool? furtherDone,
    Object? substitution = unset,
    Object? message = unset,
    int? messageId,
    bool? offerAddAgain,
  }) =>
      _LocalUi(
        count: copyArg<int?>(count, this.count),
        checked: checked ?? this.checked,
        simplifyOn: simplifyOn ?? this.simplifyOn,
        simplifying: simplifying ?? this.simplifying,
        furtherPasses: furtherPasses ?? this.furtherPasses,
        furtherDone: furtherDone ?? this.furtherDone,
        substitution: copyArg<(String, String)?>(substitution, this.substitution),
        message: copyArg<String?>(message, this.message),
        messageId: messageId ?? this.messageId,
        offerAddAgain: offerAddAgain ?? this.offerAddAgain,
      );
}

List<PantryMark> _marksOf(List<Ingredient> ingredients, List<PantryItem> pantry) {
  final PantryIndex index = PantryIndex(pantry);
  return <PantryMark>[for (final Ingredient i in ingredients) _markOf(i, pantry, index)];
}

PantryMark _markOf(Ingredient ingredient, List<PantryItem> pantry, PantryIndex index) {
  if (PantryLogic.alwaysAssumed.contains(ingredient.name.kotlinTrim().kotlinLowercase())) return PantryMark.unknown;
  // An empty pantry means "not set up yet", not "you have nothing": don't paint every line "Need".
  if (pantry.isEmpty) return PantryMark.unknown;
  try {
    return index.mark(ingredient.name);
  } on Object {
    return PantryMark.unknown;
  }
}

/// A saved simplification made before 0.2.9 kept every step (11 steps in, 11 out). Since 0.2.9 a recipe with 4+ steps
/// normally comes back with fewer, so a saved one with as many steps as the original is redone once when Simplify is
/// turned on, instead of showing Todd the same 11 steps forever.
bool isStaleSimplification(int simplified, int original) => original >= 4 && simplified >= original;

/// The recipe page's state holder (Kotlin DetailViewModel). Owned by the screen; [dispose] when it goes.
class DetailController {
  DetailController(this._cloud, this.recipeId) {
    _subs.add(_cloud.data.recipes.observe(recipeId).listen((Recipe? r) {
      _recipe = r;
      _recipeRead = true;
      _remark();
    }));
    _subs.add(_cloud.data.pantry.observe().listen((List<PantryItem> p) {
      _pantry = p;
      _pantryRead = true;
      _remark();
    }));
    _subs.add(_cloud.data.settings.unitSystem.listen((UnitSystem s) {
      _system = s;
      _systemRead = true;
      _emit();
    }));
  }

  final CloudServices _cloud;
  final String recipeId;

  final ValueNotifier<DetailUiState> state = ValueNotifier<DetailUiState>(const DetailUiState());
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];

  Recipe? _recipe;
  bool _recipeRead = false;
  List<PantryItem> _pantry = const <PantryItem>[];
  bool _pantryRead = false;
  UnitSystem _system = UnitSystem.us;
  bool _systemRead = false;
  List<PantryMark> _marks = const <PantryMark>[];
  _LocalUi _local = const _LocalUi();
  bool _disposed = false;

  /// A stale saved simplification is redone at most once per visit, so an answer that can't shrink isn't re-asked.
  bool _redidStale = false;

  List<String>? _needNames;
  int _substituteRun = 0;

  void _remark() {
    if (!_recipeRead || !_pantryRead) return;
    _marks = _marksOf(_recipe?.ingredients ?? const <Ingredient>[], _pantry);
    _emit();
    _lookUpSubstitution();
  }

  /// "Out of brown sugar?": look up a substitution whenever the set of missing ingredients changes (latest wins).
  void _lookUpSubstitution() {
    final List<Ingredient> ings = _recipe?.ingredients ?? const <Ingredient>[];
    final List<String> names = <String>[
      for (int i = 0; i < ings.length; i++)
        if (_marks[i] == PantryMark.need) ings[i].name,
    ];
    if (_needNames != null && listEquals(_needNames, names)) return;
    _needNames = names;
    final int run = ++_substituteRun;
    () async {
      (String, String)? found;
      for (final String name in names) {
        String? line;
        try {
          line = await _cloud.ai.substitute(name);
        } on Object {
          line = null;
        }
        if (run != _substituteRun || _disposed) return;
        if (line != null && line.kotlinIsNotBlank) {
          found = (name, line);
          break;
        }
      }
      if (run != _substituteRun || _disposed) return;
      _update(_local.copyWith(substitution: found));
    }();
  }

  void _update(_LocalUi next) {
    _local = next;
    _emit();
  }

  void _emit() {
    if (_disposed || !_recipeRead || !_pantryRead || !_systemRead) return;
    final Recipe? recipe = _recipe;
    final _LocalUi ui = _local;
    if (recipe == null) {
      state.value = DetailUiState(loaded: true, message: ui.message, messageId: ui.messageId);
      return;
    }
    final int? base = baseCountOf(recipe);
    final int? count = ui.count ?? base;
    final double factor = factorFor(recipe, count);
    final List<IngredientRow> rows = <IngredientRow>[
      for (int i = 0; i < recipe.ingredients.length; i++)
        IngredientRow(
          i,
          (recipe.ingredients[i].section?.kotlinIsNotBlank ?? false) ? recipe.ingredients[i].section : null,
          displayOf(recipe.ingredients[i], factor, _system),
          i < _marks.length ? _marks[i] : PantryMark.unknown,
        ),
    ];
    state.value = DetailUiState(
      loaded: true,
      recipe: recipe,
      count: count,
      baseCount: base,
      usesYield: usesYield(recipe),
      factor: factor,
      unitSystem: _system,
      rows: rows,
      hasSections: rows.any((IngredientRow it) => it.section != null),
      checked: ui.checked,
      simplifyOn: ui.simplifyOn,
      simplifying: ui.simplifying,
      furtherPasses: ui.furtherPasses,
      furtherDone: ui.furtherDone,
      substitution: ui.substitution,
      message: ui.message,
      messageId: ui.messageId,
      offerAddAgain: ui.offerAddAgain,
    );
  }

  void setCount(int count) => _update(_local.copyWith(count: count.clamp(1, 99)));

  void resetCount() => _update(_local.copyWith(count: null));

  void toggleChecked(int index) {
    final Set<int> c = Set<int>.of(_local.checked);
    if (!c.remove(index)) c.add(index);
    _update(_local.copyWith(checked: c));
  }

  void setUnitSystem(UnitSystem system) => unawaited(_cloud.data.settings.setUnitSystem(system));

  void toggleFavorite() => unawaited(_cloud.data.recipes.toggleFavorite(recipeId));

  /// Todd's change (1.0.2): "Give ability to remove star rating". Tapping the star you already gave clears it (stored
  /// as no rating, which syncs as `rating: null`); Kotlin only ever set it.
  void rate(int stars) => unawaited(
      _cloud.data.recipes.update(recipeId, (Recipe it) => it.copyWith(rating: it.rating == stars ? null : stars)));

  /// Todd's change (1.0.19): a Diet chip on the recipe page adds that diet to the recipe's own tags, or takes every
  /// spelling of it out (the recipe box's Diet filter reads only these tags).
  void toggleDiet(String diet) => unawaited(
      _cloud.data.recipes.update(recipeId, (Recipe it) => it.copyWith(tags: DietTags.toggle(it.tags, diet))));

  /// Todd's change (1.0.2): the "Clear" button beside the stars.
  void clearRating() => unawaited(_cloud.data.recipes.setRating(recipeId, null));

  /// Todd's change (1.0.39): Easy / Medium / Takes effort, from the recipe screen.
  void setEase(int ease) => unawaited(_cloud.data.recipes.setEase(recipeId, ease));

  /// Todd's change (1.0.39): the main protein (the Library's Protein filter reads it; the guess until picked).
  void setProtein(String protein) => unawaited(_cloud.data.recipes.setProtein(recipeId, protein));

  void _say(String msg, {bool offerAgain = false}) =>
      _update(_local.copyWith(message: msg, messageId: _local.messageId + 1, offerAddAgain: offerAgain));

  /// [force] = "Add again" after "Already on your list".
  Future<void> addToList({bool force = false}) async {
    final DetailUiState s = state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null) return;
    int? added;
    bool ok = true;
    try {
      int count;
      try {
        count = GroceryMerger.fromRecipe(recipe, s.factor).length;
      } on Object {
        count = recipe.ingredients.length;
      }
      added = await _cloud.data.grocery.addRecipeOnce(recipe, s.factor, GroceryMerger.recipeSource(recipe.id), force: force)
          ? count
          : null;
    } on Object {
      ok = false;
    }
    if (_disposed) return;
    final bool again = ok && added == null;
    final String msg = !ok
        ? "Couldn't add to your list"
        : added == null
            ? 'Already on your list. Add again?'
            : 'Added $added item${added == 1 ? '' : 's'} to your list';
    _say(msg, offerAgain: again);
  }

  /// Todd's change (1.0.2): "Ingredient list long press should add ingredient to grocery list". Adds ingredient
  /// [index] (at the servings shown) to the list, merging with what is there. Not tagged with the recipe's source, so
  /// "Add to shopping list" still adds the whole recipe afterwards.
  Future<void> addIngredientToList(int index) async {
    final DetailUiState s = state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null || index < 0 || index >= recipe.ingredients.length) return;
    final Ingredient ing = recipe.ingredients[index];
    bool ok = true;
    try {
      final List<GroceryItem> items = groceryItemsForIngredient(recipe, index, s.factor);
      if (items.isEmpty) return;
      await _cloud.data.grocery.addItems(items);
    } on Object {
      ok = false;
    }
    if (_disposed) return;
    _say(ok ? addedIngredientMessage(ing) : "Couldn't add to your list");
  }

  void setSimplify(bool on) {
    if (!on) {
      _update(_local.copyWith(simplifyOn: false));
      return;
    }
    _update(_local.copyWith(simplifyOn: true));
    final Recipe? recipe = state.value.recipe;
    if (recipe == null) return;
    if (_local.simplifying) return;
    final List<Step>? saved = recipe.simplifiedSteps;
    if (saved != null) {
      if (_redidStale || !isStaleSimplification(saved.length, recipe.steps.length)) return;
      _redidStale = true;
    }
    _update(_local.copyWith(simplifying: true));
    () async {
      bool ok = true;
      try {
        final List<Step> steps = await _cloud.ai.simplify(recipe);
        await _cloud.data.recipes.setSimplified(recipeId, steps);
      } on Object {
        ok = false;
      }
      if (_disposed) return;
      if (ok) {
        _update(_local.copyWith(simplifying: false));
      } else if (saved != null) {
        _update(_local.copyWith(simplifying: false)); // keep showing the saved one
      } else {
        _update(_local.copyWith(
          simplifying: false,
          simplifyOn: false,
          message: "Couldn't simplify this recipe",
          messageId: _local.messageId + 1,
          offerAddAgain: false,
        ));
      }
    }();
  }

  /// Todd's change (1.0.26): "Go further": one bolder pass over the simplified steps (1 advanced feature use; the
  /// server gives it back when the pass is refused or changes nothing). After [maxFurtherPasses], or a pass that could
  /// not go further, the button goes away.
  void goFurther() {
    final DetailUiState s = state.value;
    final Recipe? recipe = s.recipe;
    final List<Step>? current = recipe?.simplifiedSteps;
    if (!s.canGoFurther || recipe == null || current == null || current.isEmpty) return;
    final int pass = _local.furtherPasses + 2;
    _update(_local.copyWith(simplifying: true));
    () async {
      List<Step>? steps;
      try {
        steps = await _cloud.ai.simplifyFurther(recipe, current, pass);
        if (steps != null) await _cloud.data.recipes.setSimplified(recipeId, steps);
      } on Object {
        steps = null;
      }
      if (_disposed) return;
      _update(steps == null
          ? _local.copyWith(
              simplifying: false,
              furtherDone: true,
              message: "That's as simple as it gets",
              messageId: _local.messageId + 1,
              offerAddAgain: false,
            )
          : _local.copyWith(simplifying: false, furtherPasses: _local.furtherPasses + 1));
    }();
  }

  void messageShown() => _update(_local.copyWith(message: null));

  Future<void> delete(VoidCallback onDone) async {
    await deleteRecipe(_cloud, recipeId);
    if (!_disposed) onDone();
  }

  /// Todd's change (1.0.24): "Long press also give option to delete recipe". The one delete path, shared by the recipe
  /// page and the box's long-press menu (library/quick_actions.dart), so both queue the same sync tombstone.
  static Future<void> deleteRecipe(CloudServices cloud, String recipeId) async {
    try {
      await cloud.data.recipes.delete(recipeId);
    } on Object {
      // Kotlin runCatching: back out anyway.
    }
  }

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
  }
}
