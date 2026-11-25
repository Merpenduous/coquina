// Port of domain/src/test/.../mealtrain/MealTrainLogicTest.kt: all 27 @Tests, same names, inputs and expected values.
//
// Kotlin `ZoneId.of("America/New_York")` has no Dart equivalent without a time-zone database, so the zone is built from
// its POSIX TZ rule, EST5EDT,M3.2.0,M11.1.0 (the US rule since 2007, which is what tzdata and the JVM use for 2026).
// Kotlin `ZoneId.of("UTC")` is ZoneId.utc. Extra Dart-only checks are in the 'Dart:' group at the bottom; the JVM
// parity sweep is meal_train_parity_test.dart.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:test/test.dart';

final LocalDate mon = LocalDate.of(2026, 3, 2); // a Monday
final LocalDate tue = mon.plusDays(1);
final LocalDate wed = mon.plusDays(2);
final LocalDate thu = mon.plusDays(3);
final LocalDate fri = mon.plusDays(4);

final MealTrain train = MealTrain(
  't1', 'g1', 'org', 'the Parkers', mon, fri,
  takeoutOk: false, householdSize: 4, allergies: 'No peanuts',
  address: '12 Elm Street', dropoffWindow: '5-6 pm', dropoffNotes: 'Cooler on the porch, call 859-555-0142',
);

/// Kotlin `ZoneId.of("America/New_York")`.
final ZoneId newYork = ZoneId.posix('America/New_York', 'EST5EDT,M3.2.0,M11.1.0');

List<MealTrainSlot> slots(List<LocalDate> days) =>
    days.map((LocalDate it) => MealTrainSlot('s${it.dayOfMonth}', 't1', it)).toList();

Claim claim({String name = 'Ann Lee', String uid = 'ann', String dish = 'Beef lasagna', ClaimKind kind = ClaimKind.meal}) =>
    Claim(uid, name, dish, kind: kind);

MealTrainSlot claimed(LocalDate day, String dish, {String? uid, String name = 'Sam Ray', ClaimKind kind = ClaimKind.meal}) =>
    MealTrainSlot('s${day.dayOfMonth}', 't1', day, claim: Claim(uid ?? 'u$day', name, dish, kind: kind));

