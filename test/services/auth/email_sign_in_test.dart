// Todd's change (1.0.23): "Reviewer sign-in" (Firebase email + password) through FirebaseAuthService, with a fake
// backend in place of firebase_auth. Every Firebase error code maps to its fixed message; nothing raw is shown, and the
// account behaves like any other once signed in (signedInUser, sign out).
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

const AuthUser _reviewer = AuthUser('rev-uid', 'review@example.com', null, null);

class _Backend implements AuthBackend, EmailSignInBackend {
  Object? emailThrows;
  AuthUser? emailUser = _reviewer;
  final List<(String, String)> emailCalls = <(String, String)>[];
  int signOuts = 0;

  @override
  Future<AuthUser?> currentUser() async => null;

  @override
  Stream<AuthUser?> userChanges() => const Stream<AuthUser?>.empty();

  @override
  Future<AuthUser?> signInWithGoogleIdToken(String idToken) async => null;

  @override
  Future<AuthUser?> signInWithEmailAndPassword(String email, String password) async {
    emailCalls.add((email, password));
    final Object? e = emailThrows;
    if (e != null) throw e;
    return emailUser;
  }

  @override
  Future<void> signOut() async => signOuts++;
}

void main() {
  late Directory dir;
  late SignInDiagnosticsStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('email-sign-in-');
    store = SignInDiagnosticsStore(File('${dir.path}/sign_in_diagnostics.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  FirebaseAuthService service(_Backend b, {bool email = true, bool online = true}) => FirebaseAuthService(
        backend: b,
        email: email ? b : null,
        diagnostics: store,
        isOnline: () async => online,
      );

  test('success signs in, is the signed-in user, and signs out like any account', () async {
    final _Backend b = _Backend();
    final FirebaseAuthService s = service(b);
    final AuthResult r = await s.signInWithEmailAndPassword('  review@example.com ', 'pa55 word');
    expect(r, const AuthResultSuccess(_reviewer));
    expect(b.emailCalls.single, ('review@example.com', 'pa55 word'), reason: 'email trimmed, password exactly as typed');
    expect(s.signedInUser.value, _reviewer);
    expect(s.signedInUserName, 'review@example.com', reason: 'no display name: the email stands in');
    expect(store.load(), isNull, reason: 'Sign-in details is about Google; a reviewer attempt is not written there');
    await s.signOut();
    expect(s.signedInUser.value, isNull);
    expect(b.signOuts, 1);
  });

  test('not set up (no Firebase / no email backend) answers without asking Firebase', () async {
    final _Backend b = _Backend();
    expect(await service(b, email: false).signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp));
    expect(await FirebaseAuthService(email: b).signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp));
    expect(b.emailCalls, isEmpty);
    final FirebaseProvider noFirebase = FirebaseProvider();
    await noFirebase.init();
    expect(await firebaseAuthServiceFor(noFirebase).signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp));
    expect(await FakeAuthService().signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp));
  });

  test('offline, a blank email and a blank password are answered before Firebase', () async {
    final _Backend b = _Backend();
    expect(await service(b, online: false).signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultError(EmailSignInMessages.offline));
    expect(await service(b).signInWithEmailAndPassword('  ', 'x'), const AuthResultError(EmailSignInMessages.badEmail));
    expect(await service(b).signInWithEmailAndPassword('no-at-sign', 'x'),
        const AuthResultError(EmailSignInMessages.badEmail));
    expect(await service(b).signInWithEmailAndPassword('a@b.co', ''), const AuthResultError(EmailSignInMessages.noMatch));
    expect(b.emailCalls, isEmpty);
  });

  test('every Firebase error code maps to its fixed message, never the raw text', () async {
    const Map<String, String> expected = <String, String>{
      'wrong-password': EmailSignInMessages.noMatch,
      'user-not-found': EmailSignInMessages.noMatch,
      'invalid-credential': EmailSignInMessages.noMatch,
      'INVALID_LOGIN_CREDENTIALS': EmailSignInMessages.noMatch,
      'invalid-email': EmailSignInMessages.badEmail,
      'too-many-requests': EmailSignInMessages.tooManyTries,
      'network-request-failed': EmailSignInMessages.offline,
      'user-disabled': EmailSignInMessages.disabled,
      'operation-not-allowed': EmailSignInMessages.generic,
      'internal-error': EmailSignInMessages.generic,
    };
    expect(expected.values.toSet(), hasLength(6));
    for (final MapEntry<String, String> e in expected.entries) {
      final _Backend b = _Backend()..emailThrows = FirebaseAuthBackend.emailFailureOf(e.key);
      final FirebaseAuthService s = service(b);
      final AuthResult r = await s.signInWithEmailAndPassword('review@example.com', 'secret-pw');
      expect(r, AuthResultError(e.value), reason: e.key);
      expect(s.signedInUser.value, isNull);
      expect(s.lastSignInProblem.value, isNull, reason: 'the Google line under the button is left alone');
      final String shown = (r as AuthResultError).message;
      expect(shown, isNot(contains('review@example.com')));
      expect(shown, isNot(contains('secret-pw')));
      expect(shown, isNot(contains(e.key)));
    }
  });

  test('anything that is not a classified failure is the generic message', () async {
    final _Backend b = _Backend()..emailThrows = StateError('review@example.com secret-pw');
    expect(await service(b).signInWithEmailAndPassword('review@example.com', 'secret-pw'),
        const AuthResultError(EmailSignInMessages.generic));
    expect(await service(_Backend()..emailUser = null).signInWithEmailAndPassword('a@b.co', 'x'),
        const AuthResultError(EmailSignInMessages.generic));
    expect(AuthMessages.forEmailException(Exception('x')), const AuthResultError(EmailSignInMessages.generic));
  });

  test('the failure carries only the short code', () {
    final EmailSignInException e = FirebaseAuthBackend.emailFailureOf('user-disabled');
    expect(e.kind, EmailFailureKind.disabled);
    expect(e.code, 'user-disabled');
    expect(e.message, isNull);
  });

  test('fake: the configured test credential signs in with no display name; anything else does not match', () async {
    final FakeAuthService auth = FakeAuthService()
      ..reviewerCredential = (email: 'review@example.com', password: 'pw');
    expect(await auth.signInWithEmailAndPassword('review@example.com', 'nope'),
        const AuthResultError(EmailSignInMessages.noMatch));
    expect(auth.signedInUser.value, isNull);
    final AuthResult r = await auth.signInWithEmailAndPassword('review@example.com', 'pw');
    expect(r, isA<AuthResultSuccess>());
    expect(auth.signedInUser.value!.displayName, isNull);
    expect(auth.signedInUserName, 'review@example.com');
    await auth.signOut();
    expect(auth.signedInUser.value, isNull);
  });
}
