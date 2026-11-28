// The screen half of ui/tidy/AiTidyScreens.kt: Organize and Clean up.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../common/discard_guard.dart';
import '../common/safety_ui.dart';
import 'ai_tidy_controller.dart';
import 'tidy_parts.dart';
import 'tidy_runs.dart';
import 'tidy_up_screen.dart' show TidyTool;

class OrganizeScreen extends ConsumerStatefulWidget {
  const OrganizeScreen({super.key, required this.onBack, required this.onSignIn});

  final VoidCallback onBack;
  final VoidCallback onSignIn;

  @override
  ConsumerState<OrganizeScreen> createState() => _OrganizeScreenState();
}

class _OrganizeScreenState extends ConsumerState<OrganizeScreen> {
  // 1.0.12: the run belongs to the app (TidyRuns): leaving this screen does not stop it.
  late final TidyRuns _runs = ref.read(tidyRunsProvider);
  late final OrganizeController _vm = _runs.organize;

  @override
  void initState() {
    super.initState();
    _runs.opened(TidyTool.organize);
  }

  @override
  void dispose() {
    _runs.closed(TidyTool.organize);
    super.dispose();
  }

  /// Leaving: a run that is going on, or a review not yet applied, stays for later; anything else starts fresh next
  /// time.
  void _leave() {
    final AiStage stage = _vm.state.value.stage;
    // Todd's change (1.0.25): a review with nothing to apply (a stopped or empty run) is not kept either.
    if (stage == AiStage.pick || stage == AiStage.done || (stage == AiStage.review && _vm.state.value.rows.isEmpty)) {
      _vm.reset();
    }
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<AiTidyState<OrganizeSuggestion>>(
      valueListenable: _vm.state,
      builder: (BuildContext context, AiTidyState<OrganizeSuggestion> s, _) {
        final List<Recipe> missing = s.recipes.where(OrganizeLogic.needsOrganizing).toList();
        Set<String> ids(List<Recipe> l) => <String>{for (final Recipe r in l) r.id};
        bool sameSet(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);
        return _AiFrame<OrganizeSuggestion>(
          title: 'Organize',
          vm: _vm,
          s: s,
          onBack: _leave,
          content: switch (s.stage) {
            AiStage.pick => _pickList(
                context,
                _vm,
                s,
                widget.onSignIn,
                button: 'Suggest for ${recipeCount(s.selected.length)}',
                header: <Widget>[
                  OneTapRun(vm: _vm, verb: 'Organize'),
                  Text('Suggests courses, tags and cuisine (saved as a tag). 20 recipes per advanced feature use.',
                      style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                  Segmented(
                    options: <String>['Missing details (${missing.length})', 'All (${s.recipes.length})'],
                    selected: sameSet(s.selected, ids(missing))
                        ? 0
                        : sameSet(s.selected, ids(s.recipes))
                            ? 1
                            : -1,
                    onSelect: (int i) => _vm.selectOnly(i == 0 ? missing : s.recipes),
                  ),
                ],
              ),
            AiStage.review => _review<OrganizeSuggestion>(
                context,
                _vm,
                s,
                button: 'Apply to ${recipeCount(_vm.toApply(s).length)}',
                onDone: _leave,
                reportKind: 'organize',
                header: <Widget>[
                  MergeSemantics(
                    child: InkWell(
                      onTap: () => _vm.setReplace(!s.replace),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text("Replace what's there", style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                                const Muted('Off: only adds. On: the new courses and tags take the place of the old ones.'),
                              ],
                            ),
                          ),
                          Switch(value: s.replace, onChanged: _vm.setReplace),
                        ],
                      ),
                    ),
                  ),
                ],
                row: (AiRow<OrganizeSuggestion> row) {
                  final Recipe next = TidyFilters.applyOrganize(row.recipe, row.value, s.replace);
                  return <Widget>[
                    Semantics(
                      checked: row.accepted == true,
                      child: InkWell(
                        onTap: () => _vm.setAccepted(row.recipe.id, row.accepted != true),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(
                            children: <Widget>[
                              CoquinaCheckbox(checked: row.accepted == true),
                              const SizedBox(width: Spacing.sm),
                              Expanded(
                                child: Text(row.recipe.title, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (next == row.recipe)
                      const Muted('Already organized.')
                    else
                      BeforeAfter(before: _labels(row.recipe), after: _labels(next)),
                  ];
                },
              ),
            _ => const <Widget>[],
          },
        );
      },
    );
  }
}

String _labels(Recipe r) => <String>[for (final Course c in r.courses) c.label, ...r.tags].join(' · ');

class CleanUpScreen extends ConsumerStatefulWidget {
  const CleanUpScreen({super.key, required this.onBack, required this.onSignIn});

  final VoidCallback onBack;
  final VoidCallback onSignIn;

  @override
  ConsumerState<CleanUpScreen> createState() => _CleanUpScreenState();
}

class _CleanUpScreenState extends ConsumerState<CleanUpScreen> {
  // 1.0.12: the run belongs to the app (TidyRuns): leaving this screen does not stop it.
  late final TidyRuns _runs = ref.read(tidyRunsProvider);
  late final CleanUpController _vm = _runs.cleanUp;

  @override
  void initState() {
    super.initState();
    _runs.opened(TidyTool.cleanUp);
  }

  @override
  void dispose() {
    _runs.closed(TidyTool.cleanUp);
    super.dispose();
  }

  /// Leaving: a run that is going on, or a review not yet applied, stays for later; anything else starts fresh next
  /// time.
  void _leave() {
    final AiStage stage = _vm.state.value.stage;
    // Todd's change (1.0.25): a review with nothing to apply (a stopped or empty run) is not kept either.
    if (stage == AiStage.pick || stage == AiStage.done || (stage == AiStage.review && _vm.state.value.rows.isEmpty)) {
      _vm.reset();
    }
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<AiTidyState<CleanedText>>(
      valueListenable: _vm.state,
      builder: (BuildContext context, AiTidyState<CleanedText> s, _) => _AiFrame<CleanedText>(
        title: 'Clean up',
        vm: _vm,
        s: s,
        onBack: _leave,
        content: switch (s.stage) {
          AiStage.pick => _pickList(
              context,
              _vm,
              s,
              widget.onSignIn,
              button: 'Clean up ${recipeCount(s.selected.length)}',
              header: <Widget>[
                OneTapRun(vm: _vm, verb: 'Clean up'),
                Text('Or pick recipes to clean up. 1 advanced feature use per recipe.', style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _vm.selectOnly(s.selected.isEmpty ? s.recipes : const <Recipe>[]),
                    child: Text(s.selected.isEmpty ? 'Select all' : 'Select none'),
                  ),
                ),
              ],
            ),
          AiStage.review => _review<CleanedText>(
              context,
              _vm,
              s,
              button: 'Save ${recipeCount(s.rows.where((AiRow<CleanedText> r) => r.accepted == true).length)}',
              onDone: _leave,
              reportKind: 'tidy',
              header: const <Widget>[],
              row: (AiRow<CleanedText> row) => <Widget>[
                Text(row.recipe.title, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                for (final String c in row.value.changes) Muted(c),
                for (final LineChange c in CleanUpLogic.diff(row.recipe, row.value)) BeforeAfter(before: c.before, after: c.after),
                Wrap(
                  spacing: Spacing.sm,
                  children: <Widget>[
                    TogglePill(text: 'Accept', selected: row.accepted == true, onPressed: () => _vm.setAccepted(row.recipe.id, true)),
                    TogglePill(text: 'Skip', selected: row.accepted == false, onPressed: () => _vm.setAccepted(row.recipe.id, false)),
                  ],
                ),
              ],
            ),
          _ => const <Widget>[],
        },
      ),
    );
  }
}

/// 1.0.12: said while a run goes on.
const String keepsGoing =
    'You can leave this screen. It keeps going, and what is done so far is kept even if Coquina is closed.';

class _AiFrame<T> extends StatelessWidget {
  const _AiFrame({required this.title, required this.vm, required this.s, required this.onBack, required this.content});

  final String title;
  final AiTidyController<T> vm;
  final AiTidyState<T> s;
  final VoidCallback onBack;
  final List<Widget> content;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    // 1.0.12: nothing is lost by leaving (the run goes on, a review waits), so there is nothing to warn about.
    return DiscardGuard(
      dirty: false,
      onLeave: onBack,
      title: 'Leave without applying?',
      text: "The suggestions aren't saved, and the advanced feature uses they took are used.",
      // While saving, leaving waits: the changes are being written and the next screen offers Undo.
      builder: (BuildContext context, VoidCallback leave) => PopScope(
        canPop: !s.busy,
        child: TidyScaffold(
          title: title,
          onBack: () {
            if (!s.busy) leave();
          },
          children: switch (s.stage) {
            AiStage.running => <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: spaced(<Widget>[
                        LinearProgressIndicator(value: s.progress.$2 == 0 ? 0 : s.progress.$1 / s.progress.$2),
                        Text(
                          batchProgressLabel(s.progress.$1, s.progress.$2, vm.batchSize, s.selected.length) ??
                              'Asking advanced features',
                          style: text.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.onSurface),
                        ),
                        // Todd's change (1.0.25): a long run says so, with a rough time left.
                        if (s.progress.$2 > 1) ...<Widget>[
                          const Muted(manyBatchesMessage),
                          if (timeLeftLabel(s.progress.$1, s.progress.$2, vm.runElapsed) case final String left)
                            Muted(left, key: const ValueKey<String>('tidy-time-left')),
                        ] else
                          const Muted(FunctionsAiGateway.workingMessage),
                        const Muted(keepsGoing),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinePillButton(
                            s.stopping ? 'Cancelling after this one…' : 'Cancel',
                            onPressed: vm.stopRun,
                            enabled: !s.stopping,
                          ),
                        ),
                      ], Spacing.md),
                    ),
                  ),
                ),
              ],
            AiStage.done => <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: spaced(<Widget>[
                        if (s.result != null)
                          AppliedCard(
                            done: 'Changed ${recipeCount(s.result!.changed)}.',
                            result: s.result!,
                            undone: s.undone,
                            onUndo: vm.undo,
                          ),
                        PrimaryPillButton('Done', onPressed: onBack),
                      ], Spacing.md),
                    ),
                  ),
                ),
              ],
            _ => content,
          },
        ),
      ),
    );
  }
}

