// Port of core/src/test/.../auth/FirebaseAuthServiceTest.kt (5 tests). Kotlin ran under Robolectric (where the
// FirebaseProvider never initialises) and against the Auth emulator through the Android SDK; here the provider never
// initialises under `flutter test`, and the emulator round trip goes through the Auth emulator's REST API
// (test/services/support/emulators.dart), gated on COQUINA_EMULATORS=1.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/firebase_auth_backend.dart';
import 'package:coquina/services/auth/firebase_auth_service.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:coquina/services/firebase/firebase_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/emulators.dart';

void main() {
  test('withoutFirebaseItStaysSignedOutAndNeverThrows', () async {
    // Under `flutter test` the provider never initialises Firebase, exactly like a build with nothing configured.
    final FirebaseProvider provider = FirebaseProvider();
    await provider.init();
    final FirebaseAuthService service =
        firebaseAuthServiceFor(provider, webClientId: 'web-client.apps.googleusercontent.com');
    expect(service.googleSignInAvailable, isFalse);
    expect(service.signedInUser.value, isNull);
    expect(await service.signInWithGoogle(FakeUiHost.instance), isA<AuthResultNotConfigured>());
    expect(await service.signInWithGoogleIdToken('not-a-token'), isA<AuthResultNotConfigured>());
    await service.signOut();
    expect(service.signedInUser.value, isNull);
  });

  test('nullProviderAndBlankClientIdIsNotConfigured', () async {
    final FirebaseAuthService service = firebaseAuthServiceFor(null);
    expect(service.googleSignInAvailable, isFalse);
    expect(await service.signInWithGoogle(FakeUiHost.instance), const AuthResultNotConfigured());
    expect(
      ((await service.signInWithGoogle(FakeUiHost.instance)) as AuthResultNotConfigured).message,
      'Google sign-in is being set up. Everything else works without an account.',
    );
  });

  test('credentialFailuresBecomeFriendlyMessages', () {
    expect(AuthMessages.forCredentialException(CredentialException(CredentialFailureKind.cancelled, 'closed')),
        const AuthResultCancelled());
    expect(AuthMessages.forCredentialException(CredentialException(CredentialFailureKind.noCredential, 'none')),
        const AuthResultError(AuthMessages.noAccount));
    expect(AuthMessages.forCredentialException(CredentialException(CredentialFailureKind.interrupted, 'x')),
        const AuthResultError(AuthMessages.interrupted));
    expect(AuthMessages.forCredentialException(CredentialException(CredentialFailureKind.unknown, 'secret-ish detail')),
        const AuthResultError(AuthMessages.generic));
  });

  test('firebaseFailuresBecomeFriendlyMessagesWithoutExceptionText', () {
    expect(AuthMessages.forFirebaseException(AuthBackendException(AuthFailureKind.network, 'host unreachable')).message,
        AuthMessages.offline);
    final AuthResultError generic =
        AuthMessages.forFirebaseException(const ThrowableInfo('java.lang.IllegalStateException', 'token=abc.def.ghi'));
    expect(generic.message, AuthMessages.generic);
    expect(generic.message.contains('token'), isFalse);
  });

  /// Real round trip against the Auth emulator. The emulator accepts an unsigned JSON "id token", so no Google
  /// account is needed.
  test('signsInAndOutAgainstTheAuthEmulator', () async {
    final FirebaseAuthService service = FirebaseAuthService(backend: RestAuthBackend());
    const String token = '{"sub":"coquina-test-1","email":"tester@example.com","email_verified":true,"name":"Test Cook"}';

    final AuthResult result = await service.signInWithGoogleIdToken(token).timeout(const Duration(seconds: 20));
    expect(result, isA<AuthResultSuccess>(), reason: 'got $result');
    final AuthUser user = (result as AuthResultSuccess).user;
    expect(user.email, 'tester@example.com');
    expect(service.signedInUser.value, user);

    await service.signOut();
    expect(service.signedInUser.value, isNull);
  }, skip: emulatorsUp ? false : emulatorsSkipReason);
}
