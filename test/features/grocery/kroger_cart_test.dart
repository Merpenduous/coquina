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
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
  test('Kroger is built in (1.0.46); the server decides who sees it', () => expect(kKrogerEnabled, isTrue));

  test('the authorize URL and the callback check', () {
    final Uri u = KrogerAuth.authorizeUrl(clientId: 'abc', state: 's1');
    expect(u.host, 'api.kroger.com');
    expect(u.queryParameters['scope'], contains('cart.basic:write'));
    // Exactly the address registered on developer.kroger.com (it was the unset coquina.bluegrass.digital before 1.0.46).
    expect(u.queryParameters['redirect_uri'], 'https://coquina.classical.coffee/kroger/callback');
    expect(KrogerAuth.codeFrom(Uri.parse('coquina://kroger/callback?code=xyz&state=s1'), 's1'), 'xyz');
    expect(KrogerCallbacks.offer('coquina://kroger/callback?code=xyz&state=s1'), isTrue);
    expect(KrogerCallbacks.offer('coquina://join/ABCDEFGH'), isFalse, reason: 'group invites still go to groups');
    expect(KrogerAuth.newState().length, 32);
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

  testScreen('flag on but the server says not for this account: no Kroger cart button', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.grocery.addItems(_items));
    final StoreBookFile book = StoreBookFile()..book.value = const StoreBook().add('Kroger');
    final FakeKrogerApi api = FakeKrogerApi(const <String, List<KrogerProduct>>{}, enabled: false);
    await pumpScreen(tester, c, const GroceryScreen(krogerEnabled: true),
        overrides: <Override>[storeBookProvider.overrideWithValue(book), krogerApiProvider.overrideWithValue(api)]);
    await waitForText(tester, 'Kroger · 3');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Kroger')));
    await tester.pumpAndSettle();
    expect(shown('Send to Kroger cart'), isFalse);
  });

  testScreen('not connected: Connect Kroger, then the button goes away', (WidgetTester tester) async {
    final FakeKrogerApi api = _api(connected: false);
    await _show(tester, api);
    await waitForText(tester, 'Connect Kroger');
    await tester.tap(find.text('Connect Kroger'));
    await waitUntil(tester, () => api.connects == 1, what: 'connect');
    await tester.pumpAndSettle();
    expect(shown('Connect Kroger'), isFalse);
  });

  testScreen('pick a store by ZIP: saved, and the guesses run again for it', (WidgetTester tester) async {
    final FakeKrogerApi api = _api();
    await _show(tester, api);
    await waitForText(tester, 'Pick your Kroger for prices and aisles');
    final int before = api.searched.length;
    await tester.tap(find.byKey(const ValueKey<String>('kroger-store')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey<String>('kroger-zip')), '40502');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await waitForText(tester, 'Kroger Test');
    await tester.tap(find.text('Kroger Test'));
    await tester.pumpAndSettle();
    expect(api.store?.locationId, '014');
    await waitForText(tester, 'Kroger Test · 1 Main St');
    expect(api.searched.length, greaterThan(before));
  });

  test('HttpKrogerApi: connect through the callback link, search at the store, add to cart', () async {
    final _FakeServer server = _FakeServer();
    final StreamController<Uri> links = StreamController<Uri>.broadcast();
    final List<http.Request> sent = <http.Request>[];
    final MockClient client = MockClient((http.Request r) async {
      sent.add(r);
      if (r.url.path.endsWith('/products')) {
        return http.Response(jsonEncode(<String, Object?>{
          'data': <Object?>[
            <String, Object?>{
              'productId': '1', 'upc': 'u1', 'description': 'Whole Milk',
              'aisleLocations': <Object?>[<String, Object?>{'description': 'Aisle 12', 'number': '12'}],
            },
          ],
        }), 200);
      }
      if (r.url.path.endsWith('/cart/add')) return http.Response('', 204);
      return http.Response('{}', 404);
    });
    String? opened;
    final HttpKrogerApi api = HttpKrogerApi(server: server, client: client, callbacks: links.stream, openLink: (String url) async {
      opened = url;
      final String state = Uri.parse(url).queryParameters['state']!;
      scheduleMicrotask(() => links.add(Uri.parse('coquina://kroger/callback?code=C1&state=$state')));
      return true;
    });
    await api.refresh();
    expect(api.state.value.enabled, isTrue);
    expect(api.connected, isFalse);
    await api.connect();
    expect(Uri.parse(opened!).queryParameters['client_id'], 'cid');
    expect(server.calls.last.$1, 'exchange');
    expect(server.calls.last.$2, <String, Object?>{'code': 'C1', 'redirectUri': KrogerAuth.redirectUri});
    expect(api.connected, isTrue);

    await api.chooseStore(const KrogerLocation('01400943', 'Kroger Main', '1 Main St'));
    final List<KrogerProduct> found = await api.search('milk');
    expect(found.single.aisle, 'Aisle 12');
    expect(sent.last.url.queryParameters['filter.locationId'], '01400943');
    expect(sent.last.headers['Authorization'], 'Bearer APP');
    await api.search('milk');
    expect(sent.where((http.Request r) => r.url.path.endsWith('/products')).length, 1, reason: 'cached');

    await api.addToCart(<(String, int)>[('u1', 1)]);
    expect(sent.last.url.path, '/v1/cart/add');
    expect(sent.last.headers['Authorization'], 'Bearer CUST', reason: 'the token from the exchange, no extra call');
    expect(server.calls.where(((String, Map<String, Object?>) c) => c.$1 == 'customer'), isEmpty);
    await links.close();
  });

  test('HttpKrogerApi: a callback with the wrong state is ignored; a refusal asks to connect again', () async {
    final _FakeServer server = _FakeServer();
    final StreamController<Uri> links = StreamController<Uri>.broadcast();
    final HttpKrogerApi api = HttpKrogerApi(
      server: server,
      callbacks: links.stream,
      signInWait: const Duration(milliseconds: 200),
      openLink: (String url) async {
        scheduleMicrotask(() => links.add(Uri.parse('coquina://kroger/callback?code=EVIL&state=forged')));
        return true;
      },
    );
    await expectLater(api.connect(), throwsA(isA<KrogerProblem>().having((KrogerProblem p) => p.needsSignIn, 'needsSignIn', isTrue)));
    expect(server.calls.map(((String, Map<String, Object?>) c) => c.$1), isNot(contains('exchange')));
    await links.close();
  });

  testScreen('flag off: no Kroger cart button', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.grocery.addItems(_items));
    final StoreBookFile book = StoreBookFile()..book.value = const StoreBook().add('Kroger');
    await pumpScreen(tester, c, const GroceryScreen(krogerEnabled: false),
        overrides: <Override>[storeBookProvider.overrideWithValue(book), krogerApiProvider.overrideWithValue(_api())]);
    await waitForText(tester, 'Kroger · 3');
    await tester.tap(find.byKey(const ValueKey<String>('tab-Kroger')));
    await tester.pumpAndSettle();
    expect(shown('Send to Kroger cart'), isFalse);
  });
}

/// The krogerToken callable, answering like firebase/functions/lib/kroger.js.
class _FakeServer implements KrogerServer {
  final List<(String, Map<String, Object?>)> calls = <(String, Map<String, Object?>)>[];

  @override
  Future<Map<String, Object?>> call(String action, [Map<String, Object?> data = const <String, Object?>{}]) async {
    calls.add((action, data));
    return switch (action) {
      'status' => <String, Object?>{'ok': true, 'enabled': true, 'clientId': 'cid', 'connected': false},
      'app' => <String, Object?>{'ok': true, 'accessToken': 'APP', 'expiresAt': DateTime.now().millisecondsSinceEpoch + 1800000},
      'exchange' || 'customer' => <String, Object?>{
          'ok': true, 'accessToken': 'CUST', 'expiresAt': DateTime.now().millisecondsSinceEpoch + 1800000},
      'setStore' => <String, Object?>{'ok': true},
      _ => <String, Object?>{'ok': false},
    };
  }
}
