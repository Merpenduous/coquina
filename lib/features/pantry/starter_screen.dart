// Port of ui/pantry/StarterScreen.kt: tap what is in the kitchen, three steps, "More options" per rack section.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/pantry/pantry.dart' show StarterVariant;
import '../shell/providers.dart';
import 'starter_controller.dart';

class StarterScreen extends ConsumerStatefulWidget {
  const StarterScreen({super.key, required this.onDone, this.onBack});

  final VoidCallback onDone;

  /// Phase 5e: hosted as a first-run step (Kotlin WelcomeScreen): system Back on step 1 goes to [onBack] (the sign-in
  /// step) instead of leaving the route, after the "Discard your picks?" question when something was picked (Kotlin
  /// letBackThrough).
  final VoidCallback? onBack;

  @override
  ConsumerState<StarterScreen> createState() => _StarterScreenState();
}

class _StarterScreenState extends ConsumerState<StarterScreen> {
  late final StarterController _vm = StarterController(ref.read(cloudServicesProvider));

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  /// Leaving with changed picks asks first: X, or system Back on step 1.
  Future<void> _confirmLeave({bool viaBack = false}) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Discard your picks?', style: t.headlineSmall),
        content: Text('Nothing will be added to your pantry. You can open this list again from Pantry.', style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Discard')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep picking')),
        ],
      ),
    );
    if (!(discard ?? false) || !mounted) return;
    final VoidCallback? back = widget.onBack;
    if (viaBack && back != null) {
      back();
    } else {
      _vm.close(widget.onDone);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<StarterUiState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, StarterUiState state, _) => PopScope(
        canPop: widget.onBack == null && !(state.step > 1 || state.changed),
        onPopInvokedWithResult: (bool didPop, Object? _) {
          if (didPop) return;
          if (state.step > 1) {
            _vm.back();
          } else if (state.changed) {
            unawaited(_confirmLeave(viaBack: true));
          } else {
            // Phase 5e: only reached as a first-run step (standalone, the route pops by itself here).
            widget.onBack?.call();
          }
        },
        child: Material(
          color: scheme.surface,
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            child: Column(
              children: <Widget>[
                SubTopBar(
                  title: state.title,
                  navIcon: Icons.close_rounded,
                  navDescription: 'Close',
                  onNav: () => state.changed ? unawaited(_confirmLeave()) : _vm.close(widget.onDone),
                  actions: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(right: Spacing.sm),
                      child: Text(
                        '${state.step} of ${StarterUiState.lastStep}',
                        style: text.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          switch (state.step) {
                            1 => "Tap what's in your kitchen. You can change it any time.",
                            2 => 'The cupboard basics most recipes lean on.',
                            _ => "What's usually in your fridge and fruit bowl.",
                          },
                          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        for (final StarterSection section in state.sections) ...<Widget>[
                          if (section.title != null) Semantics(header: true, child: CategoryHeading(section.title!)),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.sm),
                            child: _pills(section.names, state),
                          ),
                          if (section.hasMore) ..._moreOptions(context, section, state),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                  child: SizedBox(
                    width: double.infinity,
                    child: PrimaryPillButton(
                      state.buttonText,
                      onPressed: () => _vm.next(widget.onDone),
                      enabled: !state.saving,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pills(List<String> names, StarterUiState state) => SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: Spacing.sm,
          // Fable-pass touch targets: each pill is 48 high around its 36dp visual, so the rows sit 12dp further apart
          // than Compose's 8dp gap would put the visuals; no extra run spacing.
          children: <Widget>[
            for (final String name in names)
              TogglePill(text: name, selected: state.selected.contains(name), onPressed: () => _vm.toggle(name)),
          ],
        ),
      );

  /// The collapsed less-common list for one section: a "More options" button, then the extra pills and the variant
  /// rows (Paprika: sweet / smoked / hot). Ticked extras keep it open, so the button is hidden while any are ticked.
  List<Widget> _moreOptions(BuildContext context, StarterSection section, StarterUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool open = state.isExpanded(section);
    final int picked = state.extrasPicked(section);
    final String label = section.title?.toLowerCase() ?? 'items';
    return <Widget>[
      if (picked == 0)
        // Compose TextButton { Icon; Text }: a 24dp icon right before the text, 12dp padding each side.
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            label: open ? 'Fewer $label options' : 'More $label options',
            button: true,
            excludeSemantics: true,
            child: TextButton(
              onPressed: () => _vm.toggleMore(section.key),
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 24),
                  Text(open ? 'Fewer options' : 'More options'),
                ],
              ),
            ),
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Text('$picked more $label picked', style: text.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
        ),
      if (open) ...<Widget>[
        Padding(padding: const EdgeInsets.only(top: Spacing.xs), child: _pills(section.more, state)),
        for (final StarterVariant variant in section.variants) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Semantics(
              header: true,
              child: Text(variant.base, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: _pills(variant.options, state),
          ),
        ],
      ],
    ];
  }
}
