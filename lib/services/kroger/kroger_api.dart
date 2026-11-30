// Todd's feedback (1.0.9): "send the whole list to Kroger cart with best guess, let you remove what you don't want and
// the search individually". The Kroger public API (https://developer.kroger.com): product search, store locations,
// and adding to the signed-in customer's cart.
//
// App 1.0.45: switched on (kKrogerEnabled) and wired to the krogerToken Cloud Function. Who actually sees it is the
// SERVER's call (firebase/functions/lib/kroger.js KROGER: Todd only until he says "turn it on for everyone"), read
// through [KrogerApi.state], so widening it needs no app release.
//  * Product search and locations use a client-credentials token (scope product.compact) that the function fetches;
//    the client secret never ships in the app.
//  * The cart needs the customer's own permission: OAuth 2 authorization code with scope cart.basic:write. The app
//    opens [KrogerAuth.authorizeUrl] in the browser; Kroger sends the person to [KrogerAuth.redirectUri]
//    (coquina.classical.coffee/kroger/callback), which hands the code straight back as coquina://kroger/callback;
//    [KrogerCallbacks] receives that link and the function swaps the code for tokens. The refresh token stays on the
//    server; the app only ever holds short-lived access tokens, in memory.
//  * Kroger's cart API can only ADD (PUT /v1/cart/add); it cannot list or remove. So "remove what you don't want"
//    happens in the app, on the review screen, before anything is sent.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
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

/// A Kroger store, for prices, aisles and stock.
@immutable
class KrogerLocation {
  const KrogerLocation(this.locationId, this.name, this.address);

  final String locationId;
  final String name;
  final String address;

  static KrogerLocation? fromMap(Object? m) {
    if (m is! Map || m['locationId'] is! String) return null;
    return KrogerLocation(m['locationId']! as String, (m['name'] as String?) ?? 'Kroger', (m['address'] as String?) ?? '');
  }

  @override
  bool operator ==(Object other) => other is KrogerLocation && other.locationId == locationId;

  @override
  int get hashCode => locationId.hashCode;
}

/// What the server says about Kroger for the signed-in person.
@immutable
class KrogerStatus {
  const KrogerStatus({this.enabled = false, this.connected = false, this.clientId, this.store});

  static const KrogerStatus off = KrogerStatus();

  /// Kroger is switched on for this account (the remote flag).
  final bool enabled;

  /// The account has connected its Kroger login (the server holds a refresh token).
  final bool connected;

  /// The public Kroger client id (never the secret).
  final String? clientId;
  final KrogerLocation? store;

  KrogerStatus copyWith({bool? connected, KrogerLocation? store}) =>
      KrogerStatus(enabled: enabled, connected: connected ?? this.connected, clientId: clientId, store: store ?? this.store);

  static KrogerStatus fromMap(Map<String, Object?> m) => KrogerStatus(
        enabled: m['enabled'] == true,
        connected: m['connected'] == true,
        clientId: m['clientId'] is String ? m['clientId']! as String : null,
        store: KrogerLocation.fromMap(m['store']),
      );
}

abstract class KrogerApi {
  /// The latest status (starts [KrogerStatus.off]); screens rebuild on it.
  ValueListenable<KrogerStatus> get state;

  /// The customer has connected their Kroger account.
  bool get connected => state.value.connected;

  /// The store prices and aisles come from, or null until one is picked.
  KrogerLocation? get store => state.value.store;

  /// Asks the server again (on sign-in, and when a Kroger screen opens). Never throws: failures leave it as it was.
  Future<KrogerStatus> refresh();

  /// Opens Kroger's sign-in in the browser and waits for the person to come back. Throws [KrogerProblem].
  Future<void> connect();

  /// Remembers [store] for this account (on every device).
  Future<void> chooseStore(KrogerLocation store);

  /// Products for [term], at [locationId] (default: [store]) so prices and aisles show.
  Future<List<KrogerProduct>> search(String term, {String? locationId, int limit = 10});

