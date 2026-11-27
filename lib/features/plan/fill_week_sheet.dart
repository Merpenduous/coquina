// Port of ui/plan/FillWeekSheet.kt: "Fill my week", first what kind of meals, then a preview to change. Nothing is
// saved before "Add to plan".
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/plan/week_fill.dart';
import 'plan_controller.dart';

/// The sheet's content (the caller shows it in a modal bottom sheet, as Kotlin's ModalBottomSheet). Follows
/// [PlanController.fill]; it is only built while that is open.
class FillWeekSheet extends StatelessWidget {
  const FillWeekSheet({
    super.key,
    required this.fill,
    required this.onStyle,
    this.onMix,
    this.onSlot,
    this.onMixed,
    required this.onSwap,
    required this.onRemove,
    required this.onBack,
    required this.onSave,
  });

  final FillUi fill;
  final ValueChanged<FillStyle> onStyle;

  /// Todd's change (1.0.7): the favorites/new slider's choice (0..100). Without it the two Kotlin options show.
  final ValueChanged<int>? onMix;

  /// Todd's change (1.0.12): a course chip tapped.
  final ValueChanged<MealSlot>? onSlot;

  /// Todd's change (1.0.20): the "Mixed" switch flipped (spread cuisines and main proteins).
  final ValueChanged<bool>? onMixed;
  final ValueChanged<int> onSwap;
  final ValueChanged<int> onRemove;
  final VoidCallback onBack;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final WeekDraft? draft = fill.draft;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: Spacing.lg, end: Spacing.lg, bottom: Spacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              header: true,
              child: Text(upper('Fill my week'), style: Theme.of(context).textTheme.headlineSmall),
            ),
            const SizedBox(height: Spacing.sm),
            if (draft == null)
              Flexible(
                child: SingleChildScrollView(
                  child: onMix == null ? _Choose(fill: fill, onStyle: onStyle) : _ChooseMix(fill: fill, onMix: onMix!, onSlot: onSlot, onMixed: onMixed),
                ),
              )
            else
              Flexible(
                child: _Preview(draft: draft, onSwap: onSwap, onRemove: onRemove, onBack: onBack, onSave: onSave),
              ),
          ],
        ),
      ),
    );
  }
}

List<Widget> _spaced(List<Widget> children, double gap) => <Widget>[
      for (int i = 0; i < children.length; i++) ...<Widget>[
        if (i > 0) SizedBox(height: gap),
        children[i],
      ],
    ];

class _Choose extends StatelessWidget {
  const _Choose({required this.fill, required this.onStyle});

  final FillUi fill;
  final ValueChanged<FillStyle> onStyle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int nights = fill.nights.length;
    final String? problem = fill.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _spaced(<Widget>[
        Text(
          'Pick dinners for $nights empty night${nights == 1 ? '' : 's'}. You see them before anything is added.',
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (problem != null)
          Text(problem, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface)),
        _StyleOption(icon: Icons.favorite_rounded, style: FillStyle.recentFavorites, enabled: !fill.working, onStyle: onStyle),
        _StyleOption(icon: Icons.new_releases_rounded, style: FillStyle.somethingNew, enabled: !fill.working, onStyle: onStyle),
      ], Spacing.sm),
    );
  }
}

/// Todd's change (1.0.7): "Fill my week add slider for new and faves". One step per empty night, from all new to all
/// favorites, with a live "3 favorites, 4 new"; the position is remembered (FillUi.favoritePercent).
class _ChooseMix extends StatefulWidget {
  const _ChooseMix({required this.fill, required this.onMix, this.onSlot, this.onMixed});

  final FillUi fill;
  final ValueChanged<int> onMix;
  final ValueChanged<MealSlot>? onSlot;
  final ValueChanged<bool>? onMixed;

  @override
  State<_ChooseMix> createState() => _ChooseMixState();
}

