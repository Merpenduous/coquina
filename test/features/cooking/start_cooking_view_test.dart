// Todd's change 1.0.3: "Start cooking" opens Cook mode on the view the recipe page shows (Original or Simplified).
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String soup = 'sample-tomato-soup';
const String simpleOne = 'Simmer everything together for 20 minutes.';

Future<CloudServices> _seeded(WidgetTester tester) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, seed: true);
  await tester.runAsync(() => c.data.recipes.setSimplified(soup, const <Step>[Step(simpleOne), Step('Blend and serve.')]));
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  test('the cooking route carries the view only when simplified', () {
    expect(Routes.cooking('r'), '/cook/r');
    expect(Routes.cooking('r', simplified: true), '/cook/r?view=simplified');
    expect(Routes.cooking('r', servings: 4, simplified: true), '/cook/r?servings=4&view=simplified');
  });

  testScreen('Cook mode opened with the simplified view shows the simplified steps', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester);
    await pumpApp(tester, c, start: Routes.cooking(soup, simplified: true));
    await waitForText(tester, simpleOne, substring: true);
  });

  testScreen('Cook mode opened without a view shows the original steps', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester);
    await pumpApp(tester, c, start: Routes.cooking(soup));
    await waitForText(tester, 'Next step');
    expect(textOnScreen(simpleOne, substring: true), findsNothing);
  });

  testScreen('Start cooking from a recipe page showing simplified steps opens them', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, 'Start cooking');
    final Finder card = find.text('Simplify and standardize', skipOffstage: false);
    await tester.scrollUntilVisible(card, 200,
        scrollable: find.descendant(of: find.byKey(const ValueKey<String>('detail-list')), matching: find.byType(Scrollable)));
    await revealCentered(tester, card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await waitUntil(tester, () => find.textContaining(simpleOne, skipOffstage: false).evaluate().isNotEmpty,
        what: 'simplified steps on the recipe page');
    await tester.tap(find.text('Start cooking'));
    await waitForText(tester, 'Next step');
    await waitForText(tester, simpleOne, substring: true);
  });

  testScreen('Start cooking from a recipe page showing the original opens the original', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, 'Start cooking');
    await tester.tap(find.text('Start cooking'));
    await waitForText(tester, 'Next step');
    expect(textOnScreen(simpleOne, substring: true), findsNothing);
  });
}
