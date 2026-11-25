// Port of core/src/test/.../auth/SignInDiagnosticsTest.kt (10 tests): 0.2.6 "Sign-in details": what gets recorded per
// step, how it is cleaned, masked and formatted.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/firebase_auth_service.dart';
import 'package:coquina/services/auth/google_credential_flow.dart';
import 'package:coquina/services/auth/sign_in_diagnostics.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late int clock;
  const PlatformCredential token = PlatformCredential(PlatformCredential.googleIdTokenType, idToken: 'id');

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('coquina_sid');
    clock = 0;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  GoogleCredentialFlow flow(List<SignInStep> steps, List<(int, Object)> script) {
    final Queue<(int, Object)> queue = Queue<(int, Object)>.of(script);
    return GoogleCredentialFlow(
      webClientId: 'web-client.apps.googleusercontent.com',
      getCredential: (CredentialOption _) async {
        final (int ms, Object answer) = queue.removeFirst();
        clock += ms;
        if (answer is PlatformCredential) return answer;
        throw answer;
      },
      now: () => clock,
      onStep: steps.add,
    );
  }

  /// The real-world shape: Google's ApiException ("16: Account reauth failed.") under the Credential Manager one.
  CredentialException reauthWithCauses() {
    const ThrowableInfo root =
        ThrowableInfo('java.lang.IllegalStateException', 'token ya29.AAAABBBBCCCCDDDDEEEEFFFFGGGG for ada@example.com');
    const ThrowableInfo api = ThrowableInfo('java.lang.RuntimeException', '16: Account reauth failed.', root);
    return CredentialException(CredentialFailureKind.cancelled, '16: Account reauth failed.', api);
  }

  test('scriptedFailureChainIsRecordedStepByStepWithCauses', () async {
    final List<SignInStep> steps = <SignInStep>[];
    final CredentialOutcome outcome = await flow(steps, <(int, Object)>[
      (300, reauthWithCauses()),
      (200, CredentialException(CredentialFailureKind.noCredential, 'No credentials available')),
    ]).run(signedInBefore: false);
    expect(outcome, isA<CredentialOutcomeFailed>()); // behaviour unchanged by recording

    expect(<String>[for (final SignInStep s in steps) s.step], <String>['signInWithGoogle', 'googleIdFallback']);
    final SignInStep first = steps[0];
    expect(first.ok, isFalse);
    expect(first.elapsedMs, 300);
    expect(first.exceptionClass, 'androidx.credentials.exceptions.GetCredentialCancellationException');
    expect(first.type, CredentialException(CredentialFailureKind.cancelled, 'x').type);
    expect(first.message, '16: Account reauth failed.');
    expect(first.causes, const <SignInCause>[
      SignInCause('java.lang.RuntimeException', '16: Account reauth failed.'),
      SignInCause('java.lang.IllegalStateException', 'token ya29.[...] for [email]'),
    ]);
    expect(steps[1].exceptionClass, 'androidx.credentials.exceptions.NoCredentialException');
    expect(steps[1].elapsedMs, 200);
  });

  test('successIsRecordedAsOk', () async {
    final List<SignInStep> steps = <SignInStep>[];
    await flow(steps, <(int, Object)>[
      (100, CredentialException(CredentialFailureKind.noCredential, 'nothing authorised')),
      (2500, token),
    ]).run(signedInBefore: true);
    expect(<(String, bool)>[for (final SignInStep s in steps) (s.step, s.ok)],
        <(String, bool)>[('authorized', false), ('signInWithGoogle', true)]);
    expect(steps[1].elapsedMs, 2500);
    expect(steps[1].exceptionClass, isNull);
  });

  test('aFailingRecorderNeverChangesSignIn', () async {
    final CredentialOutcome outcome = await GoogleCredentialFlow(
      webClientId: 'w',
      getCredential: (CredentialOption _) async => token,
      now: () => 0,
      onStep: (SignInStep _) => throw StateError('recorder broke'),
    ).run(signedInBefore: false);
    expect(outcome, const CredentialOutcomeGot(token));
  });

  test('messagesAreSanitisedButNotCutTo90', () {
    final String long = 'Google said ${'something quite long and wordy, ' * 6}contact ada@example.com';
    final String cleaned = SignInDiagnostics.clean(long);
    expect(cleaned.length, greaterThan(90));
    expect(cleaned.endsWith('contact [email]'), isTrue);
    expect(SignInDiagnostics.clean('id eyJhbGciOiJSUzI1NiIsImtpZCI6IjEyMyJ9 end') == 'id [...] end', isTrue);
    final String huge = SignInDiagnostics.clean('word ' * 200);
    expect(huge.length, SignInDiagnostics.maxMessage);
    expect(huge.endsWith('...'), isTrue);
    // The short on-screen line is unchanged.
    expect(GoogleCredentialFlow.sanitize(long).length, lessThanOrEqualTo(90));
  });

  test('clientIdIsMaskedToPrefixTailAndHash', () {
    const String id = '235618445593-q1w2e3r4t5y6u7i8o9p0abc123.apps.googleusercontent.com';
    // The reference hash is over the part before ".apps" (that is how the known-good f7bbe255 was computed).
    const String head = '235618445593-q1w2e3r4t5y6u7i8o9p0abc123';
    final String sha = sha256.convert(utf8.encode(head)).toString().substring(0, 8);
    final String masked = SignInDiagnostics.maskClientId(id);
    expect(masked, '235618445593…abc123 (sha256 $sha)');
    expect(masked.contains('q1w2e3'), isFalse);
    expect(SignInDiagnostics.sha256Prefix(head), sha);
    // Same answer with surrounding whitespace, and the full-id hash is NOT what is shown.
    expect(SignInDiagnostics.maskClientId('  $id\n'), masked);
    expect(masked.contains(SignInDiagnostics.sha256Prefix(id)), isFalse);
    expect(SignInDiagnostics.maskClientId(''), '(not set in this build)');
  });

  test('aClientIdInsideAMessageIsMaskedNotDropped', () {
    const String msg = 'Invalid Idp Response: audience (OAuth 2.0 client ID) is '
        '235618445593-q1w2e3r4t5y6u7i8o9p0abc123.apps.googleusercontent.com for ada@example.com';
    final String cleaned = SignInDiagnostics.clean(msg);
    expect(cleaned.contains('q1w2e3'), isFalse, reason: cleaned);
    expect(cleaned.contains('ada@example.com'), isFalse, reason: cleaned);
    expect(cleaned.contains('[client 235618445593…abc123 (sha256 '), isTrue, reason: cleaned);
    expect(cleaned.endsWith('for [email]'), isTrue, reason: cleaned);
  });

  test('certSha1IsUpperColonHex', () {
    // SHA-1("abc") = a9993e36 4706816a ba3e2571 7850c26c 9cd0d89d
    expect(SignInDiagnostics.certSha1(utf8.encode('abc')), 'A9:99:3E:36:47:06:81:6A:BA:3E:25:71:78:50:C2:6C:9C:D0:D8:9D');
  });

  test('storeRoundTripsAndReportShowsEverything', () {
    final SignInDiagnosticsStore store = SignInDiagnosticsStore(File('${tmp.path}/d.json'));
    expect(store.load(), isNull);
    final SignInRecorder rec = SignInRecorder(store, 1763900000000);
    rec.step(SignInDiagnostics.failed('signInWithGoogle', reauthWithCauses(), 312));
    rec.step(SignInDiagnostics.ok(FirebaseAuthService.firebaseStep, 900));
    rec.finish('OK');
    final SignInAttempt? loaded = store.load();
    expect(loaded, isNotNull);
    expect(loaded!.steps.length, 2);

    const PhoneFacts facts = PhoneFacts(
      packageName: 'digital.bluegrass.coquina',
      versionName: '0.2.6',
      versionCode: 8,
      installer: 'com.android.vending',
      signingSha1: <String>['5F:AC:D9:FC'],
      playServicesVersion: '25.1.0',
      android: 'Android 15 (API 35)',
      device: 'Google Pixel 8',
    );
    final String text = SignInDiagnostics.report(loaded, facts, '235618445593-abcdefabc123.apps.googleusercontent.com');
    for (final String want in <String>[
      'Last sign-in attempt: 2025-11-23T',
      'Result: OK',
      '1. signInWithGoogle: FAILED after 312 ms',
      'type: ',
      'caused by: java.lang.RuntimeException: 16: Account reauth failed.',
      '2. firebase signInWithCredential: OK after 900 ms',
      'App: digital.bluegrass.coquina 0.2.6 (8)',
      'Installed by: com.android.vending',
      'Signing certificate SHA-1: 5F:AC:D9:FC',
      'Server client id: 235618445593…abc123 (sha256 ',
      'Google Play services: 25.1.0',
      'Android 15 (API 35), Google Pixel 8',
    ]) {
      expect(text.contains(want), isTrue, reason: 'missing: $want\n$text');
    }
    expect(text.contains('ada@example.com'), isFalse);
    expect(SignInDiagnostics.report(null, facts.copyWith(installer: null), '').contains('none recorded'), isTrue);
  });

  /// Kotlin read the real PackageManager under Robolectric. Here the native side (DiagnosticsChannel.kt) answers the
  /// channel; the test stands in for it with what Robolectric reports, and also checks that a missing native side
  /// never crashes.
  test('phoneFactsReadWithoutCrashing', () async {
    final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SignInDiagnostics.channel, (MethodCall call) async {
      expect(call.method, 'phoneFacts');
      return <String, Object?>{
        'packageName': 'digital.bluegrass.coquina',
        'versionName': '',
        'versionCode': 0,
        'installer': null,
        'signingSha1': <String>[],
        'playServicesVersion': null,
        'android': 'Android 15 (API 35)',
        'device': 'robolectric robolectric',
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SignInDiagnostics.channel, null));
    final PhoneFacts facts = await SignInDiagnostics.readPhoneFacts();
    expect(facts.packageName, 'digital.bluegrass.coquina');
    expect(facts.android.startsWith('Android '), isTrue);

    messenger.setMockMethodCallHandler(SignInDiagnostics.channel, null);
    final PhoneFacts none = await SignInDiagnostics.readPhoneFacts();
    expect(none.packageName, 'digital.bluegrass.coquina');
  });

  test('authServiceRecordsEveryAttemptEvenNotConfigured', () async {
    final SignInDiagnosticsStore store = SignInDiagnosticsStore(File('${tmp.path}/a.json'));
    final FirebaseAuthService service = FirebaseAuthService(diagnostics: store, wallClock: () => 42);
    expect(await service.signInWithGoogle(FakeUiHost.instance), isA<AuthResultNotConfigured>());
    final SignInAttempt saved = store.load()!;
    expect(saved.startedAt, 42);
    expect(saved.outcome.startsWith('Not configured'), isTrue);
    expect(saved.steps, isEmpty);
  });
}
