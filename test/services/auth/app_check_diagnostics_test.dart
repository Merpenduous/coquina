// Port of core/src/test/.../auth/AppCheckDiagnosticsTest.kt (6 tests): 0.2.8, the App Check section of Sign-in
// details. The token itself must never appear.
import 'dart:async';

import 'package:coquina/services/auth/app_check_diagnostics.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const int now = 1763930000000;

  tearDown(AppCheckDiagnostics.clearAiCalls);

  test('ok_showsExpiryOnly', () async {
    final TokenCheck check = await AppCheckDiagnostics.check(AppCheckSource('Play Integrity', () async => now + 3600000));
    expect(check, const TokenCheckOk(now + 3600000));
    final String text = AppCheckDiagnostics.section('Play Integrity', check, now, lastCall: null, lastError: null);
    expect(text.contains('Provider: Play Integrity'), isTrue, reason: text);
    expect(text.contains('Token: OK, expires 2025-11-23T21:33:20Z (in 60 min)'), isTrue, reason: text);
    expect(text.contains('Last AI call: none since the app started'), isTrue, reason: text);
  });

  test('failure_showsClassSanitisedMessageAndCauses', () async {
    const String secret = 'eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9abcdefghijklmnop';
    const ThrowableInfo error = ThrowableInfo(
      'java.lang.IllegalStateException',
      'App attestation failed for ada@example.com token $secret',
      ThrowableInfo('java.io.IOException', 'Too many attempts (-8)', ThrowableInfo('java.lang.RuntimeException', 'inner')),
    );
    final TokenCheck check = await AppCheckDiagnostics.check(AppCheckSource('Play Integrity', () async => throw error));
    final TokenCheckFailed failed = check as TokenCheckFailed;
    expect(failed.exceptionClass, 'java.lang.IllegalStateException');
    expect(<String>[for (final c in failed.causes) c.className], <String>['java.io.IOException', 'java.lang.RuntimeException']);
    final String text = AppCheckDiagnostics.section('Play Integrity', check, now, lastCall: null, lastError: null);
    expect(text.contains('Token: FAILED'), isTrue, reason: text);
    expect(text.contains('exception: java.lang.IllegalStateException'), isTrue, reason: text);
    expect(text.contains('caused by: java.io.IOException: Too many attempts (-8)'), isTrue, reason: text);
    expect(text.contains('[email]'), isTrue, reason: text);
    expect(text.contains('ada@example.com'), isFalse, reason: text);
    expect(text.contains(secret), isFalse, reason: text);
  });

  test('noProbe_isSkippedWithTheReason', () async {
    final TokenCheck check =
        await AppCheckDiagnostics.check(const AppCheckSource('none (emulators)', null, 'the emulators do not use App Check'));
    final String text = AppCheckDiagnostics.section('none (emulators)', check, now, lastCall: null, lastError: null);
    expect(text.contains('Token: not checked (the emulators do not use App Check)'), isTrue, reason: text);
  });

  test('noAnswer_timesOut', () {
    fakeAsync((FakeAsync async) {
      TokenCheck? check;
      AppCheckDiagnostics.check(AppCheckSource('Debug', () => Completer<int>().future)).then((TokenCheck c) => check = c);
      async.elapse(const Duration(milliseconds: AppCheckDiagnostics.timeoutMs));
      expect((check! as TokenCheckFailed).exceptionClass, 'timeout');
    });
  });

  test('stillChecking', () {
    expect(AppCheckDiagnostics.section('Debug', null, now, lastCall: null, lastError: null).contains('Token: checking'), isTrue);
  });

  test('lastAiError_isKeptAfterALaterSuccess', () {
    AppCheckDiagnostics.recordAiError(
      'aiRequest',
      'UNAUTHENTICATED (UNAUTHENTICATED)',
      const ThrowableInfo('java.lang.IllegalStateException', 'Unauthenticated',
          ThrowableInfo('java.lang.RuntimeException', 'App Check token is invalid.')),
      at: now,
    );
    String text = AppCheckDiagnostics.section('Play Integrity', null, now);
    expect(text.contains('Last AI call: aiRequest FAILED'), isTrue, reason: text);
    expect(text.contains('Last AI error: UNAUTHENTICATED (UNAUTHENTICATED) (aiRequest,'), isTrue, reason: text);
    expect(text.contains('detail: IllegalStateException: Unauthenticated <- RuntimeException: App Check token is invalid.'), isTrue,
        reason: text);
    AppCheckDiagnostics.recordAiOk('getQuota', at: now + 1000);
    text = AppCheckDiagnostics.section('Play Integrity', null, now);
    expect(text.contains('Last AI call: getQuota OK'), isTrue, reason: text);
    expect(text.contains('Last AI error: UNAUTHENTICATED'), isTrue, reason: text);
  });
}
