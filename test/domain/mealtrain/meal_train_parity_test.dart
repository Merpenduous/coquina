// Parity sweep for meal_train.dart against the real Kotlin MealTrain.kt (not a port of a Kotlin test class).
//
// meal_train_parity.json was written on 2026-11-24 by a Kotlin probe (MtProbe.kt) compiled with kotlinc 2.4.21 against
// the domain classes already compiled read-only from the frozen Kotlin tree, and run on JDK 21.0.13 (kotlin-stdlib
// 2.4.21, kotlinx-serialization-json 1.13.0 only to write the file). It holds:
//   scenarios  160 random trains (fixed seed): ranges of -3..20 days, random weekday masks, 0..11 slots (some for
//              another train, some outside the range, duplicate days), random claims with odd names and dishes. For
//              each: neededDays, openDays, upcomingOpenDays, datesInRange, maskOf, inRange, recipientSummary,
//              nudgeText, canSeePrivateDetails (8 uids), visibleTo, canUnclaim, isOpen, 10 claim attempts and 6
//              duplicateWarnings calls, compared through Kotlin's toString() where the result is a data class.
//   dishKeys   dishKey for 91 titles (filler words, plurals, apostrophes, Unicode case and spaces).
//   phones     stripPhoneNumbers for 47 texts (separators, +1, parentheses, Unicode digits and spaces).
//   days       shortDay / longDay for 388 dates.
//   zones      reminderTimes for every day of 2026 and 2027 in 16 zones: epoch millis, plus toString on the 1st and
//              15th. The JVM uses its tzdata; Dart uses the POSIX TZ rule below for each zone, so this also checks
//              PosixZone and ZonedDateTime against java.time for those years.
//   zdts       ZonedDateTime.of in DST gaps and overlaps (Java's resolution rules).
//   offsets    reminderTimes with fixed ZoneOffsets.
//   upcoming   upcomingReminders 1 ms either side of each reminder.
//
// The probe source is MtProbe.kt in the porting session's scratchpad (temporary). Point the MEAL_TRAIN_PARITY_FILE
// environment variable at another file to run it instead.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:test/test.dart';

/// The POSIX TZ rule each zone follows in 2026-2027, checked against the JVM's ZoneRules transition rules (Java
/// `ZoneId.of(id).rules.transitionRules`, recorded in the file under 'rules').
const Map<String, String> posixRules = <String, String>{
  'America/New_York': 'EST5EDT,M3.2.0,M11.1.0',
  'Europe/London': 'GMT0BST,M3.5.0/1,M10.5.0',
  'Australia/Sydney': 'AEST-10AEDT,M10.1.0,M4.1.0/3',
  'Asia/Kolkata': 'IST-5:30',
  'America/Sao_Paulo': '<-03>3',
  'Pacific/Auckland': 'NZST-12NZDT,M9.5.0,M4.1.0/3',
  'America/Santiago': '<-04>4<-03>,M9.1.6/24,M4.1.6/24',
  'Australia/Lord_Howe': '<+1030>-10:30<+11>-11,M10.1.0,M4.1.0',
  'Europe/Dublin': 'IST-1GMT0,M10.5.0,M3.5.0/1', // tzdata's negative-DST form: winter is the "daylight" time
  'America/Chicago': 'CST6CDT,M3.2.0,M11.1.0',
  'America/Los_Angeles': 'PST8PDT,M3.2.0,M11.1.0',
  'America/Phoenix': 'MST7',
  'Asia/Tehran': '<+0330>-3:30',
  'Pacific/Chatham': '<+1245>-12:45<+1345>,M9.5.0/2:45,M4.1.0/3:45',
  'Europe/Berlin': 'CET-1CEST,M3.5.0,M10.5.0/3',
};

ZoneId zoneOf(String id) => id == 'UTC' ? ZoneId.utc : ZoneId.posix(id, posixRules[id]!);

ZoneId offsetZone(String id) {
  if (id == 'Z') return ZoneId.ofOffsetSeconds(0);
  final int sign = id.startsWith('-') ? -1 : 1;
  final List<String> hm = id.substring(1).split(':');
  return ZoneId.ofOffsetSeconds(sign * (int.parse(hm[0]) * 3600 + int.parse(hm[1]) * 60));
}

LocalTime timeOf(String text) {
  final List<int> p = text.split(':').map(int.parse).toList();
  return LocalTime.of(p[0], p[1], p.length > 2 ? p[2] : 0);
}

