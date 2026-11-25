// Port of ui/cooking/Timers.kt: KitchenTimer, TimerBook (the rules, no platform in them), TimerManager (process-wide
// timers + their alarms) and the alarm receiver's decision. Kotlin's AlarmManager alarms, timer notifications and the
// in-app ringer sit behind [TimerAlarms] and [TimerRinger]; the default backend rings in-process (see
// [InProcessTimerAlarms]). Phase 6: on Android main.dart installs the native backend (ChannelTimerAlarms /
// ChannelTimerRinger in features/common/notifications.dart: exact alarms + notifications while the app is closed).
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';

/// A running or finished kitchen timer. The countdown is derived from [endsAtMillis].
@immutable
class KitchenTimer {
  const KitchenTimer(this.id, this.label, this.totalSeconds, this.endsAtMillis, {this.done = false, this.sourceKey});

  final String id;
  final String label;
  final int totalSeconds;
  final int endsAtMillis;
  final bool done;

  /// The detected time phrase it was started from (step + position), so two "cook" steps are two timers.
  final String? sourceKey;

  int remainingSeconds(int now) {
    final int v = (endsAtMillis - now + 999) ~/ 1000; // Kotlin Long division: toward zero
    return v < 0 ? 0 : v;
  }

  bool isFinished(int now) => done || now >= endsAtMillis;

  KitchenTimer copyWith({int? totalSeconds, int? endsAtMillis, bool? done, String? label}) => KitchenTimer(
        id,
        label ?? this.label,
        totalSeconds ?? this.totalSeconds,
        endsAtMillis ?? this.endsAtMillis,
        done: done ?? this.done,
        sourceKey: sourceKey,
      );

  @override
  bool operator ==(Object other) =>
      other is KitchenTimer &&
      other.id == id &&
      other.label == label &&
      other.totalSeconds == totalSeconds &&
      other.endsAtMillis == endsAtMillis &&
      other.done == done &&
      other.sourceKey == sourceKey;

  @override
  int get hashCode => Object.hash(id, label, totalSeconds, endsAtMillis, done, sourceKey);

  @override
  String toString() => 'KitchenTimer($label, $totalSeconds s, ends $endsAtMillis, done=$done, key=$sourceKey)';
}

/// What a tap on a time phrase did: started [timer], or found it already running ([alreadyRunning]).
@immutable
class TimerStart {
  const TimerStart(this.timer, {required this.alreadyRunning, this.replacedFinishedIds = const <String>[]});

  final KitchenTimer timer;
  final bool alreadyRunning;
  final List<String> replacedFinishedIds;
}

/// What +1 / +5 min did to a started timer: extended it, or (when it had already rung) [restarted] it.
@immutable
class TimerAdd {
  const TimerAdd(this.timer, {required this.restarted});

  final KitchenTimer timer;
  final bool restarted;
}

/// What -1 min did to a running timer (Todd's change, not in Kotlin): took a minute off, or, with a minute or less
/// left, [stopped] it at 0:00.
@immutable
class TimerTake {
  const TimerTake(this.timer, {required this.stopped});

  final KitchenTimer timer;
  final bool stopped;
}

