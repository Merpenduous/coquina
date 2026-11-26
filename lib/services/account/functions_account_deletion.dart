// Port of core/account/FunctionsAccountDeletion.kt: calls the `deleteAccount` callable
// (Claude/firebase/functions/lib/deleteAccount.js), which removes the person's cloud data and then their Firebase Auth
// user. It is idempotent, so a retry after a half-finished run is safe. Reuses the generic [AiCallable] seam.
import '../../domain/account_deletion.dart';
import '../ai/ai_callable.dart';

class FunctionsAccountDeletion implements AccountDeletion {
  FunctionsAccountDeletion({required this._callable, required this._isOnline, required this._isSignedIn});

  final AiCallable _callable;
  final Future<bool> Function() _isOnline;
  final bool Function() _isSignedIn;

  /// Must be >= the function's own timeoutSeconds (300 s, functions/index.js): a big account can take a while.
  static const int timeoutSeconds = 310;

  @override
  Future<AccountDeletionResult> deleteCloudAccount() async {
    if (!_isSignedIn()) return const AccountDeletionResultSignInAgain();
    if (!await _isOnline()) return const AccountDeletionResultOffline();
    try {
      await _callable(AccountDeletion.callable, null, timeoutSeconds);
      return const AccountDeletionResultDeleted();
    } on AiCallException catch (e) {
      switch (e.error) {
        // 1.0.16: signed in here, so the server refusing is App Check / verification, not "sign in again" (the 1.0.15
        // wording made a refused delete look like a sign-in hiccup).
        case AiCallError.unauthenticated:
        case AiCallError.permissionDenied:
          return const AccountDeletionResultFailed(AccountDeletionMessages.notVerified);
        // UNAVAILABLE also covers the server's own "internal": only call it offline when the phone is.
        case AiCallError.unavailable:
        case AiCallError.timeout:
          return !await _isOnline()
              ? const AccountDeletionResultOffline()
              : const AccountDeletionResultFailed(AccountDeletionMessages.failed);
        // Functions not deployed yet: say so plainly (nothing was removed).
        case AiCallError.notDeployed:
          return const AccountDeletionResultFailed(AccountDeletionMessages.notReady);
        case AiCallError.resourceExhausted:
        case AiCallError.invalidArgument:
        case AiCallError.other:
        case AiCallError.refused: // AI-only reasons; never sent by deleteAccount
        case AiCallError.modelDown:
          return const AccountDeletionResultFailed(AccountDeletionMessages.failed);
      }
    } on Exception {
      return const AccountDeletionResultFailed(AccountDeletionMessages.failed);
    }
  }
}

/// Kotlin `object UnavailableAccountDeletion`: no Firebase wired. Never deletes anything.
final class UnavailableAccountDeletion implements AccountDeletion {
  const UnavailableAccountDeletion();

  static const UnavailableAccountDeletion instance = UnavailableAccountDeletion();

  @override
  Future<AccountDeletionResult> deleteCloudAccount() async =>
      const AccountDeletionResultFailed(AccountDeletionMessages.unavailable);
}
