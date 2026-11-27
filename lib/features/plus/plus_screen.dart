// Phase 8 billing (app 1.0.13): Settings > Advanced features (the route keeps its old name, Routes.plus). Replaces
// the Coquina Plus subscription screen. The app is free; advanced features run on actions, sold as packs:
//   * the balance (or "unlimited through your family" for the family allowlist),
//   * the made-ahead example (AdvancedDemoScreen: no AI, no cost),
//   * the three packs with the store's prices and a Buy button each (only when this build and the server can sell),
//   * what an action buys, the family note, and the Privacy policy and Terms of Use.
// Platform words follow the phone (App Store 2.3.10): no store is named at all.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/sample_recipes.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../services/billing/packs.dart';
import '../common/legal_links.dart';
import '../common/messages.dart';
import '../shell/providers.dart';
import '../tidy/tidy_parts.dart' show BeforeAfter, Muted, TidyCard;
import 'demo_content.dart';
import 'plus_controller.dart';

const String advancedTitle = 'Advanced features';
const String demoBanner = 'Example: this is what Advanced features did to this recipe.';
const String demoBannerDetail =
    'It was made ahead of time and comes with the app, so nothing is sent and no action is used. $packsWhy';
const String seeExample = 'See an example';

/// What one action buys (functions/config.js ACTION_COSTS).
const List<(String, String)> actionCosts = <(String, String)>[
  ('1 action', 'Clean up one recipe, simplify its steps, or one small help (swaps, tags, ideas)'),
  ('3 actions', 'Organize 20 recipes (courses, tags and cuisine)'),
  ('2 actions', 'Read a handwritten recipe card from a photo'),
];

class PlusScreen extends ConsumerStatefulWidget {
  const PlusScreen({super.key, required this.onBack, this.onOpenDemo});

  final VoidCallback onBack;

  /// Opens the example (AdvancedDemoScreen).
  final VoidCallback? onOpenDemo;

  @override
  ConsumerState<PlusScreen> createState() => _PlusScreenState();
}

class _PlusScreenState extends ConsumerState<PlusScreen> {
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  late final PacksController _vm =
      PacksController(ref.read(cloudServicesProvider), ref.read(packStoreProvider), onMessage: _show);

