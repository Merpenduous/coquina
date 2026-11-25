// Phase 6: the Dart half of the Android notification backend (features/common/notifications.dart) against a recorded
// `digital.bluegrass.coquina/notifications` channel. The native half (NotificationsChannel.kt, TimerAlarmReceiver.kt,
// MealTrainReminders.kt) is ported from the Kotlin app and checked by the build; what is pinned here is what Dart sends
// and how it reacts: the same calls Kotlin's TimerManager made, the alarm coming back into TimerManager.onAlarm (stale
// "+5 min" alarms still ignored), Kotlin's WorkManager names and texts for the reminders, and the prompt.
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/features/common/notifications.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/features/mealtrain/meal_train_reminders.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel channel = MethodChannel(notificationsChannelName);

/// The phone: answers state() from [state], records every call.
class FakePhone {
  FakePhone() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, _answer);
  }

  final List<MethodCall> calls = <MethodCall>[];
  Map<String, bool> state = <String, bool>{'canNotify': true, 'canScheduleExact': true, 'needsPermission': false};

  /// What a permission prompt changes [state] to.
  Map<String, bool>? afterPrompt;

  Future<Object?> _answer(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'state':
        return state;
      case 'requestPermission':
        if (afterPrompt != null) state = afterPrompt!;
        return state['canNotify'];
      case 'scheduleReminder':
        return true;
    }
    return null;
  }

  List<String> get methods => <String>[for (final MethodCall c in calls) if (c.method != 'state') c.method];

  List<Object?> args(String method) => <Object?>[for (final MethodCall c in calls) if (c.method == method) c.arguments];

  /// The native receiver handing an alarm to Dart (NotificationsChannel.forwardTimerAlarm).
  Future<Object?> ring(String id, String? label) async {
    Object? answer;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      notificationsChannelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall('timerAlarm', <String, Object?>{'id': id, 'label': label})),
      (ByteData? reply) => answer = reply == null ? null : const StandardMethodCodec().decodeEnvelope(reply),
    );
    return answer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone phone;
  late NotificationsBridge bridge;
  int now = 1000000;

  setUp(() {
    now = 1000000;
    phone = FakePhone();
    bridge = NotificationsBridge();
  });

  tearDown(() {
    bridge.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  TimerManager manager() => TimerManager(
        alarms: ChannelTimerAlarms(bridge),
        ringer: ChannelTimerRinger(bridge),
        now: () => now,
      );

  group('cook timers', () {
    test('startExtendCancel_sendKotlinsAlarmCalls', () async {
      final TimerManager t = manager();
      final TimerStart s = t.start('Bake', 600);
      await pumpEventQueue();
      expect(phone.args('scheduleTimer').single,
          <String, Object?>{'id': s.timer.id, 'label': 'Bake', 'endsAt': now + 600 * 1000});
      t.addTime(s.timer.id, 60);
      await pumpEventQueue();
      expect((phone.args('scheduleTimer').last! as Map<Object?, Object?>)['endsAt'], now + 660 * 1000);
      t.cancel(s.timer.id);
      await pumpEventQueue();
      expect(phone.args('cancelTimer').single, <String, Object?>{'id': s.timer.id});
    });

    test('anAlarmFromThePhone_marksTheTimerDone_andPostsTheNotification', () async {
      final TimerManager t = manager();
      final TimerStart s = t.start('Bake', 600);
      now += 600 * 1000;
      expect(await phone.ring(s.timer.id, 'Bake'), isTrue, reason: 'Dart took it, so the receiver does not ring too');
      await pumpEventQueue();
      expect(t.timers.value.single.done, isTrue);
      expect(phone.args('notifyTimer').single, <String, Object?>{'id': s.timer.id, 'label': 'Bake'});
      expect(phone.methods, isNot(contains('ring')));
    });

    test('aStaleAlarmAfterPlusFive_isIgnored', () async {
      final TimerManager t = manager();
      final TimerStart s = t.start('Bake', 600);
      t.addTime(s.timer.id, 300);
      now += 600 * 1000; // the old alarm's time, raced in before the reschedule replaced it
      await phone.ring(s.timer.id, 'Bake');
      await pumpEventQueue();
      expect(t.timers.value.single.done, isFalse);
      expect(phone.methods, isNot(contains('notifyTimer')));
    });

    test('withoutNotifications_theAlarmRingsInTheApp', () async {
      phone.state = <String, bool>{'canNotify': false, 'canScheduleExact': true, 'needsPermission': true};
      await bridge.refresh();
      final TimerManager t = manager();
      expect(t.canNotify(), isFalse);
      final TimerStart s = t.start('Rest', 60);
      now += 60 * 1000;
      await phone.ring(s.timer.id, null);
      await pumpEventQueue();
      expect(phone.methods, contains('ring'));
      expect(phone.methods, isNot(contains('notifyTimer')));
    });

    test('anUnknownIdStillRings_asKotlinsReceiverDid', () async {
      manager();
      await phone.ring('gone', null);
      await pumpEventQueue();
      expect(phone.args('notifyTimer').single, <String, Object?>{'id': 'gone', 'label': 'Kitchen'});
    });

    test('noReceiverInDart_answersFalse_soTheNativeSideRings', () async {
      expect(await phone.ring('x', 'Bake'), isFalse);
    });

    test('canNotifyAndExact_areThePhonesLastAnswer_andTrueUntilItAnswers', () async {
      final ChannelTimerAlarms alarms = ChannelTimerAlarms(bridge);
      expect(alarms.canNotify(), isTrue);
      expect(alarms.canScheduleExact(), isTrue);
      phone.state = <String, bool>{'canNotify': false, 'canScheduleExact': false, 'needsPermission': false};
      await bridge.refresh();
      expect(alarms.canNotify(), isFalse);
      expect(alarms.canScheduleExact(), isFalse);
      // A schedule asks again (back from "Alarms & reminders").
      phone.state = <String, bool>{'canNotify': false, 'canScheduleExact': true, 'needsPermission': false};
      alarms.schedule('a', 'Bake', now + 1000);
      await pumpEventQueue();
      expect(alarms.canScheduleExact(), isTrue);
    });

    test('theSettingsLinks_andClearingANotification', () async {
      final ChannelTimerAlarms alarms = ChannelTimerAlarms(bridge);
      await alarms.openNotificationSettings();
      await alarms.openExactAlarmSettings();
      alarms.clearNotification('a');
      await pumpEventQueue();
      expect(phone.methods, <String>['openNotificationSettings', 'openExactAlarmSettings', 'clearTimerNotification']);
    });

    test('noNativeHalf_nothingThrows_andNothingIsWarnedAbout', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      final TimerManager t = manager();
      t.start('Bake', 60);
      await bridge.refresh();
      expect(t.canNotify(), isTrue);
      expect(t.canScheduleExact(), isTrue);
      expect(await ChannelNotificationPermission(bridge).request(), isTrue);
    });
  });

  group('notification permission', () {
    test('theRequest_asksThePhone_andAnswersWhatItSaysAfterwards', () async {
      phone.state = <String, bool>{'canNotify': false, 'canScheduleExact': true, 'needsPermission': true};
      phone.afterPrompt = <String, bool>{'canNotify': true, 'canScheduleExact': true, 'needsPermission': false};
      final ChannelTimerAlarms alarms = ChannelTimerAlarms(bridge);
      await bridge.refresh();
      expect(alarms.canNotify(), isFalse);
      expect(await ChannelNotificationPermission(bridge).request(), isTrue);
      expect(phone.methods, <String>['requestPermission']);
      expect(alarms.canNotify(), isTrue, reason: '"Timers can\'t ring" goes once it is allowed');
    });

    test('refused_staysRefused', () async {
      phone.state = <String, bool>{'canNotify': false, 'canScheduleExact': true, 'needsPermission': true};
      expect(await ChannelNotificationPermission(bridge).request(), isFalse);
    });

    test('theDefault_asksNothing', () async {
      expect(await const NoNotificationPermission().request(), isTrue);
    });
  });

  group('meal-train reminders', () {
    final LocalDate wed = LocalDate.of(2026, 3, 4);
    final MealTrain train = MealTrain('t1', 'g1', 'org', 'the Parkers', wed.plusDays(-2), wed.plusDays(2),
        address: '12 Elm Street', dropoffWindow: '5-6 pm');
    final MealTrainSlot slot = MealTrainSlot('s4', 't1', wed, claim: const Claim('ann', 'Ann Lee', 'Beef lasagna'));
    const ZoneId zone = ZoneId.utc;

    test('schedule_enqueuesKotlinsTwoReminders_byWorkName_withoutTheAddress', () async {
      final int before = LocalDateTime.of(2026, 3, 1, 12, 0).atZone(zone).toEpochMilli();
      final int n = ChannelMealTrainReminders(bridge).schedule(train, slot, zone: zone, nowMillis: before);
      await pumpEventQueue();
      expect(n, 2);
      expect(phone.args('scheduleReminder'), <Object?>[
        <String, Object?>{
          'id': 'mealtrain-s4-DAY_BEFORE',
          'atMillis': LocalDateTime.of(2026, 3, 3, 18, 0).atZone(zone).toEpochMilli(),
          'title': 'Tomorrow: meal for the Parkers',
          'text': 'Beef lasagna · drop-off 5-6 pm',
        },
        <String, Object?>{
          'id': 'mealtrain-s4-MORNING_OF',
          'atMillis': LocalDateTime.of(2026, 3, 4, 8, 0).atZone(zone).toEpochMilli(),
          'title': 'Today: meal for the Parkers',
          'text': 'Beef lasagna · drop-off 5-6 pm',
        },
      ]);
      for (final Object? a in phone.args('scheduleReminder')) {
        expect((a! as Map<Object?, Object?>).values.join(' '), isNot(contains('Elm')));
      }
    });

    test('schedule_sendsWhatTheInProcessRecorderRecords', () async {
      final int before = LocalDateTime.of(2026, 3, 3, 19, 0).atZone(zone).toEpochMilli(); // after 6 pm the day before
      final InProcessMealTrainReminders recorder = InProcessMealTrainReminders();
      expect(ChannelMealTrainReminders(bridge).schedule(train, slot, zone: zone, nowMillis: before),
          recorder.schedule(train, slot, zone: zone, nowMillis: before));
      await pumpEventQueue();
      expect(<Object?>[for (final Object? a in phone.args('scheduleReminder')) (a! as Map<Object?, Object?>)['id']],
          recorder.scheduled.keys.toList());
    });

    test('cancel_cancelsBothKinds', () async {
      ChannelMealTrainReminders(bridge).cancel('s4');
      await pumpEventQueue();
      expect(phone.args('cancelReminder'), <Object?>[
        <String, Object?>{'id': 'mealtrain-s4-DAY_BEFORE'},
        <String, Object?>{'id': 'mealtrain-s4-MORNING_OF'},
      ]);
    });
  });

  test('theNativeHalf_answersTheChannelDartUses', () {
    String read(String path) => File(path).readAsStringSync().replaceAll('\r', '');
    const String kotlin = 'android/app/src/main/kotlin/digital/bluegrass/coquina';
    final String native = read('$kotlin/NotificationsChannel.kt');
    expect(native, contains('const val NAME = "$notificationsChannelName"'));
    for (final String m in <String>[
      'state', 'requestPermission', 'scheduleTimer', 'cancelTimer', 'clearTimerNotification', 'notifyTimer', 'ring',
      'openNotificationSettings', 'openExactAlarmSettings', 'scheduleReminder', 'cancelReminder',
    ]) {
      expect(native, contains('"$m" ->'), reason: m);
    }
    expect(native, contains('invokeMethod("timerAlarm"'));
    expect(read('$kotlin/MainActivity.kt'), contains('NotificationsChannel.register(flutterEngine, this)'));
  });
}
