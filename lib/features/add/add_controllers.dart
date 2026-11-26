// Port of ui/add/AddViewModels.kt: Import a link, Write my own, Check the recipe.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/recipe_photo_files.dart';
import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../../importer/recipe_importer.dart';
import '../../services/cloud_services.dart';
import '../common/platform_actions.dart';
import 'drafts.dart';

List<String> _lineItems(String s) =>
    s.kotlinLines().map((String it) => it.kotlinTrim()).where((String it) => it.isNotEmpty).toList();

Set<Course> _toggled(Set<Course> set, Course course) {
  final Set<Course> next = Set<Course>.of(set);
  if (!next.remove(course)) next.add(course);
  return next;
}

/// Keeps digits only, at most four of them (minutes / servings fields). Kotlin `filter { it.isDigit() }.take(4)`: any
/// script's digits, per UTF-16 char.
String digitsOnly(String text) {
  final StringBuffer b = StringBuffer();
  int n = 0;
  for (final int c in text.codeUnits) {
    if (n == 4) break;
    if (KotlinChar.isDigit(c)) {
      b.writeCharCode(c);
      n++;
    }
  }
  return b.toString();
}

// ---------------------------------------------------------------------------------------------------------------------
// Import a link
// ---------------------------------------------------------------------------------------------------------------------

sealed class ImportStatus {
  const ImportStatus();
}

class ImportIdle extends ImportStatus {
  const ImportIdle();
}

class ImportLoading extends ImportStatus {
  const ImportLoading();
}

class ImportFailed extends ImportStatus {
  const ImportFailed(this.error);

  final ImportError error;

  @override
  bool operator ==(Object other) => other is ImportFailed && other.error == error;

  @override
  int get hashCode => error.hashCode;
}

@immutable
class ImportLinkUiState {
  const ImportLinkUiState({this.url = '', this.status = const ImportIdle(), this.importedKey, this.clipboardNote});

  final String url;
  final ImportStatus status;

  /// Set once a draft is ready; the screen navigates and calls [ImportLinkController.onNavigated].
  final String? importedKey;

  /// Fable-pass fix: "There's no link on your clipboard." after a deliberate Paste found none.
  final String? clipboardNote;

  bool get canImport => url.kotlinIsNotBlank && status is! ImportLoading;

  ImportLinkUiState copyWith({String? url, ImportStatus? status, Object? importedKey = unset, Object? clipboardNote = unset}) =>
      ImportLinkUiState(
        url: url ?? this.url,
        status: status ?? this.status,
        importedKey: copyArg<String?>(importedKey, this.importedKey),
        clipboardNote: copyArg<String?>(clipboardNote, this.clipboardNote),
      );
}

class ImportLinkController {
  ImportLinkController(this._cloud, this._importer, String? initialUrl)
      : state = ValueNotifier<ImportLinkUiState>(ImportLinkUiState(url: initialUrl ?? '')) {
    // Share-from-Chrome path: start straight away.
    if (initialUrl != null && initialUrl.kotlinIsNotBlank) import();
  }

  final CloudServices _cloud;
  final RecipeImporter _importer;
  final ValueNotifier<ImportLinkUiState> state;
  int _job = 0;
  bool _disposed = false;

  void setUrl(String text) {
    final ImportLinkUiState s = state.value;
    state.value = s.copyWith(url: text, status: s.status is ImportFailed ? const ImportIdle() : s.status, clipboardNote: null);
  }

  void import([String? url]) {
    final String link = (url ?? state.value.url).kotlinTrim();
    if (link.isEmpty) return;
    final int job = ++_job;
    state.value = state.value.copyWith(url: link, status: const ImportLoading(), clipboardNote: null);
    () async {
      _Outcome outcome;
      try {
        outcome = await _importAndStash(link);
      } on Object {
        outcome = const _Failed(ImportError.unknown);
      }
      if (_disposed || job != _job) return;
      state.value = switch (outcome) {
        _Stashed(:final String key) => state.value.copyWith(status: const ImportIdle(), importedKey: key),
        _Failed(:final ImportError error) => state.value.copyWith(status: ImportFailed(error)),
      };
    }();
  }

