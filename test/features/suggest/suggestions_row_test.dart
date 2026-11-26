// Todd's change (1.0.7): "You might also like" on the recipe box and the recipe page.
// Todd's change (1.0.16): "Drop you might also like". kYouMightAlsoLikeEnabled is off, so the screens no longer build
// the row; the row itself is tested on its own here so it still works when the flag comes back.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/common/feature_flags.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/features/suggest/suggestions_row.dart';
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

Future<CloudServices> _cloud(WidgetTester tester) async {
  phone(tester, height: 1600);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.recipes.saveAll(_box));
  return c;
}

/// The row by itself, as the recipe box ([seed] null) or the recipe page would place it.
Future<List<String>> _row(WidgetTester tester, {Recipe? seed}) async {
  final CloudServices c = await _cloud(tester);
  final List<String> opened = <String>[];
  await pumpScreen(
    tester,
    c,
    Scaffold(
      body: ListView(
        children: <Widget>[
          SuggestionsRow(seed: seed, onOpenRecipe: opened.add, onOpenGroupRecipe: (String g, String r) {}),
        ],
      ),
    ),
  );
  return opened;
}

void main() {
  test('the row is parked: kYouMightAlsoLikeEnabled is off', () {
    expect(kYouMightAlsoLikeEnabled, isFalse);
  });

  testScreen('flag off: the recipe box builds no row', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Huevos Rancheros');
    expect(find.byType(SuggestionsRow, skipOffstage: false), findsNothing);
    expect(shown('You might also like', ignoreCase: true), isFalse);
  });

  testScreen('flag off: the recipe page builds no row', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester);
    await pumpApp(tester, c, start: Routes.detail('h'));
    await waitForText(tester, 'Start cooking');
    expect(find.byType(SuggestionsRow, skipOffstage: false), findsNothing);
  });

  testScreen('the row (recipe box) suggests a look-alike of a 5-star recipe, saying why', (WidgetTester tester) async {
    await _row(tester);
    await waitForText(tester, 'You might also like', ignoreCase: true);
    expect(shown('Because you liked Shakshuka'), isTrue);
  });

  testScreen('Not interested hides it for good', (WidgetTester tester) async {
    await _row(tester);
    await waitForText(tester, 'Because you liked Shakshuka');
    await tester.longPress(find.byKey(const ValueKey<String>('suggest-mine:h')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not interested'));
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('suggest-mine:h')).evaluate().isEmpty,
        what: 'Huevos gone');
  });

  testScreen('the row (recipe page) suggests things like it, and opens one', (WidgetTester tester) async {
    final List<String> opened = await _row(tester, seed: _box[1]);
    final Finder row = find.byKey(const ValueKey<String>('suggest-mine:s'), skipOffstage: false);
    await waitUntil(tester, () => row.evaluate().isNotEmpty, what: 'suggestion row');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump();
    expect(opened, <String>['s']);
  });
}
