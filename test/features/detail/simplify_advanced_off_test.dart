// Todd's change (1.0.16): "Simplify and standardize should go away with advanced features off". Off: no Simplify card on
// the recipe page, no Original / Simplified choice in Cook mode, the original steps everywhere, and the saved simplified
// steps are kept for when the switch is back on. On: unchanged.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String soup = 'sample-tomato-soup';
const String simpleOne = 'Simmer everything together for 20 minutes.';
const String card = 'Simplify and standardize';

Future<CloudServices> _seeded(WidgetTester tester, {required bool advanced}) async {
  phone(tester, height: 3000);
  final CloudServices c = await testCloud(tester, seed: true);
  await tester.runAsync(() async {
    await c.data.recipes.setSimplified(soup, const <Step>[Step(simpleOne), Step('Blend and serve.')]);
    await c.data.settings.setAdvancedFeaturesEnabled(advanced);
  });
  return c;
}

bool _simplifiedShown() => find.textContaining(simpleOne, skipOffstage: false).evaluate().isNotEmpty;

Future<void> _openCookingFromPage(WidgetTester tester) async {
  await tester.tap(find.text('Start cooking'));
  await waitForText(tester, 'Next step');
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('off: no Simplify card, the original steps, and Start cooking uses the original', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester, advanced: false);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, 'Start cooking');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(card, skipOffstage: false), findsNothing);
    expect(_simplifiedShown(), isFalse);

    await _openCookingFromPage(tester);
    expect(textOnScreen(simpleOne, substring: true), findsNothing);
    expect(find.text('Simplified'), findsNothing);
    expect(find.text('Original'), findsNothing);
    // Kept, just not shown.
    expect((await tester.runAsync(() => c.data.recipes.get(soup)))!.simplifiedSteps, isNotNull);
  });

  testScreen('switched off while the simplified steps show: back to the original, cooking too', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester, advanced: true);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, card);
    await tester.tap(find.text(card));
    await waitUntil(tester, _simplifiedShown, what: 'simplified steps on the recipe page');

    await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(false));
    await waitGone(tester, card);
    await waitUntil(tester, () => !_simplifiedShown(), what: 'original steps again');

    await _openCookingFromPage(tester);
    expect(textOnScreen(simpleOne, substring: true), findsNothing);
    expect(find.text('Simplified'), findsNothing);
    expect((await tester.runAsync(() => c.data.recipes.get(soup)))!.simplifiedSteps, isNotNull);
  });

  testScreen('off: Cook mode asked for the simplified view still shows the original, with no choice', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester, advanced: false);
    await pumpApp(tester, c, start: Routes.cooking(soup, simplified: true));
    await waitForText(tester, 'Next step');
    await tester.pump(const Duration(milliseconds: 200));
    expect(textOnScreen(simpleOne, substring: true), findsNothing);
    expect(find.text('Simplified'), findsNothing);
  });

  testScreen('on: the card shows, and Cook mode offers Original / Simplified (unchanged)', (WidgetTester tester) async {
    final CloudServices c = await _seeded(tester, advanced: true);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, card);
    await tester.tap(find.text(card));
    await waitUntil(tester, _simplifiedShown, what: 'simplified steps on the recipe page');
    await _openCookingFromPage(tester);
    await waitForText(tester, simpleOne, substring: true);
    expect(find.text('Simplified'), findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
  });
}
