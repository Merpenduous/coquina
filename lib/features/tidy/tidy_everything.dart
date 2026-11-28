// Todd's change (1.0.39, "Tidy everything"): one button that runs Clean up, Organize and (at the level picked) Simplify
// on every recipe that is new or edited since, in the background, with ONE review at the end. Nothing changes until
// the review is applied; every change goes into Tidy up's undo list (one entry per tool), and Undo here takes back all
// of them. The estimate (recipes and uses) shows before anything is sent.
//
// Order of the AI work: Clean up first, so Simplify reads the cleaned-up steps; then Organize; then Simplify (pass 1,
// and for "Go further" passes 2 and 3 on the ones that are still changing). Order of the writes: Organize (courses,
// tags), then Clean up (title, ingredients, steps), then Simplify (simplified steps only: the recipe's own steps are
// never replaced, so the original is always there). Each write checks the recipe was not edited since it was sent,
// and Organize's check reads the title, which is why it goes before Clean up.
//
// The run belongs to the app (TidyRuns), like the single tools: leaving the screen does not stop it, each answer is
// saved, and a run cut short by a killed app comes back as its review.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/advanced_feature.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../../services/tidy/tidy_ai.dart';
import '../../services/tidy/tidy_repository.dart';
import '../detail/detail_controller.dart' show isStaleSimplification;
import 'ai_tidy_controller.dart';
import 'tidy_done.dart';
import 'tidy_parts.dart';
import 'tidy_run_file.dart';

/// The Simplify level: the same steps as on a recipe (Simplify, then up to two "Go further" passes).
enum SimplifyLevel {
  off('Off', 'Leaves the steps as they are.'),
  light('Simplify', 'Fewer, shorter steps. 1 use per recipe.'),
  further('Go further', 'As short as it can safely go, for cooks who know the basics. Up to 3 uses per recipe.');

  const SimplifyLevel(this.label, this.note);

  final String label;
  final String note;
}

enum EverythingStage { pick, running, review, done }

enum EverythingPhase {
  cleanUp('Cleaning up'),
  organize('Organizing'),
  simplify('Simplifying');

  const EverythingPhase(this.verb);

  final String verb;
}

@immutable
final class EvRow<T> {
  const EvRow(this.recipe, this.value, {this.accepted = true});

  final Recipe recipe;
  final T value;
  final bool accepted;

  EvRow<T> withAccepted(bool on) => EvRow<T>(recipe, value, accepted: on);
}

/// What a run will take, before it starts.
@immutable
final class EverythingPlan {
  const EverythingPlan({
    this.cleanUp = const <Recipe>[],
    this.organize = const <Recipe>[],
    this.simplifyNew = const <Recipe>[],
    this.simplifyHave = const <Recipe>[],
    this.level = SimplifyLevel.light,
  });

  final List<Recipe> cleanUp;
  final List<Recipe> organize;

  /// Recipes Simplify starts from scratch (pass 1).
  final List<Recipe> simplifyNew;

  /// "Go further" only: recipes already simplified on their own screen, which start at pass 2.
  final List<Recipe> simplifyHave;
  final SimplifyLevel level;

  int get recipes =>
      <String>{for (final Recipe r in <Recipe>[...cleanUp, ...organize, ...simplifyNew, ...simplifyHave]) r.id}.length;

  int get cleanUpUses => cleanUp.where(TidyAi.canCleanUp).length;
  int get organizeUses => OrganizeLogic.usesFor(organize.length);
  int get simplifyUses => switch (level) {
        SimplifyLevel.off => 0,
        SimplifyLevel.light => simplifyNew.length,
        SimplifyLevel.further => simplifyNew.length * 3 + simplifyHave.length * 2,
      };

  /// The most it can cost. Uses that change nothing are given back by the server, so it is often less.
  int get uses => cleanUpUses + organizeUses + simplifyUses;
}

