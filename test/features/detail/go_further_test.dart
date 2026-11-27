// Todd's change (1.0.26): "Go further" under Simplify and standardize: up to 2 bolder passes, 1 use each; the button
// goes away after the second pass, or as soon as a pass cannot go further.
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/detail/detail_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

/// The phone's rules for the first Simplify; each further pass keeps one step fewer, down to [floor] steps.
class _FurtherAi implements RecipeAi {
  _FurtherAi({this.floor = 1});

  final int floor;
  final FakeRecipeAi _local = const FakeRecipeAi();
  final List<int> passes = <int>[];

  @override
  Future<List<Step>> simplify(Recipe recipe) => _local.simplify(recipe);

  @override
  Future<List<Step>?> simplifyFurther(Recipe recipe, List<Step> current, int pass) async {
    passes.add(pass);
    if (current.length <= floor) return null;
    return <Step>[for (int i = 0; i < current.length - 1; i++) Step('Shorter step ${i + 1} (pass $pass).')];
  }

  @override
  Future<CleanUpResult> cleanUp(Recipe recipe) => _local.cleanUp(recipe);

  @override
  Future<List<String>> suggestTags(Recipe recipe) => _local.suggestTags(recipe);

  @override
  Future<String?> substitute(String ingredientName) => _local.substitute(ingredientName);
}

Future<(CloudServices, Recipe)> _open(WidgetTester tester, _FurtherAi ai) async {
  phone(tester, height: 3000);
  final CloudServices c = await testCloud(tester, ai: ai);
  await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(true));
  final Recipe recipe = SampleRecipes.all().firstWhere((Recipe it) => it.steps.length > 3);
  await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
  await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
  await waitForText(tester, 'Simplify and standardize', substring: true, ignoreCase: true);
  expect(find.byKey(const ValueKey<String>('simplify-further')), findsNothing, reason: 'only once simplified');
  await tester.ensureVisible(find.text('Simplify and standardize'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Simplify and standardize'));
  await waitUntil(tester, () => find.byKey(const ValueKey<String>('simplify-further')).evaluate().isNotEmpty,
      what: 'Go further button');
  return (c, recipe);
}

Future<void> _tapFurther(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey<String>('simplify-further')));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byKey(const ValueKey<String>('simplify-further')));
}

void main() {
  testScreen('Go further: two bolder passes replace the steps, then the button goes away', (WidgetTester tester) async {
    final _FurtherAi ai = _FurtherAi();
    await _open(tester, ai);
    expect(shown('Go further (2 left, 1 use each)'), isTrue);
    await _tapFurther(tester);
    await waitForText(tester, '(pass 2)', substring: true);
    expect(shown('Go further (1 left, 1 use each)'), isTrue);
    await _tapFurther(tester);
    await waitForText(tester, '(pass 3)', substring: true);
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('simplify-further')).evaluate().isEmpty,
        what: 'button gone after 2 passes');
    expect(ai.passes, <int>[2, 3]);
  });

  testScreen('Go further: a pass that cannot go further keeps the steps and hides the button', (WidgetTester tester) async {
    final _FurtherAi ai = _FurtherAi(floor: 99);
    await _open(tester, ai);
    await _tapFurther(tester);
    await waitForText(tester, "That's as simple as it gets", substring: true);
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('simplify-further')).evaluate().isEmpty,
        what: 'button gone');
    expect(shown('(pass 2)', substring: true), isFalse);
    expect(ai.passes, <int>[2]);
  });
}
