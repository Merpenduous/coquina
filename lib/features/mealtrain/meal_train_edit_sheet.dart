// Phase 5e, Fable-pass fix (Todd: "fix all leftovers"; Kotlin MealTrainDetailScreen had "End this meal train" but
// "Edit details" still needed an edit form and a slot-reconcile rule). The organiser's edit form: the same fields as
// "New meal train", the start and end days, and the meal days on the calendar.
//
// Slot rule (MealTrainRepository.updateDetails): a claimed day that is still wanted stays exactly as it is; unclaimed
// days that are no longer wanted go; new days get open slots. A claimed day that would go is never removed without
// asking: the form lists them ("Keep them" puts them back in the dates, "Remove them" frees and removes them).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/meal_train_repository.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../add/form_fields.dart';
import '../shell/providers.dart';
import 'meal_train_common.dart';
import 'meal_train_create_screen.dart' show DayStepper, TakeoutSwitch, householdField, mealTrainGap;
import 'meal_train_reminders.dart';

const String editDetailsLabel = 'Edit details';
const String editSaveLabel = 'Save changes';

/// The longest a train can be stretched to here (the create form offers up to 4 weeks).
const int maxTrainDays = 56;

class MealTrainEditSheet extends ConsumerStatefulWidget {
  const MealTrainEditSheet({super.key, required this.train, required this.slots, required this.today, required this.onDone});

  final MealTrain train;
  final List<MealTrainSlot> slots;
  final LocalDate today;

  /// Saved (true) or closed (false).
  final ValueChanged<bool> onDone;

  @override
  ConsumerState<MealTrainEditSheet> createState() => _MealTrainEditSheetState();
}

class _MealTrainEditSheetState extends ConsumerState<MealTrainEditSheet> {
  late final MealTrainRepository _repo = ref.read(dataProvider).mealTrains;
  late String _recipient = widget.train.recipientName;
  late String _household = widget.train.householdSize?.toString() ?? '';
  late String _allergies = widget.train.allergies ?? '';
  late String _address = widget.train.address ?? '';
  late String _window = widget.train.dropoffWindow ?? '';
  late String _notes = widget.train.dropoffNotes ?? '';
  late bool _takeoutOk = widget.train.takeoutOk;
  late LocalDate _start = widget.train.start;
  late LocalDate _end = widget.train.end;

  /// Days in the range that do NOT need a meal; a day newly in range needs one until tapped off (as when creating).
  late final Set<int> _skipped = () {
    final Set<LocalDate> needed = MealTrainLogic.neededDays(widget.train, widget.slots).toSet();
    return <int>{
      for (LocalDate d = widget.train.start; !d.isAfter(widget.train.end); d = d.plusDays(1))
        if (!needed.contains(d)) d.toEpochDay(),
    };
  }();
  late final Map<LocalDate, MealTrainSlot> _byDay = <LocalDate, MealTrainSlot>{
    for (final MealTrainSlot s in widget.slots) s.day: s,
  };
  bool _saving = false;
  String? _message;

  List<LocalDate> get _days => <LocalDate>[
        for (LocalDate d = _start; !d.isAfter(_end); d = d.plusDays(1))
          if (!_skipped.contains(d.toEpochDay())) d,
      ];

  /// The earliest start offered: today, or the train's own start when that is earlier (its past days stay).
  LocalDate get _earliest => widget.train.start.isBefore(widget.today) ? widget.train.start : widget.today;

  String? _blank(String s) => s.trim().isEmpty ? null : s.trim();

