// Port of ui/mealtrain/MealTrainReminders.kt: the day-before (6 pm) and morning-of (8 am) reminders for the
// volunteer's own claims. One reminder per slot + kind, so re-claiming replaces and giving a day back cancels. The
// text never includes the address.
//
// [InProcessMealTrainReminders] keeps the list in memory (tests, and any phone without the native half). Phase 6: on
// Android main.dart installs ChannelMealTrainReminders (features/common/notifications.dart), which enqueues the same
// notes with WorkManager and posts them as Kotlin did (closes 5e deviation 2).
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';

/// One reminder as it would be posted.
final class MealTrainReminderNote {
  const MealTrainReminderNote(this.id, this.atMillis, this.title, this.text);

  /// Kotlin's unique work name: `mealtrain-<slotId>-<KIND>`.
  final String id;
  final int atMillis;
  final String title;
  final String text;

  @override
  String toString() => 'MealTrainReminderNote($id, $atMillis, $title, $text)';
}

abstract class MealTrainReminders {
  /// Kotlin `MealTrainReminders.schedule`: returns how many reminders were scheduled (past ones are skipped).
  int schedule(MealTrain train, MealTrainSlot slot, {ZoneId? zone, int? nowMillis});

  /// Kotlin `MealTrainReminders.cancel(slotId)`.
  void cancel(String slotId);

  /// The work name of one reminder (Kotlin `workName`).
  static String workName(String slotId, MealReminderKind kind) => 'mealtrain-$slotId-${kind.wire}';

  /// The titles and text Kotlin's worker posts (never the address).
  static List<MealTrainReminderNote> notesFor(MealTrain train, MealTrainSlot slot, ZoneId zone, int nowMillis) {
    final Claim? claim = slot.claim;
    if (claim == null) return const <MealTrainReminderNote>[];
    final String? window = train.dropoffWindow;
    final String text = claim.dishTitle + (window != null && window.trim().isNotEmpty ? ' · drop-off $window' : '');
    return <MealTrainReminderNote>[
      for (final MealReminder r in MealTrainLogic.upcomingReminders(slot, zone, nowMillis))
        MealTrainReminderNote(
          workName(slot.id, r.kind),
          r.epochMillis,
          switch (r.kind) {
            MealReminderKind.dayBefore => 'Tomorrow: meal for ${train.recipientName}',
            MealReminderKind.morningOf => 'Today: meal for ${train.recipientName}',
          },
          text,
        ),
    ];
  }
}

/// Keeps the reminders in memory (see the header): REPLACE on schedule, cancel by slot.
class InProcessMealTrainReminders implements MealTrainReminders {
  final Map<String, MealTrainReminderNote> scheduled = <String, MealTrainReminderNote>{};

  @override
  int schedule(MealTrain train, MealTrainSlot slot, {ZoneId? zone, int? nowMillis}) {
    final List<MealTrainReminderNote> notes = MealTrainReminders.notesFor(
        train, slot, zone ?? ZoneId.systemDefault(), nowMillis ?? DateTime.now().millisecondsSinceEpoch);
    for (final MealTrainReminderNote n in notes) {
      scheduled[n.id] = n;
    }
    return notes.length;
  }

  @override
  void cancel(String slotId) {
    for (final MealReminderKind k in MealReminderKind.values) {
      scheduled.remove(MealTrainReminders.workName(slotId, k));
    }
  }
}
