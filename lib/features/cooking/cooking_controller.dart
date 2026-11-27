// Port of ui/cooking/CookingViewModel.kt.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/local_data_wipe.dart';
import '../../domain/cooking/make_time.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry_draw.dart';
import '../../services/cloud_services.dart';
import '../common/platform_actions.dart';
import '../detail/ingredient_grocery.dart';
import '../detail/recipe_text.dart';

@immutable
class CookingUiState {
  const CookingUiState({
    this.loaded = false,
    this.recipe,
    this.factor = 1.0,
    this.unitSystem = UnitSystem.us,
    this.showSimplified = false,
    this.saving = false,
    this.madeItRating,
    this.madeItEase,
    this.madeItNote = '',
    this.madeItPhoto,
    this.photoBusy = false,
    this.pantryUsed,
  });

  final bool loaded;
  final Recipe? recipe;
  final double factor;
  final UnitSystem unitSystem;

  /// Only offered when the recipe has simplified steps. Default: the original.
  final bool showSimplified;
  final bool saving;

  /// "I made this" page: the stars picked (null until touched = the recipe's own rating), note and photo.
  /// Todd's change (1.0.5): "how easy was this to make" (1..5), null until picked (the recipe's own as the start).
  final int? madeItEase;
  final int? madeItRating;
  final String madeItNote;

  /// file:// uri of the photo copied into filesDir/cook-photos, or null.
  final String? madeItPhoto;
  final bool photoBusy;

  /// After "I made this": what the cook took from the pantry (non-empty = show the "Used from your pantry" sheet).
  final PantryUseReport? pantryUsed;

  bool get hasSimplified => recipe?.simplifiedSteps != null;

  List<Step> get steps {
    final Recipe? r = recipe;
    if (r == null) return const <Step>[];
    return showSimplified ? (r.simplifiedSteps ?? r.steps) : r.steps;
  }
}

/// The "Used from your pantry" sheet: items drained (names in recipe order), items now out, and whether Undo ran.
@immutable
class PantryUseReport {
  const PantryUseReport(this.uses, {this.undone = false, this.addedToList = const <String>{}});

  final List<PantryUse> uses;
  final bool undone;
  final Set<String> addedToList;

  List<PantryUse> get drained => uses.where((PantryUse it) => it.drained).toList();
  List<String> get usedNames => drained.map((PantryUse it) => it.after.name.kotlinLowercase()).toList();
  List<PantryItem> get nowOut =>
      undone ? const <PantryItem>[] : uses.where((PantryUse it) => it.nowOut).map((PantryUse it) => it.after).toList();
  bool get show => drained.isNotEmpty;

  PantryUseReport copyWith({bool? undone, Set<String>? addedToList}) =>
      PantryUseReport(uses, undone: undone ?? this.undone, addedToList: addedToList ?? this.addedToList);
}

/// A pantry item as a manual grocery line (manual, so the "you have this at home" skip never hides it). Kotlin
/// `pantryGroceryItem` (ui/pantry/PantryViewModel.kt).
GroceryItem pantryGroceryItem(PantryItem item) => GroceryItem(
      Ids.newId(),
      GroceryMerger.keyOf(item.name),
      item.name,
      category: AisleCategorizer.categorize(item.name),
      manual: true,
    );

class CookingController {
  /// [servings] 0 = the recipe's own. [recipeSource]: Cook Together's session copy instead of the box's row.
  CookingController(
    this._cloud,
    this.recipeId,
    this.servings, {
    Stream<Recipe?>? recipeSource,
    this.filesDir,
    int Function()? now,
    bool simplified = false,
  })  : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
        _showSimplified = simplified {
    _startedAt = _now();
    _subs.add((recipeSource ?? _cloud.data.recipes.observe(recipeId)).listen((Recipe? r) {
      _recipe = r;
      _recipeRead = true;
      _emit();
    }));
    _subs.add(_cloud.data.settings.unitSystem.listen((UnitSystem s) {
      _system = s;
      _systemRead = true;
      _emit();
    }));
  }

