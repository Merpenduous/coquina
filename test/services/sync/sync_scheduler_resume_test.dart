// Phase 7 (iPhone): nothing runs while iOS has the app in the background (Todd deferred background sync), so when the
// app comes back to the front InProcessSyncScheduler.resume() runs a drain that was waiting out its backoff now.
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resume_runsAWaitingDrainNow_andKeepsTheBackoffCount', () {
    fakeAsync((FakeAsync async) {
      final List<bool> answers = <bool>[false, false, true];
      int drains = 0;
      final InProcessSyncScheduler s = InProcessSyncScheduler(() async {
        drains++;
        return answers.removeAt(0);
      });
      s.schedule();
      async.flushMicrotasks();
      async.elapse(Duration.zero);
      expect(drains, 1);
      expect(s.pending, isTrue, reason: 'waiting 30 s after a failure');

      async.elapse(const Duration(seconds: 5));
      s.resume();
      async.elapse(Duration.zero);
      expect(drains, 2, reason: 'back in front: no waiting out the rest of the backoff');
      // The second failure waits 60 s (the count was kept), not 30 s.
      async.elapse(const Duration(seconds: 59));
      expect(drains, 2);
      async.elapse(const Duration(seconds: 1));
      expect(drains, 3);
      expect(s.pending, isFalse);
    });
  });

  test('resume_withNothingWaiting_isOneDrain', () {
    fakeAsync((FakeAsync async) {
      int drains = 0;
      final InProcessSyncScheduler s = InProcessSyncScheduler(() async {
        drains++;
        return true;
      });
      s.resume();
      async.elapse(Duration.zero);
      expect(drains, 1);
      async.elapse(const Duration(hours: 1));
      expect(drains, 1);
    });
  });

  test('resume_whileADrainRuns_leavesItAlone', () {
    fakeAsync((FakeAsync async) {
      int drains = 0;
      final InProcessSyncScheduler s = InProcessSyncScheduler(() async {
        drains++;
        await Future<void>.delayed(const Duration(seconds: 10));
        return true;
      });
      s.schedule();
      async.elapse(const Duration(seconds: 1));
      expect(drains, 1);
      s.resume();
      async.elapse(const Duration(seconds: 20));
      expect(drains, 1);
    });
  });
}