  Future<_Outcome> _importAndStash(String link) async {
    final ImportResult result = await _importer.import(link);
    switch (result) {
      case ImportResultFailure(:final ImportError error):
        return _Failed(error);
      case ImportResultSuccess(:final ParsedRecipe parsed, :final String finalUrl):
        return _Stashed(await stashImported(_cloud, parsed, finalUrl));
    }
  }

  /// Fable-pass fix: the clipboard is read only when the cook taps "Paste a copied link" (Kotlin read it every time
  /// the screen opened, and Android 12+ announces every read). A link found there is filled in and imported, as
  /// Kotlin's "Use copied link" chip did.
  Future<void> pasteFromClipboard(PlatformActions platform) async {
    final String? text = await platform.clipboardText();
    if (_disposed) return;
    final String? link = SharedText.firstUrl(text);
    if (link == null) {
      state.value = state.value.copyWith(clipboardNote: "There's no link on your clipboard.");
      return;
    }
    setUrl(link);
    import(link);
  }

  void cancel() {
    _job++;
    state.value = state.value.copyWith(status: const ImportIdle());
  }

  void onNavigated() => state.value = state.value.copyWith(importedKey: null);

  void dispose() {
    _disposed = true;
    _job++;
    state.dispose();
  }
}

/// An imported page as a draft for the Check screen; returns its key. Todd's change (1.0.17): shared by Import a link
/// and the in-app browser, so both make exactly the same draft.
Future<String> stashImported(CloudServices cloud, ParsedRecipe parsed, String finalUrl) async {
  final Recipe raw = draftToRecipe(
    parsed.draft,
    ingredientSections: parsed.ingredientSections,
    stepSections: parsed.stepSections,
  );
  final Recipe recipe = raw.copyWith(sourceUrl: raw.sourceUrl ?? finalUrl);
  CleanUpResult? cleaned;
  try {
    cleaned = await cloud.ai.cleanUp(recipe);
  } on Object {
    cleaned = null;
  }
  return DraftStore.put(PendingRecipe(
    cleaned?.recipe ?? recipe,
    DraftOrigin.link,
    method: parsed.method,
    missing: parsed.missing,
    cleanUpSummary: cleaned?.summary,
  ));
}

sealed class _Outcome {
  const _Outcome();
}

class _Stashed extends _Outcome {
  const _Stashed(this.key);

  final String key;
}

class _Failed extends _Outcome {
  const _Failed(this.error);

  final ImportError error;
}

// ---------------------------------------------------------------------------------------------------------------------
// Write my own
// ---------------------------------------------------------------------------------------------------------------------

@immutable
class WriteOwnUiState {
  const WriteOwnUiState({
    this.mode = 0,
    this.pasteText = '',
    this.title = '',
    this.prep = '',
    this.cook = '',
    this.total = '',
    this.serves = '',
    this.ingredients = '',
    this.steps = '',
    this.courses = const <Course>{},
    this.titleError = false,
    this.pasteError,
    this.nextKey,
  });

  final int mode;
  final String pasteText;
  final String title;
  final String prep;
  final String cook;
  final String total;
  final String serves;
  final String ingredients;
  final String steps;

  /// Meals this is for (multi-select). Carried into the Check screen, where it can still be changed.
  final Set<Course> courses;
  final bool titleError;
  final String? pasteError;
  final String? nextKey;

  /// Anything typed or pasted that closing would throw away.
  bool get hasText =>
      <String>[pasteText, title, prep, cook, total, serves, ingredients, steps].any((String it) => it.kotlinIsNotBlank);

