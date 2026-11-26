// Todd's change (1.0.16): "When adding to a day, have the calendar show what meals are planned already for the day or
// at a minimum have something." One planner-aware picker for every way a recipe goes onto a day:
//  * [PlanSlotPicker]: the meal chips, a taken one naming what is there ("Dinner: Tacos"), the default the next empty
//    slot ([nextEmptySlot]), and [askSlotClash] ("Add alongside" / "Replace") when the picked one is taken. Used by
//    Plan's add sheet (double tap a date, Add a meal) and by [AddToDaySheet];
//  * [AddToDaySheet] (long-press a recipe > Add to a day): a month calendar whose days carry the letters of the slots
//    already planned (B L D S), the picked day's meals by slot, then the chips above.
// Plan data is read through the plan repository (`observeRange`), the same entries the Plan tab shows.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';

/// B, L, D or S.
String slotLetter(MealSlot slot) => slot.label.substring(0, 1);

/// The slot an entry shows in (the repository already fills in a missing course; Dinner otherwise).
MealSlot slotOfEntry(PlanEntry entry) => entry.course ?? MealSlot.defaultSlot;

/// [day]'s entries by slot, in the order a plan day shows them; empty slots left out.
Map<MealSlot, List<PlanEntry>> entriesBySlot(Iterable<PlanEntry> day) => <MealSlot, List<PlanEntry>>{
      for (final MealSlot s in MealSlot.values)
        if (day.any((PlanEntry e) => slotOfEntry(e) == s)) s: <PlanEntry>[
          for (final PlanEntry e in day)
            if (slotOfEntry(e) == s) e,
        ],
    };

/// [preferred] when nothing is planned there; otherwise the next empty slot after it (wrapping round); [preferred]
/// again when every slot is taken.
MealSlot nextEmptySlot(MealSlot preferred, Iterable<PlanEntry> day) {
  final Set<MealSlot> taken = <MealSlot>{for (final PlanEntry e in day) slotOfEntry(e)};
  const List<MealSlot> all = MealSlot.values;
  final int start = all.indexOf(preferred);
  for (int i = 0; i < all.length; i++) {
    final MealSlot s = all[(start + i) % all.length];
    if (!taken.contains(s)) return s;
  }
  return preferred;
}

/// "Tacos", or "Tacos +1" when more than one meal is there.
String plannedNames(List<PlanEntry> there) =>
    there.isEmpty ? '' : '${there.first.title}${there.length > 1 ? ' +${there.length - 1}' : ''}';

/// "Dinner", or "Dinner: Tacos" when something is planned there.
String slotChipLabel(MealSlot slot, List<PlanEntry> there) =>
    there.isEmpty ? slot.label : '${slot.label}: ${plannedNames(there)}';

const List<String> _shortDays = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _shortMonths = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const List<String> _months = <String>[
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// "today", "tomorrow" or "Tue Nov 26".
String planDayLabel(LocalDate d, LocalDate today) {
  if (d == today) return 'today';
  if (d == today.plusDays(1)) return 'tomorrow';
  return '${_shortDays[d.dayOfWeek.value - 1]} ${_shortMonths[d.month - 1]} ${d.dayOfMonth}';
}

enum SlotClash { alongside, replace }

/// The picked slot already has [there]: add the new meal beside it, or put it in its place? Null = Cancel.
Future<SlotClash?> askSlotClash(BuildContext context, MealSlot slot, List<PlanEntry> there) {
  final TextTheme t = Theme.of(context).textTheme;
  return showDialog<SlotClash>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text('${slot.label} is planned', style: t.headlineSmall),
      content: Text(
        '${there.map((PlanEntry e) => e.title).join(', ')} ${there.length == 1 ? 'is' : 'are'} already there.',
        style: t.bodyMedium,
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.of(ctx).pop(SlotClash.replace), child: const Text('Replace')),
        TextButton(onPressed: () => Navigator.of(ctx).pop(SlotClash.alongside), child: const Text('Add alongside')),
      ],
    ),
  );
}

