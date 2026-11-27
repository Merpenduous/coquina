// Todd's change (1.0.25): "Add clear all to grocery list". On All it clears All; in a store, that store; it asks
// with the count first, removes through the normal remove path (so it syncs), and Undo brings everything back.
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const List<GroceryItem> _items = <GroceryItem>[
  GroceryItem('g1', 'roma tomato', 'Roma tomatoes', category: AisleCategory.produce, manual: true),
  GroceryItem('g2', 'milk', 'Milk', category: AisleCategory.dairyEggs, manual: true),
  GroceryItem('g3', 'bread', 'Bread', category: AisleCategory.bakery, manual: true, store: 'Aldi'),
  GroceryItem('g4', 'egg', 'Eggs', category: AisleCategory.dairyEggs, manual: true, store: 'Aldi'),
  GroceryItem('g5', 'rice', 'Rice', category: AisleCategory.baking, manual: true, store: 'Costco'),
];

Future<CloudServices> _open(WidgetTester tester) async {
  phone(tester, height: 1200);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.grocery.addItems(_items));
  final StoreBookFile book = StoreBookFile();
  book.book.value = const StoreBook().add('Aldi').add('Costco');
  await pumpScreen(tester, c, const GroceryScreen(), overrides: <Override>[storeBookProvider.overrideWithValue(book)]);
  await waitForText(tester, 'Roma tomatoes', substring: true);
  return c;
}

Future<Set<String>> _names(WidgetTester tester, CloudServices c) async =>
    (await tester.runAsync(() => c.data.grocery.all()))!.map((GroceryItem g) => g.name).toSet();

void main() {
  setUpAll(loadAppFonts);

  testScreen('Clear all on All asks with the count, keeps store items, and Undo restores', (WidgetTester tester) async {
    final CloudServices c = await _open(tester);
    await tester.tap(find.byKey(const ValueKey<String>('grocery-clear-all')));
    await waitForText(tester, 'Clear All?');
    expect(shown('Clear 2 items'), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('grocery-clear-all-confirm')));
    await waitForText(tester, 'Cleared 2 items');
    await waitUntilAsync(tester, () async => !(await c.data.grocery.all()).any((GroceryItem g) => g.name == 'Milk'),
        what: 'All cleared');
    expect(await _names(tester, c), <String>{'Bread', 'Eggs', 'Rice'});
    await tester.pump(const Duration(seconds: 1)); // the snackbar slides in
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 5, what: 'undo');
    expect(await _names(tester, c), <String>{'Roma tomatoes', 'Milk', 'Bread', 'Eggs', 'Rice'});
  });

  testScreen('Clear all in a store clears only that store; Cancel changes nothing', (WidgetTester tester) async {
    final CloudServices c = await _open(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await waitForText(tester, 'Eggs');
    await tester.tap(find.byKey(const ValueKey<String>('grocery-clear-all')));
    await waitForText(tester, 'Clear Aldi?');
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    expect((await _names(tester, c)).length, 5);
    await tester.tap(find.byKey(const ValueKey<String>('grocery-clear-all')));
    await waitForText(tester, 'Clear 2 items');
    await tester.tap(find.byKey(const ValueKey<String>('grocery-clear-all-confirm')));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 3, what: 'Aldi cleared');
    expect(await _names(tester, c), <String>{'Roma tomatoes', 'Milk', 'Rice'});
  });
}
