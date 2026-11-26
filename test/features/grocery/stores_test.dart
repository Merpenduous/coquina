// Todd's changes (1.0.8): a master list plus your own stores, aisle learning per store, and the friendlier list.
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

const List<GroceryItem> _old = <GroceryItem>[
  GroceryItem('g1', 'roma tomato', 'Roma tomatoes', category: AisleCategory.produce, manual: true),
  GroceryItem('g2', 'milk', 'Milk', category: AisleCategory.dairyEggs, manual: true),
  GroceryItem('g3', 'bread', 'Bread', category: AisleCategory.bakery, manual: true),
];

Future<(CloudServices, StoreBookFile)> _open(WidgetTester tester,
    {List<GroceryItem> items = _old, List<String> stores = const <String>[]}) async {
  phone(tester, height: 1200);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.grocery.addItems(items));
  final StoreBookFile book = StoreBookFile();
  StoreBook b = const StoreBook();
  for (final String s in stores) {
    b = b.add(s);
  }
  book.book.value = b;
  await pumpScreen(tester, c, const GroceryScreen(), overrides: <Override>[storeBookProvider.overrideWithValue(book)]);
  await waitForText(tester, 'Roma tomatoes', substring: true);
  return (c, book);
}

Future<GroceryItem> _item(WidgetTester tester, CloudServices c, String name) async =>
    (await tester.runAsync(() => c.data.grocery.all()))!.firstWhere((GroceryItem g) => g.name == name);

void main() {
  setUpAll(loadAppFonts);

  testScreen('a store list (screenshot)', (WidgetTester tester) async {
    await _open(tester, items: <GroceryItem>[
      for (final GroceryItem g in _old) g.copyWith(store: 'Aldi'),
      const GroceryItem('g4', 'egg', 'Eggs', category: AisleCategory.dairyEggs, manual: true),
    ], stores: <String>['Aldi', 'Costco']);
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await shot(tester, '10b-grocery-store');
  });

  test('typed amounts are read; plain words stay as typed', () {
    final GroceryItem a = itemFromText('2 lb chicken thighs');
    expect(a.name, 'Chicken thighs');
    expect(a.amount?.min, 2);
    expect(a.unit, isNotNull);
    final GroceryItem b = itemFromText('paper towels');
    expect(b.name, 'Paper towels');
    expect(b.amount, isNull);
    expect(itemFromText('eggs', store: 'Aldi').store, 'Aldi');
  });

  testScreen('items from before stores existed are all on All, with nothing to migrate by hand', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile _) = await _open(tester);
    expect(shown('All · 3'), isTrue);
    expect((await tester.runAsync(() => c.data.grocery.all()))!.every((GroceryItem g) => g.store == null), isTrue);
    expect(shown('Put all in…') || shown('Add store'), isTrue);
  });

  testScreen('adding reads the amount and offers what was typed before', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester);
    await tester.enterText(find.byType(EditableText).first, '2 lb chicken');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).any((GroceryItem g) => g.name == 'Chicken'),
        what: 'chicken added');
    expect((await _item(tester, c, 'Chicken')).amount?.min, 2);
    await tester.enterText(find.byType(EditableText).first, 'chi');
    await tester.pump();
    expect(book.suggestions('chi'), <String>['Chicken']);
    expect(find.byKey(const ValueKey<String>('offer-Chicken')), findsOneWidget);
  });

  testScreen('swipe left puts an item in its usual store; swipe right checks it off; Undo puts it back', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester, stores: <String>['Aldi', 'Costco']);
    book.book.value = book.book.value.pushed(<GroceryItem>[_old[1]], 'Costco');
    await tester.pump();
    await tester.drag(find.text('Milk'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'milk').store == 'Costco',
        what: 'milk to Costco');
    await waitForText(tester, 'Put Milk in Costco');
    await tester.drag(find.text('Bread'), const Offset(500, 0));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'bread').checked,
        what: 'bread checked');
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => !(await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'bread').checked,
        what: 'bread back');
  });

  testScreen("a store's own list; checking off there clears it from All too and teaches the path", (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester, items: <GroceryItem>[
      for (final GroceryItem g in _old) g.copyWith(store: 'Aldi'),
    ], stores: <String>['Aldi']);
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await waitForText(tester, 'until it learns your path', substring: true);
    await tester.tap(find.text('Bread'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'bread').checked,
        what: 'bread checked');
    expect(book.book.value.pending['aldi'], hasLength(1));
    await tester.tap(find.text('All · 2'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Checked · 1', substring: true, ignoreCase: true);
  });

  testScreen('select several and put them in a store at once', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile _) = await _open(tester, stores: <String>['Aldi']);
    await tester.longPress(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bread'));
    await tester.pump();
    await waitForText(tester, 'Put 2 in…');
    await tester.tap(find.text('Put 2 in…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aldi').last);
    await waitUntilAsync(
      tester,
      () async => (await c.data.grocery.all()).where((GroceryItem g) => g.store == 'Aldi').map((GroceryItem g) => g.key).toSet().length == 2,
      what: 'two pushed',
    );
  });

  testScreen('deleting a store sends its items back to All', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) =
        await _open(tester, items: <GroceryItem>[_old[0].copyWith(store: 'Aldi'), _old[1]], stores: <String>['Aldi']);
    await tester.longPress(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete store'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).every((GroceryItem g) => g.store == null),
        what: 'back on All');
    expect(book.book.value.stores, isEmpty);
  });

  testScreen('an aisle heading folds its items away and back', (WidgetTester tester) async {
    await _open(tester);
    expect(shown('Milk'), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('aisle-DAIRY_EGGS')));
    await tester.pump();
    expect(shown('Milk'), isFalse);
    await tester.tap(find.byKey(const ValueKey<String>('aisle-DAIRY_EGGS')));
    await tester.pump();
    expect(shown('Milk'), isTrue);
  });

  testScreen('a store named on a synced item joins the stores', (WidgetTester tester) async {
    final (CloudServices _, StoreBookFile book) = await _open(tester, items: <GroceryItem>[_old[0].copyWith(store: 'Target')]);
    await waitUntil(tester, () => book.book.value.stores.contains('Target'), what: 'Target joined');
    await waitForText(tester, 'Target · 1');
  });
}
