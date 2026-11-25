// Phase 6: the Android backend of the cook timers and meal-train reminders, behind the interfaces the screens already
// use ([TimerAlarms], [TimerRinger], [MealTrainReminders]) plus the POST_NOTIFICATIONS prompt ([NotificationPermission]).
// Native half: android/app/src/main/kotlin/.../NotificationsChannel.kt, ui/cooking/TimerAlarmReceiver.kt (Kotlin's
// TimerManager alarm/notification code, TimerAlarmReceiver, TimerRinger) and ui/mealtrain/MealTrainReminders.kt
// (Kotlin's WorkManager reminders, same work names, worker class and channel).
//
// Why a channel of our own and not flutter_local_notifications: the Kotlin code ports one to one (same channel ids,
// texts, icons, alarm intents, WorkManager names and worker class, so alarms and reminders the Kotlin app queued before
// the Play update still ring), it needs no timezone package (WorkManager takes a delay; Dart already works out the
// 6 pm / 8 am instants with ZoneId), and it adds no package and no core-library desugaring to the build.
//
// [TimerAlarms.canNotify] and [canScheduleExact] are synchronous (the cooking screen reads them while building), so
// [ChannelTimerAlarms] keeps the last answer and asks again at start, whenever the app comes back to the front (back
// from Settings or the permission prompt), after the prompt, and at every schedule. Until the first answer it says
// true, so no warning flashes up on a phone that is fine.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../cooking/timers.dart';
import '../mealtrain/meal_train_reminders.dart';

/// The channel's name (NotificationsChannel.NAME).
const String notificationsChannelName = 'digital.bluegrass.coquina/notifications';

/// The last state the phone reported.
@immutable
final class NotificationState {
  const NotificationState({required this.canNotify, required this.canScheduleExact, required this.needsPermission});

  /// Before the first answer, and where the phone cannot say (no native half): nothing to warn about.
  static const NotificationState unknown =
      NotificationState(canNotify: true, canScheduleExact: true, needsPermission: false);

  static NotificationState fromMap(Map<Object?, Object?>? m) => m == null
      ? unknown
      : NotificationState(
          canNotify: m['canNotify'] != false,
          canScheduleExact: m['canScheduleExact'] != false,
          needsPermission: m['needsPermission'] == true,
        );

  final bool canNotify;
  final bool canScheduleExact;
  final bool needsPermission;
}

/// One channel for timers, reminders and the prompt (they share the native state).
class NotificationsBridge {
  NotificationsBridge([MethodChannel? channel]) : _channel = channel ?? const MethodChannel(notificationsChannelName) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  NotificationState _state = NotificationState.unknown;
  void Function(String id, String? label)? _onAlarm;
  AppLifecycleListener? _lifecycle;

  NotificationState get state => _state;

  /// Asks the phone again; keeps the last answer when it cannot say.
  Future<NotificationState> refresh() async {
    try {
      _state = NotificationState.fromMap(await _channel.invokeMethod<Map<Object?, Object?>>('state'));
    } on Object {
      // No native half (tests) or a failure: keep what we had. iOS: CoquinaNative.swift (Phase 7).
    }
    return _state;
  }

  /// main.dart: refresh now and whenever the app comes back to the front.
  void start() {
    unawaited(refresh());
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(refresh()));
  }

  void dispose() {
    _lifecycle?.dispose();
    _lifecycle = null;
    _channel.setMethodCallHandler(null);
  }

  /// Android 13+: shows the POST_NOTIFICATIONS prompt when it has not been answered yet. True = notifications allowed.
  Future<bool> requestPermission() async {
    try {
      await _channel.invokeMethod<bool>('requestPermission');
    } on Object {
      // nothing to ask
    }
    return (await refresh()).canNotify;
  }

  /// Fire and forget (Kotlin's AlarmManager / NotificationManager calls return nothing either).
  void call(String method, [Map<String, Object?>? args]) {
    unawaited(_channel.invokeMethod<Object?>(method, args).then((_) {}, onError: (Object _) {}));
  }

  Future<bool> callForBool(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on Object {
      return false;
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'timerAlarm') throw MissingPluginException(call.method);
    final Object? args = call.arguments;
    final Map<Object?, Object?> m = args is Map<Object?, Object?> ? args : const <Object?, Object?>{};
    final Object? id = m['id'];
    final void Function(String, String?)? receiver = _onAlarm;
    if (id is! String || receiver == null) return false; // the native side rings by itself
    final Object? label = m['label'];
    receiver(id, label is String ? label : null);
    return true;
  }
}

