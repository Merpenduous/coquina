// Port of domain/src/test/.../cooktogether/CookTogetherTest.kt (16 tests, same names, inputs and expected values),
// plus Dart-only groups whose names start with 'Dart:'.
//
// The Kotlin ProgressWriter tests run under kotlinx-coroutines-test's virtual time (runTest, advanceTimeBy,
// runCurrent). Here they run under virtual_time.dart, which gives Dart Timers and microtasks the same scheduling rules,
// so every step of the Kotlin test is kept as written and nothing waits in real time.
import 'dart:async';
import 'dart:io';

import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/cooktogether/fake_cook_together_remote.dart';
import 'package:coquina/domain/cooktogether/progress_writer.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

import '../virtual_time.dart';

const int t0 = 1700000000000;

CookSession session({
  CookSessionStatus status = CookSessionStatus.open,
  int startedAt = t0,
  int endsAt = t0 + CookTogetherLimits.sessionMillis,
}) =>
    CookSession('s1', 'g1', 'r1', const SessionRecipe('Soup', 4, <String>['1 onion'], <String>['Chop', 'Simmer', 'Blend']),
        'ann', 'Ann', startedAt, endsAt, status);

/// Kotlin `runCatching { ... }.isFailure` for a suspend call.
Future<bool> isFailure(Future<Object?> Function() call) async {
  try {
    await call();
    return false;
  } on Object {
    return true;
  }
}