  void _show(String message) {
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (m == null || !mounted) return;
    m.showSnackBar(coquinaSnackBar(context, message));
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          children: <Widget>[
            SubTopBar(title: advancedTitle, onNav: widget.onBack),
            Expanded(
              child: ValueListenableBuilder<PacksUiState>(
                valueListenable: _vm.state,
                builder: (BuildContext context, PacksUiState s, _) => SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                      Spacing.lg, Spacing.md, Spacing.lg, Spacing.md + MediaQuery.paddingOf(context).bottom),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: gapped(<Widget>[
                      Semantics(
                        header: true,
                        child: Text(upper(advancedTitle), style: text.displaySmall!.copyWith(color: scheme.primary)),
                      ),
                      Text(
                        'Clean up imported recipes, simplify steps, organize your box and read handwritten cards.',
                        style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      Text(packsWhy,
                          key: const ValueKey<String>('packs-why'),
                          style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                      Text(packsBackup,
                          key: const ValueKey<String>('packs-backup'),
                          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                      _BalanceCard(s),
                      if (widget.onOpenDemo != null)
                        OutlinePillButton(seeExample, onPressed: widget.onOpenDemo!, icon: Icons.auto_awesome_rounded),
                      if (!s.family) PacksPanel(state: s, onBuy: (ActionPack p) => unawaited(_vm.buy(p))),
                      const ActionCostList(),
                      const LegalLinkRow(),
                      OutlinePillButton(
                        s.quotaChecked || !s.signedIn ? 'Check again' : 'Checking…',
                        onPressed: () => unawaited(_vm.refresh()),
                        icon: Icons.refresh_rounded,
                      ),
                      const SizedBox(height: Spacing.xl),
                    ], Spacing.md),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> gapped(List<Widget> children, double gap) => <Widget>[
      for (int i = 0; i < children.length; i++) ...<Widget>[
        if (i > 0) SizedBox(height: gap),
        children[i],
      ],
    ];

class _BalanceCard extends StatelessWidget {
  const _BalanceCard(this.s);

  final PacksUiState s;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int? balance = s.quota?.balance;
    final String line = !s.signedIn
        ? 'Sign in to use advanced features'
        : s.family
            ? 'Unlimited through your family'
            : !s.quotaChecked
                ? 'Checking…'
                : balance == null
                    ? (s.quota == null ? "Couldn't check just now" : 'Not on sale yet')
                    : balance == 1
                        ? '1 action left'
                        : '$balance actions left';
    final bool on = s.family || (balance ?? 0) > 0;
    return Container(
      decoration: BoxDecoration(
        color: on ? scheme.primaryContainer : scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        children: <Widget>[
          Icon(on ? Icons.check_circle_rounded : Icons.auto_awesome_rounded,
              color: on ? scheme.primary : scheme.onSurfaceVariant, size: 28),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Your actions', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                Text(
                  line,
                  key: const ValueKey<String>('actions-balance'),
                  style: text.bodyLarge!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: on ? scheme.onPrimaryContainer : scheme.onSurface,
                  ),
                ),
                if (!s.family && s.signedIn)
                  Text('Actions never expire and follow your account to every phone.',
                      style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The three packs with their prices and Buy buttons, or why nothing can be bought.
class PacksPanel extends StatelessWidget {
  const PacksPanel({super.key, required this.state, required this.onBuy});

  final PacksUiState state;
  final void Function(ActionPack pack) onBuy;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String? whyNot = state.whyNot;
    final Map<ActionPack, String> price = <ActionPack, String>{
      for (final PackOffer o in state.offers ?? const <PackOffer>[]) o.pack: o.priceText,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(header: true, child: Text(upper('Packs'), style: text.titleMedium!.copyWith(color: scheme.onSurface))),
        const SizedBox(height: Spacing.sm),
        for (final ActionPack p in ActionPack.values)
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: Radii.card,
                border: Border.all(color: p.bestValue ? scheme.primary : scheme.outlineVariant),
              ),
              padding: const EdgeInsets.all(Spacing.md),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('${p.actions} actions',
                            style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                        Text(p.bestValue ? '${p.label} · best value' : p.label,
                            style: text.bodySmall!.copyWith(color: p.bestValue ? scheme.primary : scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  if (price[p] != null)
                    Padding(
                      padding: const EdgeInsets.only(right: Spacing.sm),
                      child: Text(price[p]!, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                    ),
                  FilledButton(
                    key: ValueKey<String>('buy-${p.productId}'),
                    onPressed: state.canBuy && price[p] != null && state.busy == null ? () => onBuy(p) : null,
                    child: Text(state.busy == p ? 'Buying…' : 'Buy'),
                  ),
                ],
              ),
            ),
          ),
        if (whyNot != null) Muted(whyNot),
      ],
    );
  }
}

class ActionCostList extends StatelessWidget {
  const ActionCostList({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(upper('What an action buys'), style: text.titleMedium!.copyWith(color: scheme.onSurface)),
        ),
        const SizedBox(height: Spacing.sm),
        for (final (String n, String what) in actionCosts)
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(width: 88, child: Text(n, style: text.labelLarge!.copyWith(color: scheme.primary))),
                Expanded(child: Text(what, style: text.bodyMedium!.copyWith(color: scheme.onSurface))),
              ],
            ),
          ),
        Muted("If something goes wrong or an answer can't be used, no action is taken."),
      ],
    );
  }
}

class LegalLinkRow extends ConsumerWidget {
  const LegalLinkRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Wrap(
        spacing: Spacing.sm,
        children: <Widget>[
          TextButton(
            onPressed: () => ref.read(platformActionsProvider).openUrl(LegalLinks.privacy),
            child: const Text('Privacy policy'),
          ),
          TextButton(
            onPressed: () => ref.read(platformActionsProvider).openUrl(LegalLinks.terms),
            child: const Text('Terms of Use'),
          ),
        ],
      );
}

/// The made-ahead example: one sample recipe before and after Clean up, Simplify and Organize, then the packs.
class AdvancedDemoScreen extends ConsumerStatefulWidget {
  const AdvancedDemoScreen({super.key, required this.onBack, this.bundle});

  final VoidCallback onBack;

  /// Tests pass their own bundle; null = the app's.
  final AssetBundle? bundle;

  @override
  ConsumerState<AdvancedDemoScreen> createState() => _AdvancedDemoScreenState();
}

class _AdvancedDemoScreenState extends ConsumerState<AdvancedDemoScreen> {
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  late final Future<DemoContent> _demo = DemoContent.load(widget.bundle);
  late final PacksController _vm =
      PacksController(ref.read(cloudServicesProvider), ref.read(packStoreProvider), onMessage: _show);

  void _show(String message) {
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (m == null || !mounted) return;
    m.showSnackBar(coquinaSnackBar(context, message));
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          children: <Widget>[
            SubTopBar(title: 'Example', onNav: widget.onBack),
            Expanded(
              child: FutureBuilder<DemoContent>(
                future: _demo,
                builder: (BuildContext context, AsyncSnapshot<DemoContent> snap) {
                  final DemoContent? d = snap.data;
                  if (d == null) {
                    return Padding(
                      padding: const EdgeInsets.all(Spacing.xl),
                      child: Text(snap.hasError ? "Couldn't open the example." : 'Loading…', style: text.bodyMedium),
                    );
                  }
                  return ValueListenableBuilder<PacksUiState>(
                    valueListenable: _vm.state,
                    builder: (BuildContext context, PacksUiState s, _) => ListView(
                      padding: EdgeInsets.fromLTRB(
                          Spacing.lg, Spacing.md, Spacing.lg, Spacing.xl + MediaQuery.paddingOf(context).bottom),
                      children: gapped(<Widget>[
                        const NoteCard(icon: Icons.info_rounded, bold: demoBanner, text: demoBannerDetail),
                        AspectRatio(
                          aspectRatio: 1.8,
                          child: RecipeImage(photo: SamplePhotos.uri(d.photo), title: d.cleaned.title),
                        ),
                        ..._cleanUp(context, d),
                        ..._simplify(context, d),
                        ..._organize(context, d),
                        if (!s.family) PacksPanel(state: s, onBuy: (ActionPack p) => unawaited(_vm.buy(p))),
                        const ActionCostList(),
                      ], Spacing.md),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _cleanUp(BuildContext context, DemoContent d) => <Widget>[
        const SectionHeader('Clean up'),
        const Muted('As the recipe site gave it, and after Clean up (1 action).'),
        TidyCard(
          children: <Widget>[
            BeforeAfter(before: d.before.title, after: d.cleaned.title),
            for (int i = 0; i < d.before.ingredients.length; i++)
              if (i >= d.cleaned.ingredients.length)
                BeforeAfter(before: d.before.ingredients[i], after: '(taken out)')
              else if (d.before.ingredients[i] != d.cleaned.ingredients[i])
                BeforeAfter(before: d.before.ingredients[i], after: d.cleaned.ingredients[i]),
            for (int i = 0; i < d.before.steps.length && i < d.cleaned.steps.length; i++)
              if (d.before.steps[i] != d.cleaned.steps[i]) BeforeAfter(before: d.before.steps[i], after: d.cleaned.steps[i]),
            for (final String c in d.changes) Muted('• $c'),
          ],
        ),
      ];

  List<Widget> _simplify(BuildContext context, DemoContent d) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return <Widget>[
      const SectionHeader('Simplify'),
      Muted('${d.cleaned.steps.length} steps became ${d.simplified.length}, with every amount, temperature and time '
          'kept (1 action).'),
      TidyCard(
        children: <Widget>[
          for (int i = 0; i < d.simplified.length; i++)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(width: 28, child: Text('${i + 1}', style: text.titleMedium!.copyWith(color: scheme.primary))),
                Expanded(child: Text(d.simplified[i], style: text.bodyMedium!.copyWith(color: scheme.onSurface))),
              ],
            ),
        ],
      ),
    ];
  }

  List<Widget> _organize(BuildContext context, DemoContent d) {
    Widget chips(String label, List<String> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Muted(label),
            Wrap(spacing: Spacing.xs, runSpacing: Spacing.xs, children: <Widget>[
              for (final String t in items) Chip(label: Text(t), visualDensity: VisualDensity.compact),
            ]),
          ],
        );
    return <Widget>[
      const SectionHeader('Organize'),
      const Muted('Courses, tags and cuisine filled in (3 actions for up to 20 recipes).'),
      TidyCard(
        children: <Widget>[
          chips('Courses', d.courses),
          chips('Tags', d.tags),
          chips('Cuisine', <String>[d.cuisine]),
        ],
      ),
    ];
  }
}
