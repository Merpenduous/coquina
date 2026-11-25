// The screen half of ui/tidy/LocalTidyScreens.kt: Find duplicates and Tidy pantry.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/contracts.dart' show DuplicateMatchReason;
import '../../domain/model/models.dart';
import '../../domain/tidy/duplicates.dart';
import '../../domain/tidy/pantry_tidy.dart';
import '../shell/providers.dart';
import 'local_tidy_controller.dart';
import 'tidy_parts.dart';

class DuplicatesScreen extends ConsumerStatefulWidget {
  const DuplicatesScreen({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  ConsumerState<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends ConsumerState<DuplicatesScreen> {
  late final DuplicatesController _vm = DuplicatesController(ref.read(cloudServicesProvider));

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<DuplicatesState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, DuplicatesState s, _) => PopScope(
        canPop: !s.busy,
        child: TidyScaffold(
          title: 'Duplicates',
          onBack: () {
            if (!s.busy) widget.onBack();
          },
          children: <Widget>[
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(Spacing.lg),
                children: spaced(<Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: spaced(<Widget>[
                      // Todd, 2026-11-25 (not in the Kotlin app): merge every group at once, one Undo.
                      if (s.loaded && s.groups.isNotEmpty)
                        PrimaryPillButton(
                          key: const ValueKey<String>('mergeAllDuplicates'),
                          s.groups.length == 1 ? 'Merge all (1 group)' : 'Merge all (${s.groups.length} groups)',
                          onPressed: _vm.mergeAll,
                          enabled: !s.busy,
                        ),
                      if (s.last != null)
                        AppliedCard(done: s.last!.text, result: s.last!.result, undone: s.last!.undone, onUndo: _vm.undo),
                      Text(
                        !s.loaded
                            ? 'Looking…'
                            : s.groups.isEmpty
                                ? 'No duplicates found.'
                                : 'Pick the copy to keep. Merging also keeps every tag, course, note, photo, favorite, '
                                    'rating and cook from the others. Cook history and photos kept only on another phone '
                                    "don't move.",
                        style: text.bodyMedium!.copyWith(color: scheme.onSurface),
                      ),
                    ], Spacing.md),
                  ),
                  for (final DuplicateGroup g in s.groups)
                    _GroupCard(
                      key: ValueKey<String>(g.key),
                      group: g,
                      keepId: s.keep[g.key] ?? g.recipes.first.id,
                      busy: s.busy,
                      vm: _vm,
                    ),
                ], Spacing.md),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({super.key, required this.group, required this.keepId, required this.busy, required this.vm});

  final DuplicateGroup group;
  final String keepId;
  final bool busy;
  final DuplicatesController vm;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return TidyCard(
      children: <Widget>[
        Muted(switch (group.reason) {
          DuplicateMatchReason.sameSourceUrl => 'Same web page',
          DuplicateMatchReason.sameTitle => 'Same name',
          DuplicateMatchReason.similarTitleAndIngredients => 'Similar name and ingredients',
        }),
        for (final Recipe r in group.recipes)
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: r.id == keepId,
            child: InkWell(
              onTap: () => vm.keep(group, r.id),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: <Widget>[
                    // Compose RadioButton(onClick = null) inside the selectable row: the 20dp ring in its 24dp box.
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Icon(
                        r.id == keepId ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                        color: r.id == keepId ? scheme.primary : scheme.onSurfaceVariant,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: Spacing.sm),
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: RecipeImage(photo: r.photo, title: r.title, borderRadius: Radii.thumb, photoRef: r.photoRef),
                    ),
                    const SizedBox(width: Spacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(r.title, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                          Muted(_summary(r)),
                        ],
                      ),
                    ),
                    if (r.id == keepId) ...<Widget>[
                      const SizedBox(width: Spacing.sm),
                      Text('Keep', style: text.labelMedium!.copyWith(color: scheme.primary)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: PrimaryPillButton('Merge into the one to keep', onPressed: () => vm.merge(group), enabled: !busy),
        ),
        SizedBox(
          width: double.infinity,
          child: OutlinePillButton('Not duplicates', onPressed: () => vm.notDuplicates(group), enabled: !busy),
        ),
        TextButton(onPressed: busy ? null : () => vm.putAside(group), child: const Text('Keep them all for now')),
      ],
    );
  }
}

String _summary(Recipe r) => <String>[
      '${r.ingredients.length} ingredient${r.ingredients.length == 1 ? '' : 's'}',
      '${r.steps.length} step${r.steps.length == 1 ? '' : 's'}',
      if (r.rating != null) '${r.rating} stars',
      if (r.favorite) 'favorite',
      if (r.sourceName != null) r.sourceName!,
    ].join(' · ');

class PantryTidyScreen extends ConsumerStatefulWidget {
  const PantryTidyScreen({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  ConsumerState<PantryTidyScreen> createState() => _PantryTidyScreenState();
}

class _PantryTidyScreenState extends ConsumerState<PantryTidyScreen> {
  late final PantryTidyController _vm = PantryTidyController(ref.read(cloudServicesProvider));

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<PantryTidyState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, PantryTidyState s, _) {
        final int n = s.merges.where((PantryMerge m) => !s.unticked.contains(m.key)).length;
        return PopScope(
          canPop: !s.busy,
          child: TidyScaffold(
            title: 'Tidy pantry',
            onBack: () {
              if (!s.busy) widget.onBack();
            },
            children: <Widget>[
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(Spacing.lg),
                  children: spaced(<Widget>[
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: spaced(<Widget>[
                        if (s.last != null)
                          AppliedCard(done: s.last!.text, result: s.last!.result, undone: s.last!.undone, onUndo: _vm.undo),
                        Text(
                          !s.loaded
                              ? 'Looking…'
                              : s.merges.isEmpty
                                  ? 'Nothing listed twice.'
                                  : 'These look like the same thing. Different kinds, like smoked and sweet paprika, stay apart.',
                          style: text.bodyMedium!.copyWith(color: scheme.onSurface),
                        ),
                      ], Spacing.md),
                    ),
                    for (final PantryMerge m in s.merges)
                      TidyCard(
                        key: ValueKey<String>(m.key),
                        children: <Widget>[
                          Semantics(
                            checked: !s.unticked.contains(m.key),
                            child: InkWell(
                              onTap: () => _vm.toggle(m),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 48),
                                child: Row(
                                  children: <Widget>[
                                    CoquinaCheckbox(checked: !s.unticked.contains(m.key)),
                                    const SizedBox(width: Spacing.sm),
                                    Expanded(
                                      child: BeforeAfter(before: m.items.map(_line).join(' + '), after: _line(m.merged)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ], Spacing.md),
                ),
              ),
              if (s.merges.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: PrimaryPillButton(n == 1 ? 'Merge 1 item' : 'Merge $n items', onPressed: _vm.merge, enabled: n > 0 && !s.busy),
                ),
            ],
          ),
        );
      },
    );
  }
}

String _line(PantryItem i) =>
    '${i.name} (${<String>[i.level.label.toLowerCase(), if (i.note != null) i.note!].join(', ')})';
