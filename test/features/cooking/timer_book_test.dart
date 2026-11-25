// Twin of the Kotlin TimerBookTest (app/src/test/.../ui/cooking/TimerBookTest.kt): the timer rules on a fake clock,
// tap starts at once, no duplicates, +1 / +5 min before, during and after. Then Todd's -1 min (not in Kotlin).
import 'package:coquina/features/cooking/timers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int nowMs;
  late TimerBook book;

  setUp(() {
    nowMs = 1000000;
    book = TimerBook(now: () => nowMs);
  });

  test('tapStartsImmediately', () {
    final TimerStart r = book.start('Roast', 35 * 60);
    expect(r.alreadyRunning, isFalse);
    expect(book.timers.value.length, 1);
    expect(r.timer.endsAtMillis, nowMs + 35 * 60000);
    expect(r.timer.remainingSeconds(nowMs), 35 * 60);
  });

  test('secondTapOnSameLabelShowsTheRunningOneInsteadOfDuplicating', () {
    final TimerStart first = book.start('Roast', 35 * 60);
    nowMs += 10000;
    final TimerStart again = book.start('roast', 35 * 60);
    expect(again.alreadyRunning, isTrue);
    expect(again.timer.id, first.timer.id);
    expect(book.timers.value.length, 1);
    // A different label is its own timer.
    book.start('Simmer', 5 * 60);
    expect(book.timers.value.length, 2);
  });

  test('aFinishedTimerWithTheSameLabelIsReplacedNotKept', () {
    final TimerStart first = book.start('Simmer', 60);
    nowMs += 61000;
    final TimerStart second = book.start('Simmer', 60);
    expect(second.alreadyRunning, isFalse);
    expect(second.replacedFinishedIds, <String>[first.timer.id]);
    expect(book.timers.value.map((KitchenTimer it) => it.id).toList(), <String>[second.timer.id]);
  });

  test('addBeforeStartIsAddedWhenItStarts', () {
    expect(book.addPending('o:1:9', 60), 60);
    expect(book.addPending('o:1:9', 300), 360);
    final TimerStart r = book.start('Roast', 35 * 60, pendingKey: 'o:1:9');
    expect(r.timer.totalSeconds, 35 * 60 + 360);
    expect(r.timer.endsAtMillis, nowMs + (35 * 60 + 360) * 1000);
    expect(book.pendingSeconds('o:1:9'), 0); // used up
    expect(book.pending.value, isEmpty);
  });

  test('addWhileRunningExtendsEndsAt', () {
    final TimerStart r = book.start('Roast', 10 * 60);
    nowMs += 4 * 60000;
    final TimerAdd add = book.addTime(r.timer.id, 5 * 60)!;
    expect(add.restarted, isFalse);
    expect(add.timer.endsAtMillis, r.timer.endsAtMillis + 5 * 60000);
    expect(add.timer.totalSeconds, 15 * 60);
    expect(add.timer.remainingSeconds(nowMs), 11 * 60);
  });

  test('addAfterItEndedRestartsWithJustTheAddedTime', () {
    final TimerStart r = book.start('Bake', 12 * 60);
    nowMs += 13 * 60000;
    expect(book.markDone(r.timer.id), isTrue);
    expect(book.timers.value.single.isFinished(nowMs), isTrue);
    final TimerAdd add = book.addTime(r.timer.id, 60)!;
    expect(add.restarted, isTrue);
    expect(add.timer.id, r.timer.id); // same chip, back to counting
    expect(add.timer.done, isFalse);
    expect(add.timer.isFinished(nowMs), isFalse);
    expect(add.timer.remainingSeconds(nowMs), 60);
  });

  test('aStaleAlarmCannotCutAnExtendedTimerShort', () {
    final TimerStart r = book.start('Rest', 60);
    nowMs += 50000;
    book.addTime(r.timer.id, 300);
    nowMs += 10000; // the original end: the old alarm may still fire
    expect(book.markDone(r.timer.id), isFalse);
    expect(book.timers.value.single.isFinished(nowMs), isFalse);
  });

  test('addToUnknownTimerIsNullAndClearEmptiesEverything', () {
    expect(book.addTime('nope', 60), isNull);
    book.start('A', 60);
    book.addPending('k', 60);
    book.clear();
    expect(book.timers.value, isEmpty);
    expect(book.pending.value, isEmpty);
  });

  test('durationsRead', () {
    expect(duration(35 * 60), '35 min');
    expect(duration(75 * 60), '1 hr 15 min');
    expect(duration(120 * 60), '2 hr');
    expect(duration(90), '1:30');
    expect(clock(4210), isNot(''));
    expect(clock(4210), '1:10:10');
  });

  test('twoStepsWithTheSameVerbAreTwoTimers', () {
    final TimerStart first = book.start('Cook', 10 * 60, pendingKey: 'o:1:4', stepNumber: 2);
    expect(first.timer.label, 'Cook');
    final TimerStart second = book.start('Cook', 5 * 60, pendingKey: 'o:3:0', stepNumber: 4);
    expect(second.alreadyRunning, isFalse, reason: "a different step's cook timer starts");
    expect(second.timer.label, 'Cook (step 4)');
    expect(book.timers.value.length, 2);
    expect(book.runningWithKey('o:1:4')?.id, first.timer.id);
    expect(book.runningWithKey('o:3:0')?.id, second.timer.id);
    // The same step tapped again finds its own timer.
    final TimerStart again = book.start('Cook', 5 * 60, pendingKey: 'o:3:0', stepNumber: 4);
    expect(again.alreadyRunning, isTrue);
    expect(again.timer.id, second.timer.id);
  });

  test('aFinishedKeyedTimerIsReplacedByItsOwnStepOnly', () {
    final TimerStart a = book.start('Bake', 60, pendingKey: 'o:0:0', stepNumber: 1);
    final TimerStart b = book.start('Bake', 600, pendingKey: 'o:2:0', stepNumber: 3);
    nowMs += 61000;
    final TimerStart again = book.start('Bake', 60, pendingKey: 'o:0:0', stepNumber: 1);
    expect(again.replacedFinishedIds, <String>[a.timer.id]);
    expect(book.timers.value.any((KitchenTimer it) => it.id == b.timer.id), isTrue);
  });

  // ---------------------------------------------------------------- Todd's change 1: -1 min (not in Kotlin)

  test('minusOneWhileRunningTakesAMinuteOff', () {
    final TimerStart r = book.start('Roast', 10 * 60);
    nowMs += 60000;
    final TimerTake take = book.takeTime(r.timer.id, 60)!;
    expect(take.stopped, isFalse);
    expect(take.timer.endsAtMillis, r.timer.endsAtMillis - 60000);
    expect(take.timer.totalSeconds, 9 * 60);
    expect(take.timer.remainingSeconds(nowMs), 8 * 60);
  });

  test('minusOneNeverGoesBelowZero_itStopsAtZeroAsDone_notCancelled', () {
    final TimerStart r = book.start('Rest', 5 * 60);
    nowMs += 4 * 60000 + 30000; // 30 s left
    final TimerTake take = book.takeTime(r.timer.id, 60)!;
    expect(take.stopped, isTrue);
    expect(take.timer.remainingSeconds(nowMs), 0);
    expect(take.timer.done, isTrue);
    expect(book.timers.value.single.id, r.timer.id, reason: 'still listed, as done (+1 / +5 / Dismiss)');
    expect(book.timers.value.single.isFinished(nowMs), isTrue);
    // A finished timer has nothing left to take off.
    expect(book.takeTime(r.timer.id, 60), isNull);
    // And +1 restarts it, as after a ring.
    expect(book.addTime(r.timer.id, 60)!.restarted, isTrue);
  });

  test('minusOneBeforeStartNeverMakesATimerUnderAMinute', () {
    expect(book.takePending('o:1:9', 60, 3 * 60), -60);
    expect(book.takePending('o:1:9', 60, 3 * 60), -120);
    expect(book.takePending('o:1:9', 60, 3 * 60), -120, reason: '3 min - 2 = 1 min: the floor');
    final TimerStart r = book.start('Simmer', 3 * 60, pendingKey: 'o:1:9');
    expect(r.timer.totalSeconds, 60);
    // A step time of a minute or less cannot be shortened at all.
    expect(book.takePending('o:2:0', 60, 45), 0);
    // +1 after -1 comes back up.
    book.takePending('o:3:0', 60, 600);
    book.takePending('o:3:0', 60, 600);
    expect(book.addPending('o:3:0', 60), -60);
    expect(book.addPending('o:3:0', 300), 240);
  });

  test('minusOneOnUnknownTimerIsNull', () => expect(book.takeTime('nope', 60), isNull));
}
