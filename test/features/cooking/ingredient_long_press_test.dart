// Todd's change (1.0.18): "Ingredient list long press should add ingredient to grocery list", in Cook mode. Cook mode
// has no ingredient list (1.0.2: the amounts are written into the steps), so a long press on a written-in amount adds
// that ingredient, as the recipe page's ingredient long press does, with Undo. Timers keep their tap.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

const String soup = 'sample-tomato-soup';

/// The visible step text's paragraph.
RenderParagraph stepParagraph(WidgetTester tester) =>
    tester.renderObject<RenderParagraph>(find.byKey(const ValueKey<String>('cook-step-text')).first);

/// The text of the first span in the step whose recognizer is a [T] and whose text contains [part].
String spanWith<T extends GestureRecognizer>(WidgetTester tester, String part) {
  String? found;
  stepParagraph(tester).text.visitChildren((InlineSpan s) {
    if (s is TextSpan && s.recognizer is T && (s.text ?? '').contains(part)) {
      found = s.text;
      return false;
    }
    return true;
  });
  expect(found, isNotNull, reason: 'a ${T.toString()} span containing "$part"');
  return found!;
}

/// A real long press on the middle of [run] in the step text.
Future<void> longPressRun(WidgetTester tester, String run) async {
  final RenderParagraph p = stepParagraph(tester);
  final int i = p.text.toPlainText().indexOf(run);
  expect(i, greaterThanOrEqualTo(0));
  final List<TextBox> boxes = p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + run.length));
  await tester.longPressAt(p.localToGlobal(boxes.first.toRect().center));
  await tester.pump();
}

Future<List<GroceryItem>> groceries(WidgetTester tester, CloudServices c) async =>
    (await tester.runAsync(() => c.data.grocery.all()))!;

void main() {
  setUpAll(loadAppFonts);

  late TimerManager timers;
  setUp(() => timers = testTimers());

  Future<CloudServices> show(WidgetTester tester, {List<Step>? simplified}) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    if (simplified != null) await tester.runAsync(() => c.data.recipes.setSimplified(soup, simplified));
    await pumpApp(tester, c, start: Routes.cooking(soup, simplified: simplified != null), timers: timers);
    return c;
  }

  testScreen('long-pressing a written-in amount adds that ingredient; Undo takes it off again', (WidgetTester tester) async {
    final CloudServices c = await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await tester.pumpAndSettle();
    expect(await groceries(tester, c), isEmpty);

    final String oil = spanWith<LongPressGestureRecognizer>(tester, 'olive oil');
    await longPressRun(tester, oil);
    await waitForText(tester, 'Added olive oil to your list');
    expect(shown('Undo'), isTrue);
    final List<GroceryItem> list = await groceries(tester, c);
    expect(list.length, 1);
    expect(list.single.key, contains('olive oil'));
    expect(list.single.amount, const Amount(3.0));
    // Not tagged with the recipe, as on the recipe page.
    expect(list.single.sources, isEmpty);

    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).isEmpty, what: 'the list empty again');
  });

  testScreen('Undo of a merge puts the line back as it was, not gone', (WidgetTester tester) async {
    final CloudServices c = await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await tester.pumpAndSettle();
    final String oil = spanWith<LongPressGestureRecognizer>(tester, 'olive oil');
    await longPressRun(tester, oil);
    await waitForText(tester, 'Added olive oil to your list');
    final GroceryItem first = (await groceries(tester, c)).single;
    await longPressRun(tester, oil);
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).single.amount == const Amount(6.0),
        what: 'the second press merged in');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).single == first, what: 'back to one press');
  });

  testScreen('long-pressing a timer adds nothing to the list', (WidgetTester tester) async {
    final CloudServices c = await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await tester.tap(find.text('Next step'));
    await tester.pump();
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    final String timer = spanWith<TapGestureRecognizer>(tester, '35 minutes');
    await longPressRun(tester, timer);
    await tester.pump(const Duration(milliseconds: 500));
    expect(await groceries(tester, c), isEmpty);
    expect(shown('to your list', substring: true), isFalse);
  });

  testScreen('works in the simplified view too', (WidgetTester tester) async {
    final CloudServices c = await show(tester,
        simplified: const <Step>[Step('Stir in the heavy cream and serve.'), Step('Eat.')]);
    await waitForText(tester, 'Stir in', substring: true);
    await tester.pumpAndSettle();
    final String cream = spanWith<LongPressGestureRecognizer>(tester, 'heavy cream');
    await longPressRun(tester, cream);
    await waitForText(tester, 'Added heavy cream to your list');
    expect((await groceries(tester, c)).single.key, contains('cream'));
  });
}
