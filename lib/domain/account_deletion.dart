// Port of domain/AccountDeletion.kt.
//
// Kotlin `sealed interface AccountDeletionResult` with nested `Deleted`, `Offline`, `SignInAgain` (data objects) and
// `Failed` is a Dart sealed class with the subclasses `AccountDeletionResultDeleted` ... `AccountDeletionResultFailed`
// (nested Kotlin types are named Outer + Inner). The data objects have const constructors and compare by type.
import 'package:meta/meta.dart';

/// The server half of "Settings > Delete account" (Google Play requires in-app account deletion).
/// The real implementation calls the `deleteAccount` Cloud Functions callable, which removes everything the person put
/// in the cloud and then their Firebase Auth user. Signing out, clearing Credential Manager and wiping the phone are
/// done by the caller after [AccountDeletionResultDeleted].
abstract class AccountDeletion {
  /// Kotlin `AccountDeletion.CALLABLE`.
  static const String callable = 'deleteAccount';

  Future<AccountDeletionResult> deleteCloudAccount();
}

sealed class AccountDeletionResult {
  const AccountDeletionResult();
}

/// The cloud account and its data are gone.
@immutable
final class AccountDeletionResultDeleted extends AccountDeletionResult {
  const AccountDeletionResultDeleted();

  @override
  bool operator ==(Object other) => other is AccountDeletionResultDeleted;

  @override
  int get hashCode => 0x44656C;

  @override
  String toString() => 'Deleted';
}

/// No connection: nothing was removed.
@immutable
final class AccountDeletionResultOffline extends AccountDeletionResult {
  const AccountDeletionResultOffline();

  @override
  bool operator ==(Object other) => other is AccountDeletionResultOffline;

  @override
  int get hashCode => 0x4F6666;

  @override
  String toString() => 'Offline';
}

/// The server did not accept the sign-in (expired or missing): sign in again, then retry. Nothing was removed.
@immutable
final class AccountDeletionResultSignInAgain extends AccountDeletionResult {
  const AccountDeletionResultSignInAgain();

  @override
  bool operator ==(Object other) => other is AccountDeletionResultSignInAgain;

  @override
  int get hashCode => 0x536967;

  @override
  String toString() => 'SignInAgain';
}

/// Anything else. [message] is safe to show (never server text, never a token).
@immutable
final class AccountDeletionResultFailed extends AccountDeletionResult {
  const AccountDeletionResultFailed(this.message);

  final String message;

  AccountDeletionResultFailed copyWith({String? message}) => AccountDeletionResultFailed(message ?? this.message);

  @override
  bool operator ==(Object other) => other is AccountDeletionResultFailed && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Failed(message=$message)';
}

/// Friendly copy shared by the screen and the implementations (Kotlin constant names in lowerCamelCase).
///
/// 1.0.16 (Todd: "I deleted my account and all data but it came back when I signed in"): the server had refused the
/// request and the app said only "Please sign in again". Every failure now starts by saying plainly that the account
/// was NOT deleted.
abstract final class AccountDeletionMessages {
  static const String offline = 'Your account was NOT deleted: no internet connection. Connect, then try again.';
  static const String signInAgain = 'Your account was NOT deleted: you are not signed in. Sign in, then try again.';
  static const String failed =
      'Your account was NOT deleted (or not all of it). Nothing on this phone was removed. Try again in a minute.';

  /// The server turned the request away before deleting anything: it could not confirm this copy of Coquina (App
  /// Check) or the sign-in. Happens on phones without Google Play services.
  static const String notVerified = 'Your account was NOT deleted: the server could not confirm this copy of Coquina '
      '(this happens on phones without Google Play services). Nothing was removed, here or in the cloud. Please try '
      'again later, or email todd@bluegrass.digital to have your account deleted.';
  static const String unavailable = "Account deletion isn't available in this build yet.";
  static const String notReady =
      'Account deletion is still being switched on. Nothing was removed. Please try again later, or email todd@bluegrass.digital to have your account deleted.';
}
