// 1.0.13 store readiness (Apple TN3194 / App Store 5.1.1(v)): deleting an account that signs in with Apple also
// revokes Coquina's Apple tokens, so the person's Apple ID no longer lists the app as signed in.
//
// How: on iPhone, just before the deleteAccount callable, the person confirms with Apple once more
// (reauthenticateWithProvider(AppleAuthProvider)), which hands back a fresh authorization code; firebase_auth's
// revokeTokenWithAuthorizationCode then asks Firebase Auth to revoke it with Apple. Firebase can only do that when
// the Apple provider in the Firebase console has the Services ID, Apple Team ID, Key ID and private key filled in
// ("OAuth code flow configuration"): Todd's setup step (HANDOVER.md "Sign in with Apple revocation"). Until then
// the revoke fails, the deletion still goes ahead (the account and data are gone either way), and the failure is
// kept for Sign-in details.
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';

import '../firebase/firebase_provider.dart';

enum AppleRevokeOutcome {
  /// Not an Apple account, or not on an iPhone: nothing to do.
  notNeeded,
  revoked,

  /// The person closed the Apple sheet: stop, delete nothing.
  cancelled,

  /// Apple or Firebase refused (often: the Apple key is not set up in Firebase yet). Deletion goes on.
  failed,
}

abstract class AppleRevoker {
  Future<AppleRevokeOutcome> revokeIfApple();

  /// The last failure's code, for diagnostics (never shown raw).
  String? get lastProblem;
}

class NoAppleRevoker implements AppleRevoker {
  const NoAppleRevoker();

  @override
  Future<AppleRevokeOutcome> revokeIfApple() async => AppleRevokeOutcome.notNeeded;

  @override
  String? get lastProblem => null;
}

class FirebaseAppleRevoker implements AppleRevoker {
  FirebaseAppleRevoker(this._firebase, {bool? ios}) : _ios = ios ?? Platform.isIOS;

  final FirebaseProvider _firebase;
  final bool _ios;

  @override
  String? lastProblem;

  @override
  Future<AppleRevokeOutcome> revokeIfApple() async {
    if (!_ios || !_firebase.isAvailable) return AppleRevokeOutcome.notNeeded;
    final FirebaseAuth auth = _firebase.auth;
    final User? user = auth.currentUser;
    if (user == null || !user.providerData.any((UserInfo p) => p.providerId == 'apple.com')) {
      return AppleRevokeOutcome.notNeeded;
    }
    try {
      final UserCredential r = await user.reauthenticateWithProvider(AppleAuthProvider());
      final String? code = r.additionalUserInfo?.authorizationCode;
      if (code == null || code.isEmpty) {
        lastProblem = 'no-authorization-code';
        return AppleRevokeOutcome.failed;
      }
      await auth.revokeTokenWithAuthorizationCode(code);
      return AppleRevokeOutcome.revoked;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'canceled' || e.code == 'web-context-canceled') return AppleRevokeOutcome.cancelled;
      lastProblem = e.code;
      return AppleRevokeOutcome.failed;
    } on Object catch (e) {
      lastProblem = e.runtimeType.toString();
      return AppleRevokeOutcome.failed;
    }
  }
}