/// What [askSlotClash] says to take off the day before the new meal goes on: nothing, or what was in the slot. Null =
/// the person cancelled.
Future<List<PlanEntry>?> replacingFor(BuildContext context, MealSlot slot, List<PlanEntry> day) async {
  final List<PlanEntry> there = entriesBySlot(day)[slot] ?? const <PlanEntry>[];
  if (there.isEmpty) return const <PlanEntry>[];
  final SlotClash? clash = await askSlotClash(context, slot, there);
  return switch (clash) {
    null => null,
    SlotClash.alongside => const <PlanEntry>[],
    SlotClash.replace => there,
  };
}

/// Breakfast / Lunch / Dinner / Snack, one selected; a slot with something planned names it ("Dinner: Tacos").
class PlanSlotPicker extends StatelessWidget {
  const PlanSlotPicker({super.key, required this.selected, required this.onSelect, this.day = const <PlanEntry>[]});

  final MealSlot selected;
  final ValueChanged<MealSlot> onSelect;

  /// What the day already has.
  final List<PlanEntry> day;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle label = Theme.of(context).textTheme.labelLarge!;
    final Map<MealSlot, List<PlanEntry>> taken = entriesBySlot(day);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
      child: Wrap(
        spacing: Spacing.xs,
        children: <Widget>[
          for (final MealSlot slot in MealSlot.values)
            Semantics(
              container: true,
              label: 'Meal: ${slot.label}${slot == selected ? ', selected' : ''}'
                  '${taken[slot] == null ? '' : ', planned: ${taken[slot]!.map((PlanEntry e) => e.title).join(', ')}'}',
              button: true,
              selected: slot == selected,
              excludeSemantics: true,
              child: FilterChip(
                key: ValueKey<String>('slot-${slot.wire}'),
                selected: slot == selected,
                showCheckmark: false,
                onSelected: (_) => onSelect(slot),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    slotChipLabel(slot, taken[slot] ?? const <PlanEntry>[]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: label.copyWith(color: slot == selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant),
                  ),
                ),
                selectedColor: scheme.secondaryContainer,
                backgroundColor: Colors.transparent,
                side: slot == selected ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
              ),
            ),
        ],
      ),
    );
  }
}

/// A day's meals by slot ("Dinner  Tacos, Salad"), or "Nothing planned yet."
class DayMealsList extends StatelessWidget {
  const DayMealsList({super.key, required this.day});

  final List<PlanEntry> day;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    if (day.isEmpty) {
      return Text('Nothing planned yet.', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final MapEntry<MealSlot, List<PlanEntry>> m in entriesBySlot(day).entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 84,
                  child: Text(m.key.label, style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
                ),
                Expanded(
                  child: Text(
                    m.value.map((PlanEntry e) => e.title).join(', '),
                    style: text.bodyMedium!.copyWith(color: scheme.onSurface),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

LocalDate _firstOfMonth(LocalDate d) => LocalDate.of(d.year, d.month, 1);

LocalDate _addMonths(LocalDate firstOfMonth, int delta) {
  int y = firstOfMonth.year;
  int m = firstOfMonth.month + delta;
  while (m > 12) {
    m -= 12;
    y++;
  }
  while (m < 1) {
    m += 12;
    y--;
  }
  return LocalDate.of(y, m, 1);
}

LocalDate _lastOfMonth(LocalDate firstOfMonth) => _addMonths(firstOfMonth, 1).minusDays(1);

/// One month, Monday first. A day with meals carries the letters of its slots under the number (B L D S).
class PlanCalendar extends StatelessWidget {
  const PlanCalendar({
    super.key,
    required this.month,
    required this.selected,
    required this.today,
    required this.first,
    required this.last,
    required this.slotsByDay,
    required this.onSelect,
    required this.onMonth,
  });

  /// The first of the month shown.
  final LocalDate month;
  final LocalDate selected;
  final LocalDate today;
  final LocalDate first;
  final LocalDate last;

  /// Epoch day -> the slots planned that day.
  final Map<int, Set<MealSlot>> slotsByDay;
  final ValueChanged<LocalDate> onSelect;

  /// -1 = the month before, 1 = the month after.
  final ValueChanged<int> onMonth;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool canPrev = month.isAfter(_firstOfMonth(first));
    final bool canNext = month.isBefore(_firstOfMonth(last));
    final int lead = month.dayOfWeek.value - 1;
    final int days = _lastOfMonth(month).dayOfMonth;
    final int rows = ((lead + days) / 7).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              onPressed: canPrev ? () => onMonth(-1) : null,
              icon: const Icon(Icons.chevron_left_rounded, semanticLabel: 'Previous month'),
            ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text('${_months[month.month - 1]} ${month.year}',
                    textAlign: TextAlign.center, style: text.titleSmall!.copyWith(color: scheme.onSurface)),
              ),
            ),
            IconButton(
              onPressed: canNext ? () => onMonth(1) : null,
              icon: const Icon(Icons.chevron_right_rounded, semanticLabel: 'Next month'),
            ),
          ],
        ),
        ExcludeSemantics(
          child: Row(
            children: <Widget>[
              for (final String d in const <String>['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(
                  child: Text(d,
                      textAlign: TextAlign.center, style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
                ),
            ],
          ),
        ),
        for (int r = 0; r < rows; r++)
          Row(
            children: <Widget>[
              for (int c = 0; c < 7; c++)
                Expanded(
                  child: () {
                    final int n = r * 7 + c - lead + 1;
                    if (n < 1 || n > days) return const SizedBox(height: 48);
                    return _dayCell(context, LocalDate.of(month.year, month.month, n));
                  }(),
                ),
            ],
          ),
      ],
    );
  }

