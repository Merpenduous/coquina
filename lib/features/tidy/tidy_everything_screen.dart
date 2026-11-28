// Todd's change (1.0.39): the Tidy everything screen. Pick the Simplify level, see the estimate, start; the run goes on
// in the background (the strip above the tab bar shows it); one review with every change ticked, in three parts that
// open on tap; Apply, then Undo takes it all back.
import 'dart:async';

import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../services/tidy/tidy_repository.dart' show UndoResult;
import '../../domain/advanced_feature.dart';
import '../common/advanced_features.dart';
import '../common/safety_ui.dart';
import 'ai_tidy_controller.dart';
import 'tidy_everything.dart';
import 'tidy_parts.dart';
import 'tidy_runs.dart';
import 'tidy_up_screen.dart' show TidyTool;

class TidyEverythingScreen extends ConsumerStatefulWidget {
  const TidyEverythingScreen({super.key, required this.onBack, required this.onSignIn});

  final VoidCallback onBack;
  final VoidCallback onSignIn;

  @override
  ConsumerState<TidyEverythingScreen> createState() => _TidyEverythingScreenState();
}

class _TidyEverythingScreenState extends ConsumerState<TidyEverythingScreen> {
  late final TidyRuns _runs = ref.read(tidyRunsProvider);
  late final TidyEverythingController _vm = _runs.everything;
  final Set<EverythingPhase> _open = <EverythingPhase>{};

  @override
  void initState() {
    super.initState();
    _runs.opened(TidyTool.everything);
    // The box may have changed since the controller was made (it lives as long as the app).
    if (_vm.state.value.stage == EverythingStage.pick) unawaited(_vm.replan());
  }

  @override
  void dispose() {
    _runs.closed(TidyTool.everything);
    super.dispose();
  }

