// Port of core/photos/PhotoBackupWorker.kt as an in-process runner (like part 1's InProcessSyncScheduler).
//
// Kotlin: one unique WorkManager job "coquina-photo-backup" (KEEP, or REPLACE when the network choice changed) that
// waits for an UNMETERED network (CONNECTED when the person chose mobile data too) and a battery that is not low, runs
// PhotoBackup.runOnce for at most 7 minutes, chains the next stretch on MORE, retries RETRY with exponential backoff from
// 1 minute up to 6 tries, and finishes after that (the next change or app start asks again).
//
// Flutter: the same rules while the app process is alive. The network type comes from connectivity_plus (Wi-Fi or
// Ethernet = unmetered). Phase 6 prep (Todd: photo backup waits while the battery is low, as Kotlin did): the
// battery-not-low constraint is checked through [PhotoBattery] (the app's own `digital.bluegrass.coquina/battery`
// channel, BatteryChannel.kt; battery_plus cannot be resolved next to connectivity_plus). Battery has no change event
// here, so a waiting job looks again every [InProcessPhotoBackupScheduler.recheck] (1 minute) as well as on every network
// change. Not ported: running from a cold background engine (see HANDOVER.md "Phase 4 (part 2)"). The Kotlin app's
// leftover job is cancelled at takeover by LegacyWorkCanceller.
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

/// androidx.work.NetworkType, the two values photo backup uses.
enum PhotoNetworkType { connected, unmetered }

/// WorkManagerPhotoBackupScheduler.constraints.
@immutable
final class PhotoBackupConstraints {
  const PhotoBackupConstraints(this.requiredNetworkType, {required this.requiresBatteryNotLow});

  final PhotoNetworkType requiredNetworkType;
  final bool requiresBatteryNotLow;

  /// Kotlin `constraints(anyNetwork)`.
  static PhotoBackupConstraints of(bool anyNetwork) => PhotoBackupConstraints(
        anyNetwork ? PhotoNetworkType.connected : PhotoNetworkType.unmetered,
        requiresBatteryNotLow: true,
      );
}

/// What the phone is on now.
enum PhotoNetworkNow { none, metered, unmetered }

/// The network seam: connectivity_plus in the app, a fake in tests.
abstract class PhotoNetwork {
  Future<PhotoNetworkNow> now();

  /// Fires when the network may have changed.
  Stream<void> get changes;
}

class ConnectivityPhotoNetwork implements PhotoNetwork {
  ConnectivityPhotoNetwork([Connectivity? connectivity]) : _c = connectivity ?? Connectivity();

  final Connectivity _c;

  static PhotoNetworkNow of(List<ConnectivityResult> r) {
    if (r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet)) return PhotoNetworkNow.unmetered;
    if (r.isEmpty || r.every((ConnectivityResult it) => it == ConnectivityResult.none)) return PhotoNetworkNow.none;
    return PhotoNetworkNow.metered;
  }

  @override
  Future<PhotoNetworkNow> now() async => of(await _c.checkConnectivity());

  @override
  Stream<void> get changes => _c.onConnectivityChanged.map((_) {});
}

/// The battery seam (Phase 6 prep): the app's battery channel in the app, a fake in tests.
abstract class PhotoBattery {
  /// True while the battery is low (WorkManager's requiresBatteryNotLow would hold the job).
  Future<bool> isLow();
}

/// The phone's answer through `digital.bluegrass.coquina/battery` (android\...\BatteryChannel.kt): low = not plugged
/// in and at or under 15 % (iOS: CoquinaNative.swift, which also counts Low Power Mode). No answer (no native half, or
/// the phone gives no battery state) = not low, so photo backup is never held forever by a phone that cannot say.
class ChannelPhotoBattery implements PhotoBattery {
  const ChannelPhotoBattery([this._channel = const MethodChannel(name)]);

  static const String name = 'digital.bluegrass.coquina/battery';

  final MethodChannel _channel;

