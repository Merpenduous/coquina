// Port of core/src/test/.../ai/AiTimeoutTest.kt: kotlinx-coroutines-test virtual time there, fake_async here.
// `awaitCancellation()` (a call that never answers) is a Completer that is never completed.
import 'dart:async';

import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/ai/ai_backed_recipe_ai.dart';
import 'package:coquina/services/ai/ai_callable.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

void main() {
  int askedTimeout = -1;

  FunctionsAiGateway gateway(Future<Object?> Function() answer) => FunctionsAiGateway(
        callable: (String _, Map<String, Object?>? _, int timeout) {
          askedTimeout = timeout;
          return answer();
        },
        signedIn: () => true,
      );

  final Map<String, Object?> ok = <String, Object?>{'ok': true, 'text': '{"steps":["Mix.","Bake."]}', 'remaining': 29};

  /// Runs [body] on virtual time until it settles; returns its value and the virtual milliseconds it took.
  (T, int) virtual<T>(Future<T> Function() body) {
    late (T, int) out;
    fakeAsync((FakeAsync async) {
      T? value;
      bool done = false;
      body().then((T v) {
        value = v;
        done = true;
      });
      final DateTime start = async.getClock(DateTime(2026)).now();
      while (!done) {
        async.elapse(const Duration(milliseconds: 100));
      }
      out = (value as T, async.getClock(DateTime(2026)).now().difference(start).inMilliseconds);
    });
    return out;
  }

  test('askWaitsSixtySeconds', () async {
    expect(FunctionsAiGateway.askTimeoutSeconds, 60);
    await gateway(() async => ok).ask(AiKind.simplify, '{}');
    expect(askedTimeout, 60);
  });

  test('aSlowButInTimeAnswerIsUsed', () {
    // fake_async: the clock moves in 100 ms steps, so "took" is the first step at or past 55 s.
    final (AiResult result, int took) = virtual(() => gateway(() async {
          await Future<void>.delayed(const Duration(milliseconds: 55000));
          return ok;
        }).ask(AiKind.simplify, '{}'));
    expect(result, isA<AiResultOk>());
    expect(took, 55000);
  });

  test('aCallThatNeverAnswersEndsWithTheTimeoutMessage', () {
    final (AiResult result, int took) =
        virtual(() => gateway(() => Completer<Object?>().future).ask(AiKind.simplify, '{}'));
    expect(result, const AiResultError(FunctionsAiGateway.timeoutMessage));
    expect(took, FunctionsAiGateway.askGuardMillis);
    expect(FunctionsAiGateway.askGuardMillis > 60000, isTrue);
  });

  test('theCallablesOwnDeadlineIsTheTimeoutMessageNotOffline', () async {
    // FirebaseAiCallable maps DEADLINE_EXCEEDED (the 60 s HttpsCallable timeout) to TIMEOUT, not UNAVAILABLE.
    final AiResult result = await gateway(() async => throw AiCallException(AiCallError.timeout)).ask(AiKind.simplify, '{}');
    expect(result, const AiResultError(FunctionsAiGateway.timeoutMessage));
    final AiResult offline =
        await gateway(() async => throw AiCallException(AiCallError.unavailable)).ask(AiKind.simplify, '{}');
    expect(offline, const AiResultError(FunctionsAiGateway.offlineMessage));
  });

  test('simplifyFallsBackToTheKitchenRulesOnTheCallablesDeadline', () async {
    const Recipe recipe = Recipe('r2', 'Tea',
        ingredients: <Ingredient>[Ingredient('1 tea bag', name: 'tea bag')],
        steps: <Step>[Step('Boil the water.'), Step('Steep the tea bag.')]);
    final AiBackedRecipeAi ai = AiBackedRecipeAi(gateway(() async => throw AiCallException(AiCallError.timeout)));
    expect((await ai.simplify(recipe)).map((Step it) => it.text).toList(),
        (await FakeRecipeAi().simplify(recipe)).map((Step it) => it.text).toList());
  });

  test('simplifyFallsBackToTheKitchenRulesOnTimeout', () {
    const Recipe recipe = Recipe('r1', 'Toast',
        ingredients: <Ingredient>[Ingredient('1 slice bread', name: 'bread')],
        steps: <Step>[Step('Put the bread in the toaster.'), Step('Toast it until golden.')]);
    final AiBackedRecipeAi ai = AiBackedRecipeAi(gateway(() => Completer<Object?>().future));
    final (List<Step> steps, int _) = virtual(() => ai.simplify(recipe));
    final (List<Step> offline, int _) = virtual(() => FakeRecipeAi().simplify(recipe));
    expect(steps.map((Step it) => it.text).toList(), offline.map((Step it) => it.text).toList());
  });
}