void main() {
  // ---- open days / claiming ----

  test('openDaysAreSlotDaysMinusClaimed', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[MealTrainSlot('a', 't1', mon), claimed(wed, 'Soup'), MealTrainSlot('c', 't1', fri)];
    expect(MealTrainLogic.openDays(train, s), <LocalDate>[mon, fri]);
  });

  test('openDaysFallBackToMaskWithoutSlots', () {
    final MealTrain t = train.copyWith(daysNeededMask: MealTrainLogic.maskOf(<LocalDate>[tue, thu]));
    expect(MealTrainLogic.openDays(t, const <MealTrainSlot>[]), <LocalDate>[tue, thu]);
  });

  test('slotsOutsideRangeAreNotNeeded', () {
    final List<MealTrainSlot> s = slots(<LocalDate>[mon, fri.plusDays(3)]);
    expect(MealTrainLogic.neededDays(train, s), <LocalDate>[mon]);
  });

  test('upcomingOpenDaysSkipPast', () {
    expect(MealTrainLogic.upcomingOpenDays(train, slots(<LocalDate>[mon, thu, fri]), wed), <LocalDate>[thu, fri]);
  });

  test('claimOpenDaySucceeds', () {
    final ClaimResult r = MealTrainLogic.claim(train, slots(<LocalDate>[mon, wed]), wed, claim(), now: 5);
    expect(r is ClaimResultClaimed, isTrue);
    final MealTrainSlot slot = (r as ClaimResultClaimed).slot;
    expect(slot.id, 's4');
    expect(slot.day, wed);
    expect(slot.claim!.dishTitle, 'Beef lasagna');
    expect(slot.updatedAt, 5);
  });

  test('claimFailsOutsideRange', () {
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), mon.minusDays(1), claim()), const ClaimResultOutsideRange());
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), fri.plusDays(1), claim()), const ClaimResultOutsideRange());
  });

  test('claimFailsForAPastDay', () {
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon, wed]), mon, claim(), today: tue), const ClaimResultPastDay());
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon, wed]), wed, claim(), today: wed) is ClaimResultClaimed,
        isTrue); // today is fine
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), mon, claim()) is ClaimResultClaimed, isTrue); // no today = no check
    // Outside the range still says so, even when it is also in the past.
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), mon.minusDays(1), claim(), today: wed),
        const ClaimResultOutsideRange());
  });

  test('claimFailsWhenDayNotNeeded', () {
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon, wed]), tue, claim()), const ClaimResultNotNeeded());
  });

  test('claimFailsWhenAlreadyClaimed', () {
    final ClaimResult r = MealTrainLogic.claim(train, <MealTrainSlot>[claimed(wed, 'Chili', name: 'Sam Ray')], wed, claim());
    expect(r, const ClaimResultAlreadyClaimed('Sam Ray'));
  });

  test('claimNeedsADish', () {
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), mon, claim(dish: '  ')), const ClaimResultMissingDish());
  });

  test('claimWithoutASlotIsRefused', () {
    // Only the organiser creates slots: a needed weekday with no slot yet can't be claimed by anyone.
    final MealTrain t = train.copyWith(daysNeededMask: MealTrainLogic.maskBit(tue.dayOfWeek));
    expect(MealTrainLogic.claim(t, const <MealTrainSlot>[], tue, claim()), const ClaimResultNoSlot());
    expect(MealTrainLogic.claim(t, const <MealTrainSlot>[], wed, claim()), const ClaimResultNotNeeded());
    // Range and past-day checks still come first.
    expect(MealTrainLogic.claim(t, const <MealTrainSlot>[], fri.plusDays(1), claim()), const ClaimResultOutsideRange());
    expect(MealTrainLogic.claim(t, const <MealTrainSlot>[], tue, claim(), today: wed), const ClaimResultPastDay());
    // Once the organiser has opened the day, the same claim succeeds on that slot.
    final ClaimResultClaimed r = MealTrainLogic.claim(t, slots(<LocalDate>[tue]), tue, claim()) as ClaimResultClaimed;
    expect(r.slot.day, tue);
  });

  test('takeoutOnlyWhenAllowed', () {
    final Claim takeout = claim(dish: '', kind: ClaimKind.takeout);
    expect(MealTrainLogic.claim(train, slots(<LocalDate>[mon]), mon, takeout), const ClaimResultTakeoutNotAllowed());
    final ClaimResultClaimed ok =
        MealTrainLogic.claim(train.copyWith(takeoutOk: true), slots(<LocalDate>[mon]), mon, takeout) as ClaimResultClaimed;
    expect(ok.slot.claim!.dishTitle, MealTrainLogic.takeoutLabel);
    expect(ok.slot.claim?.kind, ClaimKind.takeout);
    final ClaimResultClaimed gift = MealTrainLogic.claim(
        train.copyWith(takeoutOk: true), slots(<LocalDate>[mon]), mon, takeout.copyWith(dishTitle: 'Gift card')) as ClaimResultClaimed;
    expect(gift.slot.claim!.dishTitle, 'Gift card');
  });

  test('takeoutSlotIsNotOpen', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[
      claimed(mon, 'Gift card', kind: ClaimKind.takeout),
      MealTrainSlot('b', 't1', tue),
    ];
    expect(MealTrainLogic.openDays(train, s), <LocalDate>[tue]);
  });

  test('unclaimRules', () {
    final MealTrainSlot s = claimed(mon, 'Soup', uid: 'ann');
    expect(MealTrainLogic.canUnclaim(train, s, 'ann'), isTrue);
    expect(MealTrainLogic.canUnclaim(train, s, 'org'), isTrue);
    expect(MealTrainLogic.canUnclaim(train, s, 'bob'), isFalse);
  });

  // ---- duplicates ----

  test('beefLasagnaClashesWithLasagna', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(tue, 'Lasagna')];
    final List<DuplicateWarning> w = MealTrainLogic.duplicateWarnings(s, 'Beef lasagna');
    expect(w, <DuplicateWarning>[DuplicateWarning(tue, 'Lasagna')]);
    expect(w.single.message, 'Lasagna already on Tue');
    // and the other way round
    expect(MealTrainLogic.duplicateWarnings(<MealTrainSlot>[claimed(tue, 'Beef Lasagna')], 'lasagna').length, 1);
  });

  test('duplicateIgnoresCaseFillerAndPlurals', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(wed, "Mom's Homemade Enchiladas")];
    expect(MealTrainLogic.duplicateWarnings(s, 'chicken enchilada').length, 1);
  });

  test('differentDishesDoNotClash', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(tue, 'Chicken soup'), claimed(wed, 'Beef stew')];
    expect(MealTrainLogic.duplicateWarnings(s, 'Lasagna').isEmpty, isTrue);
    expect(MealTrainLogic.duplicateWarnings(s, 'Chicken pot pie').isEmpty, isTrue);
  });

  test('takeoutAndIgnoredDayNeverClash', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(tue, 'Pizza', kind: ClaimKind.takeout), claimed(wed, 'Pizza')];
    expect(MealTrainLogic.duplicateWarnings(s, 'pizza').map((DuplicateWarning it) => it.day).toList(), <LocalDate>[wed]);
    expect(MealTrainLogic.duplicateWarnings(s, 'pizza', ignoreDay: wed).isEmpty, isTrue);
    expect(MealTrainLogic.duplicateWarnings(s, '  ').isEmpty, isTrue);
  });

  test('duplicatesSortedByDay', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(thu, 'Tacos'), claimed(mon, 'Fish tacos')];
    expect(MealTrainLogic.duplicateWarnings(s, 'tacos').map((DuplicateWarning it) => it.day).toList(), <LocalDate>[mon, thu]);
  });

  // ---- privacy ----

  test('summaryNeverLeaksPrivateDetails', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[
      claimed(mon, 'Lasagna, call 859-555-0142', name: 'Ann Lee'),
      MealTrainSlot('b', 't1', tue),
    ];
    final String text = MealTrainLogic.recipientSummary(train, s);
    expect(text.contains('Meals for the Parkers'), isTrue);
    expect(text.contains('Ann is bringing Lasagna'), isTrue);
    expect(text.contains('still open'), isTrue);
    expect(text.contains('Elm'), isFalse);
    expect(text.contains('5-6 pm'), isFalse);
    expect(text.contains('porch'), isFalse);
    expect(text.contains('555'), isFalse);
    expect(text.contains('Lee'), isFalse); // first names only
  });

  test('summaryShowsTakeout', () {
    final MealTrain t = train.copyWith(takeoutOk: true);
    final String text =
        MealTrainLogic.recipientSummary(t, <MealTrainSlot>[claimed(mon, 'Gift card', name: 'Bo', kind: ClaimKind.takeout)]);
    expect(text.contains('Bo: Gift card'), isTrue);
  });

  test('nudgeListsOpenDaysWithoutAddress', () {
    final String text =
        MealTrainLogic.nudgeText(train, <MealTrainSlot>[claimed(mon, 'Soup'), MealTrainSlot('b', 't1', wed)], mon);
    expect(text.contains('Wed Mar 4'), isTrue);
    expect(text.contains('Mon Mar 2'), isFalse);
    expect(text.contains('No peanuts'), isTrue);
    expect(text.contains('Elm'), isFalse);
    expect(MealTrainLogic.nudgeText(train, <MealTrainSlot>[claimed(mon, 'Soup')], mon).contains('covered'), isTrue);
  });

  test('privateDetailsOnlyForOrganizerAndClaimers', () {
    final List<MealTrainSlot> s = <MealTrainSlot>[claimed(mon, 'Soup', uid: 'ann')];
    expect(MealTrainLogic.canSeePrivateDetails(train, s, 'org'), isTrue);
    expect(MealTrainLogic.canSeePrivateDetails(train, s, 'ann'), isTrue);
    expect(MealTrainLogic.canSeePrivateDetails(train, s, 'bob'), isFalse);
    expect(MealTrainLogic.canSeePrivateDetails(train, s, null), isFalse);
    final MealTrain hidden = MealTrainLogic.visibleTo(train, s, 'bob');
    expect(hidden.address, null);
    expect(hidden.dropoffWindow, null);
    expect(hidden.dropoffNotes, null);
    expect(hidden.allergies, 'No peanuts');
    expect(MealTrainLogic.visibleTo(train, s, 'ann').address, '12 Elm Street');
  });

  // ---- reminders ----

  test('remindersDayBefore6pmAndMorningOf8am', () {
    final ZoneId zone = newYork;
    final List<MealReminder> r = MealTrainLogic.reminderTimes(claimed(wed, 'Soup'), zone);
    expect(r.map((MealReminder it) => it.kind).toList(), <MealReminderKind>[MealReminderKind.dayBefore, MealReminderKind.morningOf]);
    expect(r[0].at.toLocalDateTime(), LocalDateTime.of(2026, 3, 3, 18, 0));
    expect(r[1].at.toLocalDateTime(), LocalDateTime.of(2026, 3, 4, 8, 0));
    expect(r[0].at.zone, zone);
  });

  test('noRemindersForOpenSlotsAndPastOnesDropped', () {
    const ZoneId zone = ZoneId.utc;
    expect(MealTrainLogic.reminderTimes(MealTrainSlot('a', 't1', wed), zone).isEmpty, isTrue);
    final int noonTue = LocalDateTime.of(2026, 3, 3, 19, 0).atZone(zone).toEpochMilli();
    final List<MealReminder> up = MealTrainLogic.upcomingReminders(claimed(wed, 'Soup'), zone, noonTue);
    expect(up.map((MealReminder it) => it.kind).toList(), <MealReminderKind>[MealReminderKind.morningOf]);
  });

  test('reminderAcrossDstStaysAtLocalTime', () {
    final ZoneId zone = newYork;
    final LocalDate sunAfterDst = LocalDate.of(2026, 3, 8);
    final List<MealReminder> r = MealTrainLogic.reminderTimes(claimed(sunAfterDst, 'Soup'), zone);
    expect(r[0].at.hour, 18);
    expect(r[1].at.hour, 8);
  });

  test('maskAndRange', () {
    expect(MealTrainLogic.maskOf(<LocalDate>[mon, wed, fri]), 21); // 0b10101
    expect(MealTrainLogic.datesInRange(train).length, 5);
    expect(MealTrainLogic.datesInRange(train.copyWith(end: mon.minusDays(1))).isEmpty, isTrue);
  });

  group('Dart:', () {
    test('the New York reminders straddle the spring-forward day at the right instants', () {
      // 2026-03-07 18:00 EST is 23:00 UTC; 2026-03-08 08:00 EDT is 12:00 UTC (JVM: 1772924400000, 1772971200000).
      final List<MealReminder> r = MealTrainLogic.reminderTimes(claimed(LocalDate.of(2026, 3, 8), 'Soup'), newYork);
      expect(r.map((MealReminder it) => it.epochMillis).toList(), <int>[1772924400000, 1772971200000]);
      expect(r.map((MealReminder it) => it.at.toString()).toList(),
          <String>['2026-03-07T18:00-05:00[America/New_York]', '2026-03-08T08:00-04:00[America/New_York]']);
    });

    test('toStrings, copyWith and equality follow the Kotlin data classes', () {
      final Claim c = claim();
      expect(c.toString(),
          'Claim(volunteerUid=ann, volunteerName=Ann Lee, dishTitle=Beef lasagna, kind=MEAL, recipeId=null, note=null)');
      expect(c.copyWith(recipeId: 'r1').copyWith(recipeId: null), c);
      expect(c.copyWith(note: 'n'), isNot(c));
      expect(MealTrainSlot('a', 't1', mon).toString(), 'MealSlot(id=a, trainId=t1, day=2026-03-02, claim=null, updatedAt=0)');
      expect(MealTrainSlot('a', 't1', mon).isOpen, isTrue);
      expect(claimed(mon, 'Soup').isOpen, isFalse);
      expect(claimed(mon, 'Soup').copyWith(claim: null), MealTrainSlot('s2', 't1', mon));
      expect(train.copyWith(householdSize: null).householdSize, null);
      expect(train.copyWith(), train);
      expect(train.hashCode, train.copyWith().hashCode);
      expect(const ClaimResultNoSlot(), const ClaimResultNoSlot());
      expect(const ClaimResultNoSlot(), isNot(const ClaimResultNotNeeded()));
      expect(const ClaimResultAlreadyClaimed('Sam Ray').toString(), 'AlreadyClaimed(by=Sam Ray)');
      expect(DuplicateWarning(tue, 'Lasagna').toString(), 'DuplicateWarning(day=2026-03-03, title=Lasagna)');
      expect(MealTrain.allDays, 127);
      expect(MealTrainLogic.dayBeforeTime.toString(), '18:00');
      expect(MealTrainLogic.morningOfTime.toString(), '08:00');
      expect(ClaimKind.fromWire('TAKEOUT'), ClaimKind.takeout);
      expect(ClaimKind.fromWire('takeout'), null);
      expect(MealReminderKind.fromWire('MORNING_OF'), MealReminderKind.morningOf);
      expect(MealReminderKind.dayBefore.toString(), 'DAY_BEFORE');
    });

    test('returned lists are read-only, like Kotlin', () {
      expect(() => MealTrainLogic.openDays(train, slots(<LocalDate>[mon])).add(tue), throwsUnsupportedError);
      expect(() => MealTrainLogic.datesInRange(train).clear(), throwsUnsupportedError);
      expect(() => MealTrainLogic.dishKey('Beef lasagna').add('x'), throwsUnsupportedError);
      expect(() => MealTrainLogic.reminderTimes(claimed(wed, 'Soup'), ZoneId.utc).clear(), throwsUnsupportedError);
    });

    test('java.time stand-ins: LocalTime, LocalDateTime, offsets', () {
      expect(LocalTime.of(7, 5, 3).toString(), '07:05:03');
      expect(LocalTime.ofSecondOfDay(86399).toString(), '23:59:59');
      expect(() => LocalTime.of(24, 0), throwsRangeError);
      expect(LocalDateTime.of(2026, 3, 3, 18, 0).toString(), '2026-03-03T18:00');
      expect(LocalDateTime.ofEpochSecond(-1, 0).toString(), '1969-12-31T23:59:59');
      expect(LocalDateTime.of(2026, 12, 31, 23, 30).plusSeconds(3600).toString(), '2027-01-01T00:30');
      expect(ZoneId.offsetIdOf(0), 'Z');
      expect(ZoneId.offsetIdOf(19800), '+05:30');
      expect(ZoneId.offsetIdOf(-14400), '-04:00');
      expect(ZoneId.offsetIdOf(19815), '+05:30:15');
      expect(ZonedDateTime.of(wed, LocalTime.of(8, 0), ZoneId.ofOffsetSeconds(19800)).toString(), '2026-03-04T08:00+05:30');
      expect(ZonedDateTime.of(wed, LocalTime.of(8, 0), ZoneId.utc).toString(), '2026-03-04T08:00Z[UTC]');
      expect(() => ZoneId.ofOffsetSeconds(18 * 3600 + 1), throwsRangeError);
    });

    test('POSIX rules that cannot be read are refused', () {
      for (final String bad in <String>['', 'E5', 'EST', 'EST5EDT', 'EST5EDT,M3.2.0', 'EST5EDT,M13.2.0,M11.1.0',
        'EST5EDT,M3.6.0,M11.1.0', 'EST5EDT,M3.2.7,M11.1.0', 'EST5EDT,J0,J365', 'EST5x', '<AB>5']) {
        expect(() => ZoneId.posix('x', bad), throwsFormatException, reason: bad);
      }
      expect(ZoneId.posix('x', '<-03>3').toString(), 'x');
      expect(ZoneId.posix('a', 'EST5EDT,M3.2.0,M11.1.0'), ZoneId.posix('a', 'EST5EDT,M3.2.0,M11.1.0'));
      expect(ZoneId.posix('a', 'EST5EDT,M3.2.0,M11.1.0'), isNot(ZoneId.posix('b', 'EST5EDT,M3.2.0,M11.1.0')));
    });

    test('the system zone resolves local times as Dart does on this machine', () {
      // Whatever the machine's zone is: 18:00 and 08:00 are never inside a DST gap here, so Java's resolution and
      // Dart's local DateTime constructor must give the same instant every day for two years.
      final ZoneId zone = ZoneId.systemDefault();
      for (LocalDate d = LocalDate.of(2026, 1, 1); d.isBefore(LocalDate.of(2028, 1, 1)); d = d.plusDays(1)) {
        for (final int hour in <int>[8, 18]) {
          final ZonedDateTime z = ZonedDateTime.of(d, LocalTime.of(hour, 0), zone);
          final DateTime local = DateTime(d.year, d.month, d.dayOfMonth, hour);
          expect(z.toEpochMilli(), local.millisecondsSinceEpoch, reason: '$d $hour:00');
          expect(z.offsetSeconds, local.timeZoneOffset.inSeconds, reason: '$d $hour:00');
          expect(z.hour, hour);
        }
      }
    });
  });
}