LocalDate? dateOrNull(Object? v) => v == null ? null : LocalDate.parse(v as String);

Claim? claimOf(Object? json) {
  if (json == null) return null;
  final Map<String, Object?> m = json as Map<String, Object?>;
  return Claim(m['uid']! as String, m['name']! as String, m['dish']! as String,
      kind: ClaimKind.fromWire(m['kind']! as String)!, recipeId: m['recipeId'] as String?, note: m['note'] as String?);
}

MealTrainSlot slotOf(Object? json) {
  final Map<String, Object?> m = json! as Map<String, Object?>;
  return MealTrainSlot(m['id']! as String, m['trainId']! as String, LocalDate.parse(m['day']! as String),
      claim: claimOf(m['claim']), updatedAt: m['updatedAt']! as int);
}

MealTrain trainOf(Object? json) {
  final Map<String, Object?> m = json! as Map<String, Object?>;
  return MealTrain(
    m['id']! as String,
    m['groupId']! as String,
    m['organizerUid']! as String,
    m['recipientName']! as String,
    LocalDate.parse(m['start']! as String),
    LocalDate.parse(m['end']! as String),
    daysNeededMask: m['daysNeededMask']! as int,
    takeoutOk: m['takeoutOk']! as bool,
    householdSize: m['householdSize'] as int?,
    allergies: m['allergies'] as String?,
    address: m['address'] as String?,
    dropoffWindow: m['dropoffWindow'] as String?,
    dropoffNotes: m['dropoffNotes'] as String?,
    createdAt: m['createdAt']! as int,
    updatedAt: m['updatedAt']! as int,
  );
}

List<String> strs(Object? v) => (v! as List<Object?>).cast<String>();

List<String> days(List<LocalDate> xs) => xs.map((LocalDate d) => d.toString()).toList();