@immutable
final class EverythingState {
  const EverythingState({
    this.stage = EverythingStage.pick,
    this.loaded = false,
    this.level = SimplifyLevel.light,
    this.plan = const EverythingPlan(),
    this.readiness,
    this.phase = EverythingPhase.cleanUp,
    this.pass = 1,
    this.progress = (0, 0),
    this.stopping = false,
    this.cleanRows = const <Never>[],
    this.organizeRows = const <Never>[],
    this.simplifyRows = const <Never>[],
    this.skipped = const <(String, String)>[],
    this.stopped,
    this.used = 0,
    this.busy = false,
    this.applied,
    this.undone,
    this.error,
  });

  final EverythingStage stage;
  final bool loaded;
  final SimplifyLevel level;
  final EverythingPlan plan;
  final AiReadiness? readiness;
  final EverythingPhase phase;
  final int pass;
  final (int, int) progress;
  final bool stopping;
  final List<EvRow<CleanedText>> cleanRows;
  final List<EvRow<OrganizeSuggestion>> organizeRows;
  final List<EvRow<List<Step>>> simplifyRows;
  final List<(String, String)> skipped;
  final String? stopped;
  final int used;
  final bool busy;
  final EverythingApplied? applied;
  final UndoResult? undone;
  final String? error;

  bool get hasRows => cleanRows.isNotEmpty || organizeRows.isNotEmpty || simplifyRows.isNotEmpty;

  int get accepted =>
      cleanRows.where((EvRow<CleanedText> r) => r.accepted).length +
      organizeRows.where((EvRow<OrganizeSuggestion> r) => r.accepted).length +
      simplifyRows.where((EvRow<List<Step>> r) => r.accepted).length;

  static const Object _keep = Object();

  EverythingState copyWith({
    EverythingStage? stage,
    bool? loaded,
    SimplifyLevel? level,
    EverythingPlan? plan,
    Object? readiness = _keep,
    EverythingPhase? phase,
    int? pass,
    (int, int)? progress,
    bool? stopping,
    List<EvRow<CleanedText>>? cleanRows,
    List<EvRow<OrganizeSuggestion>>? organizeRows,
    List<EvRow<List<Step>>>? simplifyRows,
    List<(String, String)>? skipped,
    Object? stopped = _keep,
    int? used,
    bool? busy,
    Object? applied = _keep,
    Object? undone = _keep,
    Object? error = _keep,
  }) =>
      EverythingState(
        stage: stage ?? this.stage,
        loaded: loaded ?? this.loaded,
        level: level ?? this.level,
        plan: plan ?? this.plan,
        readiness: identical(readiness, _keep) ? this.readiness : readiness as AiReadiness?,
        phase: phase ?? this.phase,
        pass: pass ?? this.pass,
        progress: progress ?? this.progress,
        stopping: stopping ?? this.stopping,
        cleanRows: cleanRows ?? this.cleanRows,
        organizeRows: organizeRows ?? this.organizeRows,
        simplifyRows: simplifyRows ?? this.simplifyRows,
        skipped: skipped ?? this.skipped,
        stopped: identical(stopped, _keep) ? this.stopped : stopped as String?,
        used: used ?? this.used,
        busy: busy ?? this.busy,
        applied: identical(applied, _keep) ? this.applied : applied as EverythingApplied?,
        undone: identical(undone, _keep) ? this.undone : undone as UndoResult?,
        error: identical(error, _keep) ? this.error : error as String?,
      );
}

/// What Apply wrote: recipes changed per tool, the ones edited meanwhile (left alone), and the undo entries.
@immutable
final class EverythingApplied {
  const EverythingApplied(this.cleaned, this.organized, this.simplified, this.stale, this.batchIds);

  final int cleaned;
  final int organized;
  final int simplified;
  final List<String> stale;
  final List<String> batchIds;

  int get changed => cleaned + organized + simplified;
}

