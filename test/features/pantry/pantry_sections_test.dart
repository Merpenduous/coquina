// Todd's barcode pantry item (2026-11-28): Pantry sections start folded; a heading opens and closes its section; what
// you just added opens its own section; a search shows every match open.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/pantry/pantry_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  testScreen('folded by default; a heading opens and closes; a new item opens its section', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[
          PantryItem('p-cumin', 'Cumin', category: PantryCategory.spices),
          PantryItem('p-eggs', 'Eggs', category: PantryCategory.fridge),
        ]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await waitForText(tester, 'SPICES · 1');
    expect(shown('Cumin'), isFalse, reason: 'folded');
    expect(shown('Eggs'), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('pantry-section-spices')));
    await waitForText(tester, 'Cumin');
    expect(shown('Eggs'), isFalse, reason: 'only the tapped section opens');
    await tester.tap(find.byKey(const ValueKey<String>('pantry-section-spices')));
    await waitGone(tester, 'Cumin');

    // Added while the tab is up (a scan, the + button, Undo): its section opens so it is in sight.
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-milk', 'Milk', category: PantryCategory.fridge)]));
    await waitForText(tester, 'Milk');
    expect(shown('Eggs'), isTrue, reason: 'the whole fridge section is open now');
    expect(shown('Cumin'), isFalse);
  });

  testScreen('a search shows every match, open', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[
          PantryItem('p-cumin', 'Cumin', category: PantryCategory.spices),
          PantryItem('p-eggs', 'Eggs', category: PantryCategory.fridge),
        ]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await waitForText(tester, 'SPICES · 1');
    await tester.tap(find.bySemanticsLabel('Search the pantry'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'cum');
    await waitForText(tester, 'Cumin');
    expect(shown('Eggs'), isFalse);
  });

  // Todd's inventory idea (feedback gwbbr4MyZfvJ1C9PIdz1): a package size typed in, then changed or cleared.
  testScreen('Add with a package size; edit changes or clears it, the rest of the note stays', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[PantryItem('p-salt', 'Salt', category: PantryCategory.basics)]));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await waitForText(tester, 'BASICS · 1');
    await tester.tap(find.bySemanticsLabel('Add to the pantry'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('pantry-pack')), matching: find.byType(EditableText)), 'a bag');
    await tester.pump();
    expect(shown('Like 500 g, 1 l or 16 oz'), isTrue);
    await tester.enterText(find.byType(EditableText).first, 'Rice');
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('pantry-pack')), matching: find.byType(EditableText)), '2 kg');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).any((PantryItem p) => p.name == 'Rice'), what: 'added');
    PantryItem rice = (await tester.runAsync(() => c.data.pantry.all()))!.firstWhere((PantryItem p) => p.name == 'Rice');
    expect(rice.note, '2 kg pack');
    await waitForText(tester, '2 kg pack'); // its section opened by itself

    await tester.runAsync(() => c.data.pantry.upsert(<PantryItem>[rice.copyWith(note: '2 kg pack · top shelf')]));
    await waitForText(tester, '2 kg pack · top shelf');
    await tester.longPress(textOnScreen('Rice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('pantry-pack')), matching: find.byType(EditableText)), '');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await waitUntilAsync(tester, () async => (await c.data.pantry.all()).any((PantryItem p) => p.note == 'top shelf'), what: 'cleared');
    rice = (await tester.runAsync(() => c.data.pantry.all()))!.firstWhere((PantryItem p) => p.name == 'Rice');
    expect(rice.note, 'top shelf');
  });
}