List<Widget> _pickList<T>(
  BuildContext context,
  AiTidyController<T> vm,
  AiTidyState<T> s,
  VoidCallback onSignIn, {
  required String button,
  required List<Widget> header,
}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  final TextTheme text = Theme.of(context).textTheme;
  final int needed = vm.needed(s);
  return <Widget>[
    Expanded(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced(<Widget>[
              ...header,
              if (s.selected.isNotEmpty)
                Text(runSizeLabel(s.selected.length, needed),
                    key: const ValueKey<String>('run-size'), style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
              AiCost(readiness: s.readiness, needed: needed, onRetry: vm.check, onSignIn: onSignIn),
              if (s.loaded && s.recipes.isEmpty) const Muted('Your box is empty.'),
            ], Spacing.md),
          ),
          for (final Recipe r in s.recipes)
            Semantics(
              key: ValueKey<String>(r.id),
              checked: s.selected.contains(r.id),
              child: InkWell(
                onTap: () => vm.toggle(r.id),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: <Widget>[
                      CoquinaCheckbox(checked: s.selected.contains(r.id)),
                      const SizedBox(width: Spacing.md),
                      Expanded(
                        child: Text(
                          r.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyLarge!.copyWith(color: scheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    // The price stays on screen, on its own line, so a long list or large text can't hide it.
    if (needed > 0)
      Padding(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, 0),
        child: Text(priceOf(s.readiness, needed), style: text.labelLarge!.copyWith(color: scheme.onSurface)),
      ),
    Padding(
      padding: const EdgeInsets.all(Spacing.lg),
      child: PrimaryPillButton(button, onPressed: vm.run, enabled: canRun(s.readiness, needed)),
    ),
  ];
}

List<Widget> _review<T>(
  BuildContext context,
  AiTidyController<T> vm,
  AiTidyState<T> s, {
  required String button,
  required List<Widget> header,
  required List<Widget> Function(AiRow<T> row) row,
  required String reportKind,
  required VoidCallback onDone,
}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  final TextTheme text = Theme.of(context).textTheme;
  return <Widget>[
    Expanded(
      child: ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: spaced(<Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced(<Widget>[
              if (s.stopped != null) StoppedNote(stopped: s.stopped, used: s.used, results: s.rows.length),
              Muted('Used ${uses(s.used)}. Nothing has been changed yet.'),
              if (s.rows.isEmpty && s.stopped == null)
                Text('Nothing to change.', style: text.bodyLarge!.copyWith(color: scheme.onSurface)),
              if (s.rows.isNotEmpty) ...header,
              if (s.error != null) Text(s.error!, style: text.bodyLarge!.copyWith(color: scheme.error)),
              // 1.0.12: a review now waits until it is applied; this is the way to say no to all of it.
              if (s.rows.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const ValueKey<String>('tidy-discard'),
                    onPressed: s.busy ? null : vm.reset,
                    child: const Text('Throw these suggestions away'),
                  ),
                ),
            ], Spacing.md),
          ),
          for (final AiRow<T> r in s.rows)
            TidyCard(
              key: ValueKey<String>(r.recipe.id),
              // 1.0.13 (App Store 5.1.2): each answer can be reported.
              children: <Widget>[
                ...row(r),
                ReportAnswerButton(kind: reportKind, answer: () => '${r.recipe.title}: ${r.value}'),
              ],
            ),
          if (s.skipped.isNotEmpty) SkippedList(s.skipped),
        ], Spacing.md),
      ),
    ),
    if (s.rows.isNotEmpty)
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: PrimaryPillButton(button, onPressed: vm.applyAccepted, enabled: !s.busy && vm.toApply(s).isNotEmpty),
      )
    else
      // Todd's change (1.0.25): a stopped or empty review always has a way out, and leaving forgets the run.
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: PrimaryPillButton('Done', key: const ValueKey<String>('review-done'), onPressed: onDone),
      ),
  ];
}

