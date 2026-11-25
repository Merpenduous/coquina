// Port of core/sync/SyncWorker.kt as a background-runner interface.
//
// Kotlin: `SyncScheduler.schedule()` enqueues one unique WorkManager job ("coquina-sync-outbox", KEEP, network
// CONNECTED, exponential backoff 30 s) whose SyncWorker calls FirestoreSyncService.drainOnce (retry when it returns
// false); `cancel()` drops it (local data wipe).
//
// Flutter: [InProcessSyncScheduler] drains in this process (foreground and while the app is alive), with the same
// KEEP semantics (one pending run) and the same exponential backoff from 30 s. It also covers iOS, where background
// work is unreliable and the app must drain on open/resume anyway. Running the drain from a cold background engine
// (workmanager) is NOT wired yet: see HANDOVER.md "Phase 4 (part 1)" (needs a headless container and a decision on
// two isolates sharing recipe.db). [LegacyWorkCanceller] cancels the Kotlin app's leftover WorkManager jobs at
// takeover (KotlinTakeover.cancelLegacyWork).
import 'dart:async';
import 'dart:math' as math;

import 'package:workmanager/workmanager.dart';

/// Kotlin `fun interface SyncScheduler`.
abstract class SyncScheduler {
  const SyncScheduler();

  /// Kotlin's `SyncScheduler { ... }` lambda (tests).
  factory SyncScheduler.of(void Function() schedule, {void Function()? cancel}) = _LambdaScheduler;

  /// Asks for the outbox to be drained some time soon.
  void schedule();

  /// Drops the pending job (local data wipe).
  void cancel() {}
}

final class _LambdaScheduler extends SyncScheduler {
  const _LambdaScheduler(this._schedule, {this._cancel});

  final void Function() _schedule;
  final void Function()? _cancel;

  @override
  void schedule() => _schedule();

  @override
  void cancel() => _cancel?.call();
}

/// Never runs anything (no sync in this container).
final class NoSyncScheduler extends SyncScheduler {
  const NoSyncScheduler();

  @override
  void schedule() {}
}

/// One pending drain at a time (WorkManager KEEP): [schedule] while one is pending or running is a no-op. A drain that
/// returns false (try again later) is retried after 30 s, 60 s, 120 s ... (WorkManager's exponential backoff, capped
/// at its 5 h maximum); one that returns true resets the backoff.
class InProcessSyncScheduler extends SyncScheduler {
  InProcessSyncScheduler(this._drain, {this.initialBackoff = const Duration(seconds: 30)});

  /// FirestoreSyncService.drainOnce.
  final Future<bool> Function() _drain;
  final Duration initialBackoff;

  static const Duration maxBackoff = Duration(hours: 5);

  Timer? _timer;
  bool _running = false;
  int _failures = 0;

  /// True while a drain is waiting or running.
  bool get pending => _timer != null || _running;

  @override
  void schedule() {
    if (pending) return;
    _timer = Timer(Duration.zero, _run);
  }

  @override
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _failures = 0;
  }

  /// Phase 7 (iPhone): the app came back to the front. iOS suspends the process in the background (background sync is
  /// deferred by Todd), so a drain waiting out its backoff runs now instead of at the end of it; a drain already
  /// running is left alone, and the failure count (the next backoff) is kept. Nothing waiting: one cheap drain.
  void resume() {
    if (_running) return;
    _timer?.cancel();
    _timer = Timer(Duration.zero, _run);
  }

  Future<void> _run() async {
    _timer = null;
    _running = true;
    bool ok;
    try {
      ok = await _drain();
    } on Object {
      ok = false;
    } finally {
      _running = false;
    }
    if (ok) {
      _failures = 0;
      return;
    }
    final int ms = math.min(initialBackoff.inMilliseconds * (1 << math.min(_failures, 20)), maxBackoff.inMilliseconds);
    _failures++;
    _timer ??= Timer(Duration(milliseconds: ms), _run);
  }
}

/// KotlinTakeover's canceller: the Kotlin app's unique WorkManager jobs name worker classes this APK does not have.
abstract final class LegacyWorkCanceller {
  /// Kotlin `WorkManagerSyncScheduler.UNIQUE_NAME`.
  static const String syncUniqueName = 'coquina-sync-outbox';

  /// Kotlin `PhotoBackupWorker` unique name.
  static const String photoBackupUniqueName = 'coquina-photo-backup';

  /// Cancels both through the workmanager plugin (androidx WorkManager.cancelUniqueWork). Android only.
  static Future<void> cancelKotlinJobs() async {
    final Workmanager wm = Workmanager();
    await wm.cancelByUniqueName(syncUniqueName);
    await wm.cancelByUniqueName(photoBackupUniqueName);
  }
}
