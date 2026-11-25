// Port of ui/mealtrain/MealTrainListScreen.kt: meal trains in a group (reached from Groups). Signed out or with no
// groups, trains live under "On this phone" (trainGroups) so they are always listed. The selection is the group id,
// so it survives groups being added or reordered by sync.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import 'meal_train_common.dart';

class MealTrainListScreen extends ConsumerStatefulWidget {
  const MealTrainListScreen({super.key, required this.onBack, required this.onOpenTrain, required this.onCreate});

  final VoidCallback onBack;
  final ValueChanged<String> onOpenTrain;

  /// Start a train in the selected group (its id, or [phoneGroupId]).
  final ValueChanged<String?> onCreate;

  @override
  ConsumerState<MealTrainListScreen> createState() => _MealTrainListScreenState();
}

class _MealTrainListScreenState extends ConsumerState<MealTrainListScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<List<MealTrain>> _all = _cloud.data.mealTrains.observeAll();
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: 'Meal trains', onNav: widget.onBack),
          Expanded(
            child: StateFlowBuilder<List<Box>>(
              flow: _cloud.boxes.boxes,
              builder: (BuildContext context, List<Box> boxes) => StreamBuilder<List<MealTrain>>(
                stream: _all,
                initialData: const <MealTrain>[],
                builder: (BuildContext context, AsyncSnapshot<List<MealTrain>> snap) {
                  final List<MealTrain> allTrains = snap.data ?? const <MealTrain>[];
                  final List<TrainGroup> options = trainGroups(boxes, allTrains);
                  final TrainGroup? group =
                      options.where((TrainGroup g) => g.id == _selectedId).firstOrNull ?? options.firstOrNull;
                  final List<MealTrain> trains = trainsFor(group, boxes, allTrains);
                  final LocalDate today = todayFrom(_cloud.data.clock());
                  final List<Widget> items = <Widget>[
                    const MealTrainHeadline(
                      title: 'Feed a friend',
                      subtitle: 'When someone has a new baby, surgery or a hard week, pick the days they need dinner '
                          'and let the group sign up.',
                    ),
                    if (options.length > 1)
                      Segmented(
                        options: <String>[for (final TrainGroup g in options) g.name],
                        selected: group == null ? 0 : options.indexOf(group).clamp(0, options.length - 1),
                        onSelect: (int i) => setState(() => _selectedId = options[i].id),
                      ),
                    PrimaryPillButton(
                      'Start a meal train',
                      onPressed: () => widget.onCreate(group?.id),
                      icon: Icons.add_rounded,
                    ),
                    if (trains.isEmpty)
                      NoteCard(
                        icon: Icons.restaurant_rounded,
                        bold: 'No meal trains yet.',
                        text: group?.id == phoneGroupId
                            ? 'Trains you start here are saved on this phone.'
                            : 'Trains you start are shared with ${group?.name ?? 'the group'}.',
                      ),
                    for (final MealTrain t in trains)
                      _TrainRow(key: ValueKey<String>(t.id), train: t, today: today, onTap: () => widget.onOpenTrain(t.id)),
                  ];
                  return ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                        Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl + MediaQuery.paddingOf(context).bottom),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
                    itemBuilder: (_, int i) => items[i],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrainRow extends ConsumerStatefulWidget {
  const _TrainRow({super.key, required this.train, required this.today, required this.onTap});

  final MealTrain train;
  final LocalDate today;
  final VoidCallback onTap;

  @override
  ConsumerState<_TrainRow> createState() => _TrainRowState();
}

class _TrainRowState extends ConsumerState<_TrainRow> {
  late final Stream<List<MealTrainSlot>> _slots = ref.read(dataProvider).mealTrains.observeSlots(widget.train.id);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final MealTrain train = widget.train;
    return StreamBuilder<List<MealTrainSlot>>(
      stream: _slots,
      initialData: const <MealTrainSlot>[],
      builder: (BuildContext context, AsyncSnapshot<List<MealTrainSlot>> snap) {
        final int open = MealTrainLogic.upcomingOpenDays(train, snap.data ?? const <MealTrainSlot>[], widget.today).length;
        return Material(
          color: scheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(borderRadius: Radii.card, side: BorderSide(color: scheme.outlineVariant)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 10),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(train.recipientName,
                              style: text.bodyLarge!.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface)),
                          Text(rangeText(train.start, train.end),
                              style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                          Text(
                            switch (open) { 0 => 'All covered', 1 => '1 day open', _ => '$open days open' },
                            style: text.labelMedium!.copyWith(color: open > 0 ? scheme.primary : scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Spacing.md),
                    Icon(Icons.keyboard_arrow_right_rounded, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
