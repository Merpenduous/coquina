// Todd's change (1.0.5): "Give ability to dismiss recent changes" (Tidy up's list of changes that can be undone).
import 'package:coquina/data/tidy_store.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

Future<CloudServices> _withTwo(WidgetTester tester) async {
  phone(tester, height: 1400);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.tidyStore.update((TidyData d) => d.copyWith(batches: const <UndoBatch>[
        UndoBatch('b1', TidyTool.organize, 'Filed 12 recipes', 2),
        UndoBatch('b2', TidyTool.pantry, 'Merged 3 pantry items', 1),
      ])));
  return c;
}

void main() {
  testScreen('the X dismisses one change; nothing else changes', (WidgetTester tester) async {
    final CloudServices c = await _withTwo(tester);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, 'Filed 12 recipes');
    await tester.tap(find.bySemanticsLabel('Dismiss Filed 12 recipes'));
    await waitGone(tester, 'Filed 12 recipes');
    expect(shown('Merged 3 pantry items'), isTrue);
    expect((await tester.runAsync(() => c.tidy.undoable()))!.map((UndoBatch b) => b.id), <String>['b2']);
  });

  testScreen('swiping a change away dismisses it', (WidgetTester tester) async {
    final CloudServices c = await _withTwo(tester);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, 'Merged 3 pantry items');
    await tester.drag(find.text('Merged 3 pantry items'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.tidy.undoable()).length == 1, what: 'dismissed');
    expect(shown('Merged 3 pantry items'), isFalse);
  });

  testScreen('Dismiss all clears the list and its heading', (WidgetTester tester) async {
    final CloudServices c = await _withTwo(tester);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, 'Dismiss all');
    await tester.tap(find.text('Dismiss all'));
    await waitGone(tester, 'Filed 12 recipes');
    expect(shown('Recent changes', ignoreCase: true), isFalse);
    expect(await tester.runAsync(() => c.tidy.undoable()), isEmpty);
  });
}
