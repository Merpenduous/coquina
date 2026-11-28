// The view-model half of ui/tidy/AiTidyScreens.kt: pick -> run (server AI) -> review -> apply -> undo, shared by
// Organize and Clean up.
//
// Phase 5 must-do 7: the run catches anything thrown (`on Object`, not only Exception: the domain's İ/ı RecipeNumbers
// throw is an Error, PORTING.md "Accepted deviations") and keeps the results already gathered: TidyAi's whole run sits
// inside one `on Object` that hands back what came so far with its stop message (Phase 5e), and the screen's own catch
// below is the last line for anything thrown before a run starts.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../../services/tidy/tidy_ai.dart';
import '../../services/tidy/tidy_repository.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/model/course.dart';
import 'tidy_parts.dart';
import 'tidy_done.dart';
import 'tidy_run_file.dart';

enum AiStage { pick, running, review, done }

/// [accepted]: null = not decided yet (Clean up); Organize rows start ticked.
@immutable
final class AiRow<T> {
  const AiRow(this.recipe, this.value, this.accepted);

  final Recipe recipe;
  final T value;
  final bool? accepted;

  AiRow<T> withAccepted(bool accepted) => AiRow<T>(recipe, value, accepted);
}

@immutable
final class AiTidyState<T> {
  const AiTidyState({
    this.stage = AiStage.pick,
    this.loaded = false,
    this.recipes = const <Recipe>[],
    this.selected = const <String>{},
    this.readiness,
    this.progress = (0, 0),
    this.stopping = false,
    this.rows = const <Never>[],
    this.skipped = const <(String, String)>[],
    this.stopped,
    this.used = 0,
    this.replace = false,
    this.busy = false,
    this.result,
    this.undone,
    this.error,
  });

  final AiStage stage;
  final bool loaded;
  final List<Recipe> recipes;
  final Set<String> selected;
  final AiReadiness? readiness;
  final (int, int) progress;
  final bool stopping;
  final List<AiRow<T>> rows;
  final List<(String, String)> skipped;
  final String? stopped;
  final int used;
  final bool replace;
  final bool busy;
  final ApplyResult? result;
  final UndoResult? undone;
  final String? error;

  static const Object _keep = Object();

  AiTidyState<T> copyWith({
    AiStage? stage,
    bool? loaded,
    List<Recipe>? recipes,
    Set<String>? selected,
    Object? readiness = _keep,
    (int, int)? progress,
    bool? stopping,
    List<AiRow<T>>? rows,
    List<(String, String)>? skipped,
    Object? stopped = _keep,
    int? used,
    bool? replace,
    bool? busy,
    Object? result = _keep,
    Object? undone = _keep,
    Object? error = _keep,
  }) =>
      AiTidyState<T>(
        stage: stage ?? this.stage,
        loaded: loaded ?? this.loaded,
        recipes: recipes ?? this.recipes,
        selected: selected ?? this.selected,
        readiness: identical(readiness, _keep) ? this.readiness : readiness as AiReadiness?,
        progress: progress ?? this.progress,
        stopping: stopping ?? this.stopping,
        rows: rows ?? this.rows,
        skipped: skipped ?? this.skipped,
        stopped: identical(stopped, _keep) ? this.stopped : stopped as String?,
        used: used ?? this.used,
        replace: replace ?? this.replace,
        busy: busy ?? this.busy,
        result: identical(result, _keep) ? this.result : result as ApplyResult?,
        undone: identical(undone, _keep) ? this.undone : undone as UndoResult?,
        error: identical(error, _keep) ? this.error : error as String?,
      );
}

// 1.0.12: the controllers live as long as the app (TidyRuns), not as long as the screen, so a run keeps going when
// the screen is left; each answer is saved ([runFile]) and a run cut short by a killed app comes back as a review.
abstract class AiTidyController<T> {
  AiTidyController(this.cloud, {TidyRunFile? runFile, TidyDoneStore? done})
      : runFile = runFile ?? TidyRunFile(),
        done = done ?? TidyDoneStore() {
    _loading = _load();
    // Signing in or out (the Sign in button goes to Settings and back) re-checks by itself.
    String? uid = cloud.auth.signedInUser.value?.uid;
    _userSub = cloud.auth.signedInUser.stream.listen((AuthUser? u) {
      if (u?.uid == uid) return;
      uid = u?.uid;
      check();
    });
    check();
  }