  Widget _dayCell(BuildContext context, LocalDate d) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool enabled = !d.isBefore(first) && !d.isAfter(last);
    final bool isSelected = d == selected;
    final bool isToday = d == today;
    final Set<MealSlot> slots = slotsByDay[d.toEpochDay()] ?? const <MealSlot>{};
    final List<MealSlot> planned = <MealSlot>[
      for (final MealSlot s in MealSlot.values)
        if (slots.contains(s)) s,
    ];
    final String letters = planned.map(slotLetter).join();
    final Color numberColor = isSelected
        ? scheme.onPrimary
        : !enabled
            ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
            : isToday
                ? scheme.primary
                : scheme.onSurface;
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      enabled: enabled,
      label: '${d.dayOfWeek.fullName} ${_months[d.month - 1]} ${d.dayOfMonth}${isToday ? ', today' : ''}'
          '${planned.isEmpty ? '' : ', planned: ${planned.map((MealSlot s) => s.label).join(', ')}'}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey<String>('day-${d.toEpochDay()}'),
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        onTap: enabled ? () => onSelect(d) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: isSelected
                    ? BoxDecoration(color: scheme.primary, shape: BoxShape.circle)
                    : isToday
                        ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: scheme.primary))
                        : null,
                child: Text('${d.dayOfMonth}', style: text.bodyMedium!.copyWith(color: numberColor)),
              ),
              Text(
                letters.isEmpty ? ' ' : letters,
                key: ValueKey<String>('day-slots-${d.toEpochDay()}'),
                style: text.labelSmall!.copyWith(color: scheme.primary, fontSize: 9, height: 1.2, letterSpacing: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What [AddToDaySheet] picked. [replacing] = what was in the slot and goes off the day ("Replace").
class AddToDayChoice {
  const AddToDayChoice(this.date, this.slot, {this.replacing = const <PlanEntry>[], this.alsoList = false});

  final LocalDate date;
  final MealSlot slot;
  final List<PlanEntry> replacing;
  final bool alsoList;
}

/// Long-press a recipe > Add to a day. [watch] = the plan repository's `observeRange(fromDay, toDay)`. [alsoList] =
/// where the "Also add to grocery list" box starts (null hides it).
Future<AddToDayChoice?> showAddToDaySheet(
  BuildContext context, {
  required String title,
  required MealSlot preferred,
  required LocalDate today,
  required Stream<List<PlanEntry>> Function(int fromDay, int toDay) watch,
  bool? alsoList,
}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<AddToDayChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    useRootNavigator: true,
    backgroundColor: scheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
    builder: (BuildContext ctx) =>
        AddToDaySheet(title: title, preferred: preferred, today: today, watch: watch, alsoList: alsoList),
  );
}

class AddToDaySheet extends StatefulWidget {
  const AddToDaySheet({
    super.key,
    required this.title,
    required this.preferred,
    required this.today,
    required this.watch,
    this.alsoList,
  });

  final String title;

  /// The recipe's own slot (its first course), used when that slot is free.
  final MealSlot preferred;
  final LocalDate today;
  final Stream<List<PlanEntry>> Function(int fromDay, int toDay) watch;
  final bool? alsoList;

  @override
  State<AddToDaySheet> createState() => _AddToDaySheetState();
}

class _AddToDaySheetState extends State<AddToDaySheet> {
  late LocalDate _selected = widget.today;
  late LocalDate _month = _firstOfMonth(widget.today);
  late MealSlot _slot = widget.preferred;
  bool _slotPicked = false;
  late bool _alsoList = widget.alsoList ?? false;
  List<PlanEntry> _entries = const <PlanEntry>[];
  bool _loaded = false;
  StreamSubscription<List<PlanEntry>>? _sub;

  // As the date picker this replaces: a week back, a year ahead.
  LocalDate get _first => widget.today.minusDays(7);
  LocalDate get _last => widget.today.plusDays(365);

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _watch() {
    _sub?.cancel();
    _loaded = false;
    _sub = widget.watch(_month.toEpochDay(), _lastOfMonth(_month).toEpochDay()).listen((List<PlanEntry> e) {
      if (!mounted) return;
      setState(() {
        _entries = e;
        _loaded = true;
        _autoSlot();
      });
    });
  }

  List<PlanEntry> get _day => <PlanEntry>[
        for (final PlanEntry e in _entries)
          if (e.epochDay == _selected.toEpochDay()) e,
      ];

  void _autoSlot() {
    if (!_slotPicked) _slot = nextEmptySlot(widget.preferred, _day);
  }

  void _pick(LocalDate d) => setState(() {
        _selected = d;
        _slotPicked = false;
        _autoSlot();
      });

  void _toMonth(int delta) {
    final LocalDate m = _addMonths(_month, delta);
    final int day = _selected.dayOfMonth.clamp(1, _lastOfMonth(m).dayOfMonth);
    LocalDate d = LocalDate.of(m.year, m.month, day);
    if (d.isBefore(_first)) d = _first;
    if (d.isAfter(_last)) d = _last;
    setState(() {
      _month = m;
      _selected = d;
      _slotPicked = false;
      _entries = const <PlanEntry>[];
    });
    _watch();
  }

  Future<void> _add() async {
    final List<PlanEntry>? replacing = await replacingFor(context, _slot, _day);
    if (replacing == null || !mounted) return;
    Navigator.of(context).pop(AddToDayChoice(_selected, _slot, replacing: replacing, alsoList: _alsoList));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<PlanEntry> day = _day;
    final String dayName = planDayLabel(_selected, widget.today);
    final Map<int, Set<MealSlot>> slotsByDay = <int, Set<MealSlot>>{};
    for (final PlanEntry e in _entries) {
      (slotsByDay[e.epochDay] ??= <MealSlot>{}).add(slotOfEntry(e));
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          Spacing.lg, 0, Spacing.lg, Spacing.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text('Add ${widget.title} to', style: text.titleMedium!.copyWith(color: scheme.onSurface), maxLines: 2),
          ),
          const SizedBox(height: Spacing.xs),
          PlanCalendar(
            month: _month,
            selected: _selected,
            today: widget.today,
            first: _first,
            last: _last,
            slotsByDay: slotsByDay,
            onSelect: _pick,
            onMonth: _toMonth,
          ),
          const SizedBox(height: Spacing.sm),
          Text('Planned for $dayName', style: text.labelLarge!.copyWith(color: scheme.onSurface)),
          const SizedBox(height: Spacing.xs),
          // Nothing until the plan is read, so an empty day never says "Nothing planned" while it is still loading.
          KeyedSubtree(
            key: const ValueKey<String>('day-meals'),
            child: _loaded ? DayMealsList(day: day) : const SizedBox(height: 20),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Text('Which meal?', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
          ),
          PlanSlotPicker(
            selected: _slot,
            day: day,
            onSelect: (MealSlot s) => setState(() {
              _slot = s;
              _slotPicked = true;
            }),
          ),
          if (widget.alsoList != null)
            Semantics(
              checked: _alsoList,
              child: InkWell(
                key: const ValueKey<String>('also-list'),
                onTap: () => setState(() => _alsoList = !_alsoList),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: <Widget>[
                      CoquinaCheckbox(checked: _alsoList),
                      Expanded(
                        child: Text('Also add to grocery list', style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: Spacing.sm),
          PrimaryPillButton('Add to $dayName', onPressed: () => unawaited(_add()), enabled: _loaded),
        ],
      ),
    );
  }
}
