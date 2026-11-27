// Todd's change (1.0.21): "Adapt to my preferences" (was "modify for a diet"; reworded: no diet claims). Opened from
// the recipe page while Advanced features are on. Pick suggestion chips or type preferences, one advanced feature use,
// review before / after per line (like Clean up), then Save as a NEW copy "<title> (adapted)". The review and the
// saved copy say "Check every ingredient label if you have an allergy."; nothing here says the result is safe for an
// allergy or meets a diet.
//
// Todd's change (1.0.22): the one-time disclaimer sheet ("I understand") before the first Adapt; the review shows the
// same text in a box (it replaced the shorter allergy note); "Probably not adaptable. Try anyway?" from the phone's
// own pre-check; "This recipe can't be adapted for that" with the server's reason; a "partly" review lists what could
// not be changed and says Save pays the one use; Cancel leaves without paying.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/tidy/adapt.dart';
import '../../domain/tidy/clean_up.dart' show CleanedText, LineChange;
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../common/advanced_features.dart';
import '../common/ai_quota_line.dart';
import '../common/safety_ui.dart';
import '../shell/providers.dart';
import '../tidy/tidy_parts.dart' show BeforeAfter, Muted, TidyCard, TidyScaffold, spaced;
import 'adapt_controller.dart';

class AdaptScreen extends ConsumerStatefulWidget {
  const AdaptScreen({super.key, required this.recipeId, required this.onBack, required this.onSaved, this.onOpenPlus});

  final String recipeId;
  final VoidCallback onBack;

  /// The new copy's id, once saved.
  final ValueChanged<String> onSaved;
  final VoidCallback? onOpenPlus;

  @override
  ConsumerState<AdaptScreen> createState() => _AdaptScreenState();
}