class TidyEverythingController {
  TidyEverythingController(
    this.cloud, {
    TidyRunFile? runFile,
    TidyDoneStore? cleanUpDone,
    TidyDoneStore? organizeDone,
    TidyDoneStore? simplifyDone,
    TidyDoneStore? furtherDone,
    this.busyElsewhere,
    this.onMarked,
  })  : runFile = runFile ?? TidyRunFile(),
        cleanUpDone = cleanUpDone ?? TidyDoneStore(withTags: false),
        organizeDone = organizeDone ?? TidyDoneStore(),
        simplifyDone = simplifyDone ?? TidyDoneStore(withTags: false),
        furtherDone = furtherDone ?? TidyDoneStore(withTags: false) {
    unawaited(_load());
    check();
  }

  final CloudServices cloud;
  final TidyRunFile runFile;

  /// Shared with the Clean up and Organize screens: a recipe this run looked at is done for those tools too.
  final TidyDoneStore cleanUpDone;
  final TidyDoneStore organizeDone;

  /// Simplify at each level ("Go further" done also counts as Simplify done).
  final TidyDoneStore simplifyDone;
  final TidyDoneStore furtherDone;

  /// A single Clean up or Organize run is going on (the two would send the same recipes twice).
  final bool Function()? busyElsewhere;

  /// Called after recipes were marked done (the single tools re-count their "new" numbers).
  final VoidCallback? onMarked;

  final ValueNotifier<EverythingState> state = ValueNotifier<EverythingState>(const EverythingState());
  bool _disposed = false;
  int _checks = 0;
  int _plans = 0;
  DateTime? _runStarted;

  Duration get runElapsed => _runStarted == null ? Duration.zero : DateTime.now().difference(_runStarted!);

  void _update(EverythingState Function(EverythingState) f) {
    if (!_disposed) state.value = f(state.value);
  }

  Future<void> _load() async {
    await replan();
    await _restore();
  }

  /// Works out [EverythingPlan] for the box as it is now and the level picked.
  Future<void> replan() async {
    final int n = ++_plans;
    final SimplifyLevel level = state.value.level;
    EverythingPlan plan;
    try {
      plan = await planFor(await cloud.data.recipes.all(), level);
    } on Object {
      plan = EverythingPlan(level: level);
    }
    if (n == _plans) _update((EverythingState s) => s.copyWith(loaded: true, plan: plan));
  }

