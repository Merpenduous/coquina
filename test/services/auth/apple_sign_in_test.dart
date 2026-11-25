// Phase 7 (iPhone): Sign in with Apple through FirebaseAuthService, with a fake backend in place of firebase_auth's
// native Apple flow. Same pattern as Google: every attempt is recorded for Sign-in details, a closed sheet says
// nothing, failures get plain-English messages and a short code under the button.
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/firebase_auth_backend.dart';
import 'package:coquina/services/auth/firebase_auth_service.dart';
import 'package:coquina/services/auth/sign_in_diagnostics.dart';
import 'package:coquina/services/firebase/firebase_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const AuthUser _relay = AuthUser('apple-uid-1', 'x7k2@privaterelay.appleid.com', 'Ada Lovelace', null);

class _Backend implements AuthBackend, AppleSignInBackend {
  Object? appleThrows;
  AuthUser? appleUser = _relay;
  int appleCalls = 0;

  @override
  Future<AuthUser?> currentUser() async => null;

  @override
  Stream<AuthUser?> userChanges() => const Stream<AuthUser?>.empty();

  @override
  Future<AuthUser?> signInWithGoogleIdToken(String idToken) async => null;

  @override
  Future<AuthUser?> signInWithApple() async {
    appleCalls++;
    final Object? e = appleThrows;
    if (e != null) throw e;
    return appleUser;
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  late Directory dir;
  late SignInDiagnosticsStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('apple-sign-in-');
    store = SignInDiagnosticsStore(File('${dir.path}/sign_in_diagnostics.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  FirebaseAuthService service(_Backend b, {bool apple = true, bool online = true}) => FirebaseAuthService(
        backend: b,
        apple: apple ? b : null,
        diagnostics: store,
        isOnline: () async => online,
      );

  test('offeredOnlyWithAnAppleBackendAndFirebase', () async {
    final _Backend b = _Backend();
    expect(service(b).appleSignInAvailable, isTrue);
    expect(service(b, apple: false).appleSignInAvailable, isFalse);
    expect(FirebaseAuthService(apple: b).appleSignInAvailable, isFalse, reason: 'no Firebase in this build');
    expect(FakeAuthService().appleSignInAvailable, isFalse, reason: 'Android and tests never show it');
    final FirebaseProvider noFirebase = FirebaseProvider();
    await noFirebase.init();
    expect(firebaseAuthServiceFor(noFirebase, appleSignIn: true).appleSignInAvailable, isFalse);
  });

  test('notOffered_answersBeingSetUp_withoutAskingApple', () async {
    final _Backend b = _Backend();
    final AuthResult r = await service(b, apple: false).signInWithApple(FlutterUiHost.instance);
    expect(r, const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage));
    expect(b.appleCalls, 0);
  });

  test('success_signsIn_clearsTheLastProblem_andIsRecorded', () async {
    final _Backend b = _Backend();
    final FirebaseAuthService s = service(b);
    final AuthResult r = await s.signInWithApple(FlutterUiHost.instance);
    expect(r, const AuthResultSuccess(_relay));
    expect(s.signedInUser.value, _relay);
    expect(s.lastSignInProblem.value, isNull);
    final SignInAttempt attempt = store.load()!;
    expect(attempt.outcome, 'OK');
    expect(attempt.steps.single.step, FirebaseAuthService.appleStep);
    expect(attempt.steps.single.ok, isTrue);
  });

  test('aClosedSheet_isSilent', () async {
    final _Backend b = _Backend()..appleThrows = AppleSignInException(AppleFailureKind.cancelled, 'canceled');
    final FirebaseAuthService s = service(b);
    expect(await s.signInWithApple(FlutterUiHost.instance), const AuthResultCancelled());
    expect(s.lastSignInProblem.value, isNull);
    expect(s.signedInUser.value, isNull);
    expect(store.load()!.outcome, 'Cancelled');
  });

  test('providerNotEnabledInFirebase_saysBeingSetUp', () async {
    final _Backend b = _Backend()..appleThrows = AppleSignInException(AppleFailureKind.notEnabled, 'not allowed');
    final FirebaseAuthService s = service(b);
    expect(await s.signInWithApple(FlutterUiHost.instance),
        const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage));
    expect(s.lastSignInProblem.value, startsWith('Apple: '));
  });