  final CloudServices cloud;
  final TidyRunFile runFile;

  /// Todd's change (1.0.34): which recipes this tool already did (skipped by [runAllNew] until edited).
  final TidyDoneStore done;

  /// (new or edited, already done) for the one-tap button.
  final ValueNotifier<(int, int)> doneCounts = ValueNotifier<(int, int)>((0, 0));

  Future<void> _countDone() async {
    if (_disposed) return;
    try {
      // The box as it is now (an applied change is in the store, not in the list this screen loaded).
      final List<Recipe> all = await cloud.data.recipes.all();
      final int fresh = (await done.notDone(all)).length;
      if (!_disposed) doneCounts.value = (fresh, all.length - fresh);
    } on Object {
      // The box closed meanwhile (a wipe, a test ending): the counts just stay as they were.
    }
  }

  /// Todd's change (1.0.34): one tap runs every recipe that is new or edited since this tool last did it, in the
  /// background, with one review at the end.
  Future<void> runAllNew() async {
    if (state.value.stage != AiStage.pick) return;
    final Set<String> fresh = <String>{for (final Recipe r in await done.notDone(await cloud.data.recipes.all())) r.id};
    if (fresh.isEmpty) return;
    selectOnly(<Recipe>[for (final Recipe r in state.value.recipes) if (fresh.contains(r.id)) r]);
    run();
  }

  /// 1.0.39: true while Tidy everything is sending (the same recipes would go twice).
  bool Function()? blockedBy;

  /// Tidy everything marked recipes done in the same store: the "new" count is read again.
  Future<void> recount() => _countDone();

  /// "Start over": every recipe counts as new again.
  Future<void> forgetDone() async {
    await done.forgetAll();
    await _countDone();
  }
  final ValueNotifier<AiTidyState<T>> state = ValueNotifier<AiTidyState<T>>(AiTidyState<T>());
  StreamSubscription<AuthUser?>? _userSub;
  bool _disposed = false;
  int _checks = 0;

