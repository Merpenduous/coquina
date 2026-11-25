// Port of ui/mealtrain/MealTrainCommon.kt: the headline, the week calendar, loading, and the "On this phone" group.
//
// Fable-pass fix (Todd: "fix all leftovers"; Kotlin drew off days in onSurfaceVariant at 60% alpha): an off day's
// number is full-strength onSurfaceVariant on a grey fill (surfaceContainerHigh, no outline), so it reads at AA
// contrast and still looks unlike an open day (outlined in tomato) or a passed one (outlined grey, "Passed").
import 'package:flutter/material.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/model/models.dart';
import '../../data/meal_train_repository.dart';

/// Today on the container clock (fixed in tests).
LocalDate todayFrom(int clockMillis) => LocalDate.fromDateTime(DateTime.fromMillisecondsSinceEpoch(clockMillis));

/// Red Anton "MEAL TRAIN" kicker over a big title.
class MealTrainHeadline extends StatelessWidget {
  const MealTrainHeadline({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final double kicker = scaledSize(15);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'MEAL TRAIN',
          style: TextStyle(
            fontFamily: antonFamily,
            fontSize: kicker,
            letterSpacing: scaledSize(1.5),
            color: CoquinaColors.of(context).brand,
            height: 1.2,
          ),
        ),
        const SizedBox(height: Spacing.xxs),
        Semantics(
          header: true,
          child: Text(title.toUpperCase(), style: text.headlineMedium!.copyWith(color: scheme.onSurface)),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: Spacing.xxs),
          Text(subtitle!, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

String rangeText(LocalDate start, LocalDate end) => '${MealTrainLogic.longDay(start)} to ${MealTrainLogic.longDay(end)}';

/// What one calendar cell shows.
sealed class DayCell {
  const DayCell();
}

/// In range but no meal needed (or, in the create form, not picked).
final class DayCellOff extends DayCell {
  const DayCellOff();
}

final class DayCellOpen extends DayCell {
  const DayCellOpen();
}

final class DayCellClaimed extends DayCell {
  const DayCellClaimed(this.who, {required this.takeout, required this.mine});

  final String who;
  final bool takeout;
  final bool mine;
}

/// Create form: picked.
final class DayCellPicked extends DayCell {
  const DayCellPicked();
}

/// Needed but open and already in the past: nobody can sign up for it any more.
final class DayCellPassed extends DayCell {
  const DayCellPassed();
}

/// Each in-range day of the meal-train calendar (tests measure it against its grid column).
const String calendarCellTag = 'meal-train-calendar-cell';

/// Month-agnostic week grid (Mon..Sun) over [start]..[end]. Days outside the range are blank. [cell] decides what each
/// day shows; [onTap] null = not tappable.
class MealCalendar extends StatelessWidget {
  const MealCalendar({super.key, required this.start, required this.end, required this.cell, this.onTap});

  final LocalDate start;
  final LocalDate end;
  final DayCell Function(LocalDate day) cell;
  final ValueChanged<LocalDate>? onTap;

  @override
  Widget build(BuildContext context) {
    if (end.isBefore(start)) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final LocalDate first = start.minusDays(start.dayOfWeek.value - 1);
    final LocalDate last = end.plusDays(7 - end.dayOfWeek.value);
    final List<Widget> rows = <Widget>[
      Row(
        children: <Widget>[
          for (final DayOfWeek d in DayOfWeek.values) ...<Widget>[
            if (d != DayOfWeek.monday) const SizedBox(width: 4),
            Expanded(
              child: Text(
                d.wire.substring(0, 1),
                style: categoryLabel.copyWith(color: scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      ),
    ];
    for (LocalDate week = first; !week.isAfter(last); week = week.plusDays(7)) {
      rows.add(Row(
        children: <Widget>[
          for (int i = 0; i < 7; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: AspectRatio(
                aspectRatio: 0.82,
                child: () {
                  final LocalDate day = week.plusDays(i);
                  final bool inRange = !day.isBefore(start) && !day.isAfter(end);
                  return inRange ? _CalendarCell(day: day, state: cell(day), onTap: onTap) : const SizedBox.shrink();
                }(),
              ),
            ),
          ],
        ],
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < rows.length; i++) ...<Widget>[if (i > 0) const SizedBox(height: 4), rows[i]],
      ],
    );
  }
}

/// The colours one cell uses: (fill, text, outline). Public for the contrast test.
(Color, Color, Color) dayCellColors(ColorScheme scheme, DayCell state) => switch (state) {
      // Fable-pass fix: was (transparent, onSurfaceVariant @ 60%, outlineVariant).
      DayCellOff() => (scheme.surfaceContainerHigh, scheme.onSurfaceVariant, scheme.surfaceContainerHigh),
      DayCellOpen() => (scheme.surface, scheme.primary, scheme.primary),
      DayCellPicked() => (scheme.primary, scheme.onPrimary, scheme.primary),
      DayCellPassed() => (Colors.transparent, scheme.onSurfaceVariant, scheme.outlineVariant),
      DayCellClaimed(:final bool mine) => mine
          ? (scheme.primary, scheme.onPrimary, scheme.primary)
          : (scheme.primaryContainer, scheme.onPrimaryContainer, scheme.primaryContainer),
    };

class _CalendarCell extends StatelessWidget {
  const _CalendarCell({required this.day, required this.state, required this.onTap});

  final LocalDate day;
  final DayCell state;
  final ValueChanged<LocalDate>? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg, Color border) = dayCellColors(scheme, state);
    final String label = switch (state) {
      DayCellOff() => '',
      DayCellOpen() => 'Open',
      DayCellPicked() => 'Meal',
      DayCellPassed() => 'Passed',
      DayCellClaimed(:final String who, :final bool takeout) => takeout ? 'Takeout' : who,
    };
    final String description = MealTrainLogic.longDay(day) +
        switch (state) {
          DayCellOff() => ', no meal needed',
          DayCellOpen() => ', open',
          DayCellPicked() => ', meal needed',
          DayCellPassed() => ', passed',
          DayCellClaimed(:final String who, :final bool takeout, :final bool mine) =>
            ', ${mine ? 'you' : who}${takeout ? ', takeout' : ''}',
        };
    final bool tappable = onTap != null && state is! DayCellPassed;
    const BorderRadius shape = BorderRadius.all(Radius.circular(10));
    final double labelSize = scaledSize(9.5);
    // 0.2.8 review: the cell fills the grid's square, so the label has the full column width.
    return Semantics(
      key: const ValueKey<String>(calendarCellTag),
      container: true,
      label: description,
      button: tappable,
      selected: tappable ? state is! DayCellOff : null,
      onTap: tappable ? () => onTap!(day) : null,
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(borderRadius: shape, side: BorderSide(color: border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tappable ? () => onTap!(day) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              children: <Widget>[
                Text(
                  '${day.dayOfMonth}',
                  style: Theme.of(context).textTheme.labelLarge!.copyWith(color: fg, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall!.copyWith(
                        color: fg,
                        fontSize: labelSize,
                        height: scaledSize(12) / labelSize,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------- loading

/// A train row read from the database: [TrainLoadLoading] until the first answer, so screens never flash "removed".
sealed class TrainLoad {
  const TrainLoad();

  static TrainLoad of(MealTrain? train) => train == null ? const TrainLoadMissing() : TrainLoadReady(train);
}

final class TrainLoadLoading extends TrainLoad {
  const TrainLoadLoading();
}

final class TrainLoadMissing extends TrainLoad {
  const TrainLoadMissing();
}

final class TrainLoadReady extends TrainLoad {
  const TrainLoadReady(this.train);

  final MealTrain train;
}

const String trainLoading = 'Loading the meal train…';

class TrainNotReady extends StatelessWidget {
  const TrainNotReady({super.key, required this.loading, this.padded = true});

  final bool loading;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Widget child = loading
        ? Row(
            children: <Widget>[
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Text(
                  trainLoading,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          )
        : const NoteCard(
            icon: Icons.info_rounded,
            bold: 'Nothing here yet.',
            text: "This meal train was removed or hasn't synced to this phone.",
          );
    return padded ? Padding(padding: const EdgeInsets.all(Spacing.lg), child: child) : child;
  }
}

// ------------------------------------------------------------------------------------------- groups

/// Trains that belong to no group the user is in (signed out, no groups yet, or the old local stub groups) live under
/// one "On this phone" pseudo-group. Its id has the local prefix, so the repository never syncs it.
const String phoneGroupId = '${MealTrainRepository.localGroupPrefix}phone';
const String phoneGroupName = 'On this phone';

@immutable
final class TrainGroup {
  const TrainGroup(this.id, this.name);

  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is TrainGroup && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// The groups a train can be listed under / started in: the user's real groups, plus "On this phone" when there are
/// none or when [trains] holds trains outside them. The list and create screens both use this, so a train started
/// "on this phone" is always listed.
List<TrainGroup> trainGroups(List<Box> groups, List<MealTrain> trains) {
  final List<TrainGroup> real = <TrainGroup>[
    for (final Box b in groups)
      if (b.isGroup) TrainGroup(b.id, b.name),
  ];
  final Set<String> ids = <String>{for (final TrainGroup g in real) g.id};
  final bool orphans = trains.any((MealTrain t) => !ids.contains(t.groupId));
  return real.isEmpty || orphans ? <TrainGroup>[...real, const TrainGroup(phoneGroupId, phoneGroupName)] : real;
}

/// The trains to list under [group]: its own, or for "On this phone" every train outside the user's real groups.
List<MealTrain> trainsFor(TrainGroup? group, List<Box> groups, List<MealTrain> trains) {
  if (group == null) return const <MealTrain>[];
  if (group.id != phoneGroupId) return <MealTrain>[for (final MealTrain t in trains) if (t.groupId == group.id) t];
  final Set<String> ids = <String>{
    for (final Box b in groups)
      if (b.isGroup) b.id,
  };
  return <MealTrain>[for (final MealTrain t in trains) if (!ids.contains(t.groupId)) t];
}

/// Kotlin `firstName`: the first word of a name, or "Someone".
String firstName(String name) {
  final String t = name.trim();
  final int space = t.indexOf(' ');
  final String first = space < 0 ? t : t.substring(0, space);
  return first.isEmpty ? 'Someone' : first;
}
