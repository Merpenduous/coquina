// Twins of the Kotlin AppCheckDetailsTest (app/src/test/.../AppCheckDetailsTest.kt, 3 tests): 0.2.8 Sign-in details
// gains an App Check section (provider, token check on open, last AI error). The probe's throwable is a ThrowableInfo
// (Phase 4's stand-in for a JVM exception with its class name and cause).
import 'dart:async';

import 'package:coquina/features/account/sign_in_details.dart';
import 'package:coquina/services/auth/app_check_diagnostics.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

const int _now = 1763930000000;

String _sheetText(WidgetTester tester) =>
    tester.widget<SelectableText>(find.byKey(const ValueKey<String>(signInDetailsTextTag))).data ?? '';

Future<void> _waitForSheet(WidgetTester tester, String text) =>
    waitUntil(tester, () => find.byKey(const ValueKey<String>(signInDetailsTextTag)).evaluate().isNotEmpty && _sheetText(tester).contains(text),
        what: 'sheet text "$text"');

Future<void> _pumpSheet(WidgetTester tester, CloudServices c, {AppCheckSource Function()? appCheck, FakePlatformActions? platform}) =>
    pumpScreen(
      tester,
      c,
      Scaffold(body: SingleChildScrollView(child: SignInDetailsSheet(onClose: () {}, appCheck: appCheck, now: () => _now))),
      platform: platform,
    );

void main() {
  tearDown(AppCheckDiagnostics.clearAiCalls);

  testScreen('success_showsProviderAndExpiry_neverTheToken', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    final Completer<void> gate = Completer<void>();
    final AppCheckSource source = AppCheckSource('Play Integrity', () async {
      await gate.future;
      return _now + 30 * 60000;
    });
    await _pumpSheet(tester, c, appCheck: () => source, platform: platform);
    await _waitForSheet(tester, 'Token: checking');
    expect(_sheetText(tester).contains('Provider: Play Integrity'), isTrue);
    gate.complete();
    await _waitForSheet(tester, 'Token: OK, expires');
    final String text = _sheetText(tester);
    expect(text.contains('(in 30 min)'), isTrue, reason: text);
    expect(text.contains('Last sign-in attempt'), isTrue, reason: text); // the 0.2.6 report is still first
    expect(text.indexOf('App Check') > text.indexOf('Server client id'), isTrue, reason: text);

    await tester.tap(find.text('Copy'));
    await waitForText(tester, 'Copied');
    expect(platform.copied.single, text);
  });

  testScreen('failure_showsExceptionCausesAndLastAiError', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester);
    AppCheckDiagnostics.recordAiError(
      'aiRequest',
      'UNAUTHENTICATED (UNAUTHENTICATED)',
      const ThrowableInfo('java.lang.IllegalStateException', 'Unauthenticated'),
      at: _now,
    );
    final AppCheckSource source = AppCheckSource(
      'Play Integrity',
      () async => throw const ThrowableInfo(
        'java.lang.IllegalStateException',
        'Error returned from API. code: 403 body: App attestation failed.',
        ThrowableInfo('java.lang.RuntimeException', '-9 NETWORK_ERROR for bob@example.com'),
      ),
    );
    await _pumpSheet(tester, c, appCheck: () => source);
    await _waitForSheet(tester, 'Token: FAILED');
    final String text = _sheetText(tester);
    expect(text.contains('exception: java.lang.IllegalStateException'), isTrue, reason: text);
    expect(text.contains('message: Error returned from API. code: 403 body: App attestation failed.'), isTrue, reason: text);
    expect(text.contains('caused by: java.lang.RuntimeException: -9 NETWORK_ERROR for [email]'), isTrue, reason: text);
    expect(text.contains('bob@example.com'), isFalse, reason: text);
    expect(text.contains('Last AI error: UNAUTHENTICATED (UNAUTHENTICATED) (aiRequest'), isTrue, reason: text);
  });

  testScreen('noFirebase_saysNotChecked', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester);
    await _pumpSheet(tester, c);
    await _waitForSheet(tester, 'Token: not checked (Firebase is not available in this build)');
    expect(_sheetText(tester).contains('Last AI call: none since the app started'), isTrue);
  });
}
