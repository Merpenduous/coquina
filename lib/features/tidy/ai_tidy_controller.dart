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
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../../services/tidy/tidy_ai.dart';
import '../../services/tidy/tidy_repository.dart';
import '../../domain/cloud_contracts.dart';
import 'tidy_parts.dart';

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

abstract class AiTidyController<T> {
  AiTidyController(this.cloud) {
    unawaited(_load());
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
  final ValueNotifier<AiTidyState<T>> state = ValueNotifier<AiTidyState<T>>(AiTidyState<T>());
  StreamSubscription<AuthUser?>? _userSub;
  bool _disposed = false;
  int _checks = 0;

  bool startSelected(Recipe recipe);
  int usesFor(List<Recipe> recipes);
  Future<AiRun<T>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress);
  bool changes(Recipe recipe, T value);
  bool? get startAccepted;
  Future<ApplyResult> apply(List<(Recipe, T)> rows, {required bool replace});

  /// Would Apply really write this row? (Organize: depends on the replace switch.)
  bool writes(Recipe recipe, T value, {required bool replace}) => true;

  /// The rows Apply would write: accepted, and not already as suggested.
  List<AiRow<T>> toApply(AiTidyState<T> s) =>
      <AiRow<T>>[for (final AiRow<T> r in s.rows) if (r.accepted == true && writes(r.recipe, r.value, replace: s.replace)) r];

  int needed(AiTidyState<T> s) => usesFor(<Recipe>[for (final Recipe r in s.recipes) if (s.selected.contains(r.id)) r]);

  void _update(AiTidyState<T> Function(AiTidyState<T>) f) {
    if (!_disposed) state.value = f(state.value);
  }

  Future<void> _load() async {
    final List<Recipe> all = List<Recipe>.of(await cloud.data.recipes.all())
      ..sort((Recipe a, Recipe b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    _update((AiTidyState<T> s) => s.copyWith(
          loaded: true,
          recipes: all,
          selected: <String>{for (final Recipe r in all) if (startSelected(r)) r.id},
        ));
  }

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
    if (s.stage != AiStage.pick || !canRun(s.readiness, needed(s))) return;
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
            (int done, int total) => _update((AiTidyState<T> it) => it.copyWith(progress: (done, total))));
      } on Object {
        // Must-do 7: anything at all (TidyAi already hands back what came before its own stop).
        run = AiRun<T>(const <Never>[], const <(String, String)>[], 0, FunctionsAiGateway.genericMessage);
      }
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
          ));
    }());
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
  OrganizeController(super.cloud);

  @override
  bool startSelected(Recipe recipe) => OrganizeLogic.needsOrganizing(recipe);

  @override
  int usesFor(List<Recipe> recipes) => OrganizeLogic.usesFor(recipes.length);

  @override
  Future<AiRun<OrganizeSuggestion>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress) =>
      cloud.tidyAi.organize(recipes, keepGoing: keepGoing, onProgress: onProgress);

  @override
  bool changes(Recipe recipe, OrganizeSuggestion value) =>
      OrganizeLogic.apply(recipe, value, false) != recipe || OrganizeLogic.apply(recipe, value, true) != recipe;

  @override
  bool writes(Recipe recipe, OrganizeSuggestion value, {required bool replace}) =>
      OrganizeLogic.apply(recipe, value, replace) != recipe;

  @override
  bool? get startAccepted => true;

  @override
  Future<ApplyResult> apply(List<(Recipe, OrganizeSuggestion)> rows, {required bool replace}) =>
      cloud.tidy.applyOrganize(rows, replace: replace);
}

class CleanUpController extends AiTidyController<CleanedText> {
  CleanUpController(super.cloud);

  @override
  bool startSelected(Recipe recipe) => false;

  @override
  int usesFor(List<Recipe> recipes) => recipes.where(TidyAi.canCleanUp).length;

  @override
  Future<AiRun<CleanedText>> ask(List<Recipe> recipes, bool Function() keepGoing, void Function(int, int) onProgress) =>
      cloud.tidyAi.cleanUp(recipes, keepGoing: keepGoing, onProgress: onProgress);

  @override
  bool changes(Recipe recipe, CleanedText value) => CleanUpLogic.diff(recipe, value).isNotEmpty;

  @override
  bool? get startAccepted => null;

  @override
  Future<ApplyResult> apply(List<(Recipe, CleanedText)> rows, {required bool replace}) => cloud.tidy.applyCleanUp(rows);
}
