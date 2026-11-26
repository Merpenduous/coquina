// Twin of the Kotlin AiQuotaLineTest (app/src/test/.../AiQuotaLineTest.kt): "N of 30 AI helps left this month",
// shown signed in (recipe page, under Simplify), never signed out. Kotlin's qualifiers were w360dp-h3000dp.
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/ai_quota_line.dart';
import 'package:coquina/features/detail/detail_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);

void main() {
  Future<CloudServices> container(WidgetTester tester, {required bool signedIn}) => testCloud(
        tester,
        auth: FakeAuthService(initialUser: signedIn ? user : null),
        aiGateway: FakeAiGateway(limit: 30),
      );

  testScreen('detailShowsQuotaWhenSignedIn', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await container(tester, signedIn: true);
    final Recipe recipe = SampleRecipes.all().first;
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
    await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
    await waitForText(tester, 'advanced feature uses left this month', substring: true);
    expect(shown('30 of 30 advanced feature uses left this month', substring: true), isTrue);
    expect(shown('Simplify and standardize', substring: true), isTrue);
  });

  testScreen('detailHidesQuotaWhenSignedOut', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await container(tester, signedIn: false);
    final Recipe recipe = SampleRecipes.all().first;
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
    await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
    await waitForText(tester, 'Simplify and standardize', substring: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shown('advanced feature uses', substring: true), isFalse);
  });

  testScreen('lineRefreshesFromTheGateway', (WidgetTester tester) async {
    final FakeAiGateway gw = FakeAiGateway(limit: 30);
    for (int i = 0; i < 12; i++) {
      await gw.ask(AiKind.ask, '{}');
    }
    final CloudServices c = await testCloud(tester);
    await pumpScreen(
      tester,
      c,
      Material(child: AiQuotaLine(gateway: gw, auth: FakeAuthService(initialUser: user))),
    );
    await waitForText(tester, '18 of 30 advanced feature uses left this month', substring: true);
  });
}
