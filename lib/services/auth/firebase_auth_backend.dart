// The thin package:firebase_auth adapter behind FirebaseAuthService ([AuthBackend]). Kotlin's FirebaseUser.toAuthUser()
// and the FirebaseAuthException classes AuthMessages switched on, by their Flutter error codes.
import 'package:firebase_auth/firebase_auth.dart';

import '../../domain/cloud_contracts.dart';
import '../firebase/firebase_provider.dart';
import 'credential_types.dart';
import 'firebase_auth_service.dart';
import 'sign_in_diagnostics.dart';

class FirebaseAuthBackend implements AuthBackend {
  FirebaseAuthBackend(this._authOf);

  /// Read per call (FirebaseProvider.auth).
  final FirebaseAuth Function() _authOf;

  @override
  Future<AuthUser?> currentUser() async => toAuthUser(_authOf().currentUser);

  @override
  Stream<AuthUser?> userChanges() => _authOf().authStateChanges().map(toAuthUser);

  @override
  Future<AuthUser?> signInWithGoogleIdToken(String idToken) async {
    try {
      final UserCredential r = await _authOf().signInWithCredential(GoogleAuthProvider.credential(idToken: idToken));
      return toAuthUser(r.user);
    } on FirebaseAuthException catch (e) {
      throw AuthBackendException(kindOf(e.code), e.message, null, 'FirebaseAuthException[${e.code}]');
    }
  }

  @override
  Future<void> signOut() => _authOf().signOut();

  /// The Android SDK's exception class for each Flutter error code (FirebaseAuthException subclasses).
  static AuthFailureKind kindOf(String code) => switch (code) {
        'network-request-failed' => AuthFailureKind.network,
        'too-many-requests' => AuthFailureKind.tooManyRequests,
        'user-disabled' || 'user-not-found' || 'user-token-expired' || 'invalid-user-token' => AuthFailureKind.invalidUser,
        'account-exists-with-different-credential' ||
        'credential-already-in-use' ||
        'email-already-in-use' =>
          AuthFailureKind.collision,
        'invalid-credential' ||
        'invalid-email' ||
        'wrong-password' ||
        'invalid-verification-code' ||
        'invalid-verification-id' ||
        'invalid-custom-token' ||
        'custom-token-mismatch' =>
          AuthFailureKind.invalidCredentials,
        _ => AuthFailureKind.other,
      };

  /// Kotlin `FirebaseUser.toAuthUser()`: provider data fills the gaps when the Firebase profile is empty.
  static AuthUser? toAuthUser(User? u) {
    if (u == null) return null;
    UserInfo? google;
    for (final UserInfo p in u.providerData) {
      if (p.providerId == 'google.com') {
        google = p;
        break;
      }
    }
    String? nonBlank(String? s) => s == null || s.trim().isEmpty ? null : s;
    return AuthUser(
      u.uid,
      u.email ?? google?.email,
      nonBlank(u.displayName) ?? nonBlank(google?.displayName),
      u.photoURL ?? google?.photoURL,
    );
  }
}

/// Kotlin `FirebaseAuthService(context, firebase, webClientId, ...)`: Firebase Auth only when [firebase] is available
/// (after FirebaseProvider.init); otherwise the service stays signed out and answers NotConfigured.
FirebaseAuthService firebaseAuthServiceFor(
  FirebaseProvider? firebase, {
  String? webClientId,
  CredentialRequester? credentials,
  SignInDiagnosticsStore? diagnostics,
  AuthPrefsStore? prefs,
  int Function()? wallClock,
}) =>
    FirebaseAuthService(
      backend: firebase != null && firebase.isAvailable ? FirebaseAuthBackend(() => firebase.auth) : null,
      webClientId: webClientId ?? firebase?.config.webClientId ?? '',
      credentials: credentials,
      diagnostics: diagnostics,
      prefs: prefs,
      wallClock: wallClock,
    );