  WriteOwnUiState copyWith({
    int? mode,
    String? pasteText,
    String? title,
    String? prep,
    String? cook,
    String? total,
    String? serves,
    String? ingredients,
    String? steps,
    Set<Course>? courses,
    bool? titleError,
    Object? pasteError = unset,
    Object? nextKey = unset,
  }) =>
      WriteOwnUiState(
        mode: mode ?? this.mode,
        pasteText: pasteText ?? this.pasteText,
        title: title ?? this.title,
        prep: prep ?? this.prep,
        cook: cook ?? this.cook,
        total: total ?? this.total,
        serves: serves ?? this.serves,
        ingredients: ingredients ?? this.ingredients,
        steps: steps ?? this.steps,
        courses: courses ?? this.courses,
        titleError: titleError ?? this.titleError,
        pasteError: copyArg<String?>(pasteError, this.pasteError),
        nextKey: copyArg<String?>(nextKey, this.nextKey),
      );
}

class WriteOwnController {
  /// [initialText] (Fable-pass fix): text shared in with no link in it opens here, pasted into "Paste it all".
  WriteOwnController({String? initialText})
      : state = ValueNotifier<WriteOwnUiState>(WriteOwnUiState(pasteText: initialText ?? ''));

  final ValueNotifier<WriteOwnUiState> state;

  WriteOwnUiState get _s => state.value;

  void setMode(int mode) => state.value = _s.copyWith(mode: mode);
  void setPaste(String text) => state.value = _s.copyWith(pasteText: text, pasteError: null);
  void setTitle(String text) => state.value = _s.copyWith(title: text, titleError: false);
  void setPrep(String text) => state.value = _s.copyWith(prep: digitsOnly(text));
  void setCook(String text) => state.value = _s.copyWith(cook: digitsOnly(text));
  void setTotal(String text) => state.value = _s.copyWith(total: digitsOnly(text));
  void setServes(String text) => state.value = _s.copyWith(serves: digitsOnly(text));
  void setIngredients(String text) => state.value = _s.copyWith(ingredients: text);
  void setSteps(String text) => state.value = _s.copyWith(steps: text);
  void toggleCourse(Course course) => state.value = _s.copyWith(courses: _toggled(_s.courses, course));

  void splitPaste() {
    final String text = _s.pasteText;
    if (text.kotlinIsBlank) return;
    try {
      final Recipe recipe = draftToRecipe(PasteSplitter.split(text));
      state.value = _s.copyWith(nextKey: DraftStore.put(PendingRecipe(recipe, DraftOrigin.written)));
    } on Object {
      state.value = _s.copyWith(pasteError: "We couldn't split that up. Try “Type it in” instead.");
    }
  }

  void submitTyped() {
    final WriteOwnUiState s = _s;
    if (s.title.kotlinIsBlank) {
      state.value = s.copyWith(titleError: true);
      return;
    }
    try {
      final Recipe recipe = draftToRecipe(RecipeDraft(
        title: s.title.kotlinTrim(),
        servings: kotlinToIntOrNull(s.serves),
        prepMinutes: kotlinToIntOrNull(s.prep),
        cookMinutes: kotlinToIntOrNull(s.cook),
        totalMinutes: kotlinToIntOrNull(s.total),
        ingredients: PasteSplitter.splitLines(s.ingredients),
        steps: PasteSplitter.splitLines(s.steps),
      )).copyWith(courses: Course.normalize(s.courses));
      state.value = s.copyWith(nextKey: DraftStore.put(PendingRecipe(recipe, DraftOrigin.written)));
    } on Object {
      state.value = s.copyWith(pasteError: 'Something went wrong reading that. Check it and try again.');
    }
  }

  void onNavigated() => state.value = _s.copyWith(nextKey: null);

  void dispose() => state.dispose();
}

// ---------------------------------------------------------------------------------------------------------------------
// Check the recipe
// ---------------------------------------------------------------------------------------------------------------------

