// Todd's change (1.0.7): "You might also like" on the recipe box and the recipe page.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

Recipe _r(String id, String title, List<String> lines, {int? rating}) =>
    Recipe(id, title, ingredients: lines.map(IngredientParser.parse).toList(), rating: rating);

final List<Recipe> _box = <Recipe>[
  _r('s', 'Shakshuka', <String>['6 eggs', '1 can tomatoes', '1 onion', '2 tsp cumin'], rating: 5),
  _r('h', 'Huevos Rancheros', <String>['4 eggs', '1 can tomatoes', '1 onion', '4 tortillas']),
];

Future<CloudServices> _open(WidgetTester tester, String start) async {
  phone(tester, height: 1600);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.recipes.saveAll(_box));
  await pumpApp(tester, c, start: start);
  return c;
}

Future<void> _scrollTo(WidgetTester tester, Finder f, String list) async {
  await tester.scrollUntilVisible(f, 300,
      scrollable: find.descendant(of: find.byKey(ValueKey<String>(list)), matching: find.byType(Scrollable)).first);
  await tester.pumpAndSettle();
}

void main() {
  testScreen('the recipe box suggests a look-alike of a 5-star recipe, saying why', (WidgetTester tester) async {
    await _open(tester, Routes.library);
    await waitForText(tester, 'You might also like', ignoreCase: true);
    expect(shown('Because you liked Shakshuka'), isTrue);
  });

  testScreen('Not interested hides it for good', (WidgetTester tester) async {
    await _open(tester, Routes.library);
    await waitForText(tester, 'Because you liked Shakshuka');
    await tester.longPress(find.byKey(const ValueKey<String>('suggest-mine:h')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not interested'));
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('suggest-mine:h')).evaluate().isEmpty,
        what: 'Huevos gone');
  });

  testScreen('the recipe page suggests things like it, and opens one', (WidgetTester tester) async {
    await _open(tester, Routes.detail('h'));
    final Finder row = find.byKey(const ValueKey<String>('suggest-mine:s'), skipOffstage: false);
    await waitForText(tester, 'Start cooking');
    await waitUntil(tester, () => row.evaluate().isNotEmpty, what: 'suggestion row');
    await _scrollTo(tester, row, 'detail-list');
    await tester.tap(row);
    await waitForText(tester, '2 tsp cumin', substring: true);
  });
}