  final CloudServices _cloud;
  final String recipeId;
  final int servings;
  /// Kotlin filesDir (null = the system temp folder).
  final Directory? filesDir;
  final int Function() _now;

  final ValueNotifier<CookingUiState> state = ValueNotifier<CookingUiState>(const CookingUiState());
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  Recipe? _recipe;
  bool _recipeRead = false;
  UnitSystem _system = UnitSystem.us;
  bool _systemRead = false;
  bool _disposed = false;

  bool _showSimplified;
  bool _saving = false;
  int? _rating;
  bool _ratingTouched = false;
  int? _ease;
  bool _easeTouched = false;
  String _note = '';
  String? _photo;
  bool _photoBusy = false;
  PantryUseReport? _pantryUsed;

  /// One id per screen, so a retried Save upserts the same log row.
  final String _cookLogId = Ids.newId();

  /// Todd's change (1.0.29): the cook is timed from Cook mode opening to its first "You made it!" (MakeTime).
  late final int _startedAt;
  int? _madeItAt;

  /// The screen reached "You made it!" (only the first time counts).
  void reachedMadeIt() => _madeItAt ??= _now();
  File? _photoFile;
  bool _saved = false;

  void _emit() {
    if (_disposed || !_recipeRead || !_systemRead) return;
    final Recipe? recipe = _recipe;
    state.value = CookingUiState(
      loaded: true,
      recipe: recipe,
      factor: recipe == null ? 1.0 : factorFor(recipe, servings > 0 ? servings : null),
      unitSystem: _system,
      showSimplified: _showSimplified && recipe?.simplifiedSteps != null,
      saving: _saving,
      madeItRating: _ratingTouched ? _rating : recipe?.rating,
      madeItEase: _easeTouched ? _ease : recipe?.easeRating,
      madeItNote: _note,
      madeItPhoto: _photo,
      photoBusy: _photoBusy,
      pantryUsed: _pantryUsed,
    );
  }

  void setShowSimplified(bool on) {
    _showSimplified = on;
    _emit();
  }

  void setMadeItRating(int? rating) {
    _rating = rating;
    _ratingTouched = true;
    _emit();
  }

  void setMadeItEase(int? ease) {
    _ease = ease;
    _easeTouched = true;
    _emit();
  }

  void setMadeItNote(String note) {
    _note = note;
    _emit();
  }

  /// Copies the picked photo into app storage (the picker's file does not outlive this screen).
  Future<void> attachPhoto(String pickedPath) async {
    _photoBusy = true;
    _emit();
    final Directory base = filesDir ?? Directory.systemTemp;
    final Directory dir = Directory('${base.path}${Platform.pathSeparator}${LocalDataWipe.cookPhotosDir}');
    // A new name each time, so the image cache never shows the previous pick.
    final String? uri = await copyPhotoInto(dir, pickedPath, '$_cookLogId-${_now()}.jpg');
    if (_disposed) return;
    if (uri != null) {
      final File? old = _photoFile;
      if (old != null) {
        try {
          await old.delete();
        } on Object {
          // already gone
        }
      }
      _photoFile = File.fromUri(Uri.parse(uri));
      _photo = uri;
    }
    _photoBusy = false;
    _emit();
  }

  void removePhoto() {
    final File? f = _photoFile;
    if (f != null) unawaited(f.delete().then((_) {}, onError: (Object _) {}));
    _photoFile = null;
    _photo = null;
    _emit();
  }

  /// Saves the "I made this" page's own rating, note and photo.
  /// Todd's change (1.0.5): the page asks how easy it was; the stars wait for [RateLater] (half an hour on). Stars
  /// picked here before (madeItRating, still set by the API) are saved as before.
  void saveMadeIt(void Function(bool ok) onDone) {
    final CookingUiState s = state.value;
    saveCook(s.madeItRating, s.madeItNote, s.madeItPhoto, onDone, ease: _easeTouched ? _ease : null);
  }

