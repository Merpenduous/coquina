// Port of core/src/test/.../ai/AiBackedRecipeAiTest.kt (plain JVM there, plain Dart here).
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/ai/ai_backed_recipe_ai.dart';
import 'package:coquina/services/ai/ai_quota_line.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:test/test.dart';

class _Answering implements AiGateway {
  _Answering(this._result);

  final AiResult _result;
  final List<(AiKind, String)> asked = <(AiKind, String)>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add((kind, payload));
    return _result;
  }

  @override
  Future<AiQuota?> remaining() async => null;
}

void main() {
  const Recipe recipe = Recipe(
    'r1',
    'Oat cookies',
    ingredients: <Ingredient>[Ingredient('2 cups flour', name: 'flour'), Ingredient('1 cup oats', name: 'oats')],
    steps: <Step>[Step('Preheat the oven to 350F.'), Step('Add the flour.'), Step('Add the oats.'), Step('Bake 12 minutes.')],
  );

  test('realModelStepsAreUsedAndLinked', () async {
    final _Answering gw =
        _Answering(const AiResultOk('{"steps":["Mix the flour and oats.",{"text":"Bake 12 minutes.","detail":"350F"}]}', 17));
    final List<Step> steps = await AiBackedRecipeAi(gw).simplify(recipe);
    expect(steps.map((Step it) => it.text).toList(), <String>['Mix the flour and oats.', 'Bake 12 minutes.']);
    expect(steps[1].detail, '350F');
    expect(steps[0].ingredientRefs, containsAll(<int>[0, 1]), reason: 'flour/oats linked');
    expect(gw.asked.single.$1, AiKind.simplify);
    expect(gw.asked.single.$2.contains('"Oat cookies"'), isTrue);
  });

  test('fallsBackToOfflineRulesWheneverTheServerCannotHelp', () async {
    final List<Step> offline = await FakeRecipeAi().simplify(recipe);
    final List<AiResult> answers = <AiResult>[
      const AiResultError(FunctionsAiGateway.signInMessage),
      const AiResultError(FunctionsAiGateway.offlineMessage),
      AiResultLimitReached('used up', LocalDate.of(2026, 12, 1)),
      const AiResultOk('{"stub":true,"kind":"simplify","steps":[]}', 10),
      const AiResultOk('{"stub":true,"steps":["canned"]}', 10),
      const AiResultOk('not json', 10),
      const AiResultOk('{"steps":[]}', 10),
    ];
    for (final AiResult a in answers) {
      expect(await AiBackedRecipeAi(_Answering(a)).simplify(recipe), offline, reason: '$a');
    }
  });

  test('stepCountGuardMatchesTheServer', () {
    expect(AiBackedRecipeAi.acceptableStepCount(11, 6), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(11, 11), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(4, 2), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(3, 1), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(1, 1), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(0, 2), isTrue);
    expect(AiBackedRecipeAi.acceptableStepCount(11, 12), isFalse);
    expect(AiBackedRecipeAi.acceptableStepCount(11, 1), isFalse);
    expect(AiBackedRecipeAi.acceptableStepCount(4, 1), isFalse);
    expect(AiBackedRecipeAi.acceptableStepCount(3, 4), isFalse);
    expect(AiBackedRecipeAi.acceptableStepCount(3, 0), isFalse);
    expect(AiBackedRecipeAi.acceptableStepCount(0, 0), isFalse);
  });

  test('unusableStepCountsFallBackToOfflineRules', () async {
    final List<Step> offline = await FakeRecipeAi().simplify(recipe); // the recipe has 4 steps
    final List<String> refused = <String>[
      '{"steps":["Do everything."]}',
      '{"steps":["a.","b.","c.","d.","e."]}',
      '{"steps":[{"text":"Preheat, add, add and bake 12 minutes."},{"text":"  "}]}',
      '{"steps":[1, 2',
      '',
    ];
    for (final String text in refused) {
      expect(await AiBackedRecipeAi(_Answering(AiResultOk(text, 10))).simplify(recipe), offline, reason: text);
    }
    final List<Step> kept = await AiBackedRecipeAi(
            _Answering(const AiResultOk('{"steps":["Preheat to 350F.","Add the flour and oats.","Bake 12 minutes."]}', 10)))
        .simplify(recipe);
    expect(kept.length, 3);
    expect(kept[1].text, 'Add the flour and oats.');
  });

  test('otherHelpersStayLocalAndCostNothing', () async {
    final FakeAiGateway gw = FakeAiGateway();
    final AiBackedRecipeAi ai = AiBackedRecipeAi(gw);
    final FakeRecipeAi local = FakeRecipeAi();
    expect(await ai.suggestTags(recipe), await local.suggestTags(recipe));
    expect(await ai.substitute('sour cream'), await local.substitute('sour cream'));
    expect(await ai.cleanUp(recipe), await local.cleanUp(recipe));
    expect(gw.used, 0);
  });

  test('parseStepsRejectsStubAndJunk', () {
    expect(AiBackedRecipeAi.parseSteps('{"stub":true,"steps":["x"]}'), isNull);
    expect(AiBackedRecipeAi.parseSteps('[]'), isNull);
    expect(AiBackedRecipeAi.parseSteps('{"steps":["  ", 3]}')?.map((Step it) => it.text).toList(), <String>['3']);
  });

  test('quotaLabels', () {
    final LocalDate dec1 = LocalDate.of(2026, 12, 1);
    expect(aiQuotaLabel(AiQuota(12, 30, dec1, false)), '18 of 30 advanced feature uses left this month');
    expect(aiQuotaLabel(AiQuota(18, 300, dec1, true)), '282 of 300 advanced feature uses left this month · Plus');
    expect(aiQuotaLabel(AiQuota(30, 30, dec1, false)), 'No advanced feature uses left this month · back on December 1');
    expect(aiQuotaLabel(const AiQuota(31, 30, null, false)), 'No advanced feature uses left this month');
  });

  test('quotaLabelsShowTheDailyCapWhenKnown', () {
    final LocalDate dec1 = LocalDate.of(2026, 12, 1);
    expect(aiQuotaLabel(AiQuota(12, 30, dec1, false, usedToday: 3, dailyLimit: 15)),
        '18 of 30 advanced feature uses left this month · 3 of 15 used today');
    expect(aiQuotaLabel(AiQuota(60, 300, dec1, true, usedToday: 60, dailyLimit: 60)),
        "All 60 of today's advanced feature uses are gone · more tomorrow · 240 of 300 advanced feature uses left this month · Plus");
    // The monthly limit wins over the daily line.
    expect(aiQuotaLabel(AiQuota(30, 30, dec1, false, usedToday: 15, dailyLimit: 15)),
        'No advanced feature uses left this month · back on December 1');
    expect(const AiQuota(3, 30, null, false, usedToday: 3, dailyLimit: 15).remainingToday, 12);
    expect(const AiQuota(3, 30, null, false).remainingToday, null);
  });

  // Todd's change (1.0.26): "Go further".
  group('simplifyFurther', () {
    const List<Step> current = <Step>[Step('Preheat to 350F and mix the flour and oats.'), Step('Bake 12 minutes.')];

    test('sends the current steps with the pass, and keeps a shorter, different answer', () async {
      final _Answering gw = _Answering(const AiResultOk('{"steps":["Mix the flour and oats; bake 12 minutes at 350F."]}', 9));
      final List<Step>? got = await AiBackedRecipeAi(gw).simplifyFurther(recipe, current, 2);
      expect(got!.map((Step s) => s.text).toList(), <String>['Mix the flour and oats; bake 12 minutes at 350F.']);
      final String sent = gw.asked.single.$2;
      expect(sent.endsWith(',"pass":2}'), isTrue, reason: sent);
      expect(sent.contains('Bake 12 minutes.'), isTrue);
      expect(sent.contains('Add the oats.'), isFalse, reason: 'the simplified steps go up, not the original');
    });

    test('nothing changes for an unchanged, longer, empty, refused or offline answer', () async {
      for (final AiResult a in <AiResult>[
        const AiResultOk('{"steps":["preheat to 350F and mix the flour and oats","Bake 12 minutes"]}', 9),
        const AiResultOk('{"steps":["a","b","c"]}', 9),
        const AiResultOk('{"steps":[]}', 9),
        const AiResultError(FunctionsAiGateway.refusedMessage),
        const AiResultError(FunctionsAiGateway.offlineMessage),
      ]) {
        expect(await AiBackedRecipeAi(_Answering(a)).simplifyFurther(recipe, current, 3), isNull, reason: '$a');
      }
    });

    test('the kitchen rules on the phone have no further pass', () async {
      expect(await const FakeRecipeAi().simplifyFurther(recipe, current, 2), isNull);
    });
  });
}
