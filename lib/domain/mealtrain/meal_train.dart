// Port of domain/mealtrain/MealTrain.kt.
//
// Meal Train coordinator: neighbours sign up to bring a household meals on chosen days.
//
// Model: every day that needs a meal has a [MealTrainSlot] (created with the train, unclaimed). A slot is claimed when
// it carries a [Claim]. Private details (address, drop-off window, phone-like notes) live on [MealTrain] here but are
// synced to a separate private/details document and are only shown to the organiser and to members who claimed a day
// ([MealTrainLogic.canSeePrivateDetails] mirrors the Firestore rule).
//
// Names (see PORTING.md): Kotlin's `mealtrain.MealSlot` data class is [MealTrainSlot] here (the model package already
// has the `MealSlot` enum), but its toString() still prints Kotlin's `MealSlot(...)`. Nested Kotlin types are Outer +
// Inner: `ClaimResult.Claimed` is [ClaimResultClaimed], `MealReminder.Kind` is [MealReminderKind]. Companion and
// object constants are lowerCamel: `MealTrain.ALL_DAYS` is [MealTrain.allDays], `MealTrainLogic.TAKEOUT_LABEL` is
// [MealTrainLogic.takeoutLabel], `DAY_BEFORE_TIME` / `MORNING_OF_TIME` are [MealTrainLogic.dayBeforeTime] /
// [MealTrainLogic.morningOfTime]. Kotlin default arguments are named Dart parameters.
//
// java.time: dates use the compat [LocalDate] / [DayOfWeek] (DateTime.utc, so DST never moves a day); reminders use
// the compat [LocalTime], [LocalDateTime], [ZoneId] and [ZonedDateTime]. There is no IANA time-zone database:
// [ZoneId.systemDefault] reads the device's zone through Dart's local DateTime (the only zone the Kotlin app ever
// passes), [ZoneId.utc] and [ZoneId.ofOffsetSeconds] are fixed, and [ZoneId.posix] builds a zone from a POSIX TZ rule
// such as 'EST5EDT,M3.2.0,M11.1.0' (what the tests use for America/New_York).
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';

/// What a volunteer brings: a home-cooked meal, or takeout / a gift card (only when the train allows it).
enum ClaimKind {
  meal('MEAL'),
  takeout('TAKEOUT');

  const ClaimKind(this.wire);

  /// The Kotlin enum name.
  final String wire;

  static ClaimKind? fromWire(String? wire) {
    for (final ClaimKind k in values) {
      if (k.wire == wire) return k;
    }
    return null;
  }

  @override
  String toString() => wire;
}

@immutable
final class Claim {
  const Claim(this.volunteerUid, this.volunteerName, this.dishTitle, {this.kind = ClaimKind.meal, this.recipeId, this.note});

  final String volunteerUid;
  final String volunteerName;

  /// "Beef lasagna", or for takeout "Gift card" / "Pizza from Tony's".
  final String dishTitle;
  final ClaimKind kind;

  /// Coquina recipe the dish came from, if picked from the library.
  final String? recipeId;
  final String? note;

  Claim copyWith({
    String? volunteerUid,
    String? volunteerName,
    String? dishTitle,
    ClaimKind? kind,
    Object? recipeId = unset,
    Object? note = unset,
  }) =>
      Claim(
        volunteerUid ?? this.volunteerUid,
        volunteerName ?? this.volunteerName,
        dishTitle ?? this.dishTitle,
        kind: kind ?? this.kind,
        recipeId: copyArg<String?>(recipeId, this.recipeId),
        note: copyArg<String?>(note, this.note),
      );

  @override
  bool operator ==(Object other) =>
      other is Claim &&
      other.volunteerUid == volunteerUid &&
      other.volunteerName == volunteerName &&
      other.dishTitle == dishTitle &&
      other.kind == kind &&
      other.recipeId == recipeId &&
      other.note == note;

  @override
  int get hashCode => Object.hash(volunteerUid, volunteerName, dishTitle, kind, recipeId, note);