class _ChooseMixState extends State<_ChooseMix> {
  late int _percent = widget.fill.favoritePercent;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final FillUi fill = widget.fill;
    final int nights = fill.openMeals;
    final String? problem = fill.problem;
    final int favs = WeekFill.split(nights, _percent).$1;
    final ValueChanged<MealSlot>? onSlot = widget.onSlot;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _spaced(<Widget>[
        Text(
          fill.openBySlot.isEmpty || (fill.slots.length == 1 && fill.slots.contains(MealSlot.dinner))
              ? 'Pick dinners for $nights empty night${nights == 1 ? '' : 's'}. You see them before anything is added.'
              : 'Fills $nights empty meal${nights == 1 ? '' : 's'}. You see them before anything is added.',
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (onSlot != null && fill.openBySlot.isNotEmpty)
          Wrap(
            spacing: Spacing.xs,
            children: <Widget>[
              for (final MealSlot s in MealSlot.values)
                FilterChip(
                  key: ValueKey<String>('fill-slot-${s.wire}'),
                  label: Text('${s.label} · ${fill.openBySlot[s]?.length ?? 0}'),
                  selected: fill.slots.contains(s),
                  onSelected: fill.working ? null : (_) => onSlot(s),
                ),
            ],
          ),
        if (problem != null)
          Text(problem, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface)),
        Row(
          children: <Widget>[
            Icon(Icons.new_releases_rounded, color: scheme.primary, size: 20),
            const SizedBox(width: Spacing.xs),
            Text('All new', style: text.labelMedium),
            const Spacer(),
            Text('All favorites', style: text.labelMedium),
            const SizedBox(width: Spacing.xs),
            Icon(Icons.favorite_rounded, color: scheme.primary, size: 20),
          ],
        ),
        Slider(
          key: const ValueKey<String>('fill-mix'),
          value: favs.toDouble(),
          max: nights < 1 ? 1 : nights.toDouble(),
          divisions: nights < 1 ? 1 : nights,
          label: WeekFill.mixLabel(nights, _percent),
          semanticFormatterCallback: (double _) => WeekFill.mixLabel(nights, _percent),
          onChanged: fill.working
              ? null
              : (double v) => setState(() => _percent = nights < 1 ? 50 : (v.round() * 100 / nights).round()),
        ),
        Center(
          child: Text(
            WeekFill.mixLabel(nights, _percent),
            key: const ValueKey<String>('fill-mix-label'),
            style: text.titleMedium!.copyWith(color: scheme.onSurface),
          ),
        ),
        Text(
          'Favorites: rated a smile or better, hearted, or cooked lately. New: never cooked first, then the longest ago.',
          style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
        ),
        // Todd's change (1.0.20): "call it mixed".
        if (widget.onMixed != null)
          SwitchListTile(
            key: const ValueKey<String>('fill-mixed'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Mixed'),
            subtitle: const Text('Spread cuisines and proteins over the week'),
            value: fill.mixed,
            onChanged: fill.working ? null : widget.onMixed,
          ),
        PrimaryPillButton(
          fill.working
              ? 'Picking…'
              : (fill.slots.length == 1 && fill.slots.contains(MealSlot.dinner) ? 'Show dinners' : 'Show meals'),
          onPressed: () => widget.onMix(_percent),
          enabled: !fill.working,
        ),
      ], Spacing.sm),
    );
  }
}

class _StyleOption extends StatelessWidget {
  const _StyleOption({required this.icon, required this.style, required this.enabled, required this.onStyle});

  final IconData icon;
  final FillStyle style;
  final bool enabled;
  final ValueChanged<FillStyle> onStyle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      child: InkWell(
        onTap: enabled ? () => onStyle(style) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Row(
              children: <Widget>[
                Icon(icon, color: scheme.primary),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(style.label, style: text.bodyLarge!.copyWith(fontWeight: FontWeight.w600)),
                      Text(style.help, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.draft,
    required this.onSwap,
    required this.onRemove,
    required this.onBack,
    required this.onSave,
  });

  final WeekDraft draft;
  final ValueChanged<int> onSwap;
  final ValueChanged<int> onRemove;
  final VoidCallback onBack;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int found = draft.openNights - draft.short;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(draft.style.label, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: Spacing.sm),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (draft.short > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.xs),
                    child: Text(
                      'Only $found recipe${found == 1 ? ' fits' : 's fit'}, so ${draft.short} '
                      'night${draft.short == 1 ? ' stays' : 's stay'} empty.',
                      style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                for (final WeekPick pick in draft.picks) _PickRow(pick: pick, canSwap: draft.canSwap, onSwap: onSwap, onRemove: onRemove),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.sm),
          child: Row(
            children: <Widget>[
              Expanded(child: OutlinePillButton('Back', onPressed: onBack)),
              const SizedBox(width: Spacing.sm),
              Expanded(child: PrimaryPillButton('Add to plan', onPressed: onSave, enabled: draft.picks.isNotEmpty)),
            ],
          ),
        ),
      ],
    );
  }
}

class _PickRow extends StatelessWidget {
  const _PickRow({required this.pick, required this.canSwap, required this.onSwap, required this.onRemove});

  final WeekPick pick;
  final bool canSwap;
  final ValueChanged<int> onSwap;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final LocalDate date = LocalDate.ofEpochDay(pick.epochDay);
    final String day = date.dayOfWeek.fullName;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 40,
            height: 40,
            child: RecipeImage(
              photo: pick.recipe.photo,
              title: pick.recipe.title,
              borderRadius: Radii.thumb,
              photoRef: pick.recipe.photoRef,
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(pick.slot == MealSlot.dinner ? '$day ${date.dayOfMonth}' : '$day ${date.dayOfMonth} · ${pick.slot.label}', style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
                  Text(
                    pick.recipe.title,
                    style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          IconButton(
            onPressed: canSwap ? () => onSwap(pick.key) : null,
            icon: Icon(Icons.refresh_rounded, semanticLabel: "Swap $day's dinner"),
          ),
          const SizedBox(width: Spacing.sm),
          IconButton(
            onPressed: () => onRemove(pick.key),
            icon: Icon(Icons.close_rounded, semanticLabel: 'Leave $day empty'),
          ),
        ],
      ),
    );
  }
}