  void _leave() {
    final EverythingState s = _vm.state.value;
    if (s.stage == EverythingStage.done || (s.stage == EverythingStage.review && !s.hasRows)) _vm.reset();
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<EverythingState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, EverythingState s, _) => PopScope(
          canPop: !s.busy,
          child: TidyScaffold(
            title: 'Tidy everything',
            onBack: () {
              if (!s.busy) _leave();
            },
            children: switch (s.stage) {
              EverythingStage.pick => _pick(context, s),
              EverythingStage.running => _running(context, s),
              EverythingStage.review => _review(context, s),
              EverythingStage.done => _done(context, s),
            },
          ),
        ),
      );

  List<Widget> _pick(BuildContext context, EverythingState s) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final EverythingPlan p = s.plan;
    final bool other = _runs.stateOf(TidyTool.cleanUp)?.stage == AiStage.running ||
        _runs.stateOf(TidyTool.organize)?.stage == AiStage.running;
    String line(String what, int n, int u) => '$what: ${recipeCount(n)}${n == 0 ? '' : ', ${uses(u)}'}';
    return <Widget>[
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
          children: spaced(<Widget>[
            Text(
              'Cleans up, organizes and simplifies every recipe that is new or edited since it was last tidied. It runs '
              'in the background, then you see every change in one review. Nothing changes until you apply it, and '
              'you can undo it.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurface),
            ),
            if (featureOn(ref, AdvancedFeature.simplify)) ...<Widget>[
              Semantics(header: true, child: const CategoryHeading('Simplify')),
              Segmented(
                key: const ValueKey<String>('everything-level'),
                options: <String>[for (final SimplifyLevel l in SimplifyLevel.values) l.label],
                selected: s.level.index,
                onSelect: (int i) => _vm.setLevel(SimplifyLevel.values[i]),
              ),
              Muted(s.level.note),
              const Muted('Simplify keeps your own steps: the recipe shows the simpler ones when you switch Simplify on.'),
            ],
            Semantics(header: true, child: const CategoryHeading('This run')),
            if (!s.loaded)
              const Muted('Counting your recipes…')
            else if (p.recipes == 0)
              Text('Every recipe is already tidy.', style: text.bodyLarge!.copyWith(color: scheme.onSurface))
            else ...<Widget>[
              Text(line('Clean up', p.cleanUp.length, p.cleanUpUses), style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
              Text(line('Organize', p.organize.length, p.organizeUses), style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
              if (p.level != SimplifyLevel.off)
                Text(line('Simplify', p.simplifyNew.length + p.simplifyHave.length, p.simplifyUses),
                    style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
              Text(runSizeLabel(p.recipes, p.uses).replaceFirst('about', 'at most'),
                  key: const ValueKey<String>('everything-size'), style: text.labelLarge!.copyWith(color: scheme.onSurface)),
              const Muted("Answers that change nothing don't count, so it usually takes fewer."),
            ],
            AiCost(readiness: s.readiness, needed: p.uses, onRetry: _vm.check, onSignIn: widget.onSignIn),
            if (other) const Muted('Clean up or Organize is running on its own. Start this when it has finished.'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey<String>('everything-forget'),
                onPressed: () => unawaited(_vm.forgetDone()),
                child: const Text('Start over (include recipes done before)'),
              ),
            ),
          ], Spacing.md),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: PrimaryPillButton(
          p.recipes == 0 ? 'All recipes done' : 'Tidy ${recipeCount(p.recipes)}',
          key: const ValueKey<String>('everything-start'),
          icon: Icons.auto_awesome_rounded,
          onPressed: _vm.run,
          enabled: _vm.canStart,
        ),
      ),
    ];
  }

  List<Widget> _running(BuildContext context, EverythingState s) {
    final TextTheme text = Theme.of(context).textTheme;
    final (int done, int total) = s.progress;
    final String step = switch (s.phase) {
      EverythingPhase.cleanUp => 'Step 1 of 3: Clean up',
      EverythingPhase.organize => 'Step 2 of 3: Organize',
      EverythingPhase.simplify => s.level == SimplifyLevel.further ? 'Step 3 of 3: Simplify (pass ${s.pass} of 3)' : 'Step 3 of 3: Simplify',
    };
    final int perCall = switch (s.phase) {
      EverythingPhase.cleanUp => _runs.everything.cloud.tidyAi.cleanUpPerCall,
      EverythingPhase.organize => OrganizeLogic.batch,
      EverythingPhase.simplify => 1,
    };
    return <Widget>[
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(Spacing.lg),
          children: spaced(<Widget>[
            LinearProgressIndicator(value: total == 0 ? 0 : done / total),
            Text(step, style: text.titleMedium!.copyWith(color: Theme.of(context).colorScheme.onSurface)),
            if (batchProgressLabel(done, total, perCall, total * perCall) case final String range) Muted(range),
            const Muted(manyBatchesMessage),
            const Muted(keepsGoingEverything),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinePillButton(
                s.stopping ? 'Cancelling after this one…' : 'Cancel',
                onPressed: _vm.stopRun,
                enabled: !s.stopping,
              ),
            ),
          ], Spacing.md),
        ),
      ),
    ];
  }

  List<Widget> _review(BuildContext context, EverythingState s) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<Widget Function()> items = <Widget Function()>[
      () => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced(<Widget>[
              if (s.stopped != null)
                StoppedNote(stopped: s.stopped, used: s.used, results: s.cleanRows.length + s.organizeRows.length + s.simplifyRows.length),
              Muted('Used ${uses(s.used)}. Nothing has been changed yet. Everything is ticked: untick what you '
                  "don't want, then apply."),
              if (!s.hasRows && s.stopped == null)
                Text('Nothing to change.', style: text.bodyLarge!.copyWith(color: scheme.onSurface)),
              if (s.error != null) Text(s.error!, style: text.bodyLarge!.copyWith(color: scheme.error)),
              if (s.hasRows)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const ValueKey<String>('everything-discard'),
                    onPressed: s.busy ? null : _vm.reset,
                    child: const Text('Throw these suggestions away'),
                  ),
                ),
            ], Spacing.md),
          ),
    ];
    void part<T>(EverythingPhase phase, String title, List<EvRow<T>> rows, void Function(String, bool) set,
        List<Widget> Function(EvRow<T>) body, String reportKind) {
      if (rows.isEmpty) return;
      final int on = rows.where((EvRow<T> r) => r.accepted).length;
      final bool open = _open.contains(phase);
      items.add(() => _PartHeader(
            key: ValueKey<String>('everything-part-${phase.name}'),
            title: title,
            count: '$on of ${rows.length} ticked',
            open: open,
            allOn: on == rows.length,
            onToggleOpen: () => setState(() => open ? _open.remove(phase) : _open.add(phase)),
            onAll: (bool v) => _vm.setAll(phase, v),
          ));
      if (!open) return;
      for (final EvRow<T> r in rows) {
        items.add(() => TidyCard(
              key: ValueKey<String>('${phase.name}-${r.recipe.id}'),
              children: <Widget>[
                Semantics(
                  checked: r.accepted,
                  child: InkWell(
                    onTap: () => set(r.recipe.id, !r.accepted),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: <Widget>[
                          CoquinaCheckbox(checked: r.accepted),
                          const SizedBox(width: Spacing.sm),
                          Expanded(child: Text(r.recipe.title, style: text.titleMedium!.copyWith(color: scheme.onSurface))),
                        ],
                      ),
                    ),
                  ),
                ),
                ...body(r),
                ReportAnswerButton(kind: reportKind, answer: () => '${r.recipe.title}: ${r.value}'),
              ],
            ));
      }
    }

    part<CleanedText>(EverythingPhase.cleanUp, 'Clean up', s.cleanRows, _vm.setClean, (EvRow<CleanedText> r) => <Widget>[
          for (final String c in r.value.changes) Muted(c),
          for (final LineChange c in CleanUpLogic.diff(r.recipe, r.value)) BeforeAfter(before: c.before, after: c.after),
        ], 'tidy');
    part<OrganizeSuggestion>(EverythingPhase.organize, 'Organize', s.organizeRows, _vm.setOrganize,
        (EvRow<OrganizeSuggestion> r) => <Widget>[
              BeforeAfter(before: _labels(r.recipe), after: _labels(TidyFilters.applyOrganize(r.recipe, r.value, false))),
            ], 'organize');
    part<List<Step>>(EverythingPhase.simplify, 'Simplify', s.simplifyRows, _vm.setSimplify, (EvRow<List<Step>> r) => <Widget>[
          Muted('${_steps(r.recipe.steps.length)} become ${_steps(r.value.length)}.'),
          for (int i = 0; i < r.value.length; i++) Muted('${i + 1}. ${r.value[i].text}'),
        ], 'simplify');
    if (s.skipped.isNotEmpty) items.add(() => SkippedList(s.skipped));

    return <Widget>[
      Expanded(
        child: ListView.separated(
          padding: const EdgeInsets.all(Spacing.lg),
          itemCount: items.length,
          separatorBuilder: (BuildContext context, int _) => const SizedBox(height: Spacing.md),
          itemBuilder: (BuildContext context, int i) => items[i](),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: s.hasRows
            ? PrimaryPillButton('Apply ${s.accepted == 1 ? '1 change' : '${s.accepted} changes'}',
                key: const ValueKey<String>('everything-apply'), onPressed: _vm.applyAccepted, enabled: !s.busy && s.accepted > 0)
            : PrimaryPillButton('Done', key: const ValueKey<String>('everything-done'), onPressed: _leave),
      ),
    ];
  }

  List<Widget> _done(BuildContext context, EverythingState s) {
    final EverythingApplied? a = s.applied;
    final UndoResult? undone = s.undone;
    return <Widget>[
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(Spacing.lg),
          children: spaced(<Widget>[
            if (a != null) ...<Widget>[
              NoteCard(
                icon: Icons.check_circle_rounded,
                bold: undone != null ? 'Undone.' : 'Done.',
                text: undone != null
                    ? undoText(undone)
                    : <String>[
                        if (a.cleaned > 0) 'Cleaned up ${recipeCount(a.cleaned)}',
                        if (a.organized > 0) 'organized ${recipeCount(a.organized)}',
                        if (a.simplified > 0) 'simplified ${recipeCount(a.simplified)}',
                      ].join(', ').let((String t) => t.isEmpty ? 'Nothing needed changing.' : '${t[0].toUpperCase()}${t.substring(1)}.'),
              ),
              if (a.stale.isNotEmpty)
                NoteCard(
                  icon: Icons.error_outline_rounded,
                  bold: 'Left alone:',
                  text: '${a.stale.join(', ')}. Changed since you looked, so nothing was overwritten.',
                  tone: NoteTone.warn,
                ),
              if (a.batchIds.isNotEmpty && undone == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinePillButton('Undo all of it',
                      key: const ValueKey<String>('everything-undo'), onPressed: _vm.undo, icon: Icons.undo_rounded, enabled: !s.busy),
                ),
              if (undone == null) const Muted('Each part is also in Tidy up > Recent changes, to undo on its own.'),
            ],
            PrimaryPillButton('Done', onPressed: _leave),
          ], Spacing.md),
        ),
      ),
    ];
  }
}

const String keepsGoingEverything =
    'You can leave this screen. It keeps going, and what is done so far is kept even if Coquina is closed. Each part '
    'is its own step, so a large box can take a while.';

String _labels(Recipe r) => <String>[for (final Course c in r.courses) c.label, ...r.tags].join(' · ');

String _steps(int n) => n == 1 ? '1 step' : '$n steps';

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

class _PartHeader extends StatelessWidget {
  const _PartHeader({
    super.key,
    required this.title,
    required this.count,
    required this.open,
    required this.allOn,
    required this.onToggleOpen,
    required this.onAll,
  });

  final String title;
  final String count;
  final bool open;
  final bool allOn;
  final VoidCallback onToggleOpen;
  final ValueChanged<bool> onAll;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: Radii.card, side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggleOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          child: Row(
            children: <Widget>[
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: scheme.primary),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                      Muted(count),
                    ],
                  ),
                ),
              ),
              Switch(value: allOn, onChanged: onAll),
            ],
          ),
        ),
      ),
    );
  }
}
