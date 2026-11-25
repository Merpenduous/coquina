// Virtual time for dart:async, standing in for kotlinx-coroutines-test's `runTest { ... }` with `advanceTimeBy` and
// `runCurrent`, so coroutine-timed tests (cooktogether's ProgressWriter) run the Kotlin test steps exactly and never
// wait in real time. Only dart:async is used (no fake_async package: it is not a declared dependency of this project,
// and its elapse() also runs timers due exactly at the target, which Kotlin's advanceTimeBy leaves for runCurrent).
//
// The test body runs synchronously inside a Zone that captures every Timer and microtask created in it:
//   - a microtask is a task "at the current time": it runs only in [VirtualTime.runCurrent] or [advanceTimeBy], like a
//     coroutine launched on a StandardTestDispatcher, which waits for the scheduler;
//   - a Timer is a task at now + duration, like a coroutine suspended in `delay`.
// Semantics copied from TestCoroutineScheduler (kotlinx-coroutines-test 1.11):
//   - runCurrent() runs every task due at or before the current time, microtasks first, then due timers in (time,
//     creation) order, draining the microtasks each one schedules;
//   - advanceTimeBy(ms) runs every task due strictly BEFORE now + ms, moving the clock to each task's time, then sets
//     the clock to now + ms. A task due exactly at now + ms is left for the next runCurrent(), as in Kotlin.
// Errors thrown by a captured task go to the enclosing zone's handler (package:test fails the test).
import 'dart:async';
import 'dart:collection';

/// Kotlin `runTest { ... }` for a synchronous body: [body] gets the scheduler; whatever is still pending when it
/// returns is dropped (Kotlin cancels its backgroundScope at the end of runTest).
void runTest(void Function(VirtualTime time) body) {
  final VirtualTime time = VirtualTime();
  time.run(() => body(time));
}

class VirtualTime {
  int _nowMicros = 0;
  int _sequence = 0;
  final Queue<void Function()> _microtasks = Queue<void Function()>();
  final List<_VirtualTimer> _timers = <_VirtualTimer>[];

  /// Virtual milliseconds since the start (Kotlin `testScheduler.currentTime`).
  int get currentTime => _nowMicros ~/ 1000;

  /// Timers not yet fired or cancelled.
  int get pendingTimers => _timers.length;

  /// Microtasks waiting for [runCurrent].
  int get pendingMicrotasks => _microtasks.length;

  /// Runs [body] in this scheduler's Zone. Timers and microtasks created inside it wait for this scheduler.
  T run<T>(T Function() body) {
    final Zone zone = Zone.current.fork(
      specification: ZoneSpecification(
        scheduleMicrotask: (Zone self, ZoneDelegate parent, Zone zone, void Function() f) {
          _microtasks.add(zone.bindCallbackGuarded(f));
        },
        createTimer: (Zone self, ZoneDelegate parent, Zone zone, Duration duration, void Function() f) =>
            _add(duration, zone.bindCallbackGuarded(f), null),
        createPeriodicTimer:
            (Zone self, ZoneDelegate parent, Zone zone, Duration period, void Function(Timer timer) f) =>
                _add(period, null, zone.bindUnaryCallbackGuarded<Timer>(f)),
      ),
    );
    return zone.run(body);
  }

  /// Kotlin `runCurrent()`: runs everything due now, without moving the clock.
  void runCurrent() => _runWhile((int due) => due <= _nowMicros);

  /// Kotlin `advanceTimeBy(ms)`: runs what is due strictly before now + [ms], then sets the clock to now + [ms].
  void advanceTimeBy(int ms) {
    if (ms < 0) throw ArgumentError.value(ms, 'ms', 'Can not advance time by a negative delay');
    final int target = _nowMicros + ms * 1000;
    if (target > _nowMicros) _runWhile((int due) => due < target);
    _nowMicros = target;
  }

  Timer _add(Duration duration, void Function()? once, void Function(Timer timer)? periodic) {
    final int micros = duration.inMicroseconds < 0 ? 0 : duration.inMicroseconds;
    // A zero period would make runCurrent() spin forever; the real event loop gives it one turn per period.
    final _VirtualTimer t = _VirtualTimer(this, _nowMicros + micros, periodic == null ? micros : (micros < 1 ? 1 : micros),
        _sequence++, once, periodic);
    _timers.add(t);
    return t;
  }

  void _runWhile(bool Function(int dueMicros) eligible) {
    while (true) {
      while (_microtasks.isNotEmpty) {
        _microtasks.removeFirst()();
      }
      _VirtualTimer? next;
      for (final _VirtualTimer t in _timers) {
        if (!eligible(t.due)) continue;
        if (next == null || t.due < next.due || (t.due == next.due && t.sequence < next.sequence)) next = t;
      }
      if (next == null) return;
      if (next.due > _nowMicros) _nowMicros = next.due;
      next._fire();
    }
  }
}

final class _VirtualTimer implements Timer {
  _VirtualTimer(this._owner, this.due, this._period, this.sequence, this._once, this._periodic);

  final VirtualTime _owner;
  final int _period;
  final void Function()? _once;
  final void Function(Timer timer)? _periodic;
  int due;
  int sequence;
  int _tick = 0;

  void _fire() {
    final void Function(Timer timer)? periodic = _periodic;
    if (periodic == null) {
      _owner._timers.remove(this);
      _tick = 1;
      _once!();
    } else {
      due += _period;
      sequence = _owner._sequence++;
      _tick++;
      periodic(this);
    }
  }

  @override
  int get tick => _tick;

  @override
  bool get isActive => _owner._timers.contains(this);

  @override
  void cancel() => _owner._timers.remove(this);
}
