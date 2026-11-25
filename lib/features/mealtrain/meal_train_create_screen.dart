// Port of ui/mealtrain/MealTrainCreateScreen.kt: start a meal train. [groupId] null = pick one of the user's groups
// here. Calls [onCreated] with the new id (the router replaces this screen with its detail).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../add/form_fields.dart';
import '../common/discard_guard.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import 'meal_train_common.dart';

const List<int> _lengths = <int>[7, 14, 21, 28];

class MealTrainCreateScreen extends ConsumerStatefulWidget {
  const MealTrainCreateScreen({super.key, this.groupId, required this.onBack, required this.onCreated});

  final String? groupId;
  final VoidCallback onBack;
  final ValueChanged<String> onCreated;

  @override
  ConsumerState<MealTrainCreateScreen> createState() => _MealTrainCreateScreenState();
}

class _MealTrainCreateScreenState extends ConsumerState<MealTrainCreateScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<List<MealTrain>> _all = _cloud.data.mealTrains.observeAll();
  late String? _chosenId = widget.groupId;
  String _recipient = '';
  String _address = '';
  String _window = '';
  String _household = '';
  String _allergies = '';
  String _dropoffNotes = '';
  bool _takeoutOk = false;
  late final LocalDate _today = todayFrom(_cloud.data.clock());
  late int _startDay = _today.plusDays(1).toEpochDay();
  int _lengthIndex = 0;

  /// Days that do NOT need a meal (everything in range is picked until tapped off).
  final Set<int> _skipped = <int>{};
  bool _showErrors = false;
  bool _saving = false;

  LocalDate get _start => LocalDate.ofEpochDay(_startDay);

  LocalDate get _end => _start.plusDays(_lengths[_lengthIndex] - 1);

  List<LocalDate> get _picked => <LocalDate>[
        for (LocalDate d = _start; !d.isAfter(_end); d = d.plusDays(1))
          if (!_skipped.contains(d.toEpochDay())) d,
      ];

  Future<void> _save(TrainGroup? chosen) async {
    final bool nameMissing = _recipient.trim().isEmpty;
    final List<LocalDate> picked = _picked;
    if (nameMissing || picked.isEmpty) {
      setState(() => _showErrors = true);
      return;
    }
    setState(() => _saving = true);
    String? blank(String s) => s.trim().isEmpty ? null : s;
    final String id = await _cloud.data.mealTrains.create(
      MealTrain(
        '',
        chosen?.id ?? phoneGroupId,
        '',
        _recipient.trim(),
        _start,
        _end,
        takeoutOk: _takeoutOk,
        householdSize: int.tryParse(_household),
        allergies: blank(_allergies),
        address: blank(_address),
        dropoffWindow: blank(_window),
        dropoffNotes: blank(_dropoffNotes),
      ),
      picked,
    );
    if (mounted) widget.onCreated(id);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool typed = <String>[_recipient, _household, _allergies, _address, _dropoffNotes].any((String s) => s.trim().isNotEmpty);
    return DiscardGuard(
      dirty: typed && !_saving,
      onLeave: widget.onBack,
      builder: (BuildContext context, VoidCallback close) => StateFlowBuilder<List<Box>>(
        flow: _cloud.boxes.boxes,
        builder: (BuildContext context, List<Box> boxes) => StreamBuilder<List<MealTrain>>(
          stream: _all,
          initialData: const <MealTrain>[],
          builder: (BuildContext context, AsyncSnapshot<List<MealTrain>> snap) {
            // Same options as the list (trainGroups); the choice is a group id, never an index into a list sync can
            // change. Asked for "On this phone" while the trains are still loading: keep it on offer.
            List<TrainGroup> groups = trainGroups(boxes, snap.data ?? const <MealTrain>[]);
            if (widget.groupId == phoneGroupId && !groups.any((TrainGroup g) => g.id == phoneGroupId)) {
              groups = <TrainGroup>[...groups, const TrainGroup(phoneGroupId, phoneGroupName)];
            }
            final TrainGroup? chosen = groups.where((TrainGroup g) => g.id == _chosenId).firstOrNull ?? groups.firstOrNull;
            final List<LocalDate> picked = _picked;
            final bool canEarlier = _start.isAfter(_today);
            return Material(
              color: scheme.surface,
              child: Column(
                children: <Widget>[
                  SubTopBar(title: 'New meal train', onNav: close),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg,
                          Spacing.sm + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: mealTrainGap(<Widget>[
                          const MealTrainHeadline(title: 'Who needs meals?'),
                          if (groups.length > 1) ...<Widget>[
                            Text('Group', style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                            Segmented(
                              options: <String>[for (final TrainGroup g in groups) g.name],
                              selected: chosen == null ? 0 : groups.indexOf(chosen).clamp(0, groups.length - 1),
                              onSelect: (int i) => setState(() => _chosenId = groups[i].id),
                            ),
                          ],
                          OneLineField(
                            label: 'Recipient (e.g. the Parker family)',
                            value: _recipient,
                            onChanged: (String v) => setState(() => _recipient = v),
                            isError: _showErrors && _recipient.trim().isEmpty,
                            errorText: 'Who are the meals for?',
                          ),
                          householdField(_household, (String v) => setState(() => _household = v)),
                          OneLineField(
                            label: 'Allergies and dislikes',
                            value: _allergies,
                            onChanged: (String v) => setState(() => _allergies = v),
                          ),
                          const SectionHeader('Private details'),
                          const NoteCard(
                            icon: Icons.lock_rounded,
                            bold: 'Only you and the people who sign up see these.',
                            text: 'The summary for the family never includes them.',
                          ),
                          OneLineField(label: 'Address', value: _address, onChanged: (String v) => setState(() => _address = v)),
                          OneLineField(
                            label: 'Drop-off window (e.g. 5-6 pm)',
                            value: _window,
                            onChanged: (String v) => setState(() => _window = v),
                          ),
                          MultilineField(
                            value: _dropoffNotes,
                            onChanged: (String v) => setState(() => _dropoffNotes = v),
                            label: 'Drop-off notes',
                            placeholder: "Cooler on the porch, please don't knock",
                            minHeight: 80,
                          ),
                          const SectionHeader('Dates'),
                          DayStepper(
                            label: 'Starts',
                            day: _start,
                            earlierDescription: 'Start a day earlier',
                            laterDescription: 'Start a day later',
                            onEarlier: canEarlier ? () => setState(() => _startDay -= 1) : null,
                            onLater: () => setState(() => _startDay += 1),
                          ),
                          Segmented(
                            options: <String>[for (final int l in _lengths) '${l ~/ 7} wk'],
                            selected: _lengthIndex,
                            onSelect: (int i) => setState(() => _lengthIndex = i),
                            small: true,
                          ),
                          Text(
                            "Tap the days that don't need a meal.",
                            style: text.bodySmall!.copyWith(
                              color: _showErrors && picked.isEmpty ? scheme.error : scheme.onSurfaceVariant,
                            ),
                          ),
                          MealCalendar(
                            start: _start,
                            end: _end,
                            cell: (LocalDate d) =>
                                _skipped.contains(d.toEpochDay()) ? const DayCellOff() : const DayCellPicked(),
                            onTap: (LocalDate d) => setState(() {
                              final int k = d.toEpochDay();
                              if (!_skipped.remove(k)) _skipped.add(k);
                            }),
                          ),
                          Text('${picked.length} meal days', style: text.labelMedium!.copyWith(color: scheme.primary)),
                          TakeoutSwitch(value: _takeoutOk, onChanged: (bool v) => setState(() => _takeoutOk = v)),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.sm, bottom: Spacing.xl),
                            child: PrimaryPillButton(
                              'Start the meal train',
                              enabled: !_saving,
                              onPressed: () => unawaited(_save(chosen)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Kotlin `verticalArrangement = Arrangement.spacedBy(Spacing.md)`.
List<Widget> mealTrainGap(List<Widget> children) => <Widget>[
      for (int i = 0; i < children.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(height: Spacing.md),
        children[i],
      ],
    ];

/// "People in the household": digits only, at most 2.
Widget householdField(String value, ValueChanged<String> onChanged) => NumberField(
      'People in the household',
      value,
      (String v) {
        final String digits = v.replaceAll(RegExp('[^0-9]'), '');
        onChanged(digits.length > 2 ? digits.substring(0, 2) : digits);
      },
    );

/// "Starts  <  Tue Mar 3  >": a day with an earlier / later button.
class DayStepper extends StatelessWidget {
  const DayStepper({
    super.key,
    required this.label,
    required this.day,
    required this.earlierDescription,
    required this.laterDescription,
    required this.onEarlier,
    required this.onLater,
  });

  final String label;
  final LocalDate day;
  final String earlierDescription;
  final String laterDescription;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Row(
      children: <Widget>[
        Expanded(child: Text(label, style: text.labelLarge!.copyWith(color: scheme.onSurface))),
        IconButton(
          onPressed: onEarlier,
          icon: Icon(Icons.keyboard_arrow_left_rounded, semanticLabel: earlierDescription),
        ),
        Text(MealTrainLogic.longDay(day), style: text.bodyLarge!.copyWith(color: scheme.onSurface)),
        IconButton(
          onPressed: onLater,
          icon: Icon(Icons.keyboard_arrow_right_rounded, semanticLabel: laterDescription),
        ),
      ],
    );
  }
}

/// "Allow takeout or gift cards" with its switch.
class TakeoutSwitch extends StatelessWidget {
  const TakeoutSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Allow takeout or gift cards', style: text.bodyLarge!.copyWith(color: scheme.onSurface)),
              Text("For people who can't cook that day.", style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        Semantics(
          value: value ? 'Takeout allowed' : 'Takeout not allowed',
          child: Switch(value: value, onChanged: onChanged),
        ),
      ],
    );
  }
}
