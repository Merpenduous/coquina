// Parity sweep for the cooktogether package against the real Kotlin CookTogether.kt, ProgressWriter.kt and
// FakeCookTogetherRemote.kt (not a port of a Kotlin test class).
//
// cook_together_parity.json was written on 2026-11-24 by a Kotlin probe (CtProbe.kt) compiled with
// kotlin-compiler-embeddable 2.4.21 against the domain classes already compiled read-only from the frozen sources, and
// run on JDK 21.0.13 with kotlin-stdlib 2.4.21, kotlinx-coroutines-core and -test 1.11.0 (no Gradle). Random inputs
// come from a fixed seed. Sections:
//   progress  CookProgress label, fraction (Float widened to Double, printed by Double.toString) and toString, for
//             steps and totals including negatives, 2^24 + 1 and Int.MAX/MIN (the `step + 1` overflow).
//   bounded   ProgressUpdate.bounded() for names with every kind of Kotlin whitespace, cut points inside a surrogate
//             pair, and extreme steps/totals.
//   snapshot  SessionRecipe.from (toString) and toRecipe (Recipe.toString, which runs IngredientParser) for titles,
//             servings and lines with Unicode spaces, emoji at the cut, 149..160 lines and 999..1001-char lines.
//   sessions  CookSession closesAt / isOpen, including Long overflow of startedAt + 6 h.
//   cards     CookTogetherCard.of(...).toString() (which prints CookSession and SessionRecipe).
//   lists     listedSessions / newestOpen on random lists with startedAt ties.
//   stuck     Stuck.isStuck with the default and explicit `after`, including Long overflow.
//   writer    300 random ProgressWriter scripts (step/start/done/flush, advanceTimeBy, runCurrent, failing writes,
//             write latencies 0..1500 ms, debounce 0..1000 ms) run under runTest; the log is every write attempt and
//             success with its virtual time. Replayed here under virtual_time.dart.
//   fake      150 random FakeCookTogetherRemote scripts (who is calling, clock moves, start/end/write, the three
//             listeners and close, seeded progress): every result, refusal message and listener call, in order.
// Point the COOK_TOGETHER_PARITY_FILE environment variable at another file to run it instead.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/cooktogether/fake_cook_together_remote.dart';
import 'package:coquina/domain/cooktogether/progress_writer.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

import '../virtual_time.dart';

const int t0 = 1700000000000;
const int h6 = CookTogetherLimits.sessionMillis;
const SessionRecipe soup = SessionRecipe('Soup', 4, <String>['1 onion'], <String>['Chop', 'Simmer', 'Blend']);

CookSessionStatus statusNamed(String name) => CookSessionStatus.values.firstWhere((CookSessionStatus s) => '$s' == name);

List<Object?> rows(Map<String, Object?> data, String key) => data[key]! as List<Object?>;