  Future<void> _save({bool releaseClaimed = false}) async {
    if (_recipient.trim().isEmpty) {
      setState(() => _message = 'Who are the meals for?');
      return;
    }
    final List<LocalDate> days = _days;
    if (days.isEmpty) {
      setState(() => _message = 'Pick at least one day that needs a meal.');
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    final MealTrain edited = widget.train.copyWith(
      recipientName: _recipient.trim(),
      start: _start,
      end: _end,
      takeoutOk: _takeoutOk,
      householdSize: int.tryParse(_household),
      allergies: _blank(_allergies),
      address: _blank(_address),
      dropoffWindow: _blank(_window),
      dropoffNotes: _blank(_notes),
    );
    final EditTrainResult r = await _repo.updateDetails(widget.train.id, edited, days, releaseClaimed: releaseClaimed);
    if (!mounted) return;
    setState(() => _saving = false);
    switch (r) {
      case EditTrainSaved(:final List<String> removedSlotIds):
        final MealTrainReminders reminders = ref.read(mealTrainRemindersProvider);
        removedSlotIds.forEach(reminders.cancel);
        widget.onDone(true);
      case EditTrainNeedsConfirm(:final List<MealTrainSlot> claimed):
        await _askAboutClaimed(claimed);
      case EditTrainNotAllowed():
        setState(() => _message = 'Only the organizer can change this meal train.');
      case EditTrainMissing():
        setState(() => _message = "This meal train was removed or hasn't synced to this phone.");
      case EditTrainNoName():
        setState(() => _message = 'Who are the meals for?');
      case EditTrainNoDays():
        setState(() => _message = 'Pick at least one day that needs a meal.');
    }
  }

  Future<void> _askAboutClaimed(List<MealTrainSlot> claimed) async {
    final TextTheme t = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int n = claimed.length;
    final String list = <String>[
      for (final MealTrainSlot s in claimed)
        '${MealTrainLogic.longDay(s.day)}: ${firstName(s.claim!.volunteerName)}, ${s.claim!.dishTitle.isEmpty ? MealTrainLogic.takeoutLabel : s.claim!.dishTitle}',
    ].join('\n');
    final bool? remove = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(n == 1 ? 'Someone signed up for that day' : '$n days have sign-ups', style: t.headlineSmall),
        content: SingleChildScrollView(
          child: Text(
            '$list\n\nRemoving ${n == 1 ? 'it cancels that sign-up' : 'them cancels those sign-ups'}. '
            'Nothing changes until you choose.',
            style: t.bodyMedium,
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep them')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            child: Text(n == 1 ? 'Remove it' : 'Remove them'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (remove ?? false) {
      await _save(releaseClaimed: true);
    } else if (remove == false) {
      // Keep them: the claimed days go back into the dates (the range grows to hold them).
      setState(() {
        for (final MealTrainSlot s in claimed) {
          if (s.day.isBefore(_start)) _start = s.day;
          if (s.day.isAfter(_end)) _end = s.day;
          _skipped.remove(s.day.toEpochDay());
        }
        _message = n == 1 ? 'The signed-up day stays.' : 'The signed-up days stay.';
      });
    }
  }

  void _setStart(LocalDate d) => setState(() {
        _start = d;
        if (_end.isBefore(_start)) _end = _start;
        if (_end.toEpochDay() - _start.toEpochDay() >= maxTrainDays) _end = _start.plusDays(maxTrainDays - 1);
      });

  void _setEnd(LocalDate d) => setState(() => _end = d);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Set<String> myIds = _repo.myIds();
    final List<LocalDate> days = _days;
    final int length = _end.toEpochDay() - _start.toEpochDay() + 1;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          Spacing.xl, 0, Spacing.xl, MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: mealTrainGap(<Widget>[
          Text(editDetailsLabel, style: text.headlineSmall!.copyWith(color: scheme.onSurface)),
          OneLineField(
            label: 'Recipient (e.g. the Parker family)',
            value: _recipient,
            onChanged: (String v) => setState(() => _recipient = v),
            isError: _recipient.trim().isEmpty,
            errorText: 'Who are the meals for?',
          ),
          householdField(_household, (String v) => setState(() => _household = v)),
          OneLineField(label: 'Allergies and dislikes', value: _allergies, onChanged: (String v) => setState(() => _allergies = v)),
          const SectionHeader('Private details'),
          OneLineField(label: 'Address', value: _address, onChanged: (String v) => setState(() => _address = v)),
          OneLineField(
            label: 'Drop-off window (e.g. 5-6 pm)',
            value: _window,
            onChanged: (String v) => setState(() => _window = v),
          ),
          MultilineField(
            value: _notes,
            onChanged: (String v) => setState(() => _notes = v),
            label: 'Drop-off notes',
            minHeight: 80,
          ),
          const SectionHeader('Dates'),
          DayStepper(
            label: 'Starts',
            day: _start,
            earlierDescription: 'Start a day earlier',
            laterDescription: 'Start a day later',
            onEarlier: _start.isAfter(_earliest) ? () => _setStart(_start.minusDays(1)) : null,
            onLater: _start.isBefore(_end) ? () => _setStart(_start.plusDays(1)) : null,
          ),
          DayStepper(
            label: 'Ends',
            day: _end,
            earlierDescription: 'End a day earlier',
            laterDescription: 'End a day later',
            onEarlier: _end.isAfter(_start) ? () => _setEnd(_end.minusDays(1)) : null,
            onLater: length < maxTrainDays ? () => _setEnd(_end.plusDays(1)) : null,
          ),
          Text(
            "Tap the days that don't need a meal. Days someone signed up for show their name.",
            style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
          ),
          MealCalendar(
            start: _start,
            end: _end,
            cell: (LocalDate d) {
              final Claim? c = _byDay[d]?.claim;
              if (_skipped.contains(d.toEpochDay())) return const DayCellOff();
              if (c != null) {
                return DayCellClaimed(firstName(c.volunteerName),
                    takeout: c.kind == ClaimKind.takeout, mine: myIds.contains(c.volunteerUid));
              }
              return const DayCellPicked();
            },
            onTap: (LocalDate d) => setState(() {
              final int k = d.toEpochDay();
              if (!_skipped.remove(k)) _skipped.add(k);
            }),
          ),
          Text('${days.length} meal days', style: text.labelMedium!.copyWith(color: scheme.primary)),
          TakeoutSwitch(value: _takeoutOk, onChanged: (bool v) => setState(() => _takeoutOk = v)),
          if (_message != null) NoteCard(icon: Icons.info_rounded, bold: '', text: _message!, tone: NoteTone.warn),
          Row(
            children: <Widget>[
              Expanded(child: OutlinePillButton('Cancel', onPressed: () => widget.onDone(false))),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: PrimaryPillButton(editSaveLabel, enabled: !_saving, onPressed: () => unawaited(_save())),
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
        ]),
      ),
    );
  }
}
