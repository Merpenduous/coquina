// Port of domain/cooktogether/ProgressWriter.kt.
//
// Kotlin runs this on a CoroutineScope: `scope.launch { delay(debounceMillis); ... }` for the debounce and
// `scope.launch { send(update) }` for an immediate write, with a Mutex so writes go one at a time. Here the debounce is
// a dart:async [Timer] and a send is an un-awaited Future behind the same kind of FIFO [Mutex] (kotlin_compat). Both are
// created in the current Zone, so a test drives them on virtual time the way runTest + advanceTimeBy does for Kotlin
// (test/domain/virtual_time.dart): nothing waits in real time.
//
// The Kotlin `scope` parameter is gone. It existed so the work outlives the screen ("the repository's scope, not a
// ViewModel's"); a Dart Timer or Future is not cancelled when a widget goes away, so every pending write still lands.
// The Kotlin `lock` / `synchronized` blocks are gone too: one isolate runs this code, one event at a time.
import 'dart:async';

import '../kotlin_compat.dart';
import 'cook_together.dart';

/// A cook's progress writes for one session, debounced: step changes within [debounceMillis] of each other become ONE
/// write of the latest step (latest wins). [start] (joining) and [done] write at once; [flush] (leaving the screen)
/// sends whatever is still waiting. Nothing is written twice in a row unchanged. Writes run one at a time, in order.
///
/// A write that fails (throws or completes with an error) is dropped, like Kotlin's `runCatching`. Only a successful
/// write counts as "last sent", so the same update offered again is retried.
class ProgressWriter {
  /// Kotlin `ProgressWriter(scope, name, debounceMillis = DEBOUNCE_MILLIS, write)`. [write] is Kotlin's
  /// `suspend (ProgressUpdate) -> Unit`; it may return a Future or complete synchronously.
  ProgressWriter(this._name, this._write, {this.debounceMillis = CookTogetherLimits.debounceMillis});

  final String _name;
  final FutureOr<void> Function(ProgressUpdate update) _write;

  /// Private in Kotlin; a public read-only field here, because a named initializing formal cannot be private under the
  /// lints this project uses.
  final int debounceMillis;

  final Mutex _writeLock = Mutex();
  ProgressUpdate? _pending;
  ProgressUpdate? _lastSent;
  ProgressUpdate? _latest;
  Timer? _timer;

  /// Joined the session: write step 0 (or where they are) straight away.
  void start(int step, int totalSteps) => _sendNow(_next(step, totalSteps, null));

  /// Moved to another step: one write after [debounceMillis] of quiet.
  void step(int step, int totalSteps) {
    final ProgressUpdate update = _next(step, totalSteps, null);
    _pending = update;
    _timer?.cancel();
    // Kotlin `delay(ms)` returns at once for ms <= 0; a Timer treats a negative duration as zero.
    _timer = Timer(Duration(milliseconds: debounceMillis), () {
      final ProgressUpdate? toSend = _pending;
      _pending = null;
      _timer = null;
      if (toSend != null) unawaited(_send(toSend));
    });
  }

  /// "I made this": done = true, written at once (and kept true for any later step change).
  void done(int totalSteps) => _sendNow(_next(totalSteps, totalSteps, true));

  /// Leaving: send anything still waiting now.
  void flush() {
    _timer?.cancel();
    _timer = null;
    final ProgressUpdate? toSend = _pending;
    _pending = null;
    if (toSend == null) return;
    unawaited(_send(toSend));
  }

  void _sendNow(ProgressUpdate update) {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    unawaited(_send(update));
  }

  ProgressUpdate _next(int step, int totalSteps, bool? done) {
    final bool wasDone = _latest?.done == true;
    final ProgressUpdate update = ProgressUpdate(_name, step, totalSteps, done ?? wasDone).bounded();
    _latest = update;
    return update;
  }

  Future<void> _send(ProgressUpdate update) => _writeLock.withLock(() async {
        if (_lastSent == update) return;
        try {
          await _write(update);
        } on Object {
          // Kotlin `runCatching { write(update) }` catches every Throwable and drops it; lastSent stays as it was.
          return;
        }
        _lastSent = update;
      });
}