@immutable
class TagUi {
  const TagUi(this.name, {required this.suggested, required this.selected});

  final String name;
  final bool suggested;
  final bool selected;

  TagUi copyWith({bool? selected}) => TagUi(name, suggested: suggested, selected: selected ?? this.selected);

  @override
  bool operator ==(Object other) =>
      other is TagUi && other.name == name && other.suggested == suggested && other.selected == selected;

  @override
  int get hashCode => Object.hash(name, suggested, selected);
}

@immutable
class CheckUiState {
  const CheckUiState({
    this.expired = false,
    this.pending,
    this.title = '',
    this.servings = '',
    this.prep = '',
    this.cook = '',
    this.total = '',
    this.ingredients = '',
    this.steps = '',
    this.tags = const <TagUi>[],
    this.courses = const <Course>{},
    this.photo,
    this.photoRef,
    this.photoBusy = false,
    this.duplicate,
    this.saving = false,
    this.saveError,
    this.savedId,
    this.initialSignature = '',
  });

  final bool expired;
  final PendingRecipe? pending;
  final String title;
  final String servings;
  final String prep;
  final String cook;
  final String total;
  final String ingredients;
  final String steps;
  final List<TagUi> tags;

  /// Meals this is for (multi-select: Breakfast and Lunch can both be on).
  final Set<Course> courses;

  /// Fable-pass fix (Kotlin's edit could not change the photo): the photo the recipe will be saved with, and its
  /// backed-up copy (both null = no photo).
  final String? photo;
  final String? photoRef;
  final bool photoBusy;
  final DuplicateMatch? duplicate;
  final bool saving;
  final String? saveError;
  final String? savedId;

  /// What the form held when it opened, to tell whether anything would be lost on close.
  final String initialSignature;

  int get ingredientCount => _lineItems(ingredients).length;

  /// Editing a saved recipe rather than adding a new one.
  bool get editing => pending?.editingId != null;

  String get signature {
    final List<Course> c = courses.toList()..sort((Course a, Course b) => a.index.compareTo(b.index));
    return <String>[
      title, servings, prep, cook, total, ingredients, steps, //
      tags.where((TagUi it) => it.selected).map((TagUi it) => it.name).join(', '),
      c.map((Course it) => it.wire).join(', '),
      photo ?? '', photoRef ?? '',
    ].join('\u0001');
  }

  /// True when closing would lose anything: a new recipe always (it is not saved yet), an edit only if changed.
  bool get wouldLoseWork => !expired && pending != null && (!editing || signature != initialSignature);

  int get stepCount => _lineItems(steps).length;

  /// Null when Save is allowed, otherwise the hint shown under the disabled button.
  String? get saveHint {
    if (title.kotlinIsBlank) return 'Add a title to save.';
    if (ingredientCount == 0 && stepCount == 0) return 'Add ingredients or steps to save.';
    return null;
  }

  /// Plain words for what the page didn't give us; null when nothing is missing.
  String? get missingNote {
    final PendingRecipe? p = pending;
    if (p == null || p.origin != DraftOrigin.link) return null;
    final List<String> names = <String>[
      for (final RecipePart part in RecipePart.values)
        if (p.missing.contains(part))
          switch (part) {
            RecipePart.title => 'title',
            RecipePart.ingredients => 'ingredients',
            RecipePart.steps => 'steps',
            RecipePart.photo => 'photo',
            RecipePart.times => 'cooking times',
            RecipePart.servings => 'servings',
          },
    ];
    if (names.isEmpty) return null;
    final String list = switch (names.length) {
      1 => names[0],
      2 => '${names[0]} or ${names[1]}',
      _ => '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}',
    };
    return "We couldn't find the $list on this page.";
  }