void main() {
  final File file = File(
      Platform.environment['COOK_TOGETHER_PARITY_FILE'] ?? 'test/domain/cooktogether/cook_together_parity.json');
  late final Map<String, Object?> data;
  setUpAll(() {
    data = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  });

  test('progress: label, fraction (float32) and toString', () {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'progress')) {
      final List<Object?> r = row! as List<Object?>;
      final CookProgress p = CookProgress('u', 'Bob', r[0]! as int, r[1]! as int, r[2]! as bool, t0);
      final List<String> got = <String>[p.label, kotlinDoubleToString(p.fraction), p.toString()];
      if (got[0] != r[3] || got[1] != r[4] || got[2] != r[5]) bad.add('$r -> $got');
    }
    expect(bad, isEmpty);
    expect(rows(data, 'progress').length, 320);
  });

  test('bounded: names, steps and totals', () {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'bounded')) {
      final List<Object?> r = row! as List<Object?>;
      final ProgressUpdate b = ProgressUpdate(r[0]! as String, r[1]! as int, r[2]! as int, r[3]! as bool).bounded();
      if (b.toString() != r[4] || b.name != r[5]) bad.add('${jsonEncode(r)} -> ${jsonEncode(b.toString())}');
    }
    expect(bad, isEmpty);
  });

  test('snapshot: SessionRecipe.from and toRecipe', () {
    final List<String> bad = <String>[];
    int backs = 0;
    for (final Object? row in rows(data, 'snapshot')) {
      final Map<String, Object?> r = row! as Map<String, Object?>;
      final Recipe recipe = Recipe(
        'r1',
        r['title']! as String,
        servings: r['servings'] as int?,
        ingredients: <Ingredient>[for (final Object? l in r['ingredients']! as List<Object?>) Ingredient(l! as String)],
        steps: <Step>[for (final Object? l in r['steps']! as List<Object?>) Step(l! as String)],
      );
      final SessionRecipe s = SessionRecipe.from(recipe);
      if (s.toString() != r['from']) bad.add('from ${jsonEncode(r['title'])}: ${jsonEncode(s.toString())}');
      final Object? back = r['back'];
      if (back != null) {
        backs++;
        final String got = s.toRecipe('ct_g_s').toString();
        if (got != back) bad.add('back ${jsonEncode(r['title'])}: ${jsonEncode(got)}\n  want ${jsonEncode(back)}');
      }
    }
    expect(bad, isEmpty);
    expect(backs, greaterThan(100));
  });

  test('sessions: closesAt and isOpen', () {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'sessions')) {
      final List<Object?> r = row! as List<Object?>;
      final CookSession c = CookSession('s1', 'g1', 'r1', soup, 'ann', 'Ann', r[0]! as int, r[1]! as int,
          statusNamed(r[2]! as String));
      if (c.closesAt != r[4] || c.isOpen(r[3]! as int) != r[5]) bad.add('$r -> ${c.closesAt} ${c.isOpen(r[3]! as int)}');
    }
    expect(bad, isEmpty);
  });

  test('cards: CookTogetherCard.of and the session toString', () {
    final List<CookSession?> variants = <CookSession?>[
      null,
      const CookSession('s1', 'g1', 'r1', soup, 'ann', 'Ann', t0, t0 + h6, CookSessionStatus.open),
      const CookSession('s2', 'g1', 'r1', soup, 'ann', 'Ann', t0, t0 + h6, CookSessionStatus.ended),
      const CookSession('s3', 'g1', 'r1', soup, 'ann', 'Ann', t0, t0 + 48 * 3600000, CookSessionStatus.open),
      const CookSession('s4', 'g1', 'r1', soup, 'ann', 'Ann', t0, t0 + 1000, CookSessionStatus.open),
    ];
    expect(variants.map((CookSession? s) => s?.toString()).toList(), rows(data, 'cardVariants'));
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'cards')) {
      final List<Object?> r = row! as List<Object?>;
      final String got = CookTogetherCard.of(r[1]! as bool, variants[r[0]! as int], r[2]! as int).toString();
      if (got != r[3]) bad.add('$r -> $got');
    }
    expect(bad, isEmpty);
  });

  test('lists: listedSessions and newestOpen', () {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'lists')) {
      final Map<String, Object?> r = row! as Map<String, Object?>;
      final List<CookSession> sessions = <CookSession>[
        for (final List<Object?> s in (r['sessions']! as List<Object?>).cast<List<Object?>>())
          CookSession(s[0]! as String, 'g1', 'r1', soup, 'ann', 'Ann', s[1]! as int, s[2]! as int,
              statusNamed(s[3]! as String)),
      ];
      final int now = r['now']! as int;
      final List<String> listed = listedSessions(sessions, now).map((CookSession s) => s.id).toList();
      final String? newest = newestOpen(sessions, now)?.id;
      if (jsonEncode(listed) != jsonEncode(r['listed']) || newest != r['newest']) {
        bad.add('${jsonEncode(r)} -> $listed $newest');
      }
    }
    expect(bad, isEmpty);
  });

  test('stuck: Stuck.isStuck', () {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'stuck')) {
      final List<Object?> r = row! as List<Object?>;
      final CookProgress p = CookProgress('u', 'Bob', 1, 5, r[0]! as bool, r[1]! as int);
      final int? after = r[3] as int?;
      final bool got = after == null ? Stuck.isStuck(p, r[2]! as int) : Stuck.isStuck(p, r[2]! as int, after: after);
      if (got != r[4]) bad.add('$r -> $got');
    }
    expect(bad, isEmpty);
  });

  test('writer: ProgressWriter traces under virtual time', () {
    final List<String> bad = <String>[];
    int scripts = 0;
    for (final Object? row in rows(data, 'writer')) {
      final Map<String, Object?> r = row! as Map<String, Object?>;
      final int latency = r['latency']! as int;
      final List<String> log = <String>[];
      runTest((VirtualTime time) {
        bool fail = false;
        final ProgressWriter w = ProgressWriter(r['name']! as String, (ProgressUpdate u) async {
          final bool f = fail;
          log.add('${time.currentTime}:try:$u');
          if (latency > 0) await Future<void>.delayed(Duration(milliseconds: latency));
          if (f) throw StateError('offline');
          log.add('${time.currentTime}:ok:$u');
        }, debounceMillis: r['debounce']! as int);
        for (final Object? o in r['ops']! as List<Object?>) {
          final List<Object?> op = o! as List<Object?>;
          switch (op[0]) {
            case 'step':
              w.step(op[1]! as int, op[2]! as int);
            case 'start':
              w.start(op[1]! as int, op[2]! as int);
            case 'done':
              w.done(op[1]! as int);
            case 'flush':
              w.flush();
            case 'adv':
              time.advanceTimeBy(op[1]! as int);
            case 'cur':
              time.runCurrent();
            case 'fail':
              fail = op[1] == 1;
            default:
              throw StateError('unknown op $op');
          }
        }
        time.advanceTimeBy(60000);
        time.runCurrent();
      });
      scripts++;
      if (jsonEncode(log) != jsonEncode(r['log'])) {
        bad.add('${jsonEncode(r['ops'])} (debounce ${r['debounce']}, latency $latency)\n  got  $log\n  want ${r['log']}');
      }
    }
    expect(bad, isEmpty);
    expect(scripts, 300);
  });

  test('fake: FakeCookTogetherRemote traces', () async {
    final List<String> bad = <String>[];
    for (final Object? row in rows(data, 'fake')) {
      final Map<String, Object?> r = row! as Map<String, Object?>;
      String? me = 'ann';
      int now = t0;
      final FakeCookTogetherRemote remote = FakeCookTogetherRemote(
        now: () => now,
        currentUid: () => me,
        isGroupOwner: (String g, String uid) => (g == 'g1' && uid == 'ann') || (g == 'g2' && uid == 'bob'),
        isGroupMember: (_, String uid) => uid != 'dan',
      );
      final List<String> log = <String>[];
      final List<AutoCloseable> handles = <AutoCloseable>[];
      Future<void> res(Future<String> Function() call) async {
        try {
          log.add('ok:${await call()}');
        } on CookTogetherException catch (e) {
          log.add('err:${e.message}');
        } on Object catch (e) {
          log.add('THROW:${e.runtimeType}');
        }
      }

      void Function(Exception) onError(int k) => (Exception e) => log.add('L$k:err:${(e as CookTogetherException).message}');

      for (final Object? o in r['ops']! as List<Object?>) {
        final List<Object?> op = o! as List<Object?>;
        switch (op[0]) {
          case 'me':
            me = op[1] as String?;
          case 'now':
            now += op[1]! as int;
          case 'start':
            await res(() => remote.startSession(
                op[1]! as String, op[2]! as String, soup, op[3]! as String, op[4]! as String, now + (op[5]! as int)));
          case 'end':
            await res(() async {
              await remote.endSession(op[1]! as String, op[2]! as String);
              return 'ended';
            });
          case 'write':
            await res(() async {
              await remote.writeProgress(op[1]! as String, op[2]! as String, op[3]! as String,
                  ProgressUpdate(op[4]! as String, op[5]! as int, op[6]! as int, op[7]! as bool));
              return 'written';
            });
          case 'listenOpen':
            final int k = handles.length;
            handles.add(remote.listenOpenSessions(
              op[1]! as String,
              (List<CookSession> it) => log.add(
                  'L$k:open:${kotlinToString(it.map((CookSession s) => '${s.id}/${s.status}/${s.endsAt - t0}').toList())}'),
              onError(k),
            ));
          case 'listenOne':
            final int k = handles.length;
            handles.add(remote.listenSession(
              op[1]! as String,
              op[2]! as String,
              (CookSession? s) => log.add('L$k:one:${s == null ? 'null' : '${s.id}/${s.status}'}'),
              onError(k),
            ));
          case 'listenProgress':
            final int k = handles.length;
            handles.add(remote.listenProgress(
              op[1]! as String,
              op[2]! as String,
              (List<CookProgress> it) => log.add('L$k:prog:${kotlinToString(it)}'),
              onError(k),
            ));
          case 'close':
            final int k = op[1]! as int;
            if (k < handles.length) {
              handles[k].close();
              log.add('closed L$k');
            }
          case 'seedProgress':
            remote.seedProgress(op[1]! as String, op[2]! as String,
                CookProgress(op[3]! as String, op[4]! as String, op[5]! as int, op[6]! as int, op[7]! as bool, op[8]! as int));
          default:
            throw StateError('unknown op $op');
        }
      }
      log.add('sessions:${kotlinToString(remote.allSessions().map((CookSession s) => '${s.groupId}/${s.id}/${s.status}/${s.startedAt - t0}/${s.endsAt - t0}').toList())}');
      log.add('writes:${kotlinToString(remote.progressWrites.map(((String, ProgressUpdate) w) => '${w.$1}=${w.$2}').toList())}');
      if (jsonEncode(log) != jsonEncode(r['log'])) {
        bad.add('${jsonEncode(r['ops'])}\n  got  $log\n  want ${r['log']}');
      }
    }
    expect(bad, isEmpty);
  });
}
