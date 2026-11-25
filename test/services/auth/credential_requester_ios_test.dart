// Phase 7 (iPhone): Google sign-in on iOS answers GoogleCredentialFlow's requests through package:google_sign_in
// (faked here), so the flow, its messages and Sign-in details are the Android ones.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/auth/credential_requester_ios.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/google_credential_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';

class _Api implements GoogleSignInApi {
  final List<String> calls = <String>[];
  String? lightweight;
  String? picked = 'id-token-picked';
  Object? authenticateThrows;
  String? initialisedWith = 'never';

  @override
  Future<void> initialize({String? serverClientId}) async {
    calls.add('initialize');
    initialisedWith = serverClientId;
  }

  @override
  Future<String?> lightweightIdToken() async {
    calls.add('lightweight');
    return lightweight;
  }

  @override
  Future<String?> authenticateIdToken() async {
    calls.add('authenticate');
    final Object? e = authenticateThrows;
    if (e != null) throw e;
    return picked;
  }

  @override
  Future<void> signOut() async => calls.add('signOut');
}

void main() {
  test('theSheet_givesAGoogleIdTokenCredential', () async {
    final _Api api = _Api();
    final IosCredentialRequester r = IosCredentialRequester(api: api);
    final PlatformCredential c = await r.getCredential(const SignInWithGoogleOption(''));
    expect(c, const PlatformCredential(PlatformCredential.googleIdTokenType, idToken: 'id-token-picked'));
    expect(api.initialisedWith, isNull, reason: 'no web client id on iOS: the plist iOS client signs in');
    expect(api.calls, <String>['initialize', 'authenticate']);
  });

  test('initialisedOnce_withTheWebClientIdWhenThereIsOne', () async {
    final _Api api = _Api();
    final IosCredentialRequester r = IosCredentialRequester(api: api);
    await r.getCredential(const SignInWithGoogleOption('web.apps.googleusercontent.com'));
    await r.getCredential(const SignInWithGoogleOption('web.apps.googleusercontent.com'));
    expect(api.calls.where((String c) => c == 'initialize'), hasLength(1));
    expect(api.initialisedWith, 'web.apps.googleusercontent.com');
  });

  test('theQuietRequest_usesTheRememberedAccount_orSaysNoCredential', () async {
    final _Api api = _Api()..lightweight = 'id-token-remembered';
    final IosCredentialRequester r = IosCredentialRequester(api: api);
    const GoogleIdOption quiet = GoogleIdOption('', filterByAuthorizedAccounts: true, autoSelectEnabled: true);
    expect((await r.getCredential(quiet)).idToken, 'id-token-remembered');
    api.lightweight = null;
    await expectLater(
        r.getCredential(quiet),
        throwsA(isA<CredentialException>()
            .having((CredentialException e) => e.kind, 'kind', CredentialFailureKind.noCredential)));
    // The plain chooser (the fallback) shows the sheet.
    const GoogleIdOption plain = GoogleIdOption('', filterByAuthorizedAccounts: false, autoSelectEnabled: false);
    expect((await r.getCredential(plain)).idToken, 'id-token-picked');
  });

  test('googleSignInExceptions_becomeTheAndroidxKinds', () {
    CredentialFailureKind kind(GoogleSignInExceptionCode code) =>
        IosCredentialRequester.exceptionFor(GoogleSignInException(code: code, description: 'd')).kind;
    expect(kind(GoogleSignInExceptionCode.canceled), CredentialFailureKind.cancelled);
    expect(kind(GoogleSignInExceptionCode.interrupted), CredentialFailureKind.interrupted);
    expect(kind(GoogleSignInExceptionCode.clientConfigurationError), CredentialFailureKind.providerConfiguration);
    expect(kind(GoogleSignInExceptionCode.providerConfigurationError), CredentialFailureKind.providerConfiguration);
    expect(kind(GoogleSignInExceptionCode.uiUnavailable), CredentialFailureKind.unsupported);
    expect(kind(GoogleSignInExceptionCode.userMismatch), CredentialFailureKind.unknown);
    expect(kind(GoogleSignInExceptionCode.unknownError), CredentialFailureKind.unknown);
  });

  test('noIdToken_isAnUnknownFailure', () async {
    final _Api api = _Api()..picked = null;
    await expectLater(
        IosCredentialRequester(api: api).getCredential(const SignInWithGoogleOption('')),
        throwsA(isA<CredentialException>()
            .having((CredentialException e) => e.kind, 'kind', CredentialFailureKind.unknown)));
  });

  test('signOut_forgetsTheAccount', () async {
    final _Api api = _Api();
    await IosCredentialRequester(api: api).clearCredentialState();
    expect(api.calls, <String>['signOut']);
  });

  group('through GoogleCredentialFlow', () {
    test('aPersonClosingTheSheet_isSilent', () async {
      int now = 0;
      final _Api api = _Api()
        ..authenticateThrows = const GoogleSignInException(code: GoogleSignInExceptionCode.canceled);
      final IosCredentialRequester r = IosCredentialRequester(api: api);
      final GoogleCredentialFlow flow = GoogleCredentialFlow(
        webClientId: '',
        getCredential: (CredentialOption o) {
          now += 5000; // slower than any machine: a person
          return r.getCredential(o);
        },
        now: () => now,
      );
      expect(await flow.run(signedInBefore: false), const CredentialOutcomeFailed(AuthResultCancelled()));
    });

    test('aConfigurationProblem_saysSo', () async {
      int now = 0;
      final _Api api = _Api()
        ..authenticateThrows = const GoogleSignInException(
            code: GoogleSignInExceptionCode.clientConfigurationError, description: 'No CLIENT_ID');
      final IosCredentialRequester r = IosCredentialRequester(api: api);
      final GoogleCredentialFlow flow = GoogleCredentialFlow(
        webClientId: '',
        getCredential: (CredentialOption o) {
          now += 5000;
          return r.getCredential(o);
        },
        now: () => now,
      );
      expect(await flow.run(signedInBefore: false),
          const CredentialOutcomeFailed(AuthResultError(AuthMessages.unsupported)));
    });

    test('aReturnVisit_signsInQuietly', () async {
      final _Api api = _Api()..lightweight = 'quiet';
      final GoogleCredentialFlow flow =
          GoogleCredentialFlow(webClientId: '', getCredential: IosCredentialRequester(api: api).getCredential);
      final CredentialOutcome got = await flow.run(signedInBefore: true);
      expect((got as CredentialOutcomeGot).credential.idToken, 'quiet');
      expect(api.calls, isNot(contains('authenticate')));
    });
  });
}
