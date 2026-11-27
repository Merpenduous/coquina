// Port of core/auth/AuthMessages.kt: Credential Manager / Firebase failures -> the plain-English AuthResult the screens
// show. Messages are fixed copy; the one exception is [AuthMessages.didNotFinish], which carries Google's short error
// code after GoogleCredentialFlow.sanitize.
import '../../domain/cloud_contracts.dart';
import 'credential_types.dart';

abstract final class AuthMessages {
  static const String offline = "You're offline. Connect to the internet to sign in. Everything else keeps working.";

  // With the explicit Sign in with Google flow, Google shows its own chooser (and "add account"), so a NoCredential
  // here almost always means this app build isn't recognised yet (signing fingerprint / OAuth client propagating).
  static const String noAccount =
      "Google couldn't offer an account for Coquina. If this phone has a Google account, this version of the app may "
      'not be fully set up with Google yet. Try again in a few minutes, or update the app.';
  static const String interrupted = 'Sign-in was interrupted. Please try again.';
  static const String unsupported = "This phone can't show Google sign-in. Updating Google Play services usually fixes it.";
  static const String generic = "Sign-in didn't work this time. Please try again in a moment.";
  static const String rejected = "Google didn't accept that sign-in. Please try again.";
  static const String disabled = "That account can't sign in to Coquina right now.";
  static const String collision = 'That email is already linked to a different sign-in method.';
  static const String tooMany = 'Too many tries. Wait a minute, then try again.';
  static const String wrongType = 'Please pick a Google account.';
  static const String noActivity = 'Sign-in needs the app on screen. Please try again.';
  static const String didNotFinishPrefix = "Sign-in didn't finish. Google said: ";

  /// Google's sheet failed in a way that looked like a cancel but wasn't one; [code] is already sanitised.
  static String didNotFinish(String code) => didNotFinishPrefix + code;

  /// Credential Manager (the Google account sheet).
  static AuthResult forCredentialException(CredentialException e) => switch (e.kind) {
        CredentialFailureKind.cancelled => const AuthResultCancelled(),
        CredentialFailureKind.noCredential => const AuthResultError(noAccount),
        CredentialFailureKind.interrupted => const AuthResultError(interrupted),
        CredentialFailureKind.providerConfiguration || CredentialFailureKind.unsupported => const AuthResultError(unsupported),
        CredentialFailureKind.unknown => const AuthResultError(generic),
      };

  /// Phase 7 (iPhone): the Apple sheet could not finish (not a cancel).
  static const String appleSheetFailed = "Apple couldn't finish signing you in. Please try again in a moment.";
  static const String appleRejected = "Apple didn't accept that sign-in. Please try again.";

  /// Phase 7: Sign in with Apple, same pattern as Google: a closed sheet says nothing, a provider that is not enabled
  /// yet says "being set up", and Firebase failures get the same plain-English messages as Google's.
  static AuthResult forAppleException(Object e) => switch (e) {
        AppleSignInException(kind: AppleFailureKind.cancelled) => const AuthResultCancelled(),
        AppleSignInException(kind: AppleFailureKind.notEnabled) =>
          const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage),
        AppleSignInException(kind: AppleFailureKind.sheetFailed) => const AuthResultError(appleSheetFailed),
        AuthBackendException(kind: AuthFailureKind.invalidCredentials) => const AuthResultError(appleRejected),
        _ => forFirebaseException(e),
      };

  /// Todd's change (1.0.23): "Reviewer sign-in" (email + password). Each failure kind has its own fixed message;
  /// anything that is not an [EmailSignInException] is generic. Never the raw text.
  static AuthResultError forEmailException(Object e) => AuthResultError(switch (e) {
        EmailSignInException(kind: EmailFailureKind.noMatch) => EmailSignInMessages.noMatch,
        EmailSignInException(kind: EmailFailureKind.badEmail) => EmailSignInMessages.badEmail,
        EmailSignInException(kind: EmailFailureKind.tooManyTries) => EmailSignInMessages.tooManyTries,
        EmailSignInException(kind: EmailFailureKind.offline) => EmailSignInMessages.offline,
        EmailSignInException(kind: EmailFailureKind.disabled) => EmailSignInMessages.disabled,
        _ => EmailSignInMessages.generic,
      });

  /// Firebase Auth (exchanging the Google id token). Anything that is not an [AuthBackendException] is generic.
  static AuthResultError forFirebaseException(Object e) => AuthResultError(switch (e) {
        AuthBackendException(kind: AuthFailureKind.network) => offline,
        AuthBackendException(kind: AuthFailureKind.tooManyRequests) => tooMany,
        AuthBackendException(kind: AuthFailureKind.invalidUser) => disabled,
        AuthBackendException(kind: AuthFailureKind.collision) => collision,
        AuthBackendException(kind: AuthFailureKind.invalidCredentials) => rejected,
        _ => generic,
      });
}