  Future<List<KrogerLocation>> locationsNear(String zip);

  /// Adds [items] (upc, quantity) to the customer's Kroger cart. Throws [KrogerProblem].
  Future<void> addToCart(List<(String upc, int quantity)> items);
}

/// The OAuth half the app can do without any secret.
abstract final class KrogerAuth {
  static const String base = 'https://api.kroger.com/v1';

  /// Registered on developer.kroger.com, character for character (the page bounces into [appCallback]).
  static const String redirectUri = 'https://coquina.classical.coffee/kroger/callback';

  /// What the callback page opens: the app's own link (Android intent filter host "kroger"; iOS URL scheme).
  static const String appCallback = 'coquina://kroger/callback';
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

  /// True for a link that is (or could be) Kroger's answer.
  static bool isCallback(Uri u) {
    final String s = u.toString();
    return s.startsWith(appCallback) || s.startsWith(redirectUri);
  }

  /// The code from a callback URL, or null when it isn't ours or [state] doesn't match.
  static String? codeFrom(Uri callback, String state) {
    if (!isCallback(callback)) return null;
    if (callback.queryParameters['state'] != state) return null;
    final String? code = callback.queryParameters['code'];
    return code == null || code.isEmpty ? null : code;
  }

  /// A fresh unguessable state.
  static String newState([Random? random]) {
    final Random r = random ?? Random.secure();
    const String abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    return String.fromCharCodes(Iterable<int>.generate(32, (_) => abc.codeUnitAt(r.nextInt(abc.length))));
  }
}

/// Kroger's answers arriving as links (coquina://kroger/callback?...). main.dart's link intake calls [offer] first.
abstract final class KrogerCallbacks {
  static final StreamController<Uri> _links = StreamController<Uri>.broadcast();

  static Stream<Uri> get stream => _links.stream;

  /// True when [link] was a Kroger callback (and so is taken here, not by groups or families).
  static bool offer(String? link) {
    if (link == null) return false;
    final Uri? u = Uri.tryParse(link);
    if (u == null || !KrogerAuth.isCallback(u)) return false;
    _links.add(u);
    return true;
  }
}

/// The krogerToken callable (firebase/functions/lib/kroger.js).
abstract class KrogerServer {
  Future<Map<String, Object?>> call(String action, [Map<String, Object?> data = const <String, Object?>{}]);
}

/// A token and when it stops working.
typedef _Token = ({String token, int expiresAt});

/// The real thing: tokens from the server, products and cart straight from Kroger.
class HttpKrogerApi extends KrogerApi {
  HttpKrogerApi({
    required this.server,
    required this.openLink,
    Stream<Uri>? callbacks,
    http.Client? client,
    this.signInWait = const Duration(minutes: 10),
    int Function()? nowMs,
  })  : _callbacks = callbacks ?? KrogerCallbacks.stream,
        _http = client ?? http.Client(),
        _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final KrogerServer server;

  /// Opens a web page (PlatformActions.openLink). False = nothing could open it.
  final Future<bool> Function(String url) openLink;
  final Stream<Uri> _callbacks;
  final http.Client _http;
  final Duration signInWait;
  final int Function() _now;

  final ValueNotifier<KrogerStatus> _state = ValueNotifier<KrogerStatus>(KrogerStatus.off);
  _Token? _app;
  _Token? _customer;

  /// Same search twice in one session (the review screen, then the picker) costs one call: Kroger limits a day's
  /// product lookups for the whole app.
  final Map<String, List<KrogerProduct>> _searchCache = <String, List<KrogerProduct>>{};

  @override
  ValueListenable<KrogerStatus> get state => _state;

  /// Forget everything held for the last account (sign-out or a different sign-in).
  void reset() {
    _app = null;
    _customer = null;
    _searchCache.clear();
    _state.value = KrogerStatus.off;
  }