  bool startSelected(Recipe recipe);
  int usesFor(List<Recipe> recipes);
  Future<AiRun<T>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress,
      void Function(AiRun<T>) onStep);
  Map<String, Object?> valueToJson(T value);
  T? valueFromJson(Object? json);
  bool changes(Recipe recipe, T value);
  bool? get startAccepted;
  Future<ApplyResult> apply(List<(Recipe, T)> rows, {required bool replace});

  /// Would Apply really write this row? (Organize: depends on the replace switch.)
  bool writes(Recipe recipe, T value, {required bool replace}) => true;

  /// The rows Apply would write: accepted, and not already as suggested.
  List<AiRow<T>> toApply(AiTidyState<T> s) =>
      <AiRow<T>>[for (final AiRow<T> r in s.rows) if (r.accepted == true && writes(r.recipe, r.value, replace: s.replace)) r];

  int needed(AiTidyState<T> s) => usesFor(<Recipe>[for (final Recipe r in s.recipes) if (s.selected.contains(r.id)) r]);

  /// Recipes per use (Organize sends 20 at a time; Clean up one).
  int get batchSize => 1;

  DateTime? _runStarted;

  /// Todd's change (1.0.25): how long the current run has been going (for the time-left estimate).
  Duration get runElapsed => _runStarted == null ? Duration.zero : DateTime.now().difference(_runStarted!);

  void _update(AiTidyState<T> Function(AiTidyState<T>) f) {
    if (!_disposed) state.value = f(state.value);
  }

  late Future<void> _loading;

  /// Done when the list is loaded and any saved run is brought back (tests wait on it instead of polling).
  Future<void> get loading => _loading;

  Future<void> _load() async {
    final List<Recipe> all = List<Recipe>.of(await cloud.data.recipes.all())
      ..sort((Recipe a, Recipe b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    unawaited(Future<void>.microtask(_countDone));
    _update((AiTidyState<T> s) => s.copyWith(
          loaded: true,
          recipes: all,
          selected: <String>{for (final Recipe r in all) if (startSelected(r)) r.id},
        ));
    await _restore();
  }

  /// A saved run (the app was closed or killed): straight to its review. Its recipes are the copies that were sent,
  /// so Apply still skips any edited since (as it always does).
  Future<void> _restore() async {
    final Map<String, Object?>? saved = await runFile.read();
    if (saved == null || state.value.stage != AiStage.pick) return;
    final List<(Recipe, T)> results = <(Recipe, T)>[];
    for (final Object? r in (saved['results'] as List<Object?>?) ?? const <Object?>[]) {
      try {
        if (r is! Map<String, Object?>) continue;
        final T? value = valueFromJson(r['value']);
        if (value == null) continue;
        results.add((Recipe.fromJson(r['recipe']! as Map<String, Object?>), value));
      } on Object {
        // a row that can't be read is left out
      }
    }
    final List<(String, String)> skipped = <(String, String)>[
      for (final Object? it in (saved['skipped'] as List<Object?>?) ?? const <Object?>[])
        if (it is List<Object?> && it.length == 2 && it[0] is String && it[1] is String) (it[0]! as String, it[1]! as String),
    ];
    final bool finished = saved['finished'] == true;
    final Object? used = saved['used'];
    _toReview(
      AiRun<T>(results, skipped, used is int ? used : 0, finished ? saved['stopped'] as String? : interrupted),
      replace: saved['replace'] == true,
    );
  }

  Map<String, Object?> _saved(AiRun<T> run, {required bool finished, required bool replace}) => <String, Object?>{
        'finished': finished,
        'replace': replace,
        'used': run.used,
        'stopped': run.stopped,
        'skipped': <List<String>>[for (final (String, String) it in run.skipped) <String>[it.$1, it.$2]],
        'results': <Map<String, Object?>>[
          for (final (Recipe, T) r in run.results) <String, Object?>{'recipe': r.$1.toJson(), 'value': valueToJson(r.$2)},
        ],
      };

  /// Back to the start (a run that is going on is left alone). Throws away a review that was not applied.
  void reset() {
    final AiTidyState<T> s = state.value;
    if (s.stage == AiStage.running || s.busy) return;
    unawaited(runFile.clear());
    _update((AiTidyState<T> it) => AiTidyState<T>(readiness: it.readiness));
    _loading = _load();
  }

  /// Shown on a review brought back after the app was closed mid-run.
  static const String interrupted =
      "Coquina was closed before this finished. Here's what was done; the rest wasn't sent and didn't count.";

  void check() {
    final int n = ++_checks;
    _update((AiTidyState<T> s) => s.copyWith(readiness: null));
    unawaited(() async {
      AiReadiness r;
      try {
        r = await cloud.tidyAi.readiness();
      } on Object {
        r = AiReadiness.offline;
      }
      if (n == _checks) _update((AiTidyState<T> s) => s.copyWith(readiness: r));
    }());
  }

  void toggle(String id) => _update((AiTidyState<T> s) => s.copyWith(
        selected: s.selected.contains(id) ? (Set<String>.of(s.selected)..remove(id)) : <String>{...s.selected, id},
      ));

  void selectOnly(List<Recipe> recipes) =>
      _update((AiTidyState<T> s) => s.copyWith(selected: <String>{for (final Recipe r in recipes) r.id}));

  void setReplace(bool on) => _update((AiTidyState<T> s) => s.copyWith(replace: on));

  void setAccepted(String id, bool accepted) => _update((AiTidyState<T> s) => s.copyWith(
        rows: <AiRow<T>>[for (final AiRow<T> r in s.rows) r.recipe.id == id ? r.withAccepted(accepted) : r],
      ));

  void stopRun() => _update((AiTidyState<T> s) => s.copyWith(stopping: true));

  void run() {
    final AiTidyState<T> s = state.value;
    if (s.stage != AiStage.pick || !canRun(s.readiness, needed(s)) || (blockedBy?.call() ?? false)) return;
    _runStarted = DateTime.now();
    _update((AiTidyState<T> it) => it.copyWith(stage: AiStage.running, progress: (0, 0), stopping: false, error: null));
    unawaited(() async {
      AiRun<T> run;
      try {
        // Read again: the review compares against what was sent, not against an old copy of the list.
        final List<Recipe> picked = <Recipe>[];
        for (final Recipe r in s.recipes) {
          if (!s.selected.contains(r.id)) continue;
          final Recipe? fresh = await cloud.data.recipes.get(r.id);
          if (fresh != null) picked.add(fresh);
        }
        run = await ask(picked, () => !state.value.stopping,
            (int done, int total) => _update((AiTidyState<T> it) => it.copyWith(progress: (done, total))),
            (AiRun<T> soFar) {
              unawaited(runFile.write(_saved(soFar, finished: false, replace: s.replace)));
              // Todd's change (1.0.36, "they don't remember recipes they've already done"): each recipe is done as
              // soon as its answer is in, changed or not, so a run that stops, is stopped or is killed never sends it
              // again (until it is edited). Applying later re-marks it as it is after the change.
              unawaited(done.markDone(<Recipe>[for (final (Recipe, T) r in soFar.results) r.$1]).then((_) => _countDone()));
            });
      } on Object {
        // Must-do 7: anything at all (TidyAi already hands back what came before its own stop).
        run = AiRun<T>(const <Never>[], const <(String, String)>[], 0, FunctionsAiGateway.genericMessage);
      }
      unawaited(runFile.write(_saved(run, finished: true, replace: state.value.replace)));
      _toReview(run);
    }());
  }

  void _toReview(AiRun<T> run, {bool? replace}) {
    final List<(Recipe, T)> changed = <(Recipe, T)>[];
    final List<(Recipe, T)> same = <(Recipe, T)>[];
    for (final (Recipe, T) r in run.results) {
      bool c;
      try {
        c = changes(r.$1, r.$2);
      } on Object {
        c = false; // must-do 7: a row that cannot be compared is left as it was, the others are kept
      }
      (c ? changed : same).add(r);
    }
    _update((AiTidyState<T> it) => it.copyWith(
          stage: AiStage.review,
          rows: <AiRow<T>>[for (final (Recipe, T) r in changed) AiRow<T>(r.$1, r.$2, startAccepted)],
          skipped: <(String, String)>[...run.skipped, for (final (Recipe, T) r in same) (r.$1.title, 'nothing to change')],
          stopped: run.stopped,
          used: run.used,
          replace: replace,
        ));
    // Todd's change (1.0.25): a review with nothing to apply is not kept for later, so it never comes back on the
    // next visit or launch (the screen still shows it until it is left).
    if (changed.isEmpty) unawaited(runFile.clear());
    // Todd's change (1.0.34): nothing to change = done (until edited).
    unawaited(done.markDone(<Recipe>[for (final (Recipe, T) r in same) r.$1]).then((_) => _countDone()));
  }

  void applyAccepted() {
    final AiTidyState<T> s = state.value;
    final List<AiRow<T>> rows = toApply(s);
    if (s.busy || rows.isEmpty) return;
    _update((AiTidyState<T> it) => it.copyWith(busy: true, error: null));
    unawaited(() async {
      try {
        final ApplyResult result =
            await apply(<(Recipe, T)>[for (final AiRow<T> r in rows) (r.recipe, r.value)], replace: s.replace);
        unawaited(runFile.clear());
        // Todd's change (1.0.34): every reviewed recipe is done now (applied ones as they are after applying; the ones
        // turned down as they were), so the next one-tap run skips them until they are edited.
        final List<Recipe> reviewed = <Recipe>[];
        for (final AiRow<T> r in s.rows) {
          final Recipe? fresh = await cloud.data.recipes.get(r.recipe.id);
          if (fresh != null) reviewed.add(fresh);
        }
        await done.markDone(reviewed);
        await _countDone();
        _update((AiTidyState<T> it) => it.copyWith(busy: false, stage: AiStage.done, result: result));
      } on Object {
        _update((AiTidyState<T> it) =>
            it.copyWith(busy: false, error: "Couldn't save all of that. Check Recent changes in Tidy up."));
      }
    }());
  }

  void undo() {
    final String? id = state.value.result?.batchId;
    if (id == null || state.value.busy) return;
    _update((AiTidyState<T> it) => it.copyWith(busy: true));
    unawaited(() async {
      UndoResult? r;
      try {
        r = await cloud.tidy.undo(id);
      } on Object {
        r = null;
      }
      _update((AiTidyState<T> it) => it.copyWith(busy: false, undone: r));
    }());
  }

  void dispose() {
    _disposed = true;
    unawaited(_userSub?.cancel());
    state.dispose();
  }
}

class OrganizeController extends AiTidyController<OrganizeSuggestion> {
  OrganizeController(super.cloud, {super.runFile, super.done});

  @override
  bool startSelected(Recipe recipe) => OrganizeLogic.needsOrganizing(recipe);

  @override
  int usesFor(List<Recipe> recipes) => OrganizeLogic.usesFor(recipes.length);

  @override
  int get batchSize => OrganizeLogic.batch;

  @override
  Future<AiRun<OrganizeSuggestion>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress,
          void Function(AiRun<OrganizeSuggestion>) onStep) =>
      cloud.tidyAi.organize(recipes, keepGoing: keepGoing, onProgress: onProgress, onStep: onStep);

  @override
  Map<String, Object?> valueToJson(OrganizeSuggestion v) => organizeToJson(v);

  @override
  OrganizeSuggestion? valueFromJson(Object? j) => organizeFromJson(j);

  @override
  bool changes(Recipe recipe, OrganizeSuggestion value) =>
      TidyFilters.applyOrganize(recipe, value, false) != recipe || TidyFilters.applyOrganize(recipe, value, true) != recipe;

  @override
  bool writes(Recipe recipe, OrganizeSuggestion value, {required bool replace}) =>
      TidyFilters.applyOrganize(recipe, value, replace) != recipe;

  @override
  bool? get startAccepted => true;

  @override
  Future<ApplyResult> apply(List<(Recipe, OrganizeSuggestion)> rows, {required bool replace}) =>
      cloud.tidy.applyOrganize(rows, replace: replace);
}

