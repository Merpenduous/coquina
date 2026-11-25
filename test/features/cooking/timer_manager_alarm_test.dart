// Twin of the Kotlin TimerManagerAlarmTest (app/src/test/.../ui/cooking/TimerManagerAlarmTest.kt): +1 / +5 min
// reschedule the real alarm, and "needs a few more minutes" clears the done notification. Robolectric's
// ShadowAlarmManager / ShadowNotificationManager are RecordingTimerAlarms here (notifications granted, as Kotlin's
// setUp grants POST_NOTIFICATIONS); the alarm firing is TimerManager.onAlarm (Kotlin TimerAlarmReceiver.onReceive).
import 'package:coquina/features/cooking/timers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late int nowMs;
  late RecordingTimerAlarms alarms;
  late TimerManager manager;

  setUp(() {
    nowMs = 1700000000000;
    alarms = RecordingTimerAlarms();
    manager = testTimers(alarms: alarms, now: () => nowMs);
  });

  tearDown(() => manager.cancelAll());

  test('addWhileRunningMovesTheAlarm', () {
    final KitchenTimer t = manager.start('Roast', 600).timer;
    expect(alarms.scheduled.length, 1);
    expect(alarms.scheduled.values.single, t.endsAtMillis);

    final TimerAdd added = manager.addTime(t.id, 300)!;
    expect(added.restarted, isFalse);
    expect(alarms.scheduled.length, 1); // replaced, not a second alarm
    expect(alarms.scheduled.values.single, t.endsAtMillis + 300000);
  });

  test('sameLabelTapDoesNotScheduleASecondAlarm', () {
    manager.start('Simmer', 300);
    final TimerStart again = manager.start('Simmer', 300);
    expect(again.alreadyRunning, isTrue);
    expect(alarms.scheduled.length, 1);
    expect(manager.timers.value.length, 1);
  });

  test('addAfterItRangRestartsAndClearsTheNotification', () {
    final KitchenTimer t = manager.start('Bake', 1).timer;
    // Let it end, then deliver the alarm the way AlarmManager would.
    nowMs += 2000;
    manager.onAlarm(t.id, 'Bake');
    expect(manager.timers.value.single.done, isTrue);
    expect(alarms.notifications.length, 1);

    final TimerAdd added = manager.addTime(t.id, 60)!;
    expect(added.restarted, isTrue);
    expect(manager.timers.value.single.done, isFalse);
    expect(alarms.notifications.length, 0);
    expect(alarms.scheduled.length, 1);
  });

  test('cancelAllClearsAlarms', () {
    manager.start('A', 60);
    manager.start('B', 60);
    manager.cancelAll();
    expect(manager.timers.value, isEmpty);
    expect(alarms.scheduled.length, 0);
  });

  // Todd's change 1 (not in Kotlin): -1 min moves the alarm; stopping at 0:00 cancels it and nothing rings.
  test('minusOneMovesTheAlarm_andStoppingAtZeroCancelsItWithoutARing', () {
    final KitchenTimer t = manager.start('Roast', 600).timer;
    manager.takeTime(t.id, 60);
    expect(alarms.scheduled.values.single, t.endsAtMillis - 60000);
    nowMs += 9 * 60000 - 30000;
    expect(manager.takeTime(t.id, 60)!.stopped, isTrue);
    expect(alarms.scheduled, isEmpty);
    expect(alarms.notifications, isEmpty);
    expect((manager.ringer as CountingRinger).rings, 0);
  });
}