  CheckUiState copyWith({
    String? title,
    String? servings,
    String? prep,
    String? cook,
    String? total,
    String? ingredients,
    String? steps,
    List<TagUi>? tags,
    Set<Course>? courses,
    Object? photo = unset,
    Object? photoRef = unset,
    bool? photoBusy,
    Object? duplicate = unset,
    bool? saving,
    Object? saveError = unset,
    Object? savedId = unset,
    String? initialSignature,
  }) =>
      CheckUiState(
        expired: expired,
        pending: pending,
        title: title ?? this.title,
        servings: servings ?? this.servings,
        prep: prep ?? this.prep,
        cook: cook ?? this.cook,
        total: total ?? this.total,
        ingredients: ingredients ?? this.ingredients,
        steps: steps ?? this.steps,
        tags: tags ?? this.tags,
        courses: courses ?? this.courses,
        photo: copyArg<String?>(photo, this.photo),
        photoRef: copyArg<String?>(photoRef, this.photoRef),
        photoBusy: photoBusy ?? this.photoBusy,
        duplicate: copyArg<DuplicateMatch?>(duplicate, this.duplicate),
        saving: saving ?? this.saving,
        saveError: copyArg<String?>(saveError, this.saveError),
        savedId: copyArg<String?>(savedId, this.savedId),
        initialSignature: initialSignature ?? this.initialSignature,
      );
}

class CheckController {
  CheckController(this._cloud, this.draftKey, {this.filesDir}) {
    final PendingRecipe? pending = DraftStore.get(draftKey);
    if (pending == null) {
      state.value = const CheckUiState(expired: true);
      return;
    }
    final Recipe r = pending.recipe;
    final Set<String> seen = <String>{};
    final CheckUiState first = CheckUiState(
      pending: pending,
      title: r.title,
      servings: r.servings?.toString() ?? '',
      prep: r.prepMinutes?.toString() ?? '',
      cook: r.cookMinutes?.toString() ?? '',
      total: r.totalMinutes?.toString() ?? '',
      ingredients: r.ingredients.map((Ingredient it) => it.raw).join('\n'),
      steps: r.steps.map((Step it) => it.text).join('\n'),
      tags: <TagUi>[
        for (final String t in r.tags)
          if (seen.add(t.kotlinLowercase())) TagUi(t, suggested: false, selected: true),
      ],
      courses: r.courses.toSet(),
      photo: r.photo,
      photoRef: r.photoRef,
    );
    state.value = first.copyWith(initialSignature: first.signature);
    () async {
      // An edit is never its own duplicate.
      List<Recipe> others;
      try {
        others = (await _cloud.data.recipes.all()).where((Recipe it) => it.id != pending.editingId).toList();
      } on Object {
        others = const <Recipe>[];
      }
      DuplicateMatch? match;
      try {
        match = DuplicateChecker.find(r, others);
      } on Object {
        match = null;
      }
      if (!_disposed) state.value = state.value.copyWith(duplicate: match);
    }();
    () async {
      List<String> suggestions;
      try {
        suggestions = await _cloud.ai.suggestTags(r);
      } on Object {
        suggestions = const <String>[];
      }
      if (_disposed) return;
      final CheckUiState s = state.value;
      final Set<String> have = s.tags.map((TagUi it) => it.name.kotlinLowercase()).toSet();
      final Set<String> added = <String>{};
      final List<TagUi> extra = <TagUi>[
        for (final String raw in suggestions)
          if (raw.kotlinTrim().isNotEmpty &&
              !have.contains(raw.kotlinTrim().kotlinLowercase()) &&
              added.add(raw.kotlinTrim().kotlinLowercase()))
            TagUi(raw.kotlinTrim(), suggested: true, selected: false),
      ];
      state.value = s.copyWith(tags: <TagUi>[...s.tags, ...extra]);
    }();
  }

  final CloudServices _cloud;
  final String draftKey;
  /// Kotlin filesDir (null = the system temp folder).
  final Directory? filesDir;
  final ValueNotifier<CheckUiState> state = ValueNotifier<CheckUiState>(const CheckUiState());
  bool _disposed = false;