class CleanUpController extends AiTidyController<CleanedText> {
  CleanUpController(super.cloud, {super.runFile, super.done});

  @override
  bool startSelected(Recipe recipe) => false;

  @override
  int usesFor(List<Recipe> recipes) => recipes.where(TidyAi.canCleanUp).length;

  /// Todd's change (1.0.38): batch Clean up sends up to 6 recipes per call (the uses stay one per recipe).
  @override
  int get batchSize => cloud.tidyAi.cleanUpPerCall;

  @override
  Future<AiRun<CleanedText>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress,
          void Function(AiRun<CleanedText>) onStep) =>
      cloud.tidyAi.cleanUp(recipes, keepGoing: keepGoing, onProgress: onProgress, onStep: onStep);

  @override
  Map<String, Object?> valueToJson(CleanedText v) => cleanedToJson(v);

  @override
  CleanedText? valueFromJson(Object? j) => cleanedFromJson(j);

  @override
  bool changes(Recipe recipe, CleanedText value) => CleanUpLogic.diff(recipe, value).isNotEmpty;

  @override
  bool? get startAccepted => null;

  @override
  Future<ApplyResult> apply(List<(Recipe, CleanedText)> rows, {required bool replace}) => cloud.tidy.applyCleanUp(rows);
}

/// The saved-run JSON of an Organize suggestion and a Clean up answer (also used by Tidy everything).
Map<String, Object?> organizeToJson(OrganizeSuggestion v) => <String, Object?>{
      'recipeId': v.recipeId,
      'courses': <String>[for (final Course c in v.courses) c.wire],
      'tags': v.tags,
      'cuisine': v.cuisine,
      'unsent': v.unsent,
    };