/// Todd's change (1.0.34): "one tap runs all recipes in the background with one review at the end, and remember which
/// recipes were already done so later runs skip them unless edited".
class OneTapRun extends StatelessWidget {
  const OneTapRun({super.key, required this.vm, required this.verb});

  final AiTidyController<Object?> vm;
  final String verb;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<(int, int)>(
        valueListenable: vm.doneCounts,
        builder: (BuildContext context, (int, int) counts, _) {
          final TextTheme text = Theme.of(context).textTheme;
          final ColorScheme scheme = Theme.of(context).colorScheme;
          final (int fresh, int done) = counts;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PrimaryPillButton(
                fresh == 0 ? 'All recipes done' : '$verb all new ($fresh)',
                key: const ValueKey<String>('one-tap-run'),
                icon: Icons.auto_awesome_rounded,
                enabled: fresh > 0,
                onPressed: () => unawaited(vm.runAllNew()),
              ),
              const SizedBox(height: Spacing.xs),
              Text(
                done == 0
                    ? 'New and edited recipes. Runs in the background, with one review at the end.'
                    : 'Runs in the background, with one review at the end. ${recipeCount(done)} done before '
                        'are skipped until you edit them.',
                key: const ValueKey<String>('one-tap-note'),
                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
              if (done > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const ValueKey<String>('one-tap-forget'),
                    onPressed: () => unawaited(vm.forgetDone()),
                    child: const Text('Start over (include them again)'),
                  ),
                ),
              const Divider(),
            ],
          );
        },
      );
}