  @override
  Future<KrogerStatus> refresh() async {
    try {
      _state.value = KrogerStatus.fromMap(await server.call('status'));
    } on Object catch (e) {
      debugPrint('kroger status failed: $e');
    }
    return _state.value;
  }

  bool _fresh(_Token? t) => t != null && t.expiresAt - _now() > 60000;

  Future<String> _token(String action) async {
    final Map<String, Object?> r = await server.call(action);
    final Object? t = r['accessToken'];
    if (r['ok'] != true || t is! String) {
      final bool again = r['needsSignIn'] == true;
      if (again && action == 'customer') _state.value = _state.value.copyWith(connected: false);
      throw KrogerProblem((r['message'] as String?) ?? "Couldn't reach Kroger. Try again in a minute.", needsSignIn: again);
    }
    final _Token tok = (token: t, expiresAt: (r['expiresAt'] as num?)?.toInt() ?? _now() + 1500000);
    if (action == 'app') {
      _app = tok;
    } else {
      _customer = tok;
    }
    return t;
  }

  Future<String> _appToken() async => _fresh(_app) ? _app!.token : _token('app');

  @override
  Future<void> connect() async {
    final KrogerStatus s = await refresh();
    final String? clientId = s.clientId;
    if (!s.enabled || clientId == null) throw const KrogerProblem("Kroger isn't available yet.");
    final String st = KrogerAuth.newState();
    // Listen before opening the browser, so a fast answer is not missed.
    final Future<Uri> answer = _callbacks.firstWhere((Uri u) => u.queryParameters['state'] == st).timeout(signInWait);
    if (!await openLink(KrogerAuth.authorizeUrl(clientId: clientId, state: st).toString())) {
      unawaited(answer.then((_) {}, onError: (Object _) {}));
      throw const KrogerProblem('No browser on this phone could open Kroger.');
    }
    final Uri back;
    try {
      back = await answer;
    } on TimeoutException {
      throw const KrogerProblem("Kroger didn't answer. Tap Connect Kroger to try again.", needsSignIn: true);
    }
    final String? code = KrogerAuth.codeFrom(back, st);
    if (code == null) throw const KrogerProblem("Kroger didn't connect. Tap Connect Kroger to try again.", needsSignIn: true);
    final Map<String, Object?> r =
        await server.call('exchange', <String, Object?>{'code': code, 'redirectUri': KrogerAuth.redirectUri});
    final Object? t = r['accessToken'];
    if (r['ok'] != true || t is! String) {
      throw KrogerProblem((r['message'] as String?) ?? "Kroger didn't connect. Try again.", needsSignIn: true);
    }
    _customer = (token: t, expiresAt: (r['expiresAt'] as num?)?.toInt() ?? _now() + 1500000);
    _state.value = _state.value.copyWith(connected: true);
  }

  @override
  Future<void> chooseStore(KrogerLocation store) async {
    final Map<String, Object?> r = await server.call(
        'setStore', <String, Object?>{'locationId': store.locationId, 'name': store.name, 'address': store.address});
    if (r['ok'] != true) throw const KrogerProblem("Couldn't save the store. Try again.");
    _searchCache.clear();
    _state.value = _state.value.copyWith(store: store);
  }

  Future<Map<String, Object?>> _get(String path, Map<String, String> query) async {
    Future<http.Response> go(String token) => _http.get(
          Uri.parse('${KrogerAuth.base}$path').replace(queryParameters: query),
          headers: <String, String>{'Authorization': 'Bearer $token', 'Accept': 'application/json'},
        );
    http.Response r = await go(await _appToken());
    if (r.statusCode == 401) {
      _app = null;
      r = await go(await _appToken());
    }
    if (r.statusCode != 200) throw KrogerProblem("Kroger didn't answer (${r.statusCode}).");
    final Object? j = jsonDecode(r.body);
    return j is Map<String, Object?> ? j : const <String, Object?>{};
  }