OrganizeSuggestion? organizeFromJson(Object? j) {
  if (j is! Map<String, Object?>) return null;
  List<String> texts(Object? x) => x is List<Object?> ? x.whereType<String>().toList() : const <String>[];
  final Object? id = j['recipeId'];
  final Object? cuisine = j['cuisine'];
  if (id is! String || cuisine is! String) return null;
  return OrganizeSuggestion(id, <Course>[for (final String w in texts(j['courses'])) ?Course.fromName(w)], texts(j['tags']),
      cuisine, unsent: texts(j['unsent']));
}

Map<String, Object?> cleanedToJson(CleanedText v) =>
    <String, Object?>{'title': v.title, 'ingredients': v.ingredients, 'steps': v.steps, 'changes': v.changes};

CleanedText? cleanedFromJson(Object? j) {
  if (j is! Map<String, Object?>) return null;
  List<String>? texts(Object? x) => x is List<Object?> && x.every((Object? e) => e is String) ? x.cast<String>() : null;
  final Object? title = j['title'];
  final List<String>? ing = texts(j['ingredients']), steps = texts(j['steps']), changes = texts(j['changes']);
  if (title is! String || ing == null || steps == null || changes == null) return null;
  return CleanedText(title, ing, steps, changes);
}

/// Todd's change (1.0.25): the run's progress as recipe ranges, not batch numbers: "Recipes 21–40 of 940" (Organize,
/// [batchSize] 20) or "Recipe 3 of 47" (Clean up). [done] uses of [batches] are finished; [recipes] is how many the
/// run covers (clamped to what the batches can hold). Null when there is only one use (the screen says "Asking").
String? batchProgressLabel(int done, int batches, int batchSize, int recipes) {
  if (batches <= 1 || batchSize < 1) return null;
  final int total = recipes.clamp((batches - 1) * batchSize + 1, batches * batchSize);
  final int at = done.clamp(0, batches - 1);
  if (batchSize == 1) return 'Recipe ${at + 1} of $total';
  final int from = at * batchSize + 1;
  final int to = ((at + 1) * batchSize).clamp(from, total);
  return 'Recipes $from\u2013$to of $total';
}