class _AdaptScreenState extends ConsumerState<AdaptScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final AdaptController _vm =
      AdaptController(_cloud, widget.recipeId, confirmDisclaimer: () async => mounted && await showAdaptDisclaimer(context));
  final TextEditingController _typed = TextEditingController();

  @override
  void dispose() {
    _vm.dispose();
    _typed.dispose();
    super.dispose();
  }

  void _addTyped() {
    _vm.addTyped(_typed.text);
    _typed.clear();
  }

  Future<void> _save() async {
    final String? id = await _vm.save();
    if (id != null && mounted) widget.onSaved(id);
  }

  @override
  Widget build(BuildContext context) {
    final bool advanced = advancedFeaturesOn(ref);
    return ValueListenableBuilder<AdaptState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, AdaptState s, _) => PopScope(
        canPop: s.stage != AdaptStage.asking && !s.saving,
        child: TidyScaffold(
          title: AdaptWords.title,
          onBack: () {
            if (s.stage != AdaptStage.asking && !s.saving) widget.onBack();
          },
          children: <Widget>[
            if (!s.loaded)
              const Expanded(child: SizedBox.shrink())
            else if (s.recipe == null)
              Expanded(child: _Padded(children: <Widget>[_Body(AdaptWords.gone)]))
            // Todd's change (1.0.21): hidden with Advanced features off (the gate also refuses any call).
            else if (!advanced)
              Expanded(child: _Padded(children: <Widget>[_Body(AdaptWords.off)]))
            else
              ...switch (s.stage) {
                AdaptStage.pick => _pick(context, s),
                AdaptStage.asking => <Widget>[
                    Expanded(
                      child: _Padded(children: <Widget>[
                        const LinearProgressIndicator(),
                        _Body('Adapting ${s.recipe!.title}'),
                        const Muted(FunctionsAiGateway.workingMessage),
                      ]),
                    ),
                  ],
                AdaptStage.review => _review(context, s),
              },
          ],
        ),
      ),
    );
  }

  List<Widget> _pick(BuildContext context, AdaptState s) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<String> chips = <String>[
      ...AdaptLogic.suggestions,
      for (final String p in s.picked)
        if (!AdaptLogic.suggestions.contains(p)) p,
    ];
    return <Widget>[
      Expanded(
        child: _Padded(children: <Widget>[
          _Body(AdaptWords.intro),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            children: <Widget>[
              for (final String c in chips)
                FilterChip(
                  key: ValueKey<String>('adapt-chip-$c'),
                  label: Text(c),
                  selected: s.picked.contains(c),
                  onSelected: (_) => _vm.toggle(c),
                ),
            ],
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const ValueKey<String>('adapt-typed'),
                  controller: _typed,
                  maxLength: AdaptLogic.maxPreferenceChars,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: AdaptWords.typeHint, counterText: ''),
                  onSubmitted: (_) => _addTyped(),
                ),
              ),
              IconButton(
                key: const ValueKey<String>('adapt-add'),
                onPressed: _addTyped,
                icon: const Icon(Icons.add_rounded, semanticLabel: 'Add'),
              ),
            ],
          ),
          AiQuotaLine(gateway: _cloud.aiGateway, auth: _cloud.auth, refreshKey: s.stage, onOpenPlus: widget.onOpenPlus),
          if (s.message != null) Text(s.message!, style: text.bodyLarge!.copyWith(color: scheme.error)),
          // Todd's change (1.0.22): the phone's own pre-check. Nothing was sent and nothing is counted.
          if (s.probablyNot != null)
            TidyCard(children: <Widget>[
              Text(AdaptWords.probablyNot, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
              Muted(AdaptWords.probablyNotWhy(s.probablyNot!)),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: Spacing.sm,
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('adapt-precheck-cancel'),
                    onPressed: _vm.cancelProbablyNot,
                    child: const Text(AdaptWords.cancel),
                  ),
                  FilledButton(
                    key: const ValueKey<String>('adapt-precheck-anyway'),
                    onPressed: () => unawaited(_vm.ask(anyway: true)),
                    child: const Text(AdaptWords.tryAnyway),
                  ),
                ],
              ),
            ]),
          // Todd's change (1.0.22): the server judged it can't be adapted; no use was counted.
          if (s.notAdaptable != null)
            TidyCard(children: <Widget>[
              Text(AdaptWords.notAdaptable, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
              if (s.notAdaptable!.isNotEmpty) _Body(s.notAdaptable!),
              const Muted(AdaptWords.noUse),
            ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: PrimaryPillButton(
          AdaptWords.ask,
          onPressed: () => unawaited(_vm.ask()),
          enabled: AdaptLogic.preferences(s.picked).isNotEmpty,
        ),
      ),
    ];
  }

  List<Widget> _review(BuildContext context, AdaptState s) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final AdaptAnswer adapted = s.answer!;
    final CleanedText answer = adapted.text;
    final List<LineChange> lines = AdaptLogic.diff(s.recipe!, answer);
    return <Widget>[
      Expanded(
        child: _Padded(children: <Widget>[
          // Todd's change (1.0.22): the full disclaimer in a visible box (it replaced the shorter allergy note).
          const NoteCard(
            key: ValueKey<String>('adapt-disclaimer-box'),
            icon: Icons.error_outline_rounded,
            bold: 'Please note:',
            text: AdaptLogic.disclaimerText,
            tone: NoteTone.warn,
          ),
          const Muted(AdaptWords.reviewHead),
          const Muted(AdaptWords.savesCopy),
          // Todd's change (1.0.22): a "partly" answer says what it could not change, and that Save pays.
          if (adapted.unmet.isNotEmpty || adapted.paysOnSave)
            TidyCard(children: <Widget>[
              Text(AdaptWords.partlyHead, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
              if (adapted.unmet.isNotEmpty) _Body(AdaptWords.notChanged(adapted.unmet)),
              if (adapted.reason.isNotEmpty) Muted(adapted.reason),
              if (adapted.paysOnSave) const Muted(AdaptWords.paysOnSave),
            ]),
          TidyCard(children: <Widget>[
            Text(AdaptLogic.copyTitle(answer.title), style: text.titleMedium!.copyWith(color: scheme.onSurface)),
            Muted('You asked for: ${s.sent.join(', ')}'),
            for (final String c in answer.changes) Muted(c),
            for (final LineChange c in lines) BeforeAfter(before: c.before, after: c.after),
            ReportAnswerButton(
              kind: 'adapt',
              answer: () => <String>[answer.title, ...answer.ingredients, ...answer.steps, ...answer.changes].join('\n'),
            ),
          ]),
          if (s.message != null) Text(s.message!, style: text.bodyLarge!.copyWith(color: scheme.error)),
          OverflowBar(
            spacing: Spacing.sm,
            children: <Widget>[
              TextButton(
                key: const ValueKey<String>('adapt-again'),
                onPressed: s.saving ? null : _vm.tryAgain,
                child: const Text(AdaptWords.again),
              ),
              // Todd's change (1.0.22): leave without saving (a "partly" answer then costs nothing).
              TextButton(
                key: const ValueKey<String>('adapt-cancel'),
                onPressed: s.saving ? null : widget.onBack,
                child: const Text(AdaptWords.cancel),
              ),
            ],
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: PrimaryPillButton(AdaptWords.save, onPressed: () => unawaited(_save()), enabled: !s.saving),
      ),
    ];
  }
}

/// Todd's change (1.0.22): the one-time disclaimer before the first Adapt. True = "I understand"; closing the sheet
/// sends nothing.
Future<bool> showAdaptDisclaimer(BuildContext context) async {
  final bool? yes = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => const AdaptDisclaimerSheet(),
  );
  return yes ?? false;
}

class AdaptDisclaimerSheet extends StatelessWidget {
  const AdaptDisclaimerSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: Text(AdaptWords.disclaimerTitle, style: text.headlineSmall)),
            const SizedBox(height: Spacing.md),
            Text(AdaptLogic.disclaimerText, style: text.bodyLarge!.copyWith(color: scheme.onSurface)),
            const SizedBox(height: Spacing.lg),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: const ValueKey<String>('adapt-understand'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(AdaptWords.understand, style: text.labelLarge!.copyWith(color: scheme.onPrimary)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Padded extends StatelessWidget {
  const _Padded({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: spaced(children, Spacing.md),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurface),
      );
}