  @override
  Future<bool> isLow() async {
    try {
      return await _channel.invokeMethod<bool>('isLow') ?? false;
    } on Object {
      return false;
    }
  }
}

/// Kotlin `interface PhotoBackupScheduler`.
abstract class PhotoBackupScheduler {
  /// [replace] = the network choice changed: a waiting job must not keep the old one.
  void schedule(bool anyNetwork, {required bool replace});

  void cancel();

  static const String uniqueName = 'coquina-photo-backup';
}

/// PhotoBackup.Outcome, as the runner sees it.
enum PhotoRunOutcome { done, more, retry }

/// One run, cancellable (Kotlin cancels the worker coroutine on REPLACE and cancelUniqueWork).
typedef PhotoBackupRun = Future<PhotoRunOutcome> Function({required int until, required bool Function() cancelled});

class InProcessPhotoBackupScheduler implements PhotoBackupScheduler {
  InProcessPhotoBackupScheduler(this._run,
      {required this._network,
      required this._battery,
      int Function()? clock,
      this.backoff = const Duration(minutes: 1),
      this.recheck = const Duration(minutes: 1)})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final PhotoBackupRun _run;
  final PhotoNetwork _network;
  final PhotoBattery _battery;

  /// How often a waiting job looks again when nothing fires (the battery has no change event).
  final Duration recheck;
  final int Function() _clock;
  final Duration backoff;

  static const int stretchMs = 7 * 60 * 1000;
  static const int maxTries = 6;

  _Job? _job;

  /// True while a job is waiting or running.
  bool get pending => _job != null;

  @override
  void schedule(bool anyNetwork, {required bool replace}) {
    if (_job != null && !replace) return; // KEEP
    _job?.cancel();
    final _Job job = _Job(PhotoBackupConstraints.of(anyNetwork));
    _job = job;
    unawaited(_drive(job));
  }

  @override
  void cancel() {
    _job?.cancel();
    _job = null;
  }

  Future<bool> _allowed(PhotoBackupConstraints c) async {
    final PhotoNetworkNow now;
    try {
      now = await _network.now();
    } on Object {
      return false;
    }
    final bool network = switch (c.requiredNetworkType) {
      PhotoNetworkType.connected => now != PhotoNetworkNow.none,
      PhotoNetworkType.unmetered => now == PhotoNetworkNow.unmetered,
    };
    if (!network || !c.requiresBatteryNotLow) return network;
    try {
      return !await _battery.isLow();
    } on Object {
      return true; // a battery that cannot be read never holds the backup
    }
  }

  Future<void> _drive(_Job job) async {
    int attempt = 0;
    try {
      while (!job.cancelled) {
        while (!job.cancelled && !await _allowed(job.constraints)) {
          await job.wait(Future.any(<Future<void>>[_network.changes.first, Future<void>.delayed(recheck)]));
        }
        if (job.cancelled) return;
        attempt++;
        PhotoRunOutcome outcome;
        try {
          outcome = await _run(until: _clock() + stretchMs, cancelled: () => job.cancelled);
        } on Object {
          outcome = PhotoRunOutcome.retry;
        }
        if (job.cancelled) return;
        switch (outcome) {
          case PhotoRunOutcome.done:
            return;
          case PhotoRunOutcome.more:
            attempt = 0; // the next stretch is a new job (APPEND_OR_REPLACE)
          case PhotoRunOutcome.retry:
            if (attempt >= maxTries) return; // given up; the next change or app start asks again
            await job.wait(Future<void>.delayed(backoff * (1 << (attempt - 1))));
        }
      }
    } finally {
      if (identical(_job, job)) _job = null;
    }
  }
}

class _Job {
  _Job(this.constraints);

  final PhotoBackupConstraints constraints;
  bool cancelled = false;
  final Completer<void> _stop = Completer<void>();

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _stop.complete();
  }

  /// Waits for [f] or for this job to be cancelled, whichever comes first.
  Future<void> wait(Future<void> f) => Future.any(<Future<void>>[f.then((_) {}, onError: (Object _) {}), _stop.future]);
}