  @override
  Future<List<KrogerProduct>> search(String term, {String? locationId, int limit = 10}) async {
    final String t = term.trim();
    if (t.isEmpty) return const <KrogerProduct>[];
    final String? at = locationId ?? store?.locationId;
    final String key = '${t.toLowerCase()}|$at|$limit';
    final List<KrogerProduct>? hit = _searchCache[key];
    if (hit != null) return hit;
    final Map<String, Object?> j = await _get('/products', <String, String>{
      'filter.term': t,
      'filter.limit': '$limit',
      'filter.locationId': ?at,
    });
    final Object? data = j['data'];
    final List<KrogerProduct> out = <KrogerProduct>[
      if (data is List)
        for (final Object? d in data)
          if (d is Map<String, Object?> && KrogerProduct.fromJson(d) != null) KrogerProduct.fromJson(d)!,
    ];
    return _searchCache[key] = out;
  }

  @override
  Future<List<KrogerLocation>> locationsNear(String zip) async {
    final Map<String, Object?> j = await _get('/locations',
        <String, String>{'filter.zipCode.near': zip.trim(), 'filter.limit': '10', 'filter.chain': 'KROGER'});
    final Object? data = j['data'];
    return <KrogerLocation>[
      if (data is List)
        for (final Object? d in data)
          if (d is Map && d['locationId'] is String)
            KrogerLocation(
              d['locationId']! as String,
              (d['name'] as String?) ?? 'Kroger',
              d['address'] is Map
                  ? <Object?>[(d['address'] as Map)['addressLine1'], (d['address'] as Map)['city']]
                      .whereType<String>()
                      .where((String s) => s.trim().isNotEmpty)
                      .join(', ')
                  : '',
            ),
    ];
  }

  @override
  Future<void> addToCart(List<(String upc, int quantity)> items) async {
    if (items.isEmpty) return;
    if (!connected && !_fresh(_customer)) throw const KrogerProblem('Connect your Kroger account first.', needsSignIn: true);
    Future<http.Response> go(String token) => _http.put(
          Uri.parse('${KrogerAuth.base}/cart/add'),
          headers: <String, String>{'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
          body: jsonEncode(<String, Object?>{
            'items': <Object?>[
              for (final (String upc, int q) in items) <String, Object?>{'upc': upc, 'quantity': q, 'modality': 'PICKUP'},
            ],
          }),
        );
    http.Response r = await go(_fresh(_customer) ? _customer!.token : await _token('customer'));
    if (r.statusCode == 401) {
      _customer = null;
      r = await go(await _token('customer'));
    }
    if (r.statusCode == 401) {
      _state.value = _state.value.copyWith(connected: false);
      throw const KrogerProblem('Kroger asked you to sign in again.', needsSignIn: true);
    }
    if (r.statusCode != 204 && r.statusCode != 200) throw KrogerProblem("Kroger didn't take the cart (${r.statusCode}).");
  }
}

/// For tests (and a demo): answers from a fixed catalog; remembers what was sent.
class FakeKrogerApi extends KrogerApi {
  FakeKrogerApi(this.catalog, {bool connected = true, bool enabled = true, KrogerLocation? store})
      : _state = ValueNotifier<KrogerStatus>(
            KrogerStatus(enabled: enabled, connected: connected, clientId: 'demo', store: store));

  final Map<String, List<KrogerProduct>> catalog;
  final ValueNotifier<KrogerStatus> _state;
  final List<(String, int)> cart = <(String, int)>[];
  final List<String> searched = <String>[];
  int connects = 0;

  /// What [connect] does: true = the person approved.
  bool approves = true;

  @override
  ValueListenable<KrogerStatus> get state => _state;

  @override
  Future<KrogerStatus> refresh() async => _state.value;

  @override
  Future<void> connect() async {
    connects += 1;
    if (!approves) throw const KrogerProblem("Kroger didn't connect. Tap Connect Kroger to try again.", needsSignIn: true);
    _state.value = _state.value.copyWith(connected: true);
  }

  @override
  Future<void> chooseStore(KrogerLocation store) async => _state.value = _state.value.copyWith(store: store);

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