  /// Photos picked while editing and not (yet) saved: removed again if the edit is discarded or replaced.
  final List<File> _pickedPhotos = <File>[];

  CheckUiState get _s => state.value;

  void setTitle(String v) => state.value = _s.copyWith(title: v);
  void setServings(String v) => state.value = _s.copyWith(servings: digitsOnly(v));
  void setPrep(String v) => state.value = _s.copyWith(prep: digitsOnly(v));
  void setCook(String v) => state.value = _s.copyWith(cook: digitsOnly(v));
  void setTotal(String v) => state.value = _s.copyWith(total: digitsOnly(v));
  void setIngredients(String v) => state.value = _s.copyWith(ingredients: v);
  void setSteps(String v) => state.value = _s.copyWith(steps: v);

  void toggleTag(String name) => state.value = _s.copyWith(
        tags: <TagUi>[for (final TagUi t in _s.tags) t.name == name ? t.copyWith(selected: !t.selected) : t],
      );

  void toggleCourse(Course course) => state.value = _s.copyWith(courses: _toggled(_s.courses, course));

  /// A tag typed by hand (ticked). An existing one with the same name is just ticked.
  void addTag(String name) {
    String clean = name.kotlinTrim();
    while (clean.startsWith('#')) {
      clean = clean.substring(1);
    }
    clean = clean.kotlinTrim();
    if (clean.isEmpty) return;
    final CheckUiState s = _s;
    if (s.tags.any((TagUi it) => it.name.equalsIgnoreCase(clean))) {
      state.value = s.copyWith(
        tags: <TagUi>[for (final TagUi t in s.tags) t.name.equalsIgnoreCase(clean) ? t.copyWith(selected: true) : t],
      );
    } else {
      state.value = s.copyWith(tags: <TagUi>[...s.tags, TagUi(clean, suggested: false, selected: true)]);
    }
  }

  /// Fable-pass fix: change the photo while editing. The pick is copied into the app's own recipe photos at once (the
  /// picker's file does not last); it reaches the recipe only on Save.
  Future<void> changePhoto(PlatformActions platform) async {
    if (_s.photoBusy) return;
    state.value = _s.copyWith(photoBusy: true);
    final String? picked = await platform.pickPhoto();
    String? uri;
    if (picked != null) {
      final Directory base = filesDir ?? Directory.systemTemp;
      uri = await copyPhotoInto(Directory('${base.path}${Platform.pathSeparator}${RecipePhotoFiles.dir}'), picked,
          '${Ids.newId()}.jpg');
    }
    if (_disposed) return;
    if (uri != null) {
      final File? f = _fileOf(uri);
      if (f != null) _pickedPhotos.add(f);
      state.value = _s.copyWith(photo: uri, photoRef: null, photoBusy: false);
    } else {
      state.value = _s.copyWith(photoBusy: false);
    }
  }

  /// Fable-pass fix: remove the photo while editing (the recipe shows its letter tile once saved).
  void removePhoto() => state.value = _s.copyWith(photo: null, photoRef: null);

  static File? _fileOf(String uri) {
    try {
      return File.fromUri(Uri.parse(uri));
    } on Object {
      return null;
    }
  }

  void _dropPickedExcept(String? keep) {
    for (final File f in _pickedPhotos) {
      if (keep != null && _fileOf(keep)?.path == f.path) continue;
      try {
        f.deleteSync();
      } on Object {
        // already gone
      }
    }
    _pickedPhotos.clear();
  }

  void discard() {
    DraftStore.remove(draftKey);
    _dropPickedExcept(null);
  }

