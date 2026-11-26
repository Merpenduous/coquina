// Todd's changes (1.0.8): a master list plus your own stores, aisle learning per store, and the friendlier list.
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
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
    {List<GroceryItem> items = _old, List<String> stores = const <String>[], String? waitFor = 'Roma tomatoes'}) async {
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
  if (waitFor != null) await waitForText(tester, waitFor, substring: true);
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
    ], stores: <String>['Aldi', 'Costco'], waitFor: 'Eggs');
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

  // Todd's change (1.0.13): on All a right swipe removes (checking there selects, so it can't mean bought).
  testScreen('swipe left puts an item in its usual store; swipe right on All removes it; Undo puts it back', (WidgetTester tester) async {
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
    await waitUntilAsync(tester, () async => !(await c.data.grocery.all()).any((GroceryItem g) => g.key == 'bread'),
        what: 'bread removed');
    await waitForText(tester, 'Removed Bread');
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).any((GroceryItem g) => g.key == 'bread' && !g.checked),
        what: 'bread back');
  });

  // Todd's change (1.0.13): in a store's list the checkbox marks it bought; the right swipe does too, with Undo.
  testScreen("in a store's list, checking marks it bought, takes it off All and teaches the path", (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester, items: <GroceryItem>[
      for (final GroceryItem g in _old) g.copyWith(store: 'Aldi'),
    ], stores: <String>['Aldi'], waitFor: null);
    await waitForText(tester, 'Aldi · 3');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await waitForText(tester, 'until it learns your path', substring: true);
    await waitForText(tester, '3 left to buy');
    await tester.tap(find.text('Bread'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'bread').checked,
        what: 'bread bought');
    // The same aisle learning a check-off in a store has always fed (StoreBook.checkedOff via GroceryController.setChecked).
    expect(book.book.value.pending['aldi'], hasLength(1));
    expect(book.book.value.pending['aldi']!.single.key, 'bread');
    await waitForText(tester, 'Bought Bread');
    await waitForText(tester, '2 left to buy');
    await waitForText(tester, 'Checked · 1', substring: true, ignoreCase: true);

    // Swipe right in a store: bought too, and Undo puts it back.
    await tester.drag(find.text('Milk'), const Offset(500, 0));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'milk').checked,
        what: 'milk bought');
    expect(book.book.value.pending['aldi'], hasLength(2));
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => !(await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'milk').checked,
        what: 'milk back');
    await tester.pumpAndSettle();
    await shot(tester, '10d-grocery-store-bought');

    // Bought items are off All (GroceryItem.checked), and since 1.0.14 so is everything in a store: All is empty here
    // and says where things are; the store keeps its 2 left.
    expect(shown('Aldi · 2'), isTrue);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(shown('Bread') || shown('Milk'), isFalse);
    expect(shown('Checked · 1', substring: true, ignoreCase: true), isFalse);
    expect(find.byKey(const ValueKey<String>('all-in-stores')), findsOneWidget);
  });

  // Todd's change (1.0.13): on All the checkbox selects; "Add N to store" puts them in a store and buys nothing.
  testScreen('on All, check several and Add N to store: they go in the store and are not bought', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile _) = await _open(tester, stores: <String>['Aldi']);
    await tester.tap(find.text('Milk'));
    await tester.pump();
    await tester.tap(find.text('Bread'));
    await tester.pump();
    await waitForText(tester, 'Add 2 to store');
    expect((await tester.runAsync(() => c.data.grocery.all()))!.any((GroceryItem g) => g.checked), isFalse,
        reason: 'checking on All selects; it never marks bought');
    await shot(tester, '10e-grocery-add-to-store');
    await tester.tap(find.text('Add 2 to store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aldi').last);
    await waitUntilAsync(
      tester,
      () async => (await c.data.grocery.all()).where((GroceryItem g) => g.store == 'Aldi').map((GroceryItem g) => g.key).toSet().length == 2,
      what: 'two added',
    );
    final List<GroceryItem> all = (await tester.runAsync(() => c.data.grocery.all()))!;
    expect(all.any((GroceryItem g) => g.checked), isFalse);
    await tester.pumpAndSettle();
    expect(shown('Add 2 to store'), isFalse, reason: 'the selection clears');
    // Todd's change (1.0.14): "When adding to store, remove from master list."
    expect(shown('Milk') || shown('Bread'), isFalse, reason: 'added to Aldi: off All');
    expect(shown('Roma tomatoes'), isTrue);
    expect(shown('All · 1') && shown('Aldi · 2'), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    expect(shown('Milk') && shown('Bread') && !shown('Roma tomatoes'), isTrue, reason: "they live in Aldi's list");
  });

  testScreen('Add N to store can make a new store', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester);
    await tester.tap(find.text('Milk'));
    await tester.pump();
    await tester.tap(find.text('Add 1 to store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New store…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'Kroger');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.key == 'milk').store == 'Kroger',
        what: 'milk to Kroger');
    expect(book.book.value.stores, <String>['Kroger']);
    expect((await tester.runAsync(() => c.data.grocery.all()))!.any((GroceryItem g) => g.checked), isFalse);
  });

  // Todd's change (1.0.13): the Shop the list button opens the stores with what is left in each; a store opens its list.
  testScreen('Shop the list shows the stores with their counts, and a store opens its list', (WidgetTester tester) async {
    phone(tester, height: 1200);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.grocery.addItems(<GroceryItem>[
          _old[0].copyWith(store: 'Aldi'),
          _old[1].copyWith(store: 'Aldi'),
          _old[2].copyWith(store: 'Costco'),
          const GroceryItem('g4', 'egg', 'Eggs', category: AisleCategory.dairyEggs, manual: true, store: 'Aldi'),
          const GroceryItem('g5', 'apple', 'Apples', category: AisleCategory.produce, manual: true),
        ]));
    await tester.runAsync(() => c.data.grocery.setChecked('g4', true));
    final StoreBookFile book = StoreBookFile();
    book.book.value = const StoreBook().add('Aldi').add('Costco');
    await pumpApp(tester, c, start: Routes.grocery, overrides: <Override>[storeBookProvider.overrideWithValue(book)]);
    await waitForText(tester, 'Shop the list');
    await tester.tap(find.text('Shop the list'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Pick a store to shop');
    expect(shown('2 to buy'), isTrue, reason: 'Aldi: tomatoes and milk; the bought eggs do not count');
    expect(shown('1 to buy'), isTrue, reason: 'Costco: bread');
    expect(shown('1 thing on All is not in a store yet.'), isTrue);
    await shot(tester, '10c-grocery-shop-stores');
    await tester.tap(find.byKey(const ValueKey<String>('shop-store-Aldi')));
    await tester.pumpAndSettle();
    await waitForText(tester, '2 left to buy');
    expect(shown('Roma tomatoes') && shown('Milk'), isTrue);
    expect(shown('Bread'), isFalse, reason: "Costco's");
  });

  testScreen('deleting a store sends its items back to All', (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) =
        await _open(tester, items: <GroceryItem>[_old[0].copyWith(store: 'Aldi'), _old[1]], stores: <String>['Aldi'], waitFor: 'Milk');
    expect(shown('Roma tomatoes'), isFalse, reason: 'in Aldi, so not on All');
    await tester.longPress(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete store'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).every((GroceryItem g) => g.store == null),
        what: 'back on All');
    expect(book.book.value.stores, isEmpty);
    await waitForText(tester, 'Roma tomatoes', substring: true);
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
    final (CloudServices _, StoreBookFile book) =
        await _open(tester, items: <GroceryItem>[_old[0].copyWith(store: 'Target')], waitFor: null);
    await waitUntil(tester, () => book.book.value.stores.contains('Target'), what: 'Target joined');
    await waitForText(tester, 'Target · 1');
  });

  // Todd's change (1.0.14): "When adding to store, remove from master list."
  testScreen('an item added to a store leaves All; back to All returns it; moving between stores keeps it off; Undo restores',
      (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile _) = await _open(tester, stores: <String>['Aldi', 'Costco']);
    await tester.tap(find.bySemanticsLabel('Put Milk in a store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aldi').last);
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).any((GroceryItem g) => g.name == 'Milk' && g.store == 'Aldi'),
        what: 'in Aldi');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('grocery-g2')), findsNothing, reason: 'off All');
    expect(shown('All · 2') && shown('Aldi · 1'), isTrue);
    // Undo: back on All.
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).every((GroceryItem g) => g.store == null), what: 'undone');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('grocery-g2')), findsOneWidget);
    // Into Aldi again, then moved to Costco: still off All.
    final GroceryItem milk = await _item(tester, c, 'Milk');
    await tester.runAsync(() => c.data.grocery.setStore(<String>[milk.id], 'Aldi'));
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey<String>('grocery-g2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put in a store…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Costco').last);
    await waitUntilAsync(tester, () async => (await _itemNow(c, 'Milk')).store == 'Costco', what: 'moved');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Costco')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('grocery-g2')), findsOneWidget, reason: "in Costco's list");
    // Back to All returns it.
    await tester.longPress(find.byKey(const ValueKey<String>('grocery-g2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put in a store…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to All'));
    await waitUntilAsync(tester, () async => (await _itemNow(c, 'Milk')).store == null, what: 'back on All');
    await tester.tap(find.text('All · 3'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('grocery-g2')), findsOneWidget);
  });

  testScreen('everything in stores: All says so instead of an empty list', (WidgetTester tester) async {
    await _open(tester, items: <GroceryItem>[for (final GroceryItem g in _old) g.copyWith(store: 'Aldi')], stores: <String>['Aldi'],
        waitFor: null);
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('all-in-stores')).evaluate().isNotEmpty, what: 'note');
    expect(shown('Your list is empty', ignoreCase: true), isFalse);
  });

  // Todd's change (1.0.14): "Be able to remove from lists."
  testScreen('Remove N takes items off the list outright (not bought, no aisle learning) and Undo puts them back',
      (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile book) = await _open(tester, stores: <String>['Aldi']);
    await tester.tap(find.text('Milk'));
    await tester.pump();
    await tester.tap(find.text('Bread'));
    await tester.pump();
    await waitUntil(tester, () => find.byTooltip('Remove 2').evaluate().isNotEmpty, what: 'Remove 2');
    await tester.tap(find.byKey(const ValueKey<String>('grocery-select-remove')));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 1, what: 'removed');
    await tester.pumpAndSettle();
    expect(shown('Milk') || shown('Bread'), isFalse);
    expect(book.book.value.pathOf('Aldi').learned, isFalse, reason: 'removing is not buying');
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 3, what: 'restored');
    expect((await tester.runAsync(() => c.data.grocery.all()))!.any((GroceryItem g) => g.checked), isFalse);
  });

  testScreen("in a store's list, hold an item and Remove takes it off; Undo puts it back", (WidgetTester tester) async {
    final (CloudServices c, StoreBookFile _) =
        await _open(tester, items: <GroceryItem>[_old[0].copyWith(store: 'Aldi'), _old[1]], stores: <String>['Aldi'], waitFor: 'Milk');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Aldi')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey<String>('grocery-g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from the list'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 1, what: 'removed');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async => (await c.data.grocery.all()).length == 2, what: 'restored');
    final GroceryItem back = await _item(tester, c, 'Roma tomatoes');
    expect(back.store, 'Aldi');
    expect(back.checked, isFalse);
  });
}

Future<GroceryItem> _itemNow(CloudServices c, String name) async =>
    (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.name == name);
