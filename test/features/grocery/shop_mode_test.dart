// Twins of the Kotlin ShopModeTest (app/src/test/.../ShopModeTest.kt): the list's store search links and store picker.
// The three plus_* tests belong to the Plus chunk (skipped). Robolectric's
// `shadowOf(activity).nextStartedActivity` is FakePlatformActions.opened.
//
// Todd's change (1.0.13): the one item at a time Shop the list screen is gone (its shopMode_* twins with it). Its button
// opens the list of stores now (shop_stores_screen.dart; tests in stores_test.dart). What it did that still exists is
// ported here: bought items are not counted, nothing to shop for says so, and the store search (row menu) opens the
// search or says no app can.
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/grocery_controller.dart' show KrogerSearch, StoreBookFile;
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/grocery/shop_stores_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

GroceryItem _item(String id, String name, AisleCategory aisle, [double? amount]) => GroceryItem(
      id,
      name.toLowerCase(),
      name,
      amount: amount == null ? null : Amount(amount),
      category: aisle,
      manual: true,
    );

/// Produce first, then dairy, then baking (aisle order).
Future<void> _seed(WidgetTester tester, CloudServices c, {String? store}) =>
    tester.runAsync(() => c.data.grocery.addItems(<GroceryItem>[
          _item('flour', 'Flour', AisleCategory.baking).copyWith(store: store),
          _item('tom', 'Roma tomatoes', AisleCategory.produce, 4.0).copyWith(store: store),
          _item('milk', 'Milk', AisleCategory.dairyEggs).copyWith(store: store),
        ]));

Future<void> _waitFor(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

void main() {
  // ------------------------------------------------------------------------------------------- shop the list (stores)

  testScreen('shopTheList_boughtItemsAreNotCounted', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await _seed(tester, c, store: 'Aldi');
    await tester.runAsync(() => c.data.grocery.setChecked('tom', true));
    await pumpScreen(tester, c, ShopStoresScreen(onBack: () {}, onOpen: (_) {}),
        overrides: <Override>[storeBookProvider.overrideWithValue(StoreBookFile())]);
    await _waitFor(tester, 'Aldi');
    await _waitFor(tester, '2 to buy');
  });

  testScreen('shopTheList_noStoresYet', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    int back = 0;
    await pumpScreen(tester, c, ShopStoresScreen(onBack: () => back++, onOpen: (_) {}),
        overrides: <Override>[storeBookProvider.overrideWithValue(StoreBookFile())]);
    await _waitFor(tester, 'No stores yet');
    await tester.tap(find.text('Back to the list'));
    expect(back, 1);
  });

  testScreen('when nothing on the phone can open the store, the search says so', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions()..canOpen = false;
    await _seed(tester, c);
    await pumpScreen(tester, c, const GroceryScreen(), platform: platform);
    await _waitFor(tester, 'Roma tomatoes');
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Kroger'));
    await _waitFor(tester, 'No app on this phone can open Kroger.');
  });

  // ------------------------------------------------------------------------------------------- grocery list

  // Todd's change (1.0.8): the Kroger / Meijer / Instacart switch is gone. Searching is in the row's hold menu and
  // follows the store the item was put in. Todd's change (1.0.13): Shop the list opens the list of stores, and the store
  // picked there shows its own list.
  testScreen('grocery_eachItemHasAStoreSearch_andShopTheListOpensAStoresList', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await _seed(tester, c);
    int shopMode = 0;
    await pumpScreen(tester, c, GroceryScreen(onShopMode: () async {
      shopMode++;
      return 'Meijer';
    }), platform: platform);
    await _waitFor(tester, 'Roma tomatoes');
    expect(shown('Send to Kroger', substring: true, ignoreCase: true), isFalse);
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Kroger'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, KrogerSearch.url('roma tomatoes'));

    // Put it in a new store called Meijer: its search follows.
    await tester.tap(find.bySemanticsLabel('Put Roma tomatoes in a store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New store…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'Meijer');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester,
        () async => (await c.data.grocery.all()).firstWhere((GroceryItem g) => g.name == 'Roma tomatoes').store == 'Meijer',
        what: 'pushed');
    await tester.pumpAndSettle();
    // Todd's change (1.0.14): it left All with the push; it is in Meijer's list now.
    await tester.tap(find.byKey(const ValueKey<String>('tab-Meijer')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(ValueKey<String>('grocery-${(await tester.runAsync(() => c.data.grocery.all()))!.firstWhere((GroceryItem g) => g.name == 'Roma tomatoes').id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Meijer'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, MeijerSearch.url('roma tomatoes'));

    // Shop the list: the store picked there (Meijer) shows its own list.
    await tester.tap(find.text('Shop the list'));
    await tester.pumpAndSettle();
    expect(shopMode, 1);
    await _waitFor(tester, '1 left to buy');
    expect(shown('Milk'), isFalse, reason: "Meijer's list holds only what was put in Meijer");
  });

  // The old Coquina Plus tests that lived here moved with the screen (1.0.13: Advanced features, packs):
  // test/features/plus/packs_screen_test.dart.
}