  Future<void> save() async {
    final CheckUiState s = _s;
    final PendingRecipe? pending = s.pending;
    if (pending == null) return;
    if (s.saving || s.saveHint != null) return;
    state.value = s.copyWith(saving: true, saveError: null);
    try {
      final Recipe base = pending.recipe;
      final String? editingId = pending.editingId;
      final List<Ingredient> ingredients = _rebuildIngredients(base.ingredients, _lineItems(s.ingredients));
      final List<Step> steps = StepLinker.link(ingredients, _rebuildSteps(base.steps, _lineItems(s.steps)));
      // An edit keeps the id, box, favourite, rating, cook log and photo; a simplified version survives only if the
      // steps were not touched.
      final bool stepsUnchanged =
          listEquals(base.steps.map((Step it) => it.text.kotlinTrim()).toList(), _lineItems(s.steps));
      final bool photoRemoved = s.photo == null && s.photoRef == null && (base.photo != null || base.photoRef != null);
      final Recipe saved = await _cloud.data.recipes.save(base.copyWith(
        id: editingId ?? '',
        boxId: editingId != null ? base.boxId : myBox,
        title: s.title.kotlinTrim(),
        servings: kotlinToIntOrNull(s.servings),
        prepMinutes: kotlinToIntOrNull(s.prep),
        cookMinutes: kotlinToIntOrNull(s.cook),
        totalMinutes: kotlinToIntOrNull(s.total),
        ingredients: ingredients,
        steps: steps,
        simplifiedSteps: editingId != null && stepsUnchanged ? base.simplifiedSteps : null,
        tags: s.tags.where((TagUi it) => it.selected).map((TagUi it) => it.name).toList(),
        courses: Course.normalize(s.courses),
        // Fable-pass fix: the photo as changed or removed on this screen (a new pick drops the old backed-up copy).
        photo: s.photo,
        photoRef: s.photoRef,
        createdAt: editingId != null ? base.createdAt : 0,
        updatedAt: 0,
      ));
      if (photoRemoved && saved.photoRef != null) {
        // A removed photo that only lived in the backup: the save keeps an unchanged photo's reference, so drop it.
        await _cloud.data.recipes.updateIf(saved.id, (Recipe r) => r.copyWith(photoRef: null), exactPhotoRef: true);
      }
      DraftStore.remove(draftKey);
      _dropPickedExcept(s.photo);
      if (!_disposed) state.value = _s.copyWith(saving: false, savedId: saved.id);
    } on Object {
      if (!_disposed) state.value = _s.copyWith(saving: false, saveError: "Couldn't save that. Try again.");
    }
  }

  /// Unchanged lines keep their parsed form and section; new lines join the section above them.
  List<Ingredient> _rebuildIngredients(List<Ingredient> original, List<String> lines) {
    final Map<String, List<Ingredient>> pool = <String, List<Ingredient>>{};
    for (final Ingredient i in original) {
      (pool[i.raw.kotlinTrim()] ??= <Ingredient>[]).add(i);
    }
    String? section = original.isEmpty ? null : original.first.section;
    return <Ingredient>[
      for (final String line in lines)
        () {
          final List<Ingredient>? list = pool[line];
          final Ingredient kept =
              (list != null && list.isNotEmpty) ? list.removeAt(0) : IngredientParser.parse(line, section);
          section = kept.section;
          return kept;
        }(),
    ];
  }

  List<Step> _rebuildSteps(List<Step> original, List<String> lines) {
    final Map<String, List<Step>> pool = <String, List<Step>>{};
    for (final Step s in original) {
      (pool[s.text.kotlinTrim()] ??= <Step>[]).add(s);
    }
    String? section = original.isEmpty ? null : original.first.section;
    return <Step>[
      for (final String line in lines)
        () {
          final List<Step>? list = pool[line];
          final Step? kept = (list != null && list.isNotEmpty) ? list.removeAt(0) : null;
          final Step step = Step(
            line,
            section: kept?.section ?? section,
            detail: kept?.detail,
            highlights: kept?.highlights ?? const <String>[],
          );
          section = step.section;
          return step;
        }(),
    ];
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}