/// Kotlin TimerManager's AlarmManager + notification half, on the phone (see the header).
class ChannelTimerAlarms implements TimerAlarms, TimerAlarmEvents {
  ChannelTimerAlarms(this.bridge);

  final NotificationsBridge bridge;

  @override
  set onAlarm(void Function(String id, String? label)? receiver) => bridge._onAlarm = receiver;

  @override
  bool canNotify() => bridge.state.canNotify;

  @override
  bool canScheduleExact() => bridge.state.canScheduleExact;

  @override
  void schedule(String id, String label, int endsAtMillis) {
    bridge.call('scheduleTimer', <String, Object?>{'id': id, 'label': label, 'endsAt': endsAtMillis});
    unawaited(bridge.refresh());
  }

  @override
  void cancel(String id) => bridge.call('cancelTimer', <String, Object?>{'id': id});

  @override
  void clearNotification(String id) => bridge.call('clearTimerNotification', <String, Object?>{'id': id});

  @override
  void notify(String id, String label) => bridge.call('notifyTimer', <String, Object?>{'id': id, 'label': label});

  @override
  Future<void> openNotificationSettings() async => bridge.call('openNotificationSettings');

  @override
  Future<void> openExactAlarmSettings() async => bridge.call('openExactAlarmSettings');
}

/// Kotlin TimerRinger (the alarm tone for 8 s + three buzzes), on the phone.
class ChannelTimerRinger implements TimerRinger {
  const ChannelTimerRinger(this.bridge);

  final NotificationsBridge bridge;

  @override
  void ring() => bridge.call('ring');
}

/// Kotlin MealTrainReminders (WorkManager, REPLACE per `mealtrain-<slotId>-<KIND>`), on the phone. Which reminders and
/// their text come from [MealTrainReminders.notesFor], exactly as the in-process recorder.
class ChannelMealTrainReminders implements MealTrainReminders {
  ChannelMealTrainReminders(this.bridge);

  final NotificationsBridge bridge;

  @override
  int schedule(MealTrain train, MealTrainSlot slot, {ZoneId? zone, int? nowMillis}) {
    final List<MealTrainReminderNote> notes = MealTrainReminders.notesFor(
        train, slot, zone ?? ZoneId.systemDefault(), nowMillis ?? DateTime.now().millisecondsSinceEpoch);
    for (final MealTrainReminderNote n in notes) {
      bridge.call('scheduleReminder', <String, Object?>{'id': n.id, 'atMillis': n.atMillis, 'title': n.title, 'text': n.text});
    }
    return notes.length;
  }

  @override
  void cancel(String slotId) {
    for (final MealReminderKind k in MealReminderKind.values) {
      bridge.call('cancelReminder', <String, Object?>{'id': MealTrainReminders.workName(slotId, k)});
    }
  }
}

/// Kotlin's `RequestPermission(POST_NOTIFICATIONS)` launchers (cook mode's first timer, a meal-train claim): asked once
/// per screen, only on Android 13+ while not yet granted.
abstract class NotificationPermission {
  const NotificationPermission();

  /// True when notifications are allowed afterwards.
  Future<bool> request();
}

/// Tests and phones without a native half: nothing to ask.
class NoNotificationPermission extends NotificationPermission {
  const NoNotificationPermission();

  @override
  Future<bool> request() async => true;
}

class ChannelNotificationPermission extends NotificationPermission {
  const ChannelNotificationPermission(this.bridge);

  final NotificationsBridge bridge;

  @override
  Future<bool> request() => bridge.requestPermission();
}
