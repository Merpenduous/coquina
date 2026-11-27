// The thin package:firebase_auth adapter behind FirebaseAuthService ([AuthBackend]). Kotlin's FirebaseUser.toAuthUser()
// and the FirebaseAuthException classes AuthMessages switched on, by their Flutter error codes.
import 'package:firebase_auth/firebase_auth.dart';

import '../../domain/cloud_contracts.dart';
import '../firebase/firebase_provider.dart';
import 'credential_types.dart';
import 'firebase_auth_service.dart';
import 'sign_in_diagnostics.dart';

class FirebaseAuthBackend implements AuthBackend, AppleSignInBackend, EmailSignInBackend {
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

  /// Phase 7 (iPhone): firebase_auth's native Apple flow (ASAuthorizationController with a SHA-256 nonce, then
  /// `OAuthProvider.appleCredential(withIDToken:rawNonce:fullName:)`, which also fills the display name on the first
  /// sign-in). Apple gives the name and email only the first time; with "Hide My Email" the email is a
  /// privaterelay.appleid.com address, so the server's family allowlist matches these accounts by uid.
  @override
  Future<AuthUser?> signInWithApple() async {
    final AppleAuthProvider provider = AppleAuthProvider()
      ..addScope('email')
      ..addScope('name');
    try {
      final UserCredential r = await _authOf().signInWithProvider(provider);
      return toAuthUser(r.user);
    } on FirebaseAuthException catch (e) {
      throw appleFailureOf(e.code, e.message);
    }
  }

  /// The iOS plugin's codes for the Apple sheet (FLTFirebaseAuthPlugin didCompleteWithError) and Firebase's own.
  static Object appleFailureOf(String code, String? message) => switch (code) {
        'canceled' || 'web-context-canceled' => AppleSignInException(AppleFailureKind.cancelled, message),
        'operation-not-allowed' => AppleSignInException(AppleFailureKind.notEnabled, message),
        'failed' || 'invalid-response' || 'not-handled' || 'unknown' =>
          AppleSignInException(AppleFailureKind.sheetFailed, '$code: ${message ?? ''}'),
        _ => AuthBackendException(kindOf(code), message, null, 'FirebaseAuthException[$code]'),
      };

  /// Todd's change (1.0.23): Reviewer sign-in. signInWithEmailAndPassword only; Firebase's message (which can name
  /// the email) is dropped, only the short code travels on.
  @override
  Future<AuthUser?> signInWithEmailAndPassword(String email, String password) async {
    try {
      final UserCredential r = await _authOf().signInWithEmailAndPassword(email: email, password: password);
      return toAuthUser(r.user);
    } on FirebaseAuthException catch (e) {
      throw emailFailureOf(e.code);
    }
  }

  /// Todd's change (1.0.23): firebase_auth's codes for an email + password sign-in. With email enumeration
  /// protection on (the default for new projects) a wrong password and an unknown email both come back as
  /// invalid-credential (INVALID_LOGIN_CREDENTIALS on some platforms).
  static EmailSignInException emailFailureOf(String code) => EmailSignInException(
        switch (code) {
          'wrong-password' || 'user-not-found' || 'invalid-credential' || 'INVALID_LOGIN_CREDENTIALS' =>
            EmailFailureKind.noMatch,
          'invalid-email' => EmailFailureKind.badEmail,
          'too-many-requests' => EmailFailureKind.tooManyTries,
          'network-request-failed' => EmailFailureKind.offline,
          'user-disabled' => EmailFailureKind.disabled,
          _ => EmailFailureKind.other,
        },
        code,
      );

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

  /// Kotlin `FirebaseUser.toAuthUser()`: provider data fills the gaps when the Firebase profile is empty. Phase 7:
  /// an Apple-only account (iPhone) has no google.com entry, so apple.com fills them instead.
  static AuthUser? toAuthUser(User? u) {
    if (u == null) return null;
    UserInfo? google;
    for (final UserInfo p in u.providerData) {
      if (p.providerId == 'google.com') {
        google = p;
        break;
      }
    }
    if (google == null) {
      for (final UserInfo p in u.providerData) {
        if (p.providerId == 'apple.com') {
          google = p;
          break;
        }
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
/// (after FirebaseProvider.init); otherwise the service stays signed out and answers NotConfigured. [appleSignIn]
/// (Phase 7): true on iOS only, where "Continue with Apple" is offered. [googleNeedsWebClientId] (Phase 7): false on
/// iOS (Google signs in with the plist's iOS client there).
FirebaseAuthService firebaseAuthServiceFor(
  FirebaseProvider? firebase, {
  String? webClientId,
  CredentialRequester? credentials,
  SignInDiagnosticsStore? diagnostics,
  AuthPrefsStore? prefs,
  int Function()? wallClock,
  bool appleSignIn = false,
  bool googleNeedsWebClientId = true,
}) {
  final FirebaseAuthBackend? backend =
      firebase != null && firebase.isAvailable ? FirebaseAuthBackend(() => firebase.auth) : null;
  return FirebaseAuthService(
      backend: backend,
      apple: appleSignIn ? backend : null,
      email: backend, // Todd's change (1.0.23): Reviewer sign-in, wherever Firebase is available
      googleNeedsWebClientId: googleNeedsWebClientId,
      webClientId: webClientId ?? firebase?.config.webClientId ?? '',
      credentials: credentials,
      diagnostics: diagnostics,
      prefs: prefs,
      wallClock: wallClock,
    );
}