  /// "I made this": log the cook, draw the pantry down (scaled by the servings the cook picked), then [onDone]. What
  /// the pantry gave lands in [CookingUiState.pantryUsed].
  void saveCook(int? rating, String note, String? photo, void Function(bool ok) onDone, {int? ease}) {
    final Recipe? recipe = state.value.recipe;
    if (recipe == null) {
      onDone(false);
      return;
    }
    final double factor = state.value.factor;
    if (_saving) return;
    _saving = true;
    _emit();
    () async {
      bool ok = true;
      List<PantryUse> uses = const <PantryUse>[];
      try {
        await _cloud.data.recipes.logCook(CookLog(
          _cookLogId,
          recipe.id,
          _now(),
          rating: rating,
          note: note.kotlinTrim().kotlinIsBlank ? null : note.kotlinTrim(),
          photo: photo,
        ), ease: ease, makeSeconds: MakeTime.secondsBetween(_startedAt, _madeItAt ?? _now()));
        // The cook is logged; a pantry hiccup must not make the user log it twice.
        try {
          uses = await _cloud.data.pantry.drawDown(recipe, factor: factor);
        } on Object {
          uses = const <PantryUse>[];
        }
      } on Object {
        ok = false;
      }
      if (ok) _saved = true;
      // Kotlin runs this under NonCancellable: the report is kept even if the screen went meanwhile.
      _saving = false;
      final PantryUseReport report = PantryUseReport(uses);
      _pantryUsed = report.show ? report : null;
      _emit();
      onDone(ok);
    }();
  }

  /// True once a save drained something (read straight after [saveCook]'s callback).
  bool hasPantrySheet() => _pantryUsed != null;

  /// Undo on the sheet: every item back to exactly what it was (synced as a new write). Survives leaving the screen.
  void undoPantryUse() {
    final PantryUseReport? report = _pantryUsed;
    if (report == null || report.undone) return;
    _pantryUsed = report.copyWith(undone: true);
    _emit();
    unawaited(_cloud.data.pantry.undoDraw(report.uses).then((_) {}, onError: (Object _) {}));
  }

  /// "Add to grocery list" for an item the cook just used up (the same manual line the pantry screen adds).
  void addOutToList(PantryItem item) {
    final PantryUseReport? report = _pantryUsed;
    if (report == null || report.addedToList.contains(item.id)) return;
    _pantryUsed = report.copyWith(addedToList: <String>{...report.addedToList, item.id});
    _emit();
    unawaited(_cloud.data.grocery.addItems(<GroceryItem>[pantryGroceryItem(item)]).then((_) {}, onError: (Object _) {}));
  }

  /// Todd's change (1.0.18): "Ingredient list long press should add ingredient to grocery list", in Cook mode: a long
  /// press on an amount written into the step adds ingredient [index] (at the servings cooked) to the list, exactly as
  /// the recipe page's long press does. Returns the snackbar line and, when something was added, what Undo takes back.
  Future<(String, List<(GroceryItem?, GroceryItem)>?)?> addIngredientToList(int index) async {
    final CookingUiState s = state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null || index < 0 || index >= recipe.ingredients.length) return null;
    final Ingredient ing = recipe.ingredients[index];
    try {
      final List<GroceryItem> items = groceryItemsForIngredient(recipe, index, s.factor);
      if (items.isEmpty) return null;
      return (addedIngredientMessage(ing), await _cloud.data.grocery.addItemsForUndo(items));
    } on Object {
      return ("Couldn't add to your list", null);
    }
  }

  /// Todd's change (1.0.18): Undo on that snackbar (works after the screen has gone too).
  void undoIngredientAdd(List<(GroceryItem?, GroceryItem)> changes) =>
      unawaited(_cloud.data.grocery.undoAdd(changes).then((_) {}, onError: (Object _) {}));

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    // Left without saving: don't keep an orphan photo.
    if (!_saved) {
      try {
        _photoFile?.deleteSync();
      } on Object {
        // already gone
      }
    }
    state.dispose();
  }
}