void main() {
  final String path = Platform.environment['MEAL_TRAIN_PARITY_FILE'] ?? 'test/domain/mealtrain/meal_train_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<Map<String, Object?>> rows(String key) => (data[key]! as List<Object?>).cast<Map<String, Object?>>();

  /// Runs [mismatches] over every row of [key] and fails with the first 25 differences.
  void check(String key, Iterable<String> Function(Map<String, Object?> row) mismatches) {
    final List<Map<String, Object?>> all = rows(key);
    expect(all, isNotEmpty);
    final List<String> bad = <String>[for (final Map<String, Object?> row in all) ...mismatches(row)];
    expect(bad.take(25).toList(), isEmpty, reason: '$key: ${bad.length} differences from Kotlin');
  }

  Iterable<String> diff(String what, Object? dart, Object? kotlin) sync* {
    if (jsonEncode(dart) != jsonEncode(kotlin)) yield '$what\n  dart:   ${jsonEncode(dart)}\n  kotlin: ${jsonEncode(kotlin)}';
  }

  test('toString of every type matches Kotlin', () {
    final Map<String, Object?> k = data['toStrings']! as Map<String, Object?>;
    const ZoneId utc = ZoneId.utc;
    final ZoneId ny = zoneOf('America/New_York');
    final Claim c = const Claim('ann', 'Ann Lee', 'Beef lasagna');
    final MealTrainSlot s = MealTrainSlot('s4', 't1', LocalDate.parse('2026-03-04'), claim: c, updatedAt: 5);
    final Map<String, Object?> dart = <String, Object?>{
      'claim': c.toString(),
      'claimFull': const Claim('a', 'B', 'C', kind: ClaimKind.takeout, recipeId: 'r1', note: 'n1').toString(),
      'slot': s.toString(),
      'slotOpen': MealTrainSlot('a', 't1', LocalDate.parse('2026-03-02')).toString(),
      'train': MealTrain('t1', 'g1', 'org', 'the Parkers', LocalDate.parse('2026-03-02'), LocalDate.parse('2026-03-06'))
          .toString(),
      'claimed': ClaimResultClaimed(s).toString(),
      'outsideRange': const ClaimResultOutsideRange().toString(),
      'notNeeded': const ClaimResultNotNeeded().toString(),
      'pastDay': const ClaimResultPastDay().toString(),
      'alreadyClaimed': const ClaimResultAlreadyClaimed('Sam Ray').toString(),
      'takeoutNotAllowed': const ClaimResultTakeoutNotAllowed().toString(),
      'missingDish': const ClaimResultMissingDish().toString(),
      'noSlot': const ClaimResultNoSlot().toString(),
      'warning': DuplicateWarning(LocalDate.parse('2026-03-03'), 'Lasagna').toString(),
      'reminderNy': MealReminder(MealReminderKind.dayBefore,
              ZonedDateTime.of(LocalDate.parse('2026-03-03'), LocalTime.of(18, 0), ny))
          .toString(),
      'reminderUtc': MealReminder(MealReminderKind.morningOf,
              ZonedDateTime.of(LocalDate.parse('2026-03-04'), LocalTime.of(8, 0), utc))
          .toString(),
      'kinds': <String>[...ClaimKind.values.map((ClaimKind e) => e.wire), ...MealReminderKind.values.map((MealReminderKind e) => e.wire)],
      'times': <String>[
        MealTrainLogic.dayBeforeTime.toString(),
        MealTrainLogic.morningOfTime.toString(),
        LocalTime.of(7, 5, 3).toString(),
      ],
      'allDays': MealTrain.allDays,
      'masks': DayOfWeek.values.map(MealTrainLogic.maskBit).toList(),
    };
    expect(dart.keys.toSet(), k.keys.toSet());
    for (final String key in k.keys) {
      expect(jsonEncode(dart[key]), jsonEncode(k[key]), reason: key);
    }
  });

  test('scenarios: needed and open days, texts, privacy, claims, duplicates', () {
    const List<String?> privUids = <String?>[null, '', ' ', 'org', 'ann', 'bob', 'u1', 'nobody'];
    const List<String?> visibleUids = <String?>[null, 'org', 'ann', 'bob'];
    check('scenarios', (Map<String, Object?> row) sync* {
      final MealTrain t = trainOf(row['train']);
      final List<MealTrainSlot> slots = (row['slots']! as List<Object?>).map(slotOf).toList();
      final LocalDate today = LocalDate.parse(row['today']! as String);
      final String id = 'train ${row['trainStr']}';
      yield* diff('$id trainStr', t.toString(), row['trainStr']);
      yield* diff('$id slotsStr', kotlinToString(slots), row['slotsStr']);
      yield* diff('$id needed', days(MealTrainLogic.neededDays(t, slots)), row['needed']);
      yield* diff('$id open', days(MealTrainLogic.openDays(t, slots)), row['open']);
      yield* diff('$id upcoming', days(MealTrainLogic.upcomingOpenDays(t, slots, today)), row['upcoming']);
      yield* diff('$id datesInRange', days(MealTrainLogic.datesInRange(t)), row['datesInRange']);
      yield* diff('$id maskOf', MealTrainLogic.maskOf(slots.map((MealTrainSlot s) => s.day)), row['maskOf']);
      yield* diff('$id inRange', slots.map((MealTrainSlot s) => MealTrainLogic.inRange(t, s.day)).toList(), row['inRange']);
      yield* diff('$id summary', MealTrainLogic.recipientSummary(t, slots), row['summary']);
      yield* diff('$id nudge', MealTrainLogic.nudgeText(t, slots, today), row['nudge']);
      yield* diff('$id canSee', privUids.map((String? u) => MealTrainLogic.canSeePrivateDetails(t, slots, u)).toList(),
          row['canSee']);
      yield* diff('$id visibleTo',
          visibleUids.map((String? u) => MealTrainLogic.visibleTo(t, slots, u).toString()).toList(), row['visibleTo']);
      yield* diff(
          '$id canUnclaim',
          <List<bool>>[
            for (final MealTrainSlot s in slots)
              <String>['org', 'ann', 'bob', '', s.claim?.volunteerUid ?? 'x']
                  .map((String u) => MealTrainLogic.canUnclaim(t, s, u))
                  .toList(),
          ],
          row['canUnclaim']);
      yield* diff('$id isOpen', slots.map((MealTrainSlot s) => s.isOpen).toList(), row['isOpen']);
      for (final Map<String, Object?> a in (row['claims']! as List<Object?>).cast<Map<String, Object?>>()) {
        final ClaimResult r = MealTrainLogic.claim(t, slots, LocalDate.parse(a['day']! as String), claimOf(a['claim'])!,
            now: a['now']! as int, today: dateOrNull(a['today']));
        yield* diff('$id claim ${jsonEncode(a)}', r.toString(), a['result']);
      }
      for (final Map<String, Object?> d in (row['dups']! as List<Object?>).cast<Map<String, Object?>>()) {
        final List<DuplicateWarning> w =
            MealTrainLogic.duplicateWarnings(slots, d['title']! as String, ignoreDay: dateOrNull(d['ignoreDay']));
        yield* diff('$id dups ${jsonEncode(d)}', kotlinToString(w), d['result']);
        yield* diff('$id dup messages ${jsonEncode(d)}', w.map((DuplicateWarning x) => x.message).toList(), d['messages']);
      }
    });
  });

  test('dishKey', () {
    check('dishKeys', (Map<String, Object?> row) =>
        diff('dishKey ${jsonEncode(row['text'])}', MealTrainLogic.dishKey(row['text']! as String).toList(), row['key']));
  });

  test('stripPhoneNumbers', () {
    check('phones', (Map<String, Object?> row) =>
        diff('phone ${jsonEncode(row['text'])}', MealTrainLogic.stripPhoneNumbers(row['text']! as String), row['out']));
  });

  test('shortDay and longDay', () {
    check('days', (Map<String, Object?> row) sync* {
      final LocalDate d = LocalDate.parse(row['day']! as String);
      yield* diff('short $d', MealTrainLogic.shortDay(d), row['short']);
      yield* diff('long $d', MealTrainLogic.longDay(d), row['long']);
    });
  });

  test('every zone has a POSIX rule here', () {
    expect(rows('zones').map((Map<String, Object?> z) => z['zone']).toSet(), <String>{...posixRules.keys, 'UTC'});
  });

  test('reminderTimes in 16 zones, every day of 2026 and 2027', () {
    check('zones', (Map<String, Object?> row) sync* {
      final String id = row['zone']! as String;
      final ZoneId zone = zoneOf(id);
      final List<Object?> millis = row['millis']! as List<Object?>;
      LocalDate d = LocalDate.of(2026, 1, 1);
      for (final Object? expected in millis) {
        final List<MealReminder> r =
            MealTrainLogic.reminderTimes(MealTrainSlot('s', 't1', d, claim: const Claim('u', 'n', 'Soup')), zone);
        yield* diff('$id $d millis', r.map((MealReminder x) => x.epochMillis).toList(), expected);
        d = d.plusDays(1);
      }
      expect(d, LocalDate.of(2028, 1, 1));
      for (final String expected in strs(row['strings'])) {
        final LocalDate day = LocalDate.parse(expected.substring(0, 10));
        final List<MealReminder> r =
            MealTrainLogic.reminderTimes(MealTrainSlot('s', 't1', day, claim: const Claim('u', 'n', 'Soup')), zone);
        yield* diff('$id $day toString', '$day|${kotlinToString(r)}', expected);
      }
    });
  });

  test('ZonedDateTime.of in DST gaps and overlaps resolves as java.time does', () {
    check('zdts', (Map<String, Object?> row) sync* {
      final ZonedDateTime z = ZonedDateTime.of(
          LocalDate.parse(row['date']! as String), timeOf(row['time']! as String), zoneOf(row['zone']! as String));
      final String id = '${row['zone']} ${row['date']} ${row['time']}';
      yield* diff('$id str', z.toString(), row['str']);
      yield* diff('$id epochSecond', z.toEpochSecond(), row['epochSecond']);
      yield* diff('$id local', z.toLocalDateTime().toString(), row['local']);
      yield* diff('$id hour', z.hour, row['hour']);
    });
  });

  test('reminderTimes with fixed offsets', () {
    check('offsets', (Map<String, Object?> row) sync* {
      final List<MealReminder> r = MealTrainLogic.reminderTimes(
          MealTrainSlot('s', 't1', LocalDate.parse('2026-03-04'), claim: const Claim('u', 'n', 'Soup')),
          offsetZone(row['zone']! as String));
      yield* diff('${row['zone']} str', kotlinToString(r), row['str']);
      yield* diff('${row['zone']} millis', r.map((MealReminder x) => x.epochMillis).toList(), row['millis']);
    });
  });

  test('upcomingReminders around each reminder', () {
    final MealTrainSlot slot = MealTrainSlot('s', 't1', LocalDate.parse('2026-03-08'), claim: const Claim('u', 'n', 'Soup'));
    check('upcoming', (Map<String, Object?> row) => diff(
        'now ${row['now']}',
        MealTrainLogic.upcomingReminders(slot, zoneOf('America/New_York'), row['now']! as int)
            .map((MealReminder x) => x.kind.wire)
            .toList(),
        row['kinds']));
  });
}