  @override
  String toString() => 'Claim(volunteerUid=$volunteerUid, volunteerName=$volunteerName, dishTitle=$dishTitle, '
      'kind=$kind, recipeId=${kotlinToString(recipeId)}, note=${kotlinToString(note)})';
}

/// Kotlin `mealtrain.MealSlot`: one day of a train, open until it carries a [claim].
@immutable
final class MealTrainSlot {
  const MealTrainSlot(this.id, this.trainId, this.day, {this.claim, this.updatedAt = 0});

  final String id;
  final String trainId;
  final LocalDate day;
  final Claim? claim;
  final int updatedAt;

  bool get isOpen => claim == null;

  MealTrainSlot copyWith({String? id, String? trainId, LocalDate? day, Object? claim = unset, int? updatedAt}) =>
      MealTrainSlot(
        id ?? this.id,
        trainId ?? this.trainId,
        day ?? this.day,
        claim: copyArg<Claim?>(claim, this.claim),
        updatedAt: updatedAt ?? this.updatedAt,
      );

  @override
  bool operator ==(Object other) =>
      other is MealTrainSlot &&
      other.id == id &&
      other.trainId == trainId &&
      other.day == day &&
      other.claim == claim &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(id, trainId, day, claim, updatedAt);

  /// Kotlin's text, so the class name is `MealSlot`.
  @override
  String toString() =>
      'MealSlot(id=$id, trainId=$trainId, day=$day, claim=${kotlinToString(claim)}, updatedAt=$updatedAt)';
}

