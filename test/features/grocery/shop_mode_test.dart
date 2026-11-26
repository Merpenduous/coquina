// Twins of the Kotlin ShopModeTest (app/src/test/.../ShopModeTest.kt): Shop the list stepping, the list's store search
// links and store picker. The three plus_* tests belong to the Plus chunk (skipped). Robolectric's
// `shadowOf(activity).nextStartedActivity` is FakePlatformActions.opened.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/grocery_controller.dart' show KrogerSearch;
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/grocery/shop_mode_screen.dart';
import 'package:coquina/features/plus/plus_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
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
Future<void> _seed(WidgetTester tester, CloudServices c) => tester.runAsync(() => c.data.grocery.addItems(<GroceryItem>[
      _item('flour', 'Flour', AisleCategory.baking),
      _item('tom', 'Roma tomatoes', AisleCategory.produce, 4.0),
      _item('milk', 'Milk', AisleCategory.dairyEggs),
    ]));

Future<void> _waitFor(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<bool> _checked(CloudServices c, String id) async =>
    (await c.data.grocery.all()).firstWhere((GroceryItem it) => it.id == id).checked;

/// "Got it" writes the check-off in the background: wait for it rather than racing the database.
Future<void> _awaitChecked(WidgetTester tester, CloudServices c, String id) =>
    waitUntilAsync(tester, () => _checked(c, id), what: '$id checked off', timeout: const Duration(seconds: 5));

void main() {
  // ------------------------------------------------------------------------------------------- shop mode

  testScreen('shopMode_walksUncheckedItems_gotItChecksOff_skipMovesOn', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await _seed(tester, c);
    await pumpScreen(tester, c, ShopModeScreen(onBack: () {}));

    await _waitFor(tester, 'ROMA TOMATOES');
    await _waitFor(tester, '3 left to find');

    await tester.tap(find.text('Got it'));
    await _waitFor(tester, 'MILK');
    await _awaitChecked(tester, c, 'tom');
    await _waitFor(tester, '2 left to find');

    await tester.tap(find.text('Skip'));
    await _waitFor(tester, 'FLOUR');
    expect(await tester.runAsync(() => _checked(c, 'milk')), isFalse, reason: "skip doesn't check anything off");

    await tester.tap(find.text('Got it'));
    await _waitFor(tester, 'Just the skipped ones left');
    await _awaitChecked(tester, c, 'flour');

    await tester.tap(find.text('Go through skipped'));
    await _waitFor(tester, 'MILK');
    await tester.tap(find.text('Got it'));
    await _waitFor(tester, 'All done');
    await _awaitChecked(tester, c, 'milk');
  });

  testScreen('shopMode_alreadyCheckedItemsAreNotShown', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await _seed(tester, c);
    await tester.runAsync(() => c.data.grocery.setChecked('tom', true));
    await pumpScreen(tester, c, ShopModeScreen(onBack: () {}));
    await _waitFor(tester, 'MILK');
    await _waitFor(tester, '2 left to find');
  });

  testScreen('shopMode_emptyList', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpScreen(tester, c, ShopModeScreen(onBack: () {}));
    await _waitFor(tester, 'Nothing to shop for');
  });

  testScreen('shopMode_openInMeijer_opensTheSearch', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await _seed(tester, c);
    await tester.runAsync(() => c.data.settings.setStorePreference(GroceryStorePreference.meijer)); // Kroger is the default
    await pumpScreen(tester, c, ShopModeScreen(onBack: () {}), platform: platform);
    await _waitFor(tester, 'ROMA TOMATOES');
    await tester.tap(find.text('Open in Meijer'));
    await tester.pump();
    expect(platform.opened, isNotEmpty, reason: 'an activity was started');
    expect(platform.opened.last, MeijerSearch.url('roma tomatoes'));
  });

  testScreen('when nothing on the phone can open the store, Shop the list says so', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions()..canOpen = false;
    await _seed(tester, c);
    await pumpScreen(tester, c, ShopModeScreen(onBack: () {}), platform: platform);
    await _waitFor(tester, 'ROMA TOMATOES');
    await tester.tap(find.text('Open in Kroger'));
    await _waitFor(tester, 'No app on this phone can open Kroger.');
  });

  // ------------------------------------------------------------------------------------------- grocery list

  // Todd's change (1.0.8): the Kroger / Meijer / Instacart switch is gone. Searching is in the row's hold menu and
  // follows the store the item was put in; Shop the list in a store's own list opens that store.
  testScreen('grocery_eachItemHasAStoreSearch_andAStoresListShopsThere', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await _seed(tester, c);
    int shopMode = 0;
    await pumpScreen(tester, c, GroceryScreen(onShopMode: () => shopMode++), platform: platform);
    await _waitFor(tester, 'Roma tomatoes');
    expect(shown('Send to Kroger', substring: true, ignoreCase: true), isFalse);
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Kroger'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, KrogerSearch.url('roma tomatoes'));

    // Put it in a new store called Meijer: its search and its Shop the list follow.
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
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Meijer'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, MeijerSearch.url('roma tomatoes'));
    await tester.tap(find.byKey(const ValueKey<String>('tab-Meijer')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shop the list'));
    expect(shopMode, 1);
    await waitUntilAsync(tester, () async => await c.data.settings.storePreference.first == GroceryStorePreference.meijer,
        what: 'Meijer picked');
  });

  // ------------------------------------------------------------------------------------------- plus

  testScreen('plus_notOnSale_free', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpScreen(tester, c, PlusScreen(onBack: () {}));
    await _waitFor(tester, 'COQUINA PLUS');
    await _waitFor(tester, 'Free');
    await _waitFor(tester, '300 advanced feature uses a month');
    await _waitFor(tester, 'Family members get Plus free');
    await _waitFor(tester, plusNotOnSale);
  });

  testScreen('plus_family', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c =
        await testCloud(tester, entitlements: FakeEntitlementService()..grant(EntitlementSource.family));
    await pumpScreen(tester, c, PlusScreen(onBack: () {}));
    await _waitFor(tester, 'Plus via family');
  });

  testScreen('plus_onSale_showsPriceAndBuys', (WidgetTester tester) async {
    phone(tester);
    final FakeBillingGateway billing = FakeBillingGateway(available: true);
    final CloudServices c = await testCloud(tester, billing: billing);
    await pumpScreen(tester, c, PlusScreen(onBack: () {}));
    await _waitFor(tester, r'$2.99 a month');
    await tester.ensureVisible(find.text('Get Plus'));
    await tester.pump();
    await tester.tap(find.text('Get Plus'));
    await waitUntil(tester, () => billing.activeSubscription.value != null, what: 'the purchase');
  });
}
