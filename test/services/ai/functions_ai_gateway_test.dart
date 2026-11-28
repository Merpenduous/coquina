// Port of core/src/test/.../ai/FunctionsAiGatewayTest.kt: mapping of callable answers and failures, with a fake callable.
// Callable answers arrive as cloud_functions gives them: ints, doubles, strings, maps.
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/ai/ai_backed_recipe_ai.dart';
import 'package:coquina/services/ai/ai_callable.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:test/test.dart';

class _FakeCallable {
  _FakeCallable(this.answer);

  Object? Function(String name, Map<String, Object?>? data) answer;
  final List<(String, Map<String, Object?>?)> calls = <(String, Map<String, Object?>?)>[];

  Future<Object?> call(String name, Map<String, Object?>? data, int timeoutSeconds) async {
    calls.add((name, data));
    return answer(name, data);
  }
}

(_FakeCallable, FunctionsAiGateway) gateway(Object? Function(String, Map<String, Object?>?) answer, {bool signedIn = true}) {
  final _FakeCallable c = _FakeCallable(answer);
  return (c, FunctionsAiGateway(callable: c.call, signedIn: () => signedIn));
}

void main() {
  test('okAnswerMapsTextAndRemaining', () async {
    final (_FakeCallable callable, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) =>
        <String, Object?>{'ok': true, 'text': '{"steps":[]}', 'remaining': 18, 'resetsOn': '2026-12-01'});
    final AiResult result = await gw.ask(AiKind.simplify, '{"title":"Soup"}');
    expect(result, const AiResultOk('{"steps":[]}', 18));
    expect(callable.calls.single.$1, FunctionsAiGateway.aiRequest);
    expect(callable.calls.single.$2, <String, Object?>{'kind': 'simplify', 'payload': '{"title":"Soup"}'});
  });

  test('limitAnswerKeepsServerMessageAndResetDate', () async {
    const String msg = "You've used all 30 advanced feature uses for November. They reset on December 1.";
    final (_, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) => <String, Object?>{
          'ok': false,
          'reason': 'limit',
          'message': msg,
          'remaining': 0,
          'resetsOn': '2026-12-01',
        });
    expect(await gw.ask(AiKind.ask, '{}'), AiResultLimitReached(msg, LocalDate.of(2026, 12, 1)));
  });

  test('globalCapIsALimitToo', () async {
    final (_, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) =>
        <String, Object?>{'ok': false, 'reason': 'global', 'message': 'Resting', 'resetsOn': 'bad-date'});
    expect(await gw.ask(AiKind.ask, '{}'), const AiResultLimitReached('Resting', null));
  });

  test('dailyCapIsALimitWithoutTheMonthlyResetDate', () async {
    const String msg = "That's all 15 advanced feature uses for today. More tomorrow.";
    final (_, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) => <String, Object?>{
          'ok': false,
          'reason': 'daily',
          'message': msg,
          'remaining': 10,
          'resetsOn': '2026-12-01',
        });
    expect(await gw.ask(AiKind.ask, '{}'), const AiResultLimitReached(msg, null));
  });

  test('signedOutNeverCallsTheServer', () async {
    final (_FakeCallable callable, FunctionsAiGateway gw) =
        gateway((String _, Map<String, Object?>? _) => throw StateError('must not be called'), signedIn: false);
    expect(await gw.ask(AiKind.simplify, '{}'), const AiResultError(FunctionsAiGateway.signInMessage));
    expect(await gw.remaining(), isNull);
    expect(callable.calls, isEmpty);
  });

  test('errorsBecomeFriendlyMessages', () async {
    final Map<AiCallError, AiResult> cases = <AiCallError, AiResult>{
      AiCallError.unauthenticated: const AiResultError(FunctionsAiGateway.signInMessage),
      AiCallError.unavailable: const AiResultError(FunctionsAiGateway.offlineMessage),
      AiCallError.permissionDenied: AiResultError(FunctionsAiGateway.verifyMessage),
      AiCallError.resourceExhausted: const AiResultLimitReached(FunctionsAiGateway.limitFallbackMessage, null),
      AiCallError.invalidArgument: const AiResultError(FunctionsAiGateway.genericMessage),
      AiCallError.other: const AiResultError(FunctionsAiGateway.genericMessage),
    };
    for (final MapEntry<AiCallError, AiResult> e in cases.entries) {
      final (_, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) => throw AiCallException(e.key));
      expect(await gw.ask(AiKind.ask, '{}'), e.value, reason: e.key.wire);
    }
    final (_, FunctionsAiGateway crash) =
        gateway((String _, Map<String, Object?>? _) => throw StateError('token=secret')); // Kotlin IllegalStateException
    expect(await crash.ask(AiKind.ask, '{}'), const AiResultError(FunctionsAiGateway.genericMessage));
  });

  // 1.0.12: the server says why an `unavailable` happened; older servers and real network trouble send no details.
  test('unavailableDetailsTellRefusedFromModelDownFromOffline', () async {
    expect(FirebaseAiCallable.withDetails(AiCallError.unavailable, <String, Object?>{'reason': 'refused'}), AiCallError.refused);
    expect(FirebaseAiCallable.withDetails(AiCallError.unavailable, <Object?, Object?>{'reason': 'model'}), AiCallError.modelDown);
    expect(FirebaseAiCallable.withDetails(AiCallError.unavailable, null), AiCallError.unavailable);
    expect(FirebaseAiCallable.withDetails(AiCallError.unavailable, 'refused'), AiCallError.unavailable);
    expect(FirebaseAiCallable.withDetails(AiCallError.timeout, <String, Object?>{'reason': 'refused'}), AiCallError.timeout);
    expect(AiResponses.fromError(AiCallError.refused), const AiResultError(FunctionsAiGateway.refusedMessage));
    expect(AiResponses.fromError(AiCallError.modelDown), const AiResultError(FunctionsAiGateway.modelDownMessage));
  });

  test('aPassingBlipIsTriedAgain_aRefusedAnswerOrATimeoutNever', () async {
    const List<Duration> quick = <Duration>[Duration.zero, Duration.zero];
    for (final AiCallError blip in <AiCallError>[AiCallError.unavailable, AiCallError.modelDown]) {
      int n = 0;
      final _FakeCallable c = _FakeCallable((String _, Map<String, Object?>? _) {
        if (++n < 3) throw AiCallException(blip);
        return <String, Object?>{'ok': true, 'text': 'x', 'remaining': 3};
      });
      final FunctionsAiGateway gw = FunctionsAiGateway(callable: c.call, signedIn: () => true, retryDelays: quick);
      expect(await gw.ask(AiKind.tidy, '{}'), const AiResultOk('x', 3), reason: blip.wire);
      expect(c.calls.length, 3, reason: blip.wire);
    }
    for (final AiCallError once in <AiCallError>[AiCallError.refused, AiCallError.timeout, AiCallError.resourceExhausted]) {
      final _FakeCallable c = _FakeCallable((String _, Map<String, Object?>? _) => throw AiCallException(once));
      final FunctionsAiGateway gw = FunctionsAiGateway(callable: c.call, signedIn: () => true, retryDelays: quick);
      await gw.ask(AiKind.tidy, '{}');
      expect(c.calls.length, 1, reason: once.wire);
    }
    // Still down after every try: the last answer stands.
    final _FakeCallable down = _FakeCallable((String _, Map<String, Object?>? _) => throw AiCallException(AiCallError.modelDown));
    final FunctionsAiGateway gw = FunctionsAiGateway(callable: down.call, signedIn: () => true, retryDelays: quick);
    expect(await gw.ask(AiKind.tidy, '{}'), const AiResultError(FunctionsAiGateway.modelDownMessage));
    expect(down.calls.length, 3);
    expect(FunctionsAiGateway.appRetryDelays, isNotEmpty);
  });

  test('functionsNotDeployedSaysNotReadyAndSimplifyFallsBackOffline', () async {
    bool deployed = false;
    final (_, FunctionsAiGateway gw) = gateway((String name, Map<String, Object?>? _) {
      if (!deployed) throw AiCallException(AiCallError.notDeployed);
      if (name == FunctionsAiGateway.getQuota) return <String, Object?>{'used': 1, 'limit': 30, 'plus': false};
      return <String, Object?>{'ok': true, 'text': '{"stub":true}'};
    });
    expect(await gw.remaining(), isNull);
    expect(gw.serverMissing, isTrue);
    expect(await gw.ask(AiKind.simplify, '{}'), const AiResultError(FunctionsAiGateway.notReadyMessage));
    // The screens' RecipeAi still simplifies with the offline rules.
    const Recipe recipe =
        Recipe('r1', 'Soup', steps: <Step>[Step('Simmer the tomatoes for 20 minutes, then blend until smooth.')]);
    final List<Step> offline = await FakeRecipeAi().simplify(recipe);
    expect(await AiBackedRecipeAi(gw).simplify(recipe), offline);
    deployed = true;
    expect((await gw.remaining())?.limit, 30);
    expect(!gw.serverMissing, isTrue);
  });

  test('malformedAnswersAreGenericErrors', () async {
    for (final Object? bad in <Object?>[
      null,
      'text',
      <String, Object?>{'ok': true},
      <String, Object?>{'ok': 'yes'},
      <String, Object?>{'ok': false, 'reason': 'weird'},
    ]) {
      final (_, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) => bad);
      expect(await gw.ask(AiKind.ask, '{}'), isA<AiResultError>(), reason: '$bad');
    }
  });

  test('quotaMapsNumbersOfAnyType', () async {
    final (_FakeCallable callable, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) =>
        <String, Object?>{'used': 12, 'limit': 30, 'remaining': 18.0, 'plus': false, 'resetsOn': '2026-12-01'});
    final AiQuota? q = await gw.remaining();
    expect(q, AiQuota(12, 30, LocalDate.of(2026, 12, 1), false, plusSource: EntitlementSource.none));
    expect(q!.remaining, 18);
    expect(callable.calls.single.$1, FunctionsAiGateway.getQuota);
  });

  test('quotaMapsTheDailyCapWhenBothNumbersArePresent', () {
    final AiQuota q = AiResponses.toQuota(
        <String, Object?>{'used': 4, 'limit': 30, 'plus': false, 'usedToday': 4, 'dailyLimit': 15.0})!;
    expect(q.usedToday, 4);
    expect(q.dailyLimit, 15);
    expect(q.remainingToday, 11);
    // An older server (no daily fields) or only one of them: no daily numbers at all.
    final AiQuota old = AiResponses.toQuota(<String, Object?>{'used': 4, 'limit': 30, 'plus': false})!;
    expect(old.usedToday, null);
    expect(old.dailyLimit, null);
    final AiQuota half = AiResponses.toQuota(<String, Object?>{'used': 4, 'limit': 30, 'plus': false, 'usedToday': 4})!;
    expect(half.usedToday, null);
    expect(half.dailyLimit, null);
  });

  test('dailyReasonKeepsTheServersMessage', () {
    final AiResult r = AiResponses.toResult(
        <String, Object?>{'ok': false, 'reason': 'daily', 'message': "That's 15 for today. More tomorrow."});
    expect(r, const AiResultLimitReached("That's 15 for today. More tomorrow.", null));
    expect(AiResponses.toResult(<String, Object?>{'ok': false, 'reason': 'daily'}),
        const AiResultLimitReached(FunctionsAiGateway.limitFallbackMessage, null));
  });

  test('quotaMapsPlusSource', () {
    AiQuota? quota(bool plus, Object? source) => AiResponses.toQuota(
        <String, Object?>{'used': 1, 'limit': plus ? 300 : 30, 'plus': plus, 'source': source});
    expect(quota(true, 'family')!.plusSource, EntitlementSource.family);
    expect(quota(true, 'play')!.plusSource, EntitlementSource.play);
    expect(quota(true, null)!.plusSource, null);
    expect(quota(false, null)!.plusSource, EntitlementSource.none);
    expect(quota(true, 'family')!.limit, 300);
  });

  test('quotaUnknownOnFailure', () async {
    final (_, FunctionsAiGateway gw) =
        gateway((String _, Map<String, Object?>? _) => throw AiCallException(AiCallError.unavailable));
    expect(await gw.remaining(), isNull);
    final (_, FunctionsAiGateway gw2) = gateway((String _, Map<String, Object?>? _) => <String, Object?>{'limit': 30});
    expect(await gw2.remaining(), isNull);
  });

  // Todd's change (1.0.21): "Adapt to my preferences" is sent as the server kind 'adapt'; a server from before it
  // (INVALID_ARGUMENT for an unknown kind, or no function at all) says "not switched on yet", with nothing counted.
  test('adaptIsSentAsAdapt_andAnOlderServerSaysNotSwitchedOnYet', () async {
    final (_FakeCallable c, FunctionsAiGateway gw) =
        gateway((String _, Map<String, Object?>? _) => <String, Object?>{'ok': true, 'text': '{}', 'remaining': 4});
    expect(await gw.ask(AiKind.adapt, '{"title":"Soup"}'), const AiResultOk('{}', 4));
    expect(c.calls.single.$2, <String, Object?>{'kind': 'adapt', 'payload': '{"title":"Soup"}'});
    for (final AiCallError e in <AiCallError>[AiCallError.invalidArgument, AiCallError.notDeployed]) {
      final (_, FunctionsAiGateway old) = gateway((String _, Map<String, Object?>? _) => throw AiCallException(e));
      expect(await old.ask(AiKind.adapt, '{}'), const AiResultError(FunctionsAiGateway.notOnYetMessage), reason: '$e');
    }
  });

  test('everyAppKindHasAServerKind', () {
    const Set<String> server = <String>{
      'simplify', 'ask', 'substitute', 'tags', 'remix', 'mealplan', 'cleanup', 'mealtrain', 'organize', 'tidy', //
      'scan', 'learnformat', // Todd's changes (1.0.10 / 1.0.11)
      'adapt', // Todd's change (1.0.21)
      'tidybatch', // Todd's change (1.0.38): batch Clean up
      'adaptsave', // Todd's change (1.0.22): handled by aiRequest before its AI_KINDS check (no model call)
    };
    for (final AiKind it in AiKind.values) {
      expect(server.contains(FunctionsAiGateway.serverKind(it)), isTrue, reason: it.wire);
    }
  });

  // Todd's change (1.0.22): an ok:false refusal keeps the server's reason and (for notAdaptable) its one-line why.
  test('adaptRefusalsKeepTheServersReasonAndWhy', () async {
    final (_FakeCallable c, FunctionsAiGateway gw) = gateway((String _, Map<String, Object?>? _) => <String, Object?>{
          'ok': false, 'reason': 'notAdaptable', 'message': "This recipe can't be adapted for that. X. No use was counted.",
          'why': ' X. ', 'counted': false, 'balance': 3,
        });
    expect(await gw.ask(AiKind.adapt, '{}'),
        const AiResultError("This recipe can't be adapted for that. X. No use was counted.", reason: 'notAdaptable', detail: 'X.'));
    expect(AiResponses.toResult(<String, Object?>{'ok': false, 'reason': 'consent', 'message': 'Read it first.'}),
        const AiResultError('Read it first.', reason: 'consent'));
    expect(AiResponses.toResult(<String, Object?>{'ok': false, 'message': 'x'}), const AiResultError('x'));
    expect(c.calls.single.$2!['kind'], 'adapt');
    final (_FakeCallable s, FunctionsAiGateway save) =
        gateway((String _, Map<String, Object?>? _) => <String, Object?>{'ok': true, 'text': '{"saved":true}', 'remaining': 2});
    expect(await save.ask(AiKind.adaptSave, '{"token":"t"}'), const AiResultOk('{"saved":true}', 2));
    expect(s.calls.single.$2, <String, Object?>{'kind': 'adaptsave', 'payload': '{"token":"t"}'});
  });
}