  Future<EverythingPlan> planFor(List<Recipe> all, SimplifyLevel wanted) async {
    // Todd's change (1.0.39): a feature switched off in Settings is left out of the run.
    Set<AdvancedFeature> off;
    try {
      off = AdvancedFeature.parse(await cloud.data.settings.advancedOff.first);
    } on Object {
      off = const <AdvancedFeature>{};
    }
    final SimplifyLevel level = off.contains(AdvancedFeature.simplify) ? SimplifyLevel.off : wanted;
    final List<Recipe> sorted = List<Recipe>.of(all)
      ..sort((Recipe a, Recipe b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final List<Recipe> clean = off.contains(AdvancedFeature.cleanUp) ? const <Recipe>[] : await cleanUpDone.notDone(sorted);
    final List<Recipe> organize =
        off.contains(AdvancedFeature.organize) ? const <Recipe>[] : await organizeDone.notDone(sorted);
    final List<Recipe> simplifyNew = <Recipe>[];
    final List<Recipe> simplifyHave = <Recipe>[];
    if (level != SimplifyLevel.off) {
      final TidyDoneStore store = level == SimplifyLevel.further ? furtherDone : simplifyDone;
      for (final Recipe r in await store.notDone(sorted)) {
        if (r.steps.length < 2) continue; // one step can't get any shorter
        final List<Step>? have = r.simplifiedSteps;
        final bool fresh = have != null && have.isNotEmpty && !isStaleSimplification(have.length, r.steps.length);
        if (!fresh) {
          simplifyNew.add(r);
        } else if (level == SimplifyLevel.further) {
          simplifyHave.add(r);
        }
        // light + already simplified on its own screen: nothing to do
      }
    }
    return EverythingPlan(
      cleanUp: <Recipe>[for (final Recipe r in clean) if (TidyAi.canCleanUp(r)) r],
      organize: organize,
      simplifyNew: simplifyNew,
      simplifyHave: simplifyHave,
      level: level,
    );
  }

  void setLevel(SimplifyLevel level) {
    if (state.value.stage != EverythingStage.pick || state.value.level == level) return;
    _update((EverythingState s) => s.copyWith(level: level));
    unawaited(replan());
  }

  void check() {
    final int n = ++_checks;
    _update((EverythingState s) => s.copyWith(readiness: null));
    unawaited(() async {
      AiReadiness r;
      try {
        r = await cloud.tidyAi.readiness();
      } on Object {
        r = AiReadiness.offline;
      }
      if (n == _checks) _update((EverythingState s) => s.copyWith(readiness: r));
    }());
  }

  bool get canStart {
    final EverythingState s = state.value;
    return s.stage == EverythingStage.pick && s.loaded && canRun(s.readiness, s.plan.uses) && !(busyElsewhere?.call() ?? false);
  }

  void stopRun() => _update((EverythingState s) => s.copyWith(stopping: true));

  bool _keepGoing() => !state.value.stopping;

  void run() {
    if (!canStart) return;
    final EverythingPlan plan = state.value.plan;
    _runStarted = DateTime.now();
    _update((EverythingState s) => s.copyWith(
          stage: EverythingStage.running,
          phase: EverythingPhase.cleanUp,
          pass: 1,
          progress: (0, 0),
          stopping: false,
          error: null,
          cleanRows: const <EvRow<CleanedText>>[],
          organizeRows: const <EvRow<OrganizeSuggestion>>[],
          simplifyRows: const <EvRow<List<Step>>>[],
          skipped: const <(String, String)>[],
          stopped: null,
          used: 0,
        ));
    unawaited(_go(plan));
  }

  // What the run has so far (also what is saved after each answer).
  List<(Recipe, CleanedText)> _cleaned = <(Recipe, CleanedText)>[];
  List<(Recipe, OrganizeSuggestion)> _organized = <(Recipe, OrganizeSuggestion)>[];
  final Map<String, (Recipe, List<Step>)> _simplified = <String, (Recipe, List<Step>)>{};
  final List<(String, String)> _skipped = <(String, String)>[];
  int _used = 0;

  void _progress(EverythingPhase phase, int pass, int done, int total) =>
      _update((EverythingState s) => s.copyWith(phase: phase, pass: pass, progress: (done, total)));

  Future<void> _go(EverythingPlan plan) async {
    _cleaned = <(Recipe, CleanedText)>[];
    _organized = <(Recipe, OrganizeSuggestion)>[];
    _simplified.clear();
    _skipped.clear();
    _used = 0;
    String? stopped;
    try {
      // Read again: the review compares against what was sent.
      Future<List<Recipe>> fresh(List<Recipe> xs) async =>
          <Recipe>[for (final Recipe r in xs) if (await cloud.data.recipes.get(r.id) case final Recipe f) f];

      final List<Recipe> toClean = await fresh(plan.cleanUp);
      if (toClean.isNotEmpty) {
        final AiRun<CleanedText> run = await cloud.tidyAi.cleanUp(toClean,
            keepGoing: _keepGoing,
            onProgress: (int d, int t) => _progress(EverythingPhase.cleanUp, 1, d, t),
            onStep: (AiRun<CleanedText> soFar) {
              _cleaned = soFar.results;
              _save(plan.level, finished: false, used: _used + soFar.used);
              unawaited(_mark(cleanUpDone, <Recipe>[for (final (Recipe, CleanedText) r in soFar.results) r.$1]));
            });
        _cleaned = run.results;
        _skipped.addAll(run.skipped);
        _used += run.used;
        stopped = run.stopped;
      }

      final List<Recipe> toOrganize = stopped == null ? await fresh(plan.organize) : const <Recipe>[];
      if (toOrganize.isNotEmpty) {
        final AiRun<OrganizeSuggestion> run = await cloud.tidyAi.organize(toOrganize,
            keepGoing: _keepGoing,
            onProgress: (int d, int t) => _progress(EverythingPhase.organize, 1, d, t),
            onStep: (AiRun<OrganizeSuggestion> soFar) {
              _organized = soFar.results;
              _save(plan.level, finished: false, used: _used + soFar.used);
              unawaited(_mark(organizeDone, <Recipe>[for (final (Recipe, OrganizeSuggestion) r in soFar.results) r.$1]));
            });
        _organized = run.results;
        _skipped.addAll(run.skipped);
        _used += run.used;
        stopped = run.stopped;
      }

      if (stopped == null && plan.level != SimplifyLevel.off) {
        stopped = await _simplify(plan, fresh);
      }
    } on Object {
      stopped = FunctionsAiGateway.genericMessage; // what came before is kept
    }
    _save(plan.level, finished: true, used: _used, stopped: stopped);
    _toReview(_cleaned, _organized, _simplified.values.toList(), List<(String, String)>.of(_skipped), _used, stopped);
  }

  /// The cleaned-up version of [r] when this run cleaned it up, else [r]: what Simplify reads.
  Recipe _base(Recipe r) {
    for (final (Recipe seen, CleanedText c) in _cleaned) {
      if (seen.id == r.id) return CleanUpLogic.apply(r, c);
    }
    return r;
  }

  Future<String?> _simplify(EverythingPlan plan, Future<List<Recipe>> Function(List<Recipe>) fresh) async {
    final Map<String, Recipe> originals = <String, Recipe>{
      for (final Recipe r in await fresh(<Recipe>[...plan.simplifyNew, ...plan.simplifyHave])) r.id: r,
    };
    // The steps each recipe would show now: pass 1's answer, or the simplification it already had.
    final Map<String, List<Step>> current = <String, List<Step>>{};
    final int passes = plan.level == SimplifyLevel.further ? 3 : 1;

    Future<(String?, Set<String>)> pass(int n, List<Recipe> recipes) async {
      if (recipes.isEmpty) return (null, <String>{});
      final AiRun<List<Step>> run = await cloud.tidyAi.simplify(recipes,
          pass: n,
          keepGoing: _keepGoing,
          onProgress: (int d, int t) => _progress(EverythingPhase.simplify, n, d, t),
          onStep: (AiRun<List<Step>> soFar) {
            _take(originals, soFar.results);
            _save(plan.level, finished: false, used: _used + soFar.used);
          });
      _take(originals, run.results);
      for (final (Recipe r, List<Step> steps) in run.results) {
        current[r.id] = steps;
      }
      _skipped.addAll(run.skipped);
      _used += run.used;
      return (run.stopped, <String>{for (final (Recipe r, List<Step> _) in run.results) r.id});
    }

    final List<Recipe> first = <Recipe>[
      for (final Recipe r in plan.simplifyNew) if (originals[r.id] case final Recipe o) _base(o),
    ];
    var (String? stopped, Set<String> moving) = await pass(1, first);
    for (final Recipe r in plan.simplifyHave) {
      final Recipe? o = originals[r.id];
      if (o?.simplifiedSteps case final List<Step> have) {
        current[r.id] = have;
        moving.add(r.id);
      }
    }
    // Only the ones a pass changed go on to the next (the recipe screen stops the same way).
    for (int n = 2; n <= passes && stopped == null && moving.isNotEmpty; n++) {
      (stopped, moving) = await pass(n, <Recipe>[
        for (final String id in moving)
          if (originals[id] case final Recipe o) _base(o).copyWith(steps: current[id]),
      ]);
    }
    await _mark(simplifyDone, originals.values);
    if (plan.level == SimplifyLevel.further) await _mark(furtherDone, originals.values);
    return stopped;
  }

  /// Simplify results are kept against the recipe as it was read (not the cleaned copy that was sent).
  void _take(Map<String, Recipe> originals, List<(Recipe, List<Step>)> results) {
    for (final (Recipe sent, List<Step> steps) in results) {
      final Recipe? o = originals[sent.id];
      if (o != null) _simplified[o.id] = (o, steps);
    }
  }

  Future<void> _mark(TidyDoneStore store, Iterable<Recipe> recipes) async {
    try {
      await store.markDone(recipes);
      onMarked?.call();
    } on Object {
      // not remembered: the next run offers them again
    }
  }

  void _save(SimplifyLevel level, {required bool finished, required int used, String? stopped}) {
    unawaited(runFile.write(<String, Object?>{
      'finished': finished,
      'level': level.name,
      'used': used,
      'stopped': stopped,
      'skipped': <List<String>>[for (final (String, String) it in _skipped) <String>[it.$1, it.$2]],
      'cleanUp': <Map<String, Object?>>[
        for (final (Recipe, CleanedText) r in _cleaned) <String, Object?>{'recipe': r.$1.toJson(), 'value': cleanedToJson(r.$2)},
      ],
      'organize': <Map<String, Object?>>[
        for (final (Recipe, OrganizeSuggestion) r in _organized)
          <String, Object?>{'recipe': r.$1.toJson(), 'value': organizeToJson(r.$2)},
      ],
      'simplify': <Map<String, Object?>>[
        for (final (Recipe, List<Step>) r in _simplified.values)
          <String, Object?>{
            'recipe': r.$1.toJson(),
            'value': <Map<String, Object?>>[for (final Step s in r.$2) s.toJson()],
          },
      ],
    }));
  }

  static const String interrupted = AiTidyController.interrupted;

  /// A saved run (the app was closed or killed): straight to its review.
  Future<void> _restore() async {
    final Map<String, Object?>? saved = await runFile.read();
    if (saved == null || state.value.stage != EverythingStage.pick) return;
    List<(Recipe, T)> read<T>(String key, T? Function(Object?) value) {
      final List<(Recipe, T)> out = <(Recipe, T)>[];
      for (final Object? r in (saved[key] as List<Object?>?) ?? const <Object?>[]) {
        try {
          if (r is! Map<String, Object?>) continue;
          final T? v = value(r['value']);
          if (v == null) continue;
          out.add((Recipe.fromJson(r['recipe']! as Map<String, Object?>), v));
        } on Object {
          // a row that can't be read is left out
        }
      }
      return out;
    }

    List<Step>? steps(Object? j) {
      if (j is! List<Object?>) return null;
      return <Step>[for (final Object? s in j) if (s is Map<String, Object?>) Step.fromJson(s)];
    }

    final SimplifyLevel level =
        SimplifyLevel.values.firstWhere((SimplifyLevel l) => l.name == saved['level'], orElse: () => SimplifyLevel.light);
    final Object? used = saved['used'];
    _update((EverythingState s) => s.copyWith(level: level));
    _toReview(
      read<CleanedText>('cleanUp', cleanedFromJson),
      read<OrganizeSuggestion>('organize', organizeFromJson),
      read<List<Step>>('simplify', steps),
      <(String, String)>[
        for (final Object? it in (saved['skipped'] as List<Object?>?) ?? const <Object?>[])
          if (it is List<Object?> && it.length == 2 && it[0] is String && it[1] is String) (it[0]! as String, it[1]! as String),
      ],
      used is int ? used : 0,
      saved['finished'] == true ? saved['stopped'] as String? : interrupted,
    );
  }

  void _toReview(List<(Recipe, CleanedText)> cleaned, List<(Recipe, OrganizeSuggestion)> organized,
      List<(Recipe, List<Step>)> simplified, List<(String, String)> skipped, int used, String? stopped) {
    bool safely(bool Function() f) {
      try {
        return f();
      } on Object {
        return false; // a row that cannot be compared is left as it was
      }
    }

    final List<EvRow<CleanedText>> cleanRows = <EvRow<CleanedText>>[
      for (final (Recipe r, CleanedText c) in cleaned)
        if (safely(() => CleanUpLogic.diff(r, c).isNotEmpty)) EvRow<CleanedText>(r, c),
    ];
    final List<EvRow<OrganizeSuggestion>> organizeRows = <EvRow<OrganizeSuggestion>>[
      for (final (Recipe r, OrganizeSuggestion o) in organized)
        if (safely(() => TidyFilters.applyOrganize(r, o, false) != r)) EvRow<OrganizeSuggestion>(r, o),
    ];
    final List<EvRow<List<Step>>> simplifyRows = <EvRow<List<Step>>>[
      for (final (Recipe r, List<Step> steps) in simplified) EvRow<List<Step>>(r, steps),
    ];
    final int nothing = <String>{
      for (final (Recipe r, CleanedText _) in cleaned) r.id,
      for (final (Recipe r, OrganizeSuggestion _) in organized) r.id,
    }.difference(<String>{
      for (final EvRow<CleanedText> r in cleanRows) r.recipe.id,
      for (final EvRow<OrganizeSuggestion> r in organizeRows) r.recipe.id,
      for (final EvRow<List<Step>> r in simplifyRows) r.recipe.id,
    }).length;
    _update((EverythingState s) => s.copyWith(
          stage: EverythingStage.review,
          cleanRows: cleanRows,
          organizeRows: organizeRows,
          simplifyRows: simplifyRows,
          skipped: <(String, String)>[
            ...skipped,
            if (nothing > 0) (nothing == 1 ? '1 recipe' : '$nothing recipes', 'nothing to change'),
          ],
          stopped: stopped,
          used: used,
          stopping: false,
        ));
    if (cleanRows.isEmpty && organizeRows.isEmpty && simplifyRows.isEmpty) unawaited(runFile.clear());
  }

  void setClean(String id, bool on) => _update((EverythingState s) => s.copyWith(
      cleanRows: <EvRow<CleanedText>>[for (final EvRow<CleanedText> r in s.cleanRows) r.recipe.id == id ? r.withAccepted(on) : r]));

  void setOrganize(String id, bool on) => _update((EverythingState s) => s.copyWith(organizeRows: <EvRow<OrganizeSuggestion>>[
        for (final EvRow<OrganizeSuggestion> r in s.organizeRows) r.recipe.id == id ? r.withAccepted(on) : r,
      ]));

  void setSimplify(String id, bool on) => _update((EverythingState s) => s.copyWith(simplifyRows: <EvRow<List<Step>>>[
        for (final EvRow<List<Step>> r in s.simplifyRows) r.recipe.id == id ? r.withAccepted(on) : r,
      ]));

  /// Every row of one part on or off.
  void setAll(EverythingPhase part, bool on) => _update((EverythingState s) => switch (part) {
        EverythingPhase.cleanUp => s.copyWith(cleanRows: <EvRow<CleanedText>>[for (final EvRow<CleanedText> r in s.cleanRows) r.withAccepted(on)]),
        EverythingPhase.organize => s.copyWith(
            organizeRows: <EvRow<OrganizeSuggestion>>[for (final EvRow<OrganizeSuggestion> r in s.organizeRows) r.withAccepted(on)]),
        EverythingPhase.simplify =>
          s.copyWith(simplifyRows: <EvRow<List<Step>>>[for (final EvRow<List<Step>> r in s.simplifyRows) r.withAccepted(on)]),
      });

  void applyAccepted() {
    final EverythingState s = state.value;
    if (s.busy || s.stage != EverythingStage.review || s.accepted == 0) return;
    _update((EverythingState it) => it.copyWith(busy: true, error: null));
    unawaited(() async {
      try {
        final List<String> batches = <String>[];
        final List<String> stale = <String>[];
        int organized = 0, cleaned = 0, simplified = 0;
        final List<(Recipe, OrganizeSuggestion)> org = <(Recipe, OrganizeSuggestion)>[
          for (final EvRow<OrganizeSuggestion> r in s.organizeRows) if (r.accepted) (r.recipe, r.value),
        ];
        if (org.isNotEmpty) {
          final ApplyResult a = await cloud.tidy.applyOrganize(org, replace: false);
          organized = a.changed;
          stale.addAll(a.stale);
          if (a.batchId != null) batches.add(a.batchId!);
        }
        final List<(Recipe, CleanedText)> clean = <(Recipe, CleanedText)>[
          for (final EvRow<CleanedText> r in s.cleanRows) if (r.accepted) (r.recipe, r.value),
        ];
        if (clean.isNotEmpty) {
          final ApplyResult a = await cloud.tidy.applyCleanUp(clean);
          cleaned = a.changed;
          stale.addAll(a.stale);
          if (a.batchId != null) batches.add(a.batchId!);
        }
        final List<(Recipe, List<Step>)> simp = <(Recipe, List<Step>)>[
          for (final EvRow<List<Step>> r in s.simplifyRows) if (r.accepted) (r.recipe, r.value),
        ];
        if (simp.isNotEmpty) {
          // A recipe cleaned up in this same review has the cleaned steps now: those count as not edited.
          final Map<String, List<Step>> also = <String, List<Step>>{
            for (final EvRow<CleanedText> r in s.cleanRows) r.recipe.id: CleanUpLogic.apply(r.recipe, r.value).steps,
          };
          final ApplyResult a = await cloud.tidy.applySimplify(simp, also: also);
          simplified = a.changed;
          stale.addAll(a.stale);
          if (a.batchId != null) batches.add(a.batchId!);
        }
        unawaited(runFile.clear());
        // Everything reviewed is done now (as it is after applying), so the next run skips it until it is edited.
        final Set<String> ids = <String>{
          for (final EvRow<CleanedText> r in s.cleanRows) r.recipe.id,
          for (final EvRow<OrganizeSuggestion> r in s.organizeRows) r.recipe.id,
          for (final EvRow<List<Step>> r in s.simplifyRows) r.recipe.id,
        };
        final List<Recipe> reviewed = <Recipe>[for (final String id in ids) if (await cloud.data.recipes.get(id) case final Recipe r) r];
        await _mark(cleanUpDone, reviewed);
        await _mark(organizeDone, reviewed);
        if (s.level != SimplifyLevel.off) {
          final List<Recipe> simpReviewed = <Recipe>[
            for (final Recipe r in reviewed) if (s.simplifyRows.any((EvRow<List<Step>> it) => it.recipe.id == r.id)) r,
          ];
          await _mark(simplifyDone, simpReviewed);
          if (s.level == SimplifyLevel.further) await _mark(furtherDone, simpReviewed);
        }
        _update((EverythingState it) => it.copyWith(
              busy: false,
              stage: EverythingStage.done,
              applied: EverythingApplied(cleaned, organized, simplified, <String>{...stale}.toList(), batches),
            ));
      } on Object {
        _update((EverythingState it) => it.copyWith(busy: false, error: "Couldn't save all of that. Check Recent changes in Tidy up."));
      }
    }());
  }

  /// Takes back everything Apply wrote (newest first). Anything edited since is left alone.
  void undo() {
    final EverythingApplied? a = state.value.applied;
    if (a == null || a.batchIds.isEmpty || state.value.busy || state.value.undone != null) return;
    _update((EverythingState it) => it.copyWith(busy: true));
    unawaited(() async {
      int restored = 0, leftAlone = 0;
      for (final String id in a.batchIds.reversed) {
        try {
          final UndoResult r = await cloud.tidy.undo(id);
          restored += r.restored;
          leftAlone += r.leftAlone;
        } on Object {
          leftAlone++;
        }
      }
      _update((EverythingState it) => it.copyWith(busy: false, undone: UndoResult(restored, leftAlone)));
    }());
  }

  /// Back to the start (a run that is going on is left alone). Throws away a review that was not applied.
  void reset() {
    final EverythingState s = state.value;
    if (s.stage == EverythingStage.running || s.busy) return;
    unawaited(runFile.clear());
    _update((EverythingState it) => EverythingState(readiness: it.readiness, level: it.level));
    unawaited(replan());
  }

  /// "Start over": every recipe counts as new again for all three tools.
  Future<void> forgetDone() async {
    for (final TidyDoneStore d in <TidyDoneStore>[cleanUpDone, organizeDone, simplifyDone, furtherDone]) {
      await d.forgetAll();
    }
    onMarked?.call();
    await replan();
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}
