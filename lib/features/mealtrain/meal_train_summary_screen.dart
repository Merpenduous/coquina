// Port of ui/mealtrain/MealTrainSummaryScreen.kt: text for the recipient's family: who brings what, when. Never the
// address or drop-off details.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../shell/providers.dart';
import 'meal_train_common.dart';

class MealTrainSummaryScreen extends ConsumerStatefulWidget {
  const MealTrainSummaryScreen({super.key, required this.trainId, required this.onBack});

  final String trainId;
  final VoidCallback onBack;

  @override
  ConsumerState<MealTrainSummaryScreen> createState() => _MealTrainSummaryScreenState();
}

class _MealTrainSummaryScreenState extends ConsumerState<MealTrainSummaryScreen> {
  late final Stream<TrainLoad> _train = ref.read(dataProvider).mealTrains.observe(widget.trainId).map(TrainLoad.of);
  late final Stream<List<MealTrainSlot>> _slots = ref.read(dataProvider).mealTrains.observeSlots(widget.trainId);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: 'Summary', onNav: widget.onBack),
          Expanded(
            child: StreamBuilder<TrainLoad>(
              stream: _train,
              initialData: const TrainLoadLoading(),
              builder: (BuildContext context, AsyncSnapshot<TrainLoad> load) => StreamBuilder<List<MealTrainSlot>>(
                stream: _slots,
                initialData: const <MealTrainSlot>[],
                builder: (BuildContext context, AsyncSnapshot<List<MealTrainSlot>> slots) {
                  final TrainLoad state = load.data ?? const TrainLoadLoading();
                  final List<Widget> children;
                  if (state is! TrainLoadReady) {
                    children = <Widget>[TrainNotReady(loading: state is TrainLoadLoading, padded: false)];
                  } else {
                    final String summary =
                        MealTrainLogic.recipientSummary(state.train, slots.data ?? const <MealTrainSlot>[]);
                    children = <Widget>[
                      MealTrainHeadline(
                        title: 'For the family',
                        subtitle: "Send this to ${state.train.recipientName} so they know who's coming.",
                      ),
                      Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLowest,
                          borderRadius: Radii.card,
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        padding: const EdgeInsets.all(Spacing.md),
                        child: Text(summary, style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                      ),
                      const NoteCard(
                        icon: Icons.lock_rounded,
                        bold: 'Private details stay private.',
                        text: 'No address, drop-off window or phone numbers are included.',
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: Spacing.xl),
                        child: PrimaryPillButton(
                          'Share summary',
                          icon: Icons.share_rounded,
                          onPressed: () => unawaited(ref.read(platformActionsProvider).shareText(
                                subject: 'Meals for ${state.train.recipientName}',
                                text: summary,
                              )),
                        ),
                      ),
                    ];
                  }
                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                        Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm + MediaQuery.paddingOf(context).bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (int i = 0; i < children.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(height: Spacing.md),
                          children[i],
                        ],
                      ],
                    ),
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
