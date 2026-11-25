// Port of core/src/test/.../auth/GoogleCredentialFlowTest.kt (8 tests): the Credential Manager decisions. Fast
// "cancel" = Google failing, fall back once; slow cancel = the person, silent.
import 'dart:collection';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/auth/credential_types.dart';
import 'package:coquina/services/auth/google_credential_flow.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int clock;
  late List<CredentialOption> asked;
  late List<String> problems;
  const PlatformCredential token = PlatformCredential(PlatformCredential.googleIdTokenType, idToken: 'id');

  setUp(() {
    clock = 0;
    asked = <CredentialOption>[];
    problems = <String>[];
  });

  /// Each step: how long the sheet "took", then what it answered (a credential, or an exception to throw).
  GoogleCredentialFlow flow(List<(int, Object)> steps) {
    final Queue<(int, Object)> script = Queue<(int, Object)>.of(steps);
    return GoogleCredentialFlow(
      webClientId: 'web-client.apps.googleusercontent.com',
      getCredential: (CredentialOption option) async {
        asked.add(option);
        final (int ms, Object answer) = script.removeFirst();
        clock += ms;
        if (answer is PlatformCredential) return answer;
        throw answer;
      },
      now: () => clock,
      onProblem: problems.add,
    );
  }

  CredentialException reauth() => CredentialException(CredentialFailureKind.cancelled, '16: Account reauth failed.');

  test('fastCancelFallsBackOnceThenReportsWhatGoogleSaid', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[
      (300, reauth()),
      (200, CredentialException(CredentialFailureKind.noCredential, 'No credentials available')),
    ]).run(signedInBefore: false);

    expect(asked.length, 2);
    expect(asked[0], isA<SignInWithGoogleOption>());
    final GoogleIdOption fallback = asked[1] as GoogleIdOption;
    expect(fallback.filterByAuthorizedAccounts, isFalse);
    expect(fallback.autoSelectEnabled, isFalse);

    final AuthResultError result = (outcome as CredentialOutcomeFailed).result as AuthResultError;
    expect(
      result.message,
      "Sign-in didn't finish. Google said: GetCredentialCancellationException (16: Account reauth failed.), "
      'then NoCredentialException (No credentials available)',
    );
    expect(problems, <String>[
      'GetCredentialCancellationException (16: Account reauth failed.), then NoCredentialException (No credentials available)',
    ]);
  });

  test('fastCancelTwiceNamesTheCodeOnce', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[(300, reauth()), (100, reauth())]).run(signedInBefore: false);
    final AuthResultError result = (outcome as CredentialOutcomeFailed).result as AuthResultError;
    expect(result.message, "Sign-in didn't finish. Google said: GetCredentialCancellationException (16: Account reauth failed.)");
  });

  test('fastCancelThenFallbackSucceeds', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[(300, reauth()), (4000, token)]).run(signedInBefore: false);
    expect(outcome, const CredentialOutcomeGot(token));
    expect(problems, isEmpty);
  });

  test('slowCancelIsThePersonAndStaysSilent', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[
      (3500, CredentialException(CredentialFailureKind.cancelled, 'closed')),
    ]).run(signedInBefore: false);
    expect(outcome, const CredentialOutcomeFailed(AuthResultCancelled()));
    expect(asked.length, 1, reason: 'no fallback after a real cancel');
    expect(problems, isEmpty);
  });

  test('slowCancelOfTheFallbackSheetIsAlsoSilent', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[
      (300, reauth()),
      (5000, CredentialException(CredentialFailureKind.cancelled, 'closed')),
    ]).run(signedInBefore: false);
    expect(outcome, const CredentialOutcomeFailed(AuthResultCancelled()));
    expect(problems, isEmpty);
  });

  test('otherFailuresKeepTheirFriendlyMessageWithoutFallback', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[
      (400, CredentialException(CredentialFailureKind.noCredential, 'none')),
    ]).run(signedInBefore: false);
    expect(outcome, const CredentialOutcomeFailed(AuthResultError(AuthMessages.noAccount)));
    expect(asked.length, 1);
    expect(problems, <String>['NoCredentialException (none)']);
  });

  test('returnVisitTriesTheAuthorisedAccountQuietlyFirst', () async {
    final CredentialOutcome outcome = await flow(<(int, Object)>[
      (100, CredentialException(CredentialFailureKind.noCredential, 'nothing authorised')),
      (2500, token),
    ]).run(signedInBefore: true);
    expect(outcome, const CredentialOutcomeGot(token));
    final GoogleIdOption quiet = asked[0] as GoogleIdOption;
    expect(quiet.filterByAuthorizedAccounts, isTrue);
    expect(quiet.autoSelectEnabled, isTrue);
    expect(asked[1], isA<SignInWithGoogleOption>());
    expect(problems, isEmpty);
  });

  test('shortCodesNeverCarryEmailsOrTokens', () {
    final String code = GoogleCredentialFlow.shortCode(CredentialException(
        CredentialFailureKind.cancelled, '16: reauth for ada.lovelace@example.com token eyJhbGciOiJSUzI1NiIsImtpZCI6IjEyMyJ9'));
    expect(code.contains('@'), isFalse, reason: code);
    expect(code.contains('eyJhbGciOiJSUzI1NiIsImtpZCI6IjEyMyJ9'), isFalse, reason: code);
    expect(code.startsWith('GetCredentialCancellationException (16: reauth for [email] token [...]'), isTrue, reason: code);
    // No message: the type string's last segment stands in.
    expect(GoogleCredentialFlow.shortCode(CredentialException(CredentialFailureKind.cancelled))
        .startsWith('GetCredentialCancellationException ('), isTrue);
    expect(GoogleCredentialFlow.sanitize('${'x' * 10} ${'word ' * 40}').length, lessThanOrEqualTo(90));
  });
}