  test('failures_becomeFriendlyMessages_andAShortCode', () async {
    Future<AuthResult> withError(Object e) => service(_Backend()..appleThrows = e).signInWithApple(FlutterUiHost.instance);
    expect(await withError(AppleSignInException(AppleFailureKind.sheetFailed, 'failed: x')),
        const AuthResultError(AuthMessages.appleSheetFailed));
    expect(await withError(AuthBackendException(AuthFailureKind.invalidCredentials, 'bad token')),
        const AuthResultError(AuthMessages.appleRejected));
    expect(await withError(AuthBackendException(AuthFailureKind.network, 'offline')),
        const AuthResultError(AuthMessages.offline));
    expect(await withError(AuthBackendException(AuthFailureKind.collision, 'exists')),
        const AuthResultError(AuthMessages.collision));
    expect(await withError(StateError('boom')), const AuthResultError(AuthMessages.generic));

    final FirebaseAuthService s = service(_Backend()
      ..appleThrows = AuthBackendException(AuthFailureKind.network, 'host unreachable', null,
          'FirebaseAuthException[network-request-failed]'));
    await s.signInWithApple(FlutterUiHost.instance);
    expect(s.lastSignInProblem.value, 'Apple: FirebaseAuthException[network-request-failed] (host unreachable)');
    expect(store.load()!.steps.single.ok, isFalse);
  });

  test('offline_isSaidBeforeAppleIsAsked', () async {
    final _Backend b = _Backend();
    expect(await service(b, online: false).signInWithApple(FlutterUiHost.instance),
        const AuthResultError(AuthMessages.offline));
    expect(b.appleCalls, 0);
  });

  test('signedInBefore_isLeftForGoogle', () async {
    final InMemoryAuthPrefsStore prefs = InMemoryAuthPrefsStore();
    final _Backend b = _Backend();
    await FirebaseAuthService(backend: b, apple: b, prefs: prefs).signInWithApple(FlutterUiHost.instance);
    expect(prefs.value.signedInBefore, isFalse);
  });

  test('theIosPluginsCodes_mapToTheRightFailure', () {
    AppleFailureKind? kind(String code) {
      final Object e = FirebaseAuthBackend.appleFailureOf(code, 'm');
      return e is AppleSignInException ? e.kind : null;
    }

    expect(kind('canceled'), AppleFailureKind.cancelled);
    expect(kind('web-context-canceled'), AppleFailureKind.cancelled);
    expect(kind('operation-not-allowed'), AppleFailureKind.notEnabled);
    for (final String c in <String>['failed', 'invalid-response', 'not-handled', 'unknown']) {
      expect(kind(c), AppleFailureKind.sheetFailed, reason: c);
    }
    final Object other = FirebaseAuthBackend.appleFailureOf('invalid-credential', 'm');
    expect(other, isA<AuthBackendException>());
    expect((other as AuthBackendException).kind, AuthFailureKind.invalidCredentials);
    expect(other.className, 'FirebaseAuthException[invalid-credential]');
  });

  test('googleOnIos_needsNoWebClientId', () {
    final _Backend b = _Backend();
    expect(FirebaseAuthService(backend: b).googleSignInAvailable, isFalse, reason: 'Android: no web client id, no Google');
    expect(FirebaseAuthService(backend: b, googleNeedsWebClientId: false).googleSignInAvailable, isTrue);
    expect(FirebaseAuthService(googleNeedsWebClientId: false).googleSignInAvailable, isFalse, reason: 'no Firebase');
  });

  test('signInDetails_onAnIphone_leaveOutTheAndroidOnlyLines', () {
    const PhoneFacts iphone = PhoneFacts(
      packageName: 'digital.bluegrass.coquina',
      versionName: '1.0.0',
      versionCode: 101,
      installer: 'TestFlight',
      signingSha1: <String>[],
      playServicesVersion: null,
      android: 'iOS 18.2',
      device: 'Apple iPhone16,1',
    );
    final String text = SignInDiagnostics.report(null, iphone, null);
    expect(text, contains('App: digital.bluegrass.coquina 1.0.0 (101)'));
    expect(text, contains('Installed by: TestFlight'));
    expect(text, isNot(contains('Signing certificate')));
    expect(text, isNot(contains('Google Play services')));
    expect(text, endsWith('iOS 18.2, Apple iPhone16,1'));

    const PhoneFacts android = PhoneFacts(
      packageName: 'digital.bluegrass.coquina',
      versionName: '1.0.0',
      versionCode: 100,
      installer: null,
      signingSha1: <String>[],
      playServicesVersion: null,
      android: 'Android 16 (API 36)',
      device: 'Google Pixel 9',
    );
    final String a = SignInDiagnostics.report(null, android, null);
    expect(a, contains('Signing certificate SHA-1: unknown'));
    expect(a, contains('Google Play services: not installed'));
  });

  test('appCheckProvider_namesAppAttestOnIosRelease', () {
    expect(AppCheckInstaller.providerFor(debug: true, ios: true), 'Debug');
    expect(AppCheckInstaller.providerFor(debug: true, ios: false), 'Debug');
    expect(AppCheckInstaller.providerFor(debug: false, ios: false), 'Play Integrity');
    expect(AppCheckInstaller.providerFor(debug: false, ios: true), 'App Attest');
  });
}