/// Todd's change (1.0.25): what a run will cover, before it starts: "940 recipes, about 47 uses".
String runSizeLabel(int recipes, int uses) =>
    '${recipes == 1 ? '1 recipe' : '$recipes recipes'}, about ${uses == 1 ? '1 use' : '$uses uses'}';

/// Todd's change (1.0.25): "Advanced features can take several minutes on a large number of recipes".
const String manyBatchesMessage = 'Advanced features can take several minutes on a large number of recipes.';

/// Seconds one use takes when none has finished yet (Organize measured ~7-9 s, Clean up ~3-6 s; erring long).
const int fallbackSecondsPerBatch = 20;

/// The rough time left after [done] of [total] uses in [elapsed]: the average of the finished ones, or
/// [fallbackSecondsPerBatch] before the first. Null for a single use (the screen keeps "can take up to a minute").
String? timeLeftLabel(int done, int total, Duration elapsed) {
  if (total <= 1) return null;
  final int left = (total - done).clamp(0, total);
  if (left == 0) return 'Almost done';
  final double perBatch = done > 0 ? elapsed.inMilliseconds / 1000 / done : fallbackSecondsPerBatch.toDouble();
  final double seconds = perBatch * left;
  if (seconds < 60) return 'Less than a minute left';
  final int minutes = (seconds / 60).ceil();
  return minutes == 1 ? 'About 1 minute left' : 'About $minutes minutes left';
}