@immutable
final class MealTrain {
  const MealTrain(
    this.id,
    this.groupId,
    this.organizerUid,
    this.recipientName,
    this.start,
    this.end, {
    this.daysNeededMask = allDays,
    this.takeoutOk = false,
    this.householdSize,
    this.allergies,
    this.address,
    this.dropoffWindow,
    this.dropoffNotes,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  /// Kotlin `MealTrain.ALL_DAYS` (0b1111111).
  static const int allDays = 0x7F;

  final String id;
  final String groupId;
  final String organizerUid;
  final String recipientName;
  final LocalDate start;
  final LocalDate end;

  /// Weekdays that need meals (fallback when no slots are known yet). Bit 0 = Monday ... bit 6 = Sunday.
  final int daysNeededMask;

  /// Volunteers may bring takeout or a gift card instead of cooking.
  final bool takeoutOk;
  final int? householdSize;

  /// Allergies and dislikes. Shared with the group (people need it to cook).
  final String? allergies;

  // ---- private (organiser + claimers only) ----
  final String? address;
  final String? dropoffWindow;
  final String? dropoffNotes;
  final int createdAt;
  final int updatedAt;

  MealTrain copyWith({
    String? id,
    String? groupId,
    String? organizerUid,
    String? recipientName,
    LocalDate? start,
    LocalDate? end,
    int? daysNeededMask,
    bool? takeoutOk,
    Object? householdSize = unset,
    Object? allergies = unset,
    Object? address = unset,
    Object? dropoffWindow = unset,
    Object? dropoffNotes = unset,
    int? createdAt,
    int? updatedAt,
  }) =>
      MealTrain(
        id ?? this.id,
        groupId ?? this.groupId,
        organizerUid ?? this.organizerUid,
        recipientName ?? this.recipientName,
        start ?? this.start,
        end ?? this.end,
        daysNeededMask: daysNeededMask ?? this.daysNeededMask,
        takeoutOk: takeoutOk ?? this.takeoutOk,
        householdSize: copyArg<int?>(householdSize, this.householdSize),
        allergies: copyArg<String?>(allergies, this.allergies),
        address: copyArg<String?>(address, this.address),
        dropoffWindow: copyArg<String?>(dropoffWindow, this.dropoffWindow),
        dropoffNotes: copyArg<String?>(dropoffNotes, this.dropoffNotes),
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  @override
  bool operator ==(Object other) =>
      other is MealTrain &&
      other.id == id &&
      other.groupId == groupId &&
      other.organizerUid == organizerUid &&
      other.recipientName == recipientName &&
      other.start == start &&
      other.end == end &&
      other.daysNeededMask == daysNeededMask &&
      other.takeoutOk == takeoutOk &&
      other.householdSize == householdSize &&
      other.allergies == allergies &&
      other.address == address &&
      other.dropoffWindow == dropoffWindow &&
      other.dropoffNotes == dropoffNotes &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(id, groupId, organizerUid, recipientName, start, end, daysNeededMask, takeoutOk,
      householdSize, allergies, address, dropoffWindow, dropoffNotes, createdAt, updatedAt);

  @override
  String toString() => 'MealTrain(id=$id, groupId=$groupId, organizerUid=$organizerUid, recipientName=$recipientName, '
      'start=$start, end=$end, daysNeededMask=$daysNeededMask, takeoutOk=$takeoutOk, '
      'householdSize=${kotlinToString(householdSize)}, allergies=${kotlinToString(allergies)}, '
      'address=${kotlinToString(address)}, dropoffWindow=${kotlinToString(dropoffWindow)}, '
      'dropoffNotes=${kotlinToString(dropoffNotes)}, createdAt=$createdAt, updatedAt=$updatedAt)';
}

/// Kotlin `sealed interface ClaimResult`.
sealed class ClaimResult {
  const ClaimResult();
}

/// Kotlin `ClaimResult.Claimed`.
@immutable
final class ClaimResultClaimed extends ClaimResult {
  const ClaimResultClaimed(this.slot);

  final MealTrainSlot slot;

  ClaimResultClaimed copyWith({MealTrainSlot? slot}) => ClaimResultClaimed(slot ?? this.slot);

  @override
  bool operator ==(Object other) => other is ClaimResultClaimed && other.slot == slot;

  @override
  int get hashCode => slot.hashCode;

  @override
  String toString() => 'Claimed(slot=$slot)';
}

/// Kotlin `ClaimResult.OutsideRange` (a data object: every instance is equal).
@immutable
final class ClaimResultOutsideRange extends ClaimResult {
  const ClaimResultOutsideRange();

  @override
  bool operator ==(Object other) => other is ClaimResultOutsideRange;

  @override
  int get hashCode => 0x4F52;

  @override
  String toString() => 'OutsideRange';
}

/// Kotlin `ClaimResult.NotNeeded`.
@immutable
final class ClaimResultNotNeeded extends ClaimResult {
  const ClaimResultNotNeeded();

  @override
  bool operator ==(Object other) => other is ClaimResultNotNeeded;

  @override
  int get hashCode => 0x4E4E;

  @override
  String toString() => 'NotNeeded';
}

/// Kotlin `ClaimResult.PastDay`: the day is before today, and nobody can bring a meal to the past.
@immutable
final class ClaimResultPastDay extends ClaimResult {
  const ClaimResultPastDay();

  @override
  bool operator ==(Object other) => other is ClaimResultPastDay;

  @override
  int get hashCode => 0x5044;

  @override
  String toString() => 'PastDay';
}

/// Kotlin `ClaimResult.AlreadyClaimed`.
@immutable
final class ClaimResultAlreadyClaimed extends ClaimResult {
  const ClaimResultAlreadyClaimed(this.by);

  final String by;

  ClaimResultAlreadyClaimed copyWith({String? by}) => ClaimResultAlreadyClaimed(by ?? this.by);

  @override
  bool operator ==(Object other) => other is ClaimResultAlreadyClaimed && other.by == by;

  @override
  int get hashCode => by.hashCode;

  @override
  String toString() => 'AlreadyClaimed(by=$by)';
}

/// Kotlin `ClaimResult.TakeoutNotAllowed`.
@immutable
final class ClaimResultTakeoutNotAllowed extends ClaimResult {
  const ClaimResultTakeoutNotAllowed();

  @override
  bool operator ==(Object other) => other is ClaimResultTakeoutNotAllowed;

  @override
  int get hashCode => 0x544E;

  @override
  String toString() => 'TakeoutNotAllowed';
}

/// Kotlin `ClaimResult.MissingDish`.
@immutable
final class ClaimResultMissingDish extends ClaimResult {
  const ClaimResultMissingDish();

  @override
  bool operator ==(Object other) => other is ClaimResultMissingDish;

  @override
  int get hashCode => 0x4D44;

  @override
  String toString() => 'MissingDish';
}

/// Kotlin `ClaimResult.NoSlot`: the day has no slot yet. Only the organiser creates slots (the Firestore rules let
/// members fill a slot, never create one), so a member cannot claim a day the organiser hasn't opened.
@immutable
final class ClaimResultNoSlot extends ClaimResult {
  const ClaimResultNoSlot();

  @override
  bool operator ==(Object other) => other is ClaimResultNoSlot;

  @override
  int get hashCode => 0x4E53;

  @override
  String toString() => 'NoSlot';
}

/// "Lasagna already on Tue": the clashing day and the dish title as the other volunteer wrote it.
@immutable
final class DuplicateWarning {
  const DuplicateWarning(this.day, this.title);

  final LocalDate day;
  final String title;

  String get message => '$title already on ${MealTrainLogic.shortDay(day)}';

  DuplicateWarning copyWith({LocalDate? day, String? title}) => DuplicateWarning(day ?? this.day, title ?? this.title);

  @override
  bool operator ==(Object other) => other is DuplicateWarning && other.day == day && other.title == title;

  @override
  int get hashCode => Object.hash(day, title);

  @override
  String toString() => 'DuplicateWarning(day=$day, title=$title)';
}

/// Kotlin `MealReminder.Kind`.
enum MealReminderKind {
  dayBefore('DAY_BEFORE'),
  morningOf('MORNING_OF');

  const MealReminderKind(this.wire);

  /// The Kotlin enum name (the app's WorkManager names use it: `mealtrain-<slotId>-<wire>`).
  final String wire;

  static MealReminderKind? fromWire(String? wire) {
    for (final MealReminderKind k in values) {
      if (k.wire == wire) return k;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// A reminder notification for a volunteer's claim.
@immutable
final class MealReminder {
  const MealReminder(this.kind, this.at);

  final MealReminderKind kind;
  final ZonedDateTime at;

  /// Kotlin `at.toInstant().toEpochMilli()`.
  int get epochMillis => at.toEpochMilli();

  MealReminder copyWith({MealReminderKind? kind, ZonedDateTime? at}) => MealReminder(kind ?? this.kind, at ?? this.at);

  @override
  bool operator ==(Object other) => other is MealReminder && other.kind == kind && other.at == at;

  @override
  int get hashCode => Object.hash(kind, at);

  @override
  String toString() => 'MealReminder(kind=$kind, at=$at)';
}

abstract final class MealTrainLogic {
  /// Kotlin `DAY_BEFORE_TIME`: 6 pm the evening before.
  static final LocalTime dayBeforeTime = LocalTime.of(18, 0);

  /// Kotlin `MORNING_OF_TIME`: 8 am on the day.
  static final LocalTime morningOfTime = LocalTime.of(8, 0);

  static int maskBit(DayOfWeek day) => 1 << (day.value - 1);

  /// Weekday mask covering [days] (what the train row stores alongside the explicit slots).
  static int maskOf(Iterable<LocalDate> days) => days.fold(0, (int acc, LocalDate d) => acc | maskBit(d.dayOfWeek));

  static bool inRange(MealTrain train, LocalDate day) => !day.isBefore(train.start) && !day.isAfter(train.end);

  static List<LocalDate> datesInRange(MealTrain train) {
    if (train.end.isBefore(train.start)) return const <LocalDate>[];
    final List<LocalDate> out = <LocalDate>[];
    LocalDate d = train.start;
    while (!d.isAfter(train.end)) {
      out.add(d);
      d = d.plusDays(1);
    }
    return List<LocalDate>.unmodifiable(out);
  }

  /// Days that need a meal: the slot days inside the range; if no slots are known yet (a train synced before its
  /// slots), every day in range on a weekday from [MealTrain.daysNeededMask].
  static List<LocalDate> neededDays(MealTrain train, List<MealTrainSlot> slots) {
    final List<MealTrainSlot> own = slots.where((MealTrainSlot s) => s.trainId == train.id).toList();
    if (own.isNotEmpty) {
      // map, filter, distinct (first occurrence, a LinkedHashSet), sorted.
      final Set<LocalDate> days = <LocalDate>{
        for (final MealTrainSlot s in own)
          if (inRange(train, s.day)) s.day,
      };
      return List<LocalDate>.unmodifiable(sortedWith<LocalDate>(days, (LocalDate a, LocalDate b) => a.compareTo(b)));
    }
    return List<LocalDate>.unmodifiable(
        datesInRange(train).where((LocalDate d) => (train.daysNeededMask & maskBit(d.dayOfWeek)) != 0));
  }

  /// Needed days nobody has claimed, in date order.
  static List<LocalDate> openDays(MealTrain train, List<MealTrainSlot> slots) {
    final Set<LocalDate> claimed = <LocalDate>{
      for (final MealTrainSlot s in slots)
        if (s.trainId == train.id && s.claim != null) s.day,
    };
    return List<LocalDate>.unmodifiable(neededDays(train, slots).where((LocalDate d) => !claimed.contains(d)));
  }

  /// Open days from [today] on (what "Nudge the group" lists).
  static List<LocalDate> upcomingOpenDays(MealTrain train, List<MealTrainSlot> slots, LocalDate today) =>
      List<LocalDate>.unmodifiable(openDays(train, slots).where((LocalDate d) => !d.isBefore(today)));

  /// Claim [day] for [volunteer]. Fails when the day is outside the train's range, not a day that needs a meal, has
  /// no slot yet ([ClaimResultNoSlot]: only the organiser creates slots), already claimed, takeout isn't allowed, or
  /// the dish is blank. On success returns the existing slot for that day with the claim on it. With [today] given, a
  /// day before it is [ClaimResultPastDay] (checked after the range).
  static ClaimResult claim(
    MealTrain train,
    List<MealTrainSlot> slots,
    LocalDate day,
    Claim volunteer, {
    int now = 0,
    LocalDate? today,
  }) {
    if (!inRange(train, day)) return const ClaimResultOutsideRange();
    if (today != null && day.isBefore(today)) return const ClaimResultPastDay();
    if (!neededDays(train, slots).contains(day)) return const ClaimResultNotNeeded();
    final MealTrainSlot? existing = slots.firstWhereOrNull((MealTrainSlot s) => s.trainId == train.id && s.day == day);
    if (existing == null) return const ClaimResultNoSlot();
    final Claim? taken = existing.claim;
    if (taken != null) return ClaimResultAlreadyClaimed(taken.volunteerName);
    if (volunteer.kind == ClaimKind.takeout && !train.takeoutOk) return const ClaimResultTakeoutNotAllowed();
    final String dish = volunteer.dishTitle.kotlinTrim();
    final String finalDish;
    if (dish.isNotEmpty) {
      finalDish = dish;
    } else if (volunteer.kind == ClaimKind.takeout) {
      finalDish = takeoutLabel;
    } else {
      return const ClaimResultMissingDish();
    }
    final String name = volunteer.volunteerName.kotlinTrim();
    final Claim claim = volunteer.copyWith(dishTitle: finalDish, volunteerName: name.isEmpty ? 'A neighbour' : name);
    return ClaimResultClaimed(existing.copyWith(claim: claim, updatedAt: now));
  }

  /// Release a claim (the volunteer can't make it after all). Only the volunteer or the organiser may do it.
  static bool canUnclaim(MealTrain train, MealTrainSlot slot, String uid) {
    final Claim? c = slot.claim;
    return c != null && (c.volunteerUid == uid || train.organizerUid == uid);
  }

  /// Kotlin `TAKEOUT_LABEL`.
  static const String takeoutLabel = 'Takeout or gift card';

  static const Set<String> _filler = <String>{
    'homemade', 'home', 'made', 'easy', 'simple', 'classic', 'best', 'my', 'mom', "mom's", 'moms', 'grandma',
    "grandma's", 'famous', 'quick', 'healthy', 'with', 'and', 'style', 'dinner', 'meal', 'the', 'a', 'an',
  };

  /// Java `\s+` (ASCII whitespace only).
  static final RegExp _spaces = RegExp('${JavaRegex.whitespace}+');

  /// Dish key: grocery-style normalisation ("Beef Lasagnas" -> "beef lasagna") minus recipe-name filler words.
  /// The set keeps first-occurrence order (Kotlin `toSet()` is a LinkedHashSet).
  static Set<String> dishKey(String title) {
    final List<String> words = title
        .kotlinLowercase()
        .replaceAll("'s", '')
        .kotlinSplit(_spaces)
        .where((String w) => w.kotlinIsNotBlank && !_filler.contains(w))
        .toList();
    if (words.isEmpty) return const <String>{};
    return Set<String>.unmodifiable(<String>{
      for (final String w in GroceryMerger.keyOf(words.join(' ')).kotlinSplit(' '))
        if (w.kotlinIsNotBlank && !_filler.contains(w)) w,
    });
  }

  /// Claimed home-cooked dishes that look like [dishTitle]: the same dish key, or one key wholly inside the other
  /// ("Beef lasagna" vs "lasagna"). Takeout claims never clash. [ignoreDay] skips the slot being edited.
  static List<DuplicateWarning> duplicateWarnings(List<MealTrainSlot> slots, String dishTitle, {LocalDate? ignoreDay}) {
    final Set<String> key = dishKey(dishTitle);
    if (key.isEmpty) return const <DuplicateWarning>[];
    final List<(LocalDate, String)> hits = <(LocalDate, String)>[];
    for (final MealTrainSlot s in slots) {
      if (s.day == ignoreDay) continue;
      final Claim? c = s.claim;
      if (c == null || c.kind != ClaimKind.meal) continue;
      final Set<String> ok = dishKey(c.dishTitle);
      if (ok.isNotEmpty && (ok.containsAll(key) || key.containsAll(ok))) hits.add((s.day, c.dishTitle));
    }
    return List<DuplicateWarning>.unmodifiable(sortedBy<(LocalDate, String)>(hits, ((LocalDate, String) h) => h.$1)
        .map(((LocalDate, String) h) => DuplicateWarning(h.$1, h.$2)));
  }

  /// Organiser, or a member who claimed a day: may see address / drop-off window / drop-off notes.
  static bool canSeePrivateDetails(MealTrain train, List<MealTrainSlot> slots, String? uid) {
    if (uid == null || uid.kotlinIsBlank) return false;
    if (train.organizerUid == uid) return true;
    return slots.any((MealTrainSlot s) => s.trainId == train.id && s.claim?.volunteerUid == uid);
  }

  /// [train] with the private fields blanked unless [uid] may see them.
  static MealTrain visibleTo(MealTrain train, List<MealTrainSlot> slots, String? uid) =>
      canSeePrivateDetails(train, slots, uid)
          ? train
          : train.copyWith(address: null, dropoffWindow: null, dropoffNotes: null);

  /// Text for the recipient's family: who brings what, when. Never includes the address, the drop-off window, the
  /// drop-off notes or anything that looks like a phone number.
  static String recipientSummary(MealTrain train, List<MealTrainSlot> slots) {
    // associateBy: the last slot for a day wins.
    final Map<LocalDate, MealTrainSlot> byDay = <LocalDate, MealTrainSlot>{
      for (final MealTrainSlot s in slots)
        if (s.trainId == train.id) s.day: s,
    };
    final List<String> lines = <String>[
      for (final LocalDate day in neededDays(train, slots)) '${longDay(day)}: ${_what(byDay[day]?.claim)}',
    ];
    final String header = 'Meals for ${train.recipientName}';
    final String range = '${longDay(train.start)} to ${longDay(train.end)}';
    final StringBuffer body = StringBuffer()
      ..write('$header\n')
      ..write('$range\n')
      ..write('\n');
    if (lines.isEmpty) {
      body.write('No meal days picked yet.\n');
    } else {
      for (final String line in lines) {
        body.write('$line\n');
      }
    }
    body
      ..write('\n')
      ..write('Sent with love from your friends, via Coquina.');
    return stripPhoneNumbers(body.toString());
  }

  static String _what(Claim? c) {
    if (c == null) return 'still open';
    if (c.kind == ClaimKind.takeout) return '${_firstName(c.volunteerName)}: ${c.dishTitle}';
    final String n = _firstName(c.volunteerName);
    return n.equalsIgnoreCase('You') ? "You're bringing ${c.dishTitle}" : '$n is bringing ${c.dishTitle}';
  }

  /// "Nudge the group" text: the open days, plus allergies so people can plan. No private details.
  static String nudgeText(MealTrain train, List<MealTrainSlot> slots, LocalDate today) {
    final List<LocalDate> open = upcomingOpenDays(train, slots, today);
    final StringBuffer b = StringBuffer('Meal train for ${train.recipientName}: ');
    if (open.isEmpty) {
      b.write('every day is covered. Thank you!');
    } else {
      b.write('we still need meals on\n');
      for (final LocalDate d in open) {
        b.write('- ${longDay(d)}\n');
      }
      final int? size = train.householdSize;
      if (size != null) b.write('Cooking for $size.\n');
      final String? allergies = train.allergies;
      if (allergies != null && allergies.kotlinIsNotBlank) b.write('Allergies / dislikes: $allergies\n');
      b.write('Open Coquina > Groups > Meal trains to sign up.');
    }
    return stripPhoneNumbers(b.toString());
  }

  /// Reminder times for a claimed slot: the evening before (6 pm) and the morning of (8 am), in [zone]. Unclaimed
  /// slots have none.
  static List<MealReminder> reminderTimes(MealTrainSlot slot, ZoneId zone) {
    if (slot.claim == null) return const <MealReminder>[];
    return List<MealReminder>.unmodifiable(<MealReminder>[
      MealReminder(MealReminderKind.dayBefore, ZonedDateTime.of(slot.day.minusDays(1), dayBeforeTime, zone)),
      MealReminder(MealReminderKind.morningOf, ZonedDateTime.of(slot.day, morningOfTime, zone)),
    ]);
  }

  /// Only reminders still in the future.
  static List<MealReminder> upcomingReminders(MealTrainSlot slot, ZoneId zone, int nowMillis) =>
      List<MealReminder>.unmodifiable(reminderTimes(slot, zone).where((MealReminder r) => r.epochMillis > nowMillis));

  /// Java `[\s.-]` (ASCII whitespace, dot, hyphen).
  static const String _sep = '[${JavaRegex.whitespaceChars}.-]';

  static final RegExp _phone = RegExp('(?<!\\d)(\\+?1$_sep?)?\\(?\\d{3}\\)?$_sep?\\d{3}$_sep?\\d{4}(?!\\d)');

  /// Free-text fields (dish names, notes) could carry a phone number; the shared texts never do.
  static String stripPhoneNumbers(String text) => text.replaceAll(_phone, '[number removed]');

  static String _firstName(String name) {
    final String first = name.kotlinTrim().substringBefore(' ');
    return first.isEmpty ? 'Someone' : first;
  }

  /// `getDisplayName(TextStyle.SHORT, Locale.US)`: "Tue".
  static String shortDay(LocalDate day) => day.dayOfWeek.shortName;

  /// "Tue Mar 4"
  static String longDay(LocalDate day) => '${shortDay(day)} ${day.monthShortName} ${day.dayOfMonth}';
}
