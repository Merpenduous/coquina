// The Credential Manager and Firebase Auth types the Kotlin sign-in code reads, as plain Dart values, so the flow and
// its messages are tested without a phone. The Android adapter (credential_manager_android.dart) turns
// google_sign_in_android's Credential Manager answers into these; the Firebase adapter (firebase_auth_backend.dart)
// turns FirebaseAuthException codes into [AuthBackendException].
import '../diagnostics/throwable_info.dart';

/// androidx.credentials `CredentialOption`, the two kinds Coquina asks for.
sealed class CredentialOption {
  const CredentialOption(this.serverClientId);

  final String serverClientId;
}

/// `GetGoogleIdOption` (the quiet authorised-account request and the plain chooser fallback).
final class GoogleIdOption extends CredentialOption {
  const GoogleIdOption(super.serverClientId, {required this.filterByAuthorizedAccounts, required this.autoSelectEnabled});

  final bool filterByAuthorizedAccounts;
  final bool autoSelectEnabled;

  @override
  String toString() => 'GoogleIdOption(filterByAuthorizedAccounts=$filterByAuthorizedAccounts, '
      'autoSelectEnabled=$autoSelectEnabled)';
}

/// `GetSignInWithGoogleOption` (the explicit "Sign in with Google" flow).
final class SignInWithGoogleOption extends CredentialOption {
  const SignInWithGoogleOption(super.serverClientId);

  @override
  String toString() => 'SignInWithGoogleOption';
}

/// androidx.credentials `Credential`: its [type] and, for a Google id token credential, the token.
final class PlatformCredential {
  const PlatformCredential(this.type, {this.idToken});

  /// `GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL`.
  static const String googleIdTokenType = 'com.google.android.libraries.identity.googleid.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL';

  final String type;

  /// Never logged or shown.
  final String? idToken;

  @override
  bool operator ==(Object other) => other is PlatformCredential && other.type == type && other.idToken == idToken;

  @override
  int get hashCode => Object.hash(type, idToken);

  @override
  String toString() => 'PlatformCredential(type=$type)';
}

/// The androidx.credentials `GetCredentialException` subclasses Coquina tells apart.
enum CredentialFailureKind {
  cancelled('GetCredentialCancellationException', 'android.credentials.GetCredentialException.TYPE_USER_CANCELED'),
  noCredential('NoCredentialException', 'android.credentials.GetCredentialException.TYPE_NO_CREDENTIAL'),
  interrupted('GetCredentialInterruptedException', 'android.credentials.GetCredentialException.TYPE_INTERRUPTED'),
  providerConfiguration('GetCredentialProviderConfigurationException',
      'androidx.credentials.TYPE_GET_CREDENTIAL_PROVIDER_CONFIGURATION_EXCEPTION'),
  unsupported('GetCredentialUnsupportedException', 'androidx.credentials.TYPE_GET_CREDENTIAL_UNSUPPORTED_EXCEPTION'),
  unknown('GetCredentialUnknownException', 'android.credentials.GetCredentialException.TYPE_UNKNOWN');

  const CredentialFailureKind(this.simpleName, this.type);

  /// The androidx class's simple name.
  final String simpleName;

  /// The exception's `type` string (androidx constants).
  final String type;

  String get className => 'androidx.credentials.exceptions.$simpleName';
}

/// androidx.credentials `GetCredentialException`.
class CredentialException extends ThrowableInfo {
  CredentialException(this.kind, [String? message, ThrowableInfo? cause])
      : type = kind.type,
        super(kind.className, message, cause);

  final CredentialFailureKind kind;

  /// `GetCredentialException.type`.
  final String type;

  bool get cancelled => kind == CredentialFailureKind.cancelled;
}

/// What Firebase Auth's exception classes told the Kotlin app ([AuthMessages.forFirebaseException]).
enum AuthFailureKind {
  /// FirebaseNetworkException.
  network('com.google.firebase.FirebaseNetworkException'),

  /// FirebaseTooManyRequestsException.
  tooManyRequests('com.google.firebase.FirebaseTooManyRequestsException'),

  /// FirebaseAuthInvalidUserException.
  invalidUser('com.google.firebase.auth.FirebaseAuthInvalidUserException'),

  /// FirebaseAuthUserCollisionException.
  collision('com.google.firebase.auth.FirebaseAuthUserCollisionException'),

  /// FirebaseAuthInvalidCredentialsException.
  invalidCredentials('com.google.firebase.auth.FirebaseAuthInvalidCredentialsException'),

  /// Anything else (FirebaseAuthException with another code, or a non-Firebase error).
  other('com.google.firebase.auth.FirebaseAuthException');

  const AuthFailureKind(this.className);

  final String className;
}

/// A Firebase Auth failure, classified.
class AuthBackendException extends ThrowableInfo {
  AuthBackendException(this.kind, [String? message, ThrowableInfo? cause, String? className])
      : super(className ?? kind.className, message, cause);

  final AuthFailureKind kind;
}

/// Phase 7 (iPhone): Sign in with Apple outcomes that are not Firebase Auth failures. The firebase_auth iOS plugin
/// reports the Apple sheet's own errors as FirebaseAuthException codes ('canceled', 'failed', ...); the adapter
/// (firebase_auth_backend.dart) turns them into these, so the service and its messages are tested on the host.
enum AppleFailureKind {
  /// ASAuthorizationError.canceled: the person closed the sheet.
  cancelled('com.apple.AuthenticationServices.AuthorizationError.canceled'),

  /// 'operation-not-allowed': the Apple provider is not enabled in the Firebase console (Todd's step).
  notEnabled('com.google.firebase.auth.FirebaseAuthException[operation-not-allowed]'),

  /// ASAuthorizationError.failed / invalidResponse / notHandled / unknown: the sheet could not finish.
  sheetFailed('com.apple.AuthenticationServices.AuthorizationError');

  const AppleFailureKind(this.className);

  final String className;
}

class AppleSignInException extends ThrowableInfo {
  AppleSignInException(this.kind, [String? message]) : super(kind.className, message, null);

  final AppleFailureKind kind;
}

/// Todd's change (1.0.23): why a "Reviewer sign-in" (Firebase email + password) failed, from firebase_auth's error
/// code. Each kind has its own fixed message (AuthMessages.forEmailException).
enum EmailFailureKind {
  /// wrong-password, user-not-found, invalid-credential (what email enumeration protection answers for both).
  noMatch,

  /// invalid-email.
  badEmail,

  /// too-many-requests.
  tooManyTries,

  /// network-request-failed.
  offline,

  /// user-disabled.
  disabled,

  /// Anything else (operation-not-allowed when the provider is off, internal errors, ...).
  other,
}

/// Todd's change (1.0.23): a reviewer sign-in failure. Carries only firebase_auth's short error [code], never its
/// message, the email or the password, so nothing that logs it can leak them.
class EmailSignInException extends ThrowableInfo {
  const EmailSignInException(this.kind, this.code) : super('EmailSignInException[$code]', null, null);

  final EmailFailureKind kind;
  final String code;
}
