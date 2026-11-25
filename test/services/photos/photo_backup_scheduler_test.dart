// Phase 6 prep: photo backup waits while the battery is low (Todd's decision; Kotlin's WorkManager job had
// requiresBatteryNotLow). InProcessPhotoBackupScheduler with a fake network and a fake battery, plus the channel adapter.
import 'dart:async';

import 'package:coquina/services/photos/photo_backup_scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Network implements PhotoNetwork {
  PhotoNetworkNow value = PhotoNetworkNow.unmetered;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  void set(PhotoNetworkNow v) {
    value = v;
    _changes.add(null);
  }

  @override
  Future<PhotoNetworkNow> now() async => value;

  @override
  Stream<void> get changes => _changes.stream;
}

class _Battery implements PhotoBattery {
  bool low = false;
  bool throws = false;
  int asked = 0;

  @override
  Future<bool> isLow() async {
    asked++;
    if (throws) throw StateError('no battery');
    return low;
  }
}

Future<void> _until(bool Function() check) async {
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!check()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('condition not met in 5 s');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Network network;
  late _Battery battery;
  late int runs;

  InProcessPhotoBackupScheduler scheduler() => InProcessPhotoBackupScheduler(
        ({required int until, required bool Function() cancelled}) async {
          runs++;
          return PhotoRunOutcome.done;
        },
        network: network,
        battery: battery,
        recheck: const Duration(milliseconds: 20),
      );

  setUp(() {
    network = _Network();
    battery = _Battery();
    runs = 0;
  });

  test('constraintsStillAskForABatteryThatIsNotLow', () {
    expect(PhotoBackupConstraints.of(false).requiresBatteryNotLow, isTrue);
    expect(PhotoBackupConstraints.of(true).requiresBatteryNotLow, isTrue);
  });

  test('lowBattery_waits_thenRunsOnceItRecovers', () async {
    battery.low = true;
    final InProcessPhotoBackupScheduler s = scheduler();
    s.schedule(false, replace: false);
    await _until(() => battery.asked >= 3); // looked again on its own, without any network change
    expect(runs, 0, reason: 'nothing uploads while the battery is low');
    expect(s.pending, isTrue);
    battery.low = false;
    await _until(() => runs == 1);
    await _until(() => !s.pending);
  });

  test('batteryIsOnlyAskedOnceTheNetworkIsRight', () async {
    network.value = PhotoNetworkNow.metered;
    battery.low = false;
    final InProcessPhotoBackupScheduler s = scheduler();
    s.schedule(false, replace: false); // Wi-Fi only
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(runs, 0);
    expect(battery.asked, 0);
    network.set(PhotoNetworkNow.unmetered);
    await _until(() => runs == 1);
    expect(battery.asked, greaterThanOrEqualTo(1));
    s.cancel();
  });

  test('cancelWhileWaitingForTheBattery_neverRuns', () async {
    battery.low = true;
    final InProcessPhotoBackupScheduler s = scheduler();
    s.schedule(true, replace: false);
    await _until(() => battery.asked >= 1);
    s.cancel();
    battery.low = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(runs, 0);
    expect(s.pending, isFalse);
  });

  test('aBatteryThatCannotBeRead_neverHoldsTheBackup', () async {
    battery.throws = true;
    scheduler().schedule(false, replace: false);
    await _until(() => runs == 1);
  });

  group('ChannelPhotoBattery', () {
    const MethodChannel channel = MethodChannel(ChannelPhotoBattery.name);
    final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('readsTheAppsBatteryChannel', () async {
      final List<String> calls = <String>[];
      Object? answer = true;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        return answer;
      });
      expect(await const ChannelPhotoBattery().isLow(), isTrue);
      answer = false;
      expect(await const ChannelPhotoBattery().isLow(), isFalse);
      answer = null; // the phone gave no battery state
      expect(await const ChannelPhotoBattery().isLow(), isFalse);
      expect(calls, <String>['isLow', 'isLow', 'isLow']);
    });

    test('noNativeHalf_countsAsNotLow', () async {
      // No handler at all (iPhone today): MissingPluginException is not "low".
      expect(await const ChannelPhotoBattery().isLow(), isFalse);
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async => throw PlatformException(code: 'x'));
      expect(await const ChannelPhotoBattery().isLow(), isFalse);
    });
  });
}