void main() {
  group('CookTogetherTest', () {
    // ---------------------------------------------------------------- progress writer (debounce)

    test('stepChangesWithinTheWindowCoalesceIntoOneWriteOfTheLatest', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add, debounceMillis: 1000);
        w.step(1, 5);
        time.advanceTimeBy(300);
        w.step(2, 5);
        time.advanceTimeBy(300);
        w.step(3, 5);
        time.runCurrent();
        expect(writes.isEmpty, isTrue, reason: 'nothing before the quiet second');
        time.advanceTimeBy(1001);
        time.runCurrent();
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Bob', 3, 5, false)]);
      });
    });

    test('separatedChangesEachWriteAndUnchangedIsNotRewritten', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add, debounceMillis: 1000);
        w.step(1, 5);
        time.advanceTimeBy(1100);
        time.runCurrent();
        w.step(2, 5);
        time.advanceTimeBy(1100);
        time.runCurrent();
        w.step(2, 5); // same as the last write: skipped
        time.advanceTimeBy(1100);
        time.runCurrent();
        expect(writes.map((ProgressUpdate it) => it.step).toList(), <int>[1, 2]);
      });
    });

    test('startWritesAtOnce', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add, debounceMillis: 1000);
        w.start(0, 4);
        time.runCurrent();
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Bob', 0, 4, false)]);
      });
    });

    test('flushSendsWhatIsWaitingWithoutWaiting', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add, debounceMillis: 1000);
        w.step(2, 5);
        w.flush();
        time.runCurrent();
        expect(writes.map((ProgressUpdate it) => it.step).toList(), <int>[2]);
        time.advanceTimeBy(2000);
        time.runCurrent();
        expect(writes.length, 1, reason: 'the cancelled timer writes nothing more');
        w.flush();
        time.runCurrent();
        expect(writes.length, 1, reason: 'nothing waiting: no write');
      });
    });

    test('doneWritesAtOnceCancelsThePendingStepAndStaysDone', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add, debounceMillis: 1000);
        w.step(2, 5);
        w.done(5);
        time.runCurrent();
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Bob', 5, 5, true)]);
        time.advanceTimeBy(2000);
        time.runCurrent();
        expect(writes.length, 1);
        w.step(4, 5);
        time.advanceTimeBy(1100);
        time.runCurrent();
        expect(writes.last.done, isTrue, reason: 'done is kept after going back a step');
        expect(writes.last.step, 4);
      });
    });

    test('aFailedWriteIsRetriedByTheNextIdenticalUpdate', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        bool fail = true;
        final ProgressWriter w = ProgressWriter('Bob', (ProgressUpdate it) {
          // Kotlin `error("offline")`: an IllegalStateException.
          if (fail) throw StateError('offline');
          writes.add(it);
        }, debounceMillis: 1000);
        w.start(1, 3);
        time.runCurrent();
        fail = false;
        w.start(1, 3);
        time.runCurrent();
        expect(writes.map((ProgressUpdate it) => it.step).toList(), <int>[1]);
      });
    });

    test('updatesAreClampedToWhatTheRulesAccept', () {
      final ProgressUpdate b = ProgressUpdate('  ${'n' * 100}', 300, 250, false).bounded();
      expect(b.name.length, 60);
      expect(b.totalSteps, 200);
      expect(b.step, 200);
      expect(const ProgressUpdate('x', -3, 4, false).bounded().step, 0);
      expect(const ProgressUpdate('  ', 0, 1, false).bounded().name, 'Cook');
    });

    // ---------------------------------------------------------------- stuck

    test('stuckAfterFiveQuietMinutesUnlessDone', () {
      const CookProgress p = CookProgress('bob', 'Bob', 1, 5, false, t0);
      expect(Stuck.isStuck(p, t0 + 4 * 60000), isFalse);
      expect(Stuck.isStuck(p, t0 + 5 * 60000 - 1), isFalse);
      expect(Stuck.isStuck(p, t0 + 5 * 60000), isTrue);
      expect(Stuck.isStuck(p, t0 + 30 * 60000), isTrue);
      expect(Stuck.isStuck(p.copyWith(done: true), t0 + 30 * 60000), isFalse, reason: 'done is never stuck');
      expect(Stuck.isStuck(p.copyWith(updatedAt: 0), t0), isFalse, reason: 'no time yet');
    });

    test('progressLabelAndFraction', () {
      expect(const CookProgress('b', 'Bob', 1, 5, false, t0).label, 'Step 2 of 5');
      expect(const CookProgress('b', 'Bob', 5, 5, false, t0).label, 'Step 5 of 5'); // on the made-it page
      expect(const CookProgress('b', 'Bob', 5, 5, true, t0).label, 'Done');
      expect(const CookProgress('b', 'Bob', 1, 5, false, t0).fraction, closeTo(0.4, 0.001));
      expect(const CookProgress('b', 'Bob', 0, 5, true, t0).fraction, closeTo(1.0, 0.001));
    });

    // ---------------------------------------------------------------- host vs cook on the card

    test('hostStartsCooksJoin', () {
      final CookSession open = session();
      expect(CookTogetherCard.of(true, null, t0), CookTogetherCard.hostCanStart);
      expect(CookTogetherCard.of(true, open, t0 + 1), CookTogetherCardHostRunning(open));
      expect(CookTogetherCard.of(false, open, t0 + 1), CookTogetherCardCookCanJoin(open));
      expect(CookTogetherCard.of(false, null, t0), CookTogetherCard.cookWaiting);
    });

    test('anExpiredOrEndedSessionIsNotJoinable', () {
      const int late = t0 + CookTogetherLimits.sessionMillis;
      expect(CookTogetherCard.of(false, session(), late), CookTogetherCard.cookWaiting);
      expect(CookTogetherCard.of(true, session(), late), CookTogetherCard.hostCanStart);
      expect(CookTogetherCard.of(false, session(status: CookSessionStatus.ended), t0 + 1), CookTogetherCard.cookWaiting);
      // A client endsAt beyond 6 h is ignored: startedAt + 6 h is the hard stop.
      expect(session(endsAt: t0 + 48 * 3600000).isOpen(late), isFalse);
    });

    test('listedSessionsDropsEndedAndPastEndsAt_soANeverEndedSessionIsNotDownloadedForever', () {
      final CookSession live = session();
      final CookSession ended = session(status: CookSessionStatus.ended).copyWith(id: 'e');
      final CookSession stale = session(startedAt: t0 - 48 * 3600000, endsAt: t0 - 42 * 3600000).copyWith(id: 'old');
      expect(listedSessions(<CookSession>[live, ended, stale], t0 + 100).map((CookSession it) => it.id).toList(),
          <String>['s1']);
      final FakeCookTogetherRemote fake = FakeCookTogetherRemote(now: () => t0 + 100);
      fake.seedSession(stale.copyWith(groupId: 'g1'));
      fake.seedSession(live);
      List<String> seen = <String>[];
      fake.listenOpenSessions('g1', (List<CookSession> it) => seen = it.map((CookSession s) => s.id).toList(), (_) {});
      expect(seen, <String>['s1']);
    });

    test('newestOpenPicksTheLatestLiveSession', () {
      final CookSession a = session().copyWith(id: 'a', startedAt: t0);
      final CookSession b = session().copyWith(id: 'b', startedAt: t0 + 10);
      final CookSession ended = session(status: CookSessionStatus.ended).copyWith(id: 'c', startedAt: t0 + 20);
      expect(newestOpen(<CookSession>[a, b, ended], t0 + 100)?.id, 'b');
      expect(newestOpen(<CookSession>[ended], t0 + 100), isNull);
    });

    // ---------------------------------------------------------------- snapshot

    test('snapshotIsBoundedAndRoundTripsForCookMode', () {
      final Recipe recipe = Recipe(
        'r1',
        '  ${'T' * 300}',
        servings: 4,
        ingredients: <Ingredient>[
          for (int it = 1; it <= 200; it++) Ingredient('$it cups flour'),
          const Ingredient('   '),
        ],
        steps: <Step>[for (int it = 1; it <= 250; it++) Step('Step $it ${'x' * 2000}')],
      );
      final SessionRecipe s = SessionRecipe.from(recipe);
      expect(s.title.length, CookTogetherLimits.titleMax);
      expect(s.ingredients.length, CookTogetherLimits.maxIngredients);
      expect(s.steps.length, CookTogetherLimits.maxSteps);
      expect(s.steps.every((String it) => it.length <= CookTogetherLimits.lineMax), isTrue);
      final Recipe back = s.toRecipe('ct_g_s');
      expect(back.id, 'ct_g_s');
      expect(back.servings, 4);
      expect(back.steps.length, 200);
      expect(back.ingredients.first.raw, '1 cups flour');
      expect(back.ingredients.first.amount != null, isTrue, reason: 'amounts parse again so scaling works');
    });

    test('savedRecipeIdIsOnePerSession', () {
      expect(CookTogetherIds.savedRecipeId('g1', 's1'), 'ct_g1_s1');
      expect(CookTogetherIds.savedRecipeId('g1', 's1') == CookTogetherIds.savedRecipeId('g1', 's2'), isFalse);
    });

    // ---------------------------------------------------------------- the fake follows the rules

    test('fakeRemoteEnforcesHostAndOwnProgress', () async {
      String? me = 'bob';
      final FakeCookTogetherRemote remote =
          FakeCookTogetherRemote(now: () => t0, currentUid: () => me, isGroupOwner: (_, String uid) => uid == 'ann');
      const SessionRecipe snap = SessionRecipe('Soup', null, <String>[], <String>['a', 'b']);
      final bool refused = await isFailure(() => remote.startSession('g1', 'r1', snap, 'bob', 'Bob', t0 + 1));
      expect(refused, isTrue);
      me = 'ann';
      final String id = await remote.startSession('g1', 'r1', snap, 'ann', 'Ann', t0 + CookTogetherLimits.sessionMillis);
      me = 'bob';
      expect(
        await isFailure(() => remote.writeProgress('g1', id, 'cat', const ProgressUpdate('Cat', 0, 2, false))),
        isTrue,
      );
      await remote.writeProgress('g1', id, 'bob', const ProgressUpdate('Bob', 1, 2, false));
      expect(await isFailure(() => remote.endSession('g1', id)), isTrue);
      me = 'ann';
      await remote.endSession('g1', id);
      me = 'bob';
      expect(
        await isFailure(() => remote.writeProgress('g1', id, 'bob', const ProgressUpdate('Bob', 2, 2, true))),
        isTrue,
      );
    });
  });

  // ==================================================================================================================
  // Dart-only checks (not in CookTogetherTest.kt).
  // ==================================================================================================================

  group('Dart: limits and names', () {
    test('the limits are the Kotlin values, ints throughout', () {
      expect(CookTogetherLimits.sessionHours, 6);
      expect(CookTogetherLimits.sessionMillis, 21600000);
      expect(CookTogetherLimits.stuckMillis, 300000);
      expect(CookTogetherLimits.debounceMillis, 1000);
      expect(CookTogetherLimits.maxSteps, 200);
      expect(CookTogetherLimits.maxIngredients, 150);
      expect(CookTogetherLimits.titleMax, 200);
      expect(CookTogetherLimits.lineMax, 1000);
      expect(CookTogetherLimits.nameMax, 60);
      expect(CookTogetherLimits.recipeIdMax, 100);
      expect(CookTogetherLimits.servingsMax, 1000);
    });

    test('CookSessionStatus keeps Kotlin wire values and names', () {
      expect(CookSessionStatus.open.wire, 'open');
      expect(CookSessionStatus.ended.wire, 'ended');
      expect(CookSessionStatus.fromWire('open'), CookSessionStatus.open);
      expect(CookSessionStatus.fromWire('ended'), CookSessionStatus.ended);
      expect(CookSessionStatus.fromWire('OPEN'), isNull);
      expect(CookSessionStatus.fromWire(null), isNull);
      expect(CookSessionStatus.open.toString(), 'OPEN');
      expect(CookSessionStatus.ended.toString(), 'ENDED');
    });

    test('CookTogetherException is an Exception with its message', () {
      final CookTogetherException e = CookTogetherException('Sign in first.');
      expect(e, isA<Exception>());
      expect(e.message, 'Sign in first.');
    });

    test('the card constructors and data objects compare like Kotlin', () {
      final CookSession s = session();
      expect(const CookTogetherCard.hostRunning(_s1), const CookTogetherCardHostRunning(_s1));
      expect(CookTogetherCard.cookCanJoin(s), CookTogetherCardCookCanJoin(s));
      expect(CookTogetherCardHostRunning(s) == CookTogetherCardCookCanJoin(s), isFalse);
      expect(const CookTogetherCardHostCanStart(), CookTogetherCard.hostCanStart);
      expect(const CookTogetherCardCookWaiting(), CookTogetherCard.cookWaiting);
      expect(CookTogetherCard.hostCanStart == CookTogetherCard.cookWaiting, isFalse);
    });
  });

  // The rules file is shared with the Kotlin app; a limit that drifts from it makes every write of that shape fail on
  // the live server.
  final File rulesFile = File(File('firebase/firestore.rules').existsSync() ? 'firebase/firestore.rules' : '../firebase/firestore.rules');
  test('Dart: the limits and shapes match firestore.rules (Cook Together)', () {
    final String all = rulesFile.readAsStringSync().replaceAll('\r', '');
    final int from = all.indexOf('function cookRecipeOk');
    final int to = all.indexOf('// ------------------------------------------------------------------ meal trains');
    expect(from, greaterThan(0));
    expect(to, greaterThan(from));
    final String rules = all.substring(from, to);
    bool has(String s) => rules.contains(s);

    expect(has('r.title.size() <= ${CookTogetherLimits.titleMax}'), isTrue);
    expect(has('r.servings >= 1 && r.servings <= ${CookTogetherLimits.servingsMax}'), isTrue);
    expect(has('r.ingredients.size() <= ${CookTogetherLimits.maxIngredients}'), isTrue);
    expect(has('r.steps.size() <= ${CookTogetherLimits.maxSteps}'), isTrue);
    expect(has('d.recipeId.size() <= ${CookTogetherLimits.recipeIdMax}'), isTrue);
    expect(has('d.hostName.size() <= ${CookTogetherLimits.nameMax}'), isTrue);
    expect(has('d.name.size() <= ${CookTogetherLimits.nameMax}'), isTrue);
    expect(has('d.totalSteps <= ${CookTogetherLimits.maxSteps}'), isTrue);
    expect(has("request.time < s.startedAt + duration.value(${CookTogetherLimits.sessionHours}, 'h')"), isTrue);
    // endsAt must land 350..370 minutes after server time; the app's 6 h sits in the middle of that window.
    final int lo = int.parse(RegExp(r"d\.endsAt >= request\.time \+ duration\.value\((\d+), 'm'\)").firstMatch(rules)!.group(1)!);
    final int hi = int.parse(RegExp(r"d\.endsAt <= request\.time \+ duration\.value\((\d+), 'm'\)").firstMatch(rules)!.group(1)!);
    expect(lo <= CookTogetherLimits.sessionMillis ~/ 60000 && CookTogetherLimits.sessionMillis ~/ 60000 <= hi, isTrue,
        reason: '$lo..$hi minutes');
    expect(has("d.status == '${CookSessionStatus.open.wire}'"), isTrue);
    expect(has("request.resource.data.status == '${CookSessionStatus.ended.wire}'"), isTrue);
    expect(has("s.status == '${CookSessionStatus.open.wire}'"), isTrue);
    // Exact key sets: the progress doc is ProgressUpdate's four fields plus the server's updatedAt.
    final List<String> keySets = RegExp(r'let keys = \[([^\]]*)\]')
        .allMatches(rules)
        .map((RegExpMatch m) => m.group(1)!.replaceAll(RegExp(r"[\s']"), ''))
        .toList();
    expect(keySets, <String>[
      'recipeId,recipe,hostUid,hostName,startedAt,endsAt,status',
      'name,step,totalSteps,done,updatedAt',
    ]);
    expect(has("r.keys().hasOnly(['title', 'servings', 'ingredients', 'steps'])"), isTrue);
  }, skip: rulesFile.existsSync() ? false : 'firestore.rules not found at ${rulesFile.absolute.path}');

  group('Dart: SessionRecipe and the data classes', () {
    test('a blank title becomes Recipe; servings outside 1..1000 become null; blank lines are dropped', () {
      for (final (int? given, int? kept) in <(int?, int?)>[(null, null), (0, null), (1, 1), (1000, 1000), (1001, null), (-4, null)]) {
        final SessionRecipe s = SessionRecipe.from(Recipe('r', ' \t ', servings: given));
        expect(s.title, 'Recipe');
        expect(s.servings, kept, reason: '$given');
      }
      final SessionRecipe s = SessionRecipe.from(const Recipe('r', ' Soup ', ingredients: <Ingredient>[
        Ingredient(' 1 onion '),
        Ingredient(''),
        Ingredient('\t'),
      ], steps: <Step>[
        Step(' Chop '),
        Step('\n'),
      ]));
      expect(s, const SessionRecipe('Soup', null, <String>['1 onion'], <String>['Chop']));
      expect(() => s.ingredients.add('x'), throwsUnsupportedError);
    });

    test('toRecipe keeps the lines and parses them again', () {
      const SessionRecipe s = SessionRecipe('Soup', 2, <String>['2 cups water', 'salt to taste'], <String>['Boil']);
      final Recipe r = s.toRecipe('ct_g_s');
      expect(r.title, 'Soup');
      expect(r.servings, 2);
      expect(r.ingredients.map((Ingredient it) => it.raw).toList(), <String>['2 cups water', 'salt to taste']);
      expect(r.ingredients.first.amount, const Amount(2.0));
      expect(r.ingredients.first.unit, MeasureUnit.cup);
      expect(r.steps.map((Step it) => it.text).toList(), <String>['Boil']);
      expect(r.boxId, myBox);
    });

    test('equality and copyWith', () {
      expect(session(), session());
      expect(session().hashCode, session().hashCode);
      expect(session() == session(status: CookSessionStatus.ended), isFalse);
      expect(session().copyWith(), session());
      const SessionRecipe r = SessionRecipe('Soup', 4, <String>['a'], <String>['b']);
      expect(r.copyWith(servings: null).servings, isNull);
      expect(r.copyWith().servings, 4);
      expect(const CookProgress('b', 'Bob', 1, 5, false, t0).copyWith(step: 2),
          const CookProgress('b', 'Bob', 2, 5, false, t0));
      expect(const ProgressUpdate('Bob', 1, 5, false).copyWith(done: true), const ProgressUpdate('Bob', 1, 5, true));
      expect(session().closesAt, t0 + CookTogetherLimits.sessionMillis);
      expect(session(endsAt: t0 + 1).closesAt, t0 + 1);
      expect(session().totalSteps, 3);
      expect(session().isHost('ann'), isTrue);
      expect(session().isHost('bob'), isFalse);
      expect(session().isHost(null), isFalse);
    });

    test('labels and fractions at the edges', () {
      expect(const CookProgress('b', 'Bob', 0, 0, false, t0).label, 'Getting started');
      expect(const CookProgress('b', 'Bob', 0, -1, false, t0).fraction, 0.0);
      expect(const CookProgress('b', 'Bob', 9, 5, false, t0).fraction, 1.0);
      expect(const CookProgress('b', 'Bob', -9, 5, false, t0).fraction, 0.0);
      // Float, as on the JVM: 0.4f widened to a double.
      expect(const CookProgress('b', 'Bob', 1, 5, false, t0).fraction, 0.4000000059604645);
      expect(const CookProgress('b', 'Bob', 0, 3, false, t0).fraction, 0.3333333432674408);
    });
  });

  group('Dart: the fake follows the rules', () {
    test('only the host listens to progress; others get onError and a no-op handle', () async {
      String? me = 'ann';
      final FakeCookTogetherRemote remote =
          FakeCookTogetherRemote(now: () => t0, currentUid: () => me, isGroupOwner: (_, String uid) => uid == 'ann');
      final String id = await remote.startSession(
          'g1', 'r1', const SessionRecipe('Soup', null, <String>[], <String>['a', 'b']), 'ann', 'Ann', t0 + 99 * 3600000);
      expect(remote.session('g1', id)!.endsAt, t0 + CookTogetherLimits.sessionMillis, reason: 'capped at start + 6 h');
      expect(id, 's1');

      me = 'bob';
      final List<Exception> errors = <Exception>[];
      final List<List<CookProgress>> bobSees = <List<CookProgress>>[];
      remote.listenProgress('g1', id, bobSees.add, errors.add).close();
      expect(bobSees, isEmpty);
      expect(errors.single, isA<CookTogetherException>());

      me = 'ann';
      final List<List<CookProgress>> annSees = <List<CookProgress>>[];
      final AutoCloseable handle = remote.listenProgress('g1', id, annSees.add, errors.add);
      me = 'bob';
      await remote.writeProgress('g1', id, 'bob', ProgressUpdate('  ${'B' * 70}  ', 9, 2, false));
      expect(annSees.length, 2);
      expect(annSees.last.single, CookProgress('bob', 'B' * 60, 2, 2, false, t0));
      expect(remote.progressWrites.single, ('bob', ProgressUpdate('B' * 60, 2, 2, false)));
      handle.close();
      await remote.writeProgress('g1', id, 'bob', const ProgressUpdate('Bob', 1, 2, false));
      expect(annSees.length, 2, reason: 'closed');
      expect(remote.progressOf('g1', id), <CookProgress>[const CookProgress('bob', 'Bob', 1, 2, false, t0)]);
    });

    test('listeners follow start, end and seeded changes', () async {
      String? me = 'ann';
      int now = t0;
      final FakeCookTogetherRemote remote = FakeCookTogetherRemote(
          now: () => now, currentUid: () => me, isGroupOwner: (_, String uid) => uid == 'ann');
      final List<List<String>> open = <List<String>>[];
      final List<CookSessionStatus?> one = <CookSessionStatus?>[];
      remote.listenOpenSessions('g1', (List<CookSession> it) => open.add(it.map((CookSession s) => s.id).toList()), (_) {});
      remote.listenSession('g1', 's1', (CookSession? it) => one.add(it?.status), (_) {});
      expect(open, <List<String>>[<String>[]]);
      expect(one, <CookSessionStatus?>[null]);
      final String id = await remote.startSession(
          'g1', 'r1', const SessionRecipe('Soup', null, <String>[], <String>['a']), 'ann', 'Ann', t0 + 1000);
      expect(open.last, <String>[id]);
      expect(one.last, CookSessionStatus.open);
      me = 'bob';
      expect(await isFailure(() => remote.endSession('g1', id)), isTrue);
      expect(await isFailure(() => remote.endSession('g1', 'nope')), isTrue);
      me = null;
      expect(await isFailure(() => remote.writeProgress('g1', id, 'bob', const ProgressUpdate('Bob', 0, 1, false))), isTrue);
      me = 'ann';
      await remote.endSession('g1', id);
      expect(open.last, <String>[]);
      expect(one.last, CookSessionStatus.ended);
      expect(await isFailure(() => remote.endSession('g1', id)), isTrue, reason: 'already ended');
      // Past endsAt: writes are refused even while the session is still marked open.
      remote.seedSession(session(endsAt: t0 + 10).copyWith(id: 's9'));
      now = t0 + 10;
      me = 'bob';
      expect(await isFailure(() => remote.writeProgress('g1', 's9', 'bob', const ProgressUpdate('Bob', 0, 3, false))), isTrue);
      remote.seedProgress('g1', 's9', const CookProgress('cat', 'Cat', 1, 3, false, t0));
      expect(remote.progressOf('g1', 's9').single.uid, 'cat');
      expect(remote.allSessions().map((CookSession it) => it.id).toList(), <String>[id, 's9']);
      expect(remote.progressWrites, isEmpty);
    });

    test('a member check refuses non-members', () async {
      final FakeCookTogetherRemote remote = FakeCookTogetherRemote(
          now: () => t0, currentUid: () => 'bob', isGroupMember: (_, String uid) => uid != 'bob');
      remote.seedSession(session());
      expect(await isFailure(() => remote.writeProgress('g1', 's1', 'bob', const ProgressUpdate('Bob', 0, 3, false))), isTrue);
    });
  });

  group('Dart: ProgressWriter details', () {
    test('the default debounce is one second', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('Bob', writes.add);
        w.step(1, 5);
        time.advanceTimeBy(1000);
        expect(writes, isEmpty, reason: 'due exactly at 1000: not yet');
        time.runCurrent();
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Bob', 1, 5, false)]);
      });
    });

    test('slow writes run one at a time, in order', () {
      runTest((VirtualTime time) {
        final List<String> log = <String>[];
        final ProgressWriter w = ProgressWriter('Bob', (ProgressUpdate it) async {
          log.add('begin ${it.step} @${time.currentTime}');
          await Future<void>.delayed(const Duration(milliseconds: 500));
          log.add('end ${it.step} @${time.currentTime}');
        });
        w.start(0, 5);
        w.done(5);
        w.start(1, 5);
        time.runCurrent();
        time.advanceTimeBy(2000);
        expect(log, <String>[
          'begin 0 @0',
          'end 0 @500',
          'begin 5 @500',
          'end 5 @1000',
          'begin 1 @1000',
          'end 1 @1500',
        ]);
      });
    });

    test('a write that completes with an error is retried by the next identical update', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        int calls = 0;
        final ProgressWriter w = ProgressWriter('Bob', (ProgressUpdate it) async {
          calls++;
          if (calls == 1) throw CookTogetherException('offline');
          writes.add(it);
        });
        w.done(3);
        time.runCurrent();
        w.done(3);
        time.runCurrent();
        w.done(3);
        time.runCurrent();
        expect(calls, 2);
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Bob', 3, 3, true)]);
      });
    });

    test('updates are bounded before they are compared and written', () {
      runTest((VirtualTime time) {
        final List<ProgressUpdate> writes = <ProgressUpdate>[];
        final ProgressWriter w = ProgressWriter('   ', writes.add);
        w.start(500, 300);
        w.start(999, 200);
        time.runCurrent();
        expect(writes, <ProgressUpdate>[const ProgressUpdate('Cook', 200, 200, false)]);
      });
    });
  });

  group('Dart: virtual time follows kotlinx-coroutines-test', () {
    test('microtasks wait for runCurrent; timers fire strictly before the advance target', () {
      runTest((VirtualTime time) {
        final List<String> log = <String>[];
        scheduleMicrotask(() => log.add('m'));
        Timer(const Duration(milliseconds: 100), () => log.add('t100'));
        final Timer cancelled = Timer(const Duration(milliseconds: 50), () => log.add('t50'));
        expect(log, isEmpty);
        time.runCurrent();
        expect(log, <String>['m']);
        cancelled.cancel();
        expect(cancelled.isActive, isFalse);
        time.advanceTimeBy(100);
        expect(log, <String>['m'], reason: 'due at exactly the target: left for runCurrent');
        expect(time.currentTime, 100);
        time.runCurrent();
        expect(log, <String>['m', 't100']);
        unawaited(Future<void>.delayed(const Duration(milliseconds: 10)).then((_) => log.add('f${time.currentTime}')));
        time.advanceTimeBy(11);
        expect(log.last, 'f110');
        expect(time.pendingTimers, 0);
      });
    });
  });
}

const CookSession _s1 = CookSession('s1', 'g1', 'r1', SessionRecipe('Soup', 4, <String>['1 onion'], <String>['Chop']), 'ann',
    'Ann', t0, t0 + 1, CookSessionStatus.open);