/// The timer rules, with no platform in them (testable with a fake clock):
/// - a tap on a time phrase starts it at once; a running timer with the same label is returned instead of a duplicate,
///   and a finished one with that label is replaced;
/// - +N min before start is held per detected timer (pendingKey) and added when it starts;
/// - +N min while running pushes [KitchenTimer.endsAtMillis] out; after it rang ("needs a few more minutes") it
///   restarts from now with just the added time;
/// - -1 min (Todd's change): see [takeTime] and [takePending].
class TimerBook {
  TimerBook({int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _now;

  final MutableStateFlow<List<KitchenTimer>> _timers = MutableStateFlow<List<KitchenTimer>>(const <KitchenTimer>[]);
  StateFlow<List<KitchenTimer>> get timers => _timers;

  final MutableStateFlow<Map<String, int>> _pending = MutableStateFlow<Map<String, int>>(const <String, int>{});

  /// Extra seconds added (with +1 / +5, or taken with -1) to a detected timer that has not started yet, by its key.
  StateFlow<Map<String, int>> get pending => _pending;

  static const int maxSeconds = 24 * 60 * 60;

  /// Inexact alarms may fire a little early or late; within this it still counts as the real one.
  static const int earlyToleranceMs = 2000;

  KitchenTimer? runningWithLabel(String label) {
    final int n = _now();
    return _timers.value.firstWhereOrNull((KitchenTimer it) => !it.isFinished(n) && it.label.equalsIgnoreCase(label));
  }

  /// The running timer started from [key] (a step's time phrase).
  KitchenTimer? runningWithKey(String key) {
    final int n = _now();
    return _timers.value.firstWhereOrNull((KitchenTimer it) => !it.isFinished(n) && it.sourceKey == key);
  }

  /// Starts a timer. With a [pendingKey] (a step's time phrase) a timer is identified by that key, so two steps that
  /// both say "cook" get two timers; the second is labelled "Cook (step 4)" from [stepNumber] while the first one is
  /// still around. Without a key, the label identifies it.
  TimerStart start(String label, int seconds, {String? pendingKey, int? stepNumber}) {
    final bool Function(KitchenTimer) same = pendingKey != null
        ? (KitchenTimer t) => t.sourceKey == pendingKey
        : (KitchenTimer t) => t.label.equalsIgnoreCase(label);
    final int n = _now();
    final KitchenTimer? running = _timers.value.firstWhereOrNull((KitchenTimer it) => !it.isFinished(n) && same(it));
    if (running != null) return TimerStart(running, alreadyRunning: true);
    final bool clash = pendingKey != null &&
        stepNumber != null &&
        _timers.value.any((KitchenTimer it) => !same(it) && it.label.equalsIgnoreCase(label));
    final String shownLabel = clash ? '$label (step $stepNumber)' : label;
    final int extra = pendingKey == null ? 0 : (_pending.value[pendingKey] ?? 0);
    final int total = (seconds + extra).clamp(1, maxSeconds);
    final KitchenTimer timer = KitchenTimer(Ids.newId(), shownLabel, total, n + total * 1000, sourceKey: pendingKey);
    final List<String> replaced =
        _timers.value.where((KitchenTimer it) => it.isFinished(n) && same(it)).map((KitchenTimer it) => it.id).toList();
    _timers.value = <KitchenTimer>[..._timers.value.where((KitchenTimer it) => !replaced.contains(it.id)), timer];
    if (pendingKey != null) _pending.value = Map<String, int>.of(_pending.value)..remove(pendingKey);
    return TimerStart(timer, alreadyRunning: false, replacedFinishedIds: replaced);
  }

  /// Before start: returns the new extra for [key] (never below zero).
  int addPending(String key, int seconds) {
    final int current = _pending.value[key] ?? 0;
    // Kotlin: never below zero. A negative extra (Todd's -1 min) is only ever raised from here, never lowered further.
    final int result = (current + seconds).clamp(current < 0 ? current : 0, maxSeconds);
    _setPending(key, result);
    return result;
  }

  /// Todd's change (not in Kotlin): -N min before start. The timer it will start with never goes below one minute (a
  /// 0:00 timer could not run), or below [baseSeconds] itself when the step's time is a minute or less. Returns the
  /// new extra for [key] (may be negative).
  int takePending(String key, int seconds, int baseSeconds) {
    final int floor = baseSeconds <= 60 ? 0 : -(baseSeconds - 60);
    final int result = ((_pending.value[key] ?? 0) - seconds.abs()).clamp(floor, maxSeconds);
    _setPending(key, result);
    return result;
  }

  void _setPending(String key, int value) {
    final Map<String, int> map = Map<String, int>.of(_pending.value);
    if (value == 0) {
      map.remove(key);
    } else {
      map[key] = value;
    }
    _pending.value = map;
  }

  int pendingSeconds(String key) => _pending.value[key] ?? 0;

  TimerAdd? addTime(String id, int seconds) {
    final KitchenTimer? t = _timers.value.firstWhereOrNull((KitchenTimer it) => it.id == id);
    if (t == null) return null;
    final int n = _now();
    final int add = seconds < 1 ? 1 : seconds;
    final bool restarted = t.isFinished(n);
    final KitchenTimer updated = restarted
        ? t.copyWith(totalSeconds: add, endsAtMillis: n + add * 1000, done: false)
        : t.copyWith(
            totalSeconds: (t.totalSeconds + add) > maxSeconds ? maxSeconds : t.totalSeconds + add,
            endsAtMillis: t.endsAtMillis + add * 1000,
          );
    _replace(updated);
    return TimerAdd(updated, restarted: restarted);
  }

  /// Todd's change (not in Kotlin): -1 min on a running timer. Never below 0:00: with [seconds] or less left, the timer
  /// STOPS at 0:00 (finished, shown as "done" with +1 / +5 / Dismiss), it is not cancelled, and nothing rings (the cook
  /// did it on purpose, looking at the screen). A finished timer is left alone (null).
  TimerTake? takeTime(String id, int seconds) {
    final KitchenTimer? t = _timers.value.firstWhereOrNull((KitchenTimer it) => it.id == id);
    if (t == null) return null;
    final int n = _now();
    if (t.isFinished(n)) return null;
    final int take = seconds.abs() < 1 ? 1 : seconds.abs();
    final int left = t.endsAtMillis - n;
    if (left <= take * 1000) {
      final KitchenTimer stopped = t.copyWith(endsAtMillis: n, done: true);
      _replace(stopped);
      return TimerTake(stopped, stopped: true);
    }
    final KitchenTimer updated = t.copyWith(
      totalSeconds: t.totalSeconds - take < 1 ? 1 : t.totalSeconds - take,
      endsAtMillis: t.endsAtMillis - take * 1000,
    );
    _replace(updated);
    return TimerTake(updated, stopped: false);
  }

  void _replace(KitchenTimer updated) =>
      _timers.value = <KitchenTimer>[for (final KitchenTimer it in _timers.value) it.id == updated.id ? updated : it];

  /// The alarm rang. Ignored when the timer was extended after the alarm was set (a stale alarm racing the
  /// reschedule), so a "+5 min" can never be cut short. Returns true when the timer is now done.
  bool markDone(String id) {
    final int n = _now();
    bool marked = false;
    final List<KitchenTimer> next = <KitchenTimer>[];
    for (final KitchenTimer it in _timers.value) {
      if (it.id == id && n >= it.endsAtMillis - earlyToleranceMs) {
        marked = true;
        next.add(it.copyWith(done: true));
      } else {
        next.add(it);
      }
    }
    _timers.value = next;
    return marked;
  }

  void remove(String id) => _timers.value = _timers.value.where((KitchenTimer it) => it.id != id).toList();

  void clear() {
    _timers.value = const <KitchenTimer>[];
    _pending.value = const <String, int>{};
  }
}

/// Kotlin's AlarmManager alarm + timer notification for one timer, and the two permission checks. The default
/// ([InProcessTimerAlarms]) rings while the app runs; a platform backend (exact alarms + notifications while the app is
/// closed) is a Phase 6 device step (HANDOVER "Phase 5b").
abstract class TimerAlarms {
  /// False when notifications were refused (or turned off): timers then ring in-app only, via [TimerRinger].
  bool canNotify();

  /// False when the phone will not schedule exact alarms ("Alarms & reminders" off): alarms may ring late.
  bool canScheduleExact();

  /// Sets (or replaces: same id) the alarm for timer [id] at [endsAtMillis].
  void schedule(String id, String label, int endsAtMillis);

  /// Cancels timer [id]'s alarm and clears its notification.
  void cancel(String id);

  /// Clears timer [id]'s "done" notification (the alarm is left alone).
  void clearNotification(String id);

  /// "<label> timer is done / Tap to go back to your recipe."
  void notify(String id, String label);

  /// Kotlin openNotificationSettings / openExactAlarmSettings.
  Future<void> openNotificationSettings();
  Future<void> openExactAlarmSettings();
}

/// A [TimerAlarms] backend whose alarms ring back into Dart (Kotlin: the TimerAlarmReceiver calling TimerManager).
/// [TimerManager] sets [onAlarm] to its own `onAlarm`. [InProcessTimerAlarms] and, on Android, `ChannelTimerAlarms`.
abstract interface class TimerAlarmEvents {
  set onAlarm(void Function(String id, String? label)? receiver);
}

/// Kotlin TimerRinger: the alarm sound and a vibration, for when notifications are not allowed.
abstract class TimerRinger {
  void ring();
}

/// The system alert sound and three buzzes (Flutter has no alarm-tone API without a plugin).
class SystemTimerRinger implements TimerRinger {
  const SystemTimerRinger();

  @override
  void ring() {
    for (int i = 0; i < 3; i++) {
      Future<void>.delayed(Duration(milliseconds: 900 * i), () {
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.vibrate();
      });
    }
  }
}

/// Alarms as Dart timers in this process: each fires [onAlarm] at its end time while the app is running. There are no
/// system notifications yet, so [canNotify] answers true (nothing to ask the user for) and the ring is in-app.
class InProcessTimerAlarms implements TimerAlarms, TimerAlarmEvents {
  InProcessTimerAlarms({int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _now;
  final Map<String, Timer> _alarms = <String, Timer>{};

  /// Set by [TimerManager]: the alarm receiver.
  @override
  void Function(String id, String? label)? onAlarm;

  @override
  bool canNotify() => true;

  @override
  bool canScheduleExact() => true;

  @override
  void schedule(String id, String label, int endsAtMillis) {
    _alarms.remove(id)?.cancel();
    final int wait = endsAtMillis - _now();
    _alarms[id] = Timer(Duration(milliseconds: wait < 0 ? 0 : wait), () {
      _alarms.remove(id);
      onAlarm?.call(id, label);
    });
  }

  @override
  void cancel(String id) => _alarms.remove(id)?.cancel();

  @override
  void clearNotification(String id) {}

  /// No system notification yet: the in-app ring stands in for it.
  @override
  void notify(String id, String label) => const SystemTimerRinger().ring();

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<void> openExactAlarmSettings() async {}
}

/// Process-wide timers, so they keep running when the cooking screen is left. Each timer also has an alarm, so it
/// still rings when the cooking screen is gone. The rules live in [TimerBook]; this adds the alarms.
class TimerManager {
  TimerManager({TimerBook? book, TimerAlarms? alarms, TimerRinger? ringer, int Function()? now})
      : book = book ?? TimerBook(now: now),
        alarms = alarms ?? InProcessTimerAlarms(now: now),
        ringer = ringer ?? const SystemTimerRinger() {
    final TimerAlarms a = this.alarms;
    if (a case final TimerAlarmEvents events) events.onAlarm = onAlarm;
  }

  /// Kotlin `object TimerManager`: the app's one set of timers.
  static TimerManager instance = TimerManager();

  final TimerBook book;
  final TimerAlarms alarms;
  final TimerRinger ringer;

  StateFlow<List<KitchenTimer>> get timers => book.timers;
  StateFlow<Map<String, int>> get pending => book.pending;

  /// One tap on a time phrase: starts it now (no dialog), or returns the one already running with that label.
  /// [pendingKey] picks up any +1 / +5 added before start.
  TimerStart start(String label, int seconds, {String? pendingKey, int? stepNumber}) {
    final TimerStart result = book.start(label, seconds, pendingKey: pendingKey, stepNumber: stepNumber);
    if (!result.alreadyRunning) {
      result.replacedFinishedIds.forEach(alarms.cancel);
      alarms.schedule(result.timer.id, result.timer.label, result.timer.endsAtMillis);
    }
    return result;
  }

  /// +N seconds before the detected timer is started.
  int addPending(String key, int seconds) => book.addPending(key, seconds);

  /// Todd's change: -N seconds before the detected timer is started (see [TimerBook.takePending]).
  int takePending(String key, int seconds, int baseSeconds) => book.takePending(key, seconds, baseSeconds);

  /// +N seconds to a started timer: extends it, or restarts it if it already rang (clearing that notification).
  TimerAdd? addTime(String id, int seconds) {
    final TimerAdd? result = book.addTime(id, seconds);
    if (result == null) return null;
    if (result.restarted) alarms.clearNotification(id);
    // Same id: replaces the old alarm.
    alarms.schedule(id, result.timer.label, result.timer.endsAtMillis);
    return result;
  }

  /// Todd's change: -N seconds to a running timer; stopped at 0:00 its alarm is cancelled (nothing rings).
  TimerTake? takeTime(String id, int seconds) {
    final TimerTake? result = book.takeTime(id, seconds);
    if (result == null) return null;
    if (result.stopped) {
      alarms.cancel(id);
    } else {
      alarms.schedule(id, result.timer.label, result.timer.endsAtMillis);
    }
    return result;
  }

  /// Stops a timer and its alarm.
  void cancel(String id) {
    alarms.cancel(id);
    book.remove(id);
  }

  /// Removes a finished timer from the list (and its notification).
  void dismiss(String id) {
    alarms.clearNotification(id);
    book.remove(id);
  }

  /// Every timer and alarm (account deletion / phone wipe).
  void cancelAll() {
    for (final KitchenTimer t in book.timers.value) {
      alarms.cancel(t.id);
    }
    book.clear();
  }

  bool markDone(String id) => book.markDone(id);

  bool canNotify() => alarms.canNotify();

  bool canScheduleExact() => alarms.canScheduleExact();

  /// Kotlin `TimerAlarmReceiver.onReceive`: a timer's alarm went off. [label] null = read it from the timer.
  void onAlarm(String id, String? label) {
    final String shown =
        label ?? book.timers.value.firstWhereOrNull((KitchenTimer it) => it.id == id)?.label ?? 'Kitchen';
    final bool known = book.timers.value.any((KitchenTimer it) => it.id == id);
    // A stale alarm for a timer that got "+5 min" is ignored; an unknown id means the process was restarted: ring.
    if (markDone(id) || !known) {
      // Without notifications the alarm would be silent: ring and buzz from the app instead.
      if (!canNotify()) {
        ringer.ring();
      } else {
        alarms.notify(id, shown);
      }
    }
  }
}

/// 1908 -> "31:48", 4210 -> "1:10:10".
String clock(int seconds) {
  final int h = seconds ~/ 3600;
  final int m = (seconds % 3600) ~/ 60;
  final int s = seconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// 2100 -> "35 min", 4500 -> "1 hr 15 min", 90 -> "1:30".
String duration(int seconds) {
  if (seconds % 60 != 0) return clock(seconds);
  final int h = seconds ~/ 3600;
  final int m = (seconds % 3600) ~/ 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h hr';
  return '$h hr $m min';
}
