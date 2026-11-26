// Todd's feedback (1.0.9): Kroger as a store type whose push fills the Kroger cart (behind kKrogerEnabled, off).
import 'package:coquina/domain/grocery/kroger_match.dart';
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/feature_flags.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/grocery/kroger_cart_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/kroger/kroger_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const List<GroceryItem> _items = <GroceryItem>[
  GroceryItem('a', 'hass avocado', '2 ripe Hass avocados', manual: true, store: 'Kroger'),
  GroceryItem('b', 'milk', 'Whole milk', manual: true, store: 'Kroger'),
  GroceryItem('c', 'saffron', 'Saffron', manual: true, store: 'Kroger'),
];

FakeKrogerApi _api({bool connected = true}) => FakeKrogerApi(<String, List<KrogerProduct>>{
      'avocado': const <KrogerProduct>[
        KrogerProduct(productId: '1', upc: 'u-oil', description: 'Avocado Oil'),
        KrogerProduct(productId: '2', upc: 'u-hass', description: 'Hass Avocados', price: 1.25),
      ],
      'milk': const <KrogerProduct>[
        KrogerProduct(productId: '3', upc: 'u-milk', description: 'Whole Milk', size: '1 gal'),
        KrogerProduct(productId: '4', upc: 'u-2pct', description: '2% Reduced Fat Milk', size: '1 gal'),
      ],
    }, connected: connected);

Future<void> _show(WidgetTester tester, FakeKrogerApi api, {List<GroceryItem>? sent}) async {
  phone(tester, height: 1000);
  final CloudServices c = await testCloud(tester);
  await pumpScreen(
    tester,
    c,
    KrogerCartScreen(api: api, items: _items, onBack: () {}, onSent: sent?.addAll),
  );
  await waitForText(tester, 'Hass Avocados', substring: true);
}

void main() {
  test('Kroger stays hidden until there are credentials', () => expect(kKrogerEnabled, isFalse));

  test('the authorize URL and the callback check', () {
    final Uri u = KrogerAuth.authorizeUrl(clientId: 'abc', state: 's1');
    expect(u.host, 'api.kroger.com');
    expect(u.queryParameters['scope'], contains('cart.basic:write'));
    expect(KrogerAuth.codeFrom(Uri.parse('${KrogerAuth.redirectUri}?code=xyz&state=s1'), 's1'), 'xyz');
    expect(KrogerAuth.codeFrom(Uri.parse('${KrogerAuth.redirectUri}?code=xyz&state=evil'), 's1'), isNull);
    expect(KrogerAuth.codeFrom(Uri.parse('https://elsewhere.example/?code=xyz&state=s1'), 's1'), isNull);
  });

  testScreen('best guesses for each item; no match says so', (WidgetTester tester) async {
    await _show(tester, _api());
    await waitForText(tester, 'Whole Milk · 1 gal', substring: true);
    expect(shown('Avocado Oil', substring: true), isFalse);
    await waitForText(tester, 'No good match. Tap to search.');
    expect(shown('Send 2 to Kroger cart'), isTrue);
  });

  testScreen('take one out, pick another by searching, then send only those', (WidgetTester tester) async {
    final FakeKrogerApi api = _api();
    final List<GroceryItem> sent = <GroceryItem>[];
    await _show(tester, api, sent: sent);
    await waitForText(tester, 'Whole Milk · 1 gal', substring: true);
    await tester.tap(find.bySemanticsLabel('Take 2 ripe Hass avocados out'));
    await tester.pump();
    await waitForText(tester, 'Send 1 to Kroger cart');
    await tester.tap(find.text('Whole milk'));
    await tester.pumpAndSettle();
    await waitForText(tester, '2% Reduced Fat Milk');
    await tester.tap(find.text('2% Reduced Fat Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send 1 to Kroger cart'));
    await waitUntil(tester, () => api.cart.isNotEmpty, what: 'sent');
    expect(api.cart, <(String, int)>[('u-2pct', 1)]);
    expect(sent.single.name, 'Whole milk');
  });

  testScreen('not connected: says so and sends nothing', (WidgetTester tester) async {
    final FakeKrogerApi api = _api(connected: false);
    await _show(tester, api);
    await waitForText(tester, 'Send 2 to Kroger cart');
    await tester.tap(find.text('Send 2 to Kroger cart'));
    await waitForText(tester, 'Connect your Kroger account first.');
    expect(api.cart, isEmpty);
  });

  testScreen('a store named Kroger offers Send to Kroger cart only when the flag is on', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.grocery.addItems(_items));
    final StoreBookFile book = StoreBookFile()..book.value = const StoreBook().add('Kroger');
    final List<Override> o = <Override>[
      storeBookProvider.overrideWithValue(book),
      krogerApiProvider.overrideWithValue(_api()),
    ];
    await pumpScreen(tester, c, const GroceryScreen(krogerEnabled: true), overrides: o);
    await waitForText(tester, 'Kroger · 3');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Kroger')));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Send to Kroger cart');
    await tester.tap(find.text('Send to Kroger cart'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Hass Avocados', substring: true);
  });

  testScreen('flag off: no Kroger cart button', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.grocery.addItems(_items));
    final StoreBookFile book = StoreBookFile()..book.value = const StoreBook().add('Kroger');
    await pumpScreen(tester, c, const GroceryScreen(),
        overrides: <Override>[storeBookProvider.overrideWithValue(book), krogerApiProvider.overrideWithValue(_api())]);
    await waitForText(tester, 'Kroger · 3');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Kroger')));
    await tester.pumpAndSettle();
    expect(shown('Send to Kroger cart'), isFalse);
  });
}
