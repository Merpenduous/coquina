// Todd's feedback (1.0.9): "send the whole list to Kroger cart with best guess, let you remove what you don't want and
// the search individually". Scaffolding for the Kroger public API (https://developer.kroger.com): product search,
// store locations, and adding to the signed-in customer's cart. HIDDEN behind kKrogerEnabled (off) until Bluegrass
// has Kroger developer credentials; see HANDOVER.md "Kroger: what Todd must do".
//
// How it is meant to work once credentials exist:
//  * Product search and locations need only a client-credentials token (scope product.compact). The client secret must
//    never ship in the app, so the token comes from a Cloud Function (krogerToken, not written yet) that holds it.
//  * The cart needs the customer's own permission: OAuth 2 authorization code with scope cart.basic:write. The app opens
//    [KrogerAuth.authorizeUrl] in the browser; Kroger redirects to [KrogerAuth.redirectUri] with a code; the same
//    function swaps the code for tokens (again: the secret stays on the server).
//  * Kroger's cart API can only ADD (PUT /v1/cart/add); it cannot list or remove. So "remove what you don't want"
//    happens in the app, on the review screen, before anything is sent.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/grocery/kroger_match.dart';

/// Thrown when Kroger can't be reached or says no; [needsSignIn] = the customer must connect Kroger (again).
class KrogerProblem implements Exception {
  const KrogerProblem(this.message, {this.needsSignIn = false});

  final String message;
  final bool needsSignIn;

  @override
  String toString() => 'KrogerProblem($message)';
}

/// A Kroger store, for prices and stock.
class KrogerLocation {
  const KrogerLocation(this.locationId, this.name, this.address);

  final String locationId;
  final String name;
  final String address;
}

abstract class KrogerApi {
  /// The customer has connected their Kroger account (a cart token is held).
  bool get connected;

  Future<List<KrogerProduct>> search(String term, {String? locationId, int limit = 10});

  Future<List<KrogerLocation>> locationsNear(String zip);

  /// Adds [items] (upc, quantity) to the customer's Kroger cart. Throws [KrogerProblem].
  Future<void> addToCart(List<(String upc, int quantity)> items);
}

/// The OAuth half the app can do without any secret.
abstract final class KrogerAuth {
  static const String base = 'https://api.kroger.com/v1';
  static const String redirectUri = 'https://coquina.bluegrass.digital/kroger/callback';
  static const String cartScope = 'cart.basic:write product.compact profile.compact';

  /// The page the customer signs in on. [clientId] is public; [state] guards against forged callbacks.
  static Uri authorizeUrl({required String clientId, required String state}) => Uri.parse('$base/connect/oauth2/authorize')
      .replace(queryParameters: <String, String>{
    'scope': cartScope,
    'response_type': 'code',
    'client_id': clientId,
    'redirect_uri': redirectUri,
    'state': state,
  });

  /// The code from a callback URL, or null when it isn't ours or [state] doesn't match.
  static String? codeFrom(Uri callback, String state) {
    if (!callback.toString().startsWith(redirectUri)) return null;
    if (callback.queryParameters['state'] != state) return null;
    final String? code = callback.queryParameters['code'];
    return code == null || code.isEmpty ? null : code;
  }
}

/// The real thing, given tokens from the server (null until Kroger credentials exist).
class HttpKrogerApi implements KrogerApi {
  HttpKrogerApi({required this.appToken, this.customerToken, http.Client? client}) : _http = client ?? http.Client();

  /// Client-credentials token (products, locations), fetched from the server.
  final Future<String> Function() appToken;

  /// The customer's cart token, or null when they haven't connected Kroger.
  final Future<String?> Function()? customerToken;
  final http.Client _http;
  bool _connected = false;

  @override
  bool get connected => _connected;

  Future<Map<String, Object?>> _get(String path, Map<String, String> query) async {
    final String token = await appToken();
    final http.Response r = await _http.get(
      Uri.parse('${KrogerAuth.base}$path').replace(queryParameters: query),
      headers: <String, String>{'Authorization': 'Bearer $token', 'Accept': 'application/json'},
    );
    if (r.statusCode != 200) throw KrogerProblem("Kroger didn't answer (${r.statusCode}).");
    final Object? j = jsonDecode(r.body);
    return j is Map<String, Object?> ? j : const <String, Object?>{};
  }

  @override
  Future<List<KrogerProduct>> search(String term, {String? locationId, int limit = 10}) async {
    if (term.trim().isEmpty) return const <KrogerProduct>[];
    final Map<String, Object?> j = await _get('/products', <String, String>{
      'filter.term': term.trim(),
      'filter.limit': '$limit',
      'filter.locationId': ?locationId,
    });
    final Object? data = j['data'];
    return <KrogerProduct>[
      if (data is List)
        for (final Object? d in data)
          if (d is Map<String, Object?> && KrogerProduct.fromJson(d) != null) KrogerProduct.fromJson(d)!,
    ];
  }

  @override
  Future<List<KrogerLocation>> locationsNear(String zip) async {
    final Map<String, Object?> j =
        await _get('/locations', <String, String>{'filter.zipCode.near': zip.trim(), 'filter.limit': '10'});
    final Object? data = j['data'];
    return <KrogerLocation>[
      if (data is List)
        for (final Object? d in data)
          if (d is Map && d['locationId'] is String)
            KrogerLocation(
              d['locationId']! as String,
              (d['name'] as String?) ?? 'Kroger',
              d['address'] is Map ? '${(d['address'] as Map)['addressLine1'] ?? ''}' : '',
            ),
    ];
  }

  @override
  Future<void> addToCart(List<(String upc, int quantity)> items) async {
    if (items.isEmpty) return;
    final String? token = await customerToken?.call();
    if (token == null) throw const KrogerProblem('Connect your Kroger account first.', needsSignIn: true);
    final http.Response r = await _http.put(
      Uri.parse('${KrogerAuth.base}/cart/add'),
      headers: <String, String>{'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      body: jsonEncode(<String, Object?>{
        'items': <Object?>[
          for (final (String upc, int q) in items) <String, Object?>{'upc': upc, 'quantity': q, 'modality': 'PICKUP'},
        ],
      }),
    );
    if (r.statusCode == 401) throw const KrogerProblem('Kroger asked you to sign in again.', needsSignIn: true);
    if (r.statusCode != 204 && r.statusCode != 200) throw KrogerProblem("Kroger didn't take the cart (${r.statusCode}).");
    _connected = true;
  }
}

/// For tests (and a demo): answers from a fixed catalog; remembers what was sent.
class FakeKrogerApi implements KrogerApi {
  FakeKrogerApi(this.catalog, {this.connected = true});

  final Map<String, List<KrogerProduct>> catalog;
  @override
  bool connected;
  final List<(String, int)> cart = <(String, int)>[];
  final List<String> searched = <String>[];

  @override
  Future<List<KrogerProduct>> search(String term, {String? locationId, int limit = 10}) async {
    searched.add(term);
    final String t = term.toLowerCase();
    return <KrogerProduct>[
      for (final MapEntry<String, List<KrogerProduct>> e in catalog.entries)
        if (t.contains(e.key) || e.key.contains(t)) ...e.value,
    ].take(limit).toList();
  }

  @override
  Future<List<KrogerLocation>> locationsNear(String zip) async =>
      const <KrogerLocation>[KrogerLocation('014', 'Kroger Test', '1 Main St')];

  @override
  Future<void> addToCart(List<(String upc, int quantity)> items) async {
    if (!connected) throw const KrogerProblem('Connect your Kroger account first.', needsSignIn: true);
    cart.addAll(items);
  }
}
