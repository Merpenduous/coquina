// Todd's change (1.0.29): "Swipe up for next step once a long step is scrolled to the end, like swipe left does."
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

final String _long = List<String>.filled(40, 'Keep stirring the pot slowly so nothing sticks to the bottom.').join(' ');

final Recipe _stew = Recipe('stew', 'Long Stew', steps: <Step>[
  const Step('Chop the onions.'),
  Step(_long),
  const Step('Serve it hot.'),
]);

void main() {
  ScrollPosition stepScroll(WidgetTester tester) {
    final Finder scrollables =
        find.ancestor(of: find.textContaining('Keep stirring', findRichText: true), matching: find.byType(Scrollable));
    // The nearest ancestor Scrollable is the step's own (the PageView's is further up).
    return tester.state<ScrollableState>(scrollables.first).position;
  }

  Future<void> swipeUp(WidgetTester tester) async {
    await tester.dragFrom(tester.getCenter(find.byType(PageView)), const Offset(0, -300));
    await tester.pumpAndSettle();
  }

  testScreen('swipe up goes to the next step once the step is at its end, and past the last step to You made it',
      (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(_stew));
    await pumpApp(tester, c, start: Routes.cooking('stew'));
    await waitForText(tester, 'Step 1 of 3', substring: true);
    await tester.pumpAndSettle();

    // A short step is already at its end: one swipe up goes on.
    await swipeUp(tester);
    await waitForText(tester, 'Step 2 of 3', substring: true);

    // A long step scrolls first; reaching the end in the same swipe does not skip it.
    final ScrollPosition pos = stepScroll(tester);
    expect(pos.maxScrollExtent, greaterThan(300), reason: 'the long step needs scrolling');
    int guard = 0;
    while (pos.pixels < pos.maxScrollExtent - 1 && guard++ < 30) {
      await swipeUp(tester);
      expect(shown('Step 2 of 3', substring: true), isTrue, reason: 'still on the long step while it scrolls');
    }
    expect(pos.pixels, closeTo(pos.maxScrollExtent, 1));

    // Now at the end: the next swipe up goes on.
    await swipeUp(tester);
    await waitForText(tester, 'Step 3 of 3', substring: true);

    // Swiping down never goes back a step.
    await tester.dragFrom(tester.getCenter(find.byType(PageView)), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(shown('Step 3 of 3', substring: true), isTrue);

    // The last step: swipe up opens "You made it!", like swiping left.
    await swipeUp(tester);
    await waitForText(tester, 'You made it!', substring: true, ignoreCase: true);
  });
}
