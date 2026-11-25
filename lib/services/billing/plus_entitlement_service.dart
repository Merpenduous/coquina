// Port of core/billing/PlusEntitlementService.kt (EntitlementRules + the service). The cache half (CachedEntitlement,
// EntitlementCache, InMemoryEntitlementCache, DataStoreEntitlementCache over the SAME entitlement.preferences_pb) was
// ported in Phase 3: lib/data/settings/entitlement_cache.dart.
//
// Coquina Plus = an active Play subscription on this device OR the family allowlist (free Plus for family). Family wins
// over Play when both are true.
//
// Dart difference: Kotlin's `collectLatest { recompute() }` cancels a recompute still waiting on getQuota when sign-in
// or the subscription changes again. A Dart future cannot be cancelled, so each recompute carries a generation number
// and one that was overtaken writes nothing (the same outcome).
import 'dart:async';

import '../../data/settings/entitlement_cache.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';

/// Pure rules, unit-tested without Android or Firebase.
abstract final class EntitlementRules {
  /// [playActive] the device's Play account has an active `coquina_plus` subscription; [signedIn] someone is signed in;
  /// [server] getQuota's answer, or null when it couldn't be asked; [cachedFamily] the last family answer for this
  /// account, used when [server] is null.
  static Entitlement combine(bool playActive, bool signedIn, AiQuota? server, bool cachedFamily) {
    final bool family = familyFrom(signedIn, server, cachedFamily, playActive);
    if (family) return const Entitlement(source: EntitlementSource.family);
    if (playActive) return const Entitlement(source: EntitlementSource.play);
    // The server verified a Play purchase this device can't see (other device / Play not connected yet).
    if (server?.plus == true && server?.plusSource == EntitlementSource.play && signedIn) {
      return const Entitlement(source: EntitlementSource.play);
    }
    return Entitlement.none;
  }

  /// Is this account on the family allowlist, as best we know?
  static bool familyFrom(bool signedIn, AiQuota? server, bool cachedFamily, bool playActive) {
    if (!signedIn) return false;
    if (server == null) return cachedFamily;
    if (!server.plus) return false;
    if (server.plusSource == EntitlementSource.family) return true;
    if (server.plusSource == EntitlementSource.play) return false;
    // Server says Plus but not why: with no Play subscription here it can only be the allowlist.
    return !playActive;
  }
}

/// EntitlementService over Play Billing + the getQuota callable (via AiGateway.remaining). Construction is cheap and
/// does no I/O; [attach] hands it the auth and AI seams, [start] begins watching sign-in and the Play subscription.
class PlusEntitlementService implements EntitlementService {
  PlusEntitlementService({required this._billing, required this._cache, this._auth, this._ai});

  final BillingGateway _billing;
  final EntitlementCache _cache;
  AuthService? _auth;
  AiGateway? _ai;

  final MutableStateFlow<Entitlement> _state = MutableStateFlow<Entitlement>(Entitlement.none);

  @override
  late final StateFlow<Entitlement> plus = _state.asStateFlow();

  final Mutex _lock = Mutex();
  bool _cacheLoaded = false;
  bool _started = false;
  int _generation = 0;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];

  /// Auth starts as "signed out" until it has read its saved session. Until it has reported a real user once, a
  /// signed-out answer may be that placeholder, so it must not overwrite the cached plan of the account that is about
  /// to come back (an offline cold start would lose family Plus).
  bool _sawSignedIn = false;

  void attach(AuthService auth, AiGateway ai) {
    _auth = auth;
    _ai = ai;
  }

  /// Show the cached plan at once, then re-check whenever sign-in or the Play subscription changes. Idempotent.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(() async {
      await _loadCacheOnce();
      (bool, String?)? last;
      void changed() {
        final (bool, String?) key = (_billing.activeSubscription.value != null, _auth?.signedInUser.value?.uid);
        if (key == last) return;
        last = key;
        unawaited(_recompute());
      }

      _subs.add(_billing.activeSubscription.stream.listen((_) => changed()));
      final StateFlow<AuthUser?>? authFlow = _auth?.signedInUser;
      if (authFlow != null) _subs.add(authFlow.stream.listen((_) => changed()));
      changed();
    }());
    unawaited(() async {
      try {
        await _billing.refresh();
      } on Object {
        // Kotlin runCatching.
      }
    }());
  }

  /// Stops watching (tests).
  Future<void> stop() async {
    for (final StreamSubscription<Object?> s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }

  /// Re-reads Play purchases and asks the server, then recomputes. Never throws.
  @override
  Future<void> refresh() async {
    await _loadCacheOnce();
    try {
      await _billing.refresh();
    } on Object {
      // Play unavailable: the subscription flow keeps whatever it last knew.
    }
    await _recompute();
  }

  Future<void> _loadCacheOnce() => _lock.withLock(() async {
        if (_cacheLoaded) return;
        _cacheLoaded = true;
        CachedEntitlement? cached;
        try {
          cached = await _cache.read();
        } on Object {
          cached = null;
        }
        if (cached == null) return;
        if (_state.value == Entitlement.none) _state.value = Entitlement(source: cached.source);
      });

  /// Local data wipe: forget the cached plan and show the free plan.
  Future<void> clearCache() => _lock.withLock(() async {
        try {
          await _cache.clear();
        } on Object {
          // Kotlin runCatching.
        }
        _sawSignedIn = false;
        _state.value = Entitlement.none;
      });

  Future<void> _recompute() async {
    final int generation = ++_generation;
    final AuthUser? user = _auth?.signedInUser.value;
    if (user != null) _sawSignedIn = true;
    AiQuota? server;
    if (user != null) {
      try {
        server = await _ai?.remaining();
      } on Object {
        server = null;
      }
    }
    if (generation != _generation) return; // overtaken (Kotlin collectLatest cancelled it)
    await _lock.withLock(() async {
      CachedEntitlement? cached;
      try {
        cached = await _cache.read();
      } on Object {
        cached = null;
      }
      final bool cachedFamily = cached != null && cached.family && cached.uid != null && cached.uid == user?.uid;
      final bool playActive = _billing.activeSubscription.value != null;
      final Entitlement result = EntitlementRules.combine(playActive, user != null, server, cachedFamily);
      final bool family = EntitlementRules.familyFrom(user != null, server, cachedFamily, playActive);
      _state.value = result;
      final CachedEntitlement? write = _cacheUpdate(cached, user?.uid, result.source, family, serverKnown: server != null);
      if (write != null) {
        try {
          await _cache.write(write);
        } on Object {
          // Kotlin runCatching.
        }
      }
    });
  }

  /// What to store, or null to leave the cache alone (see the Kotlin KDoc: placeholder sign-out writes nothing; a real
  /// sign-out keeps the last account's family answer; an unknown server never writes a new family = false).
  CachedEntitlement? _cacheUpdate(CachedEntitlement? cached, String? uid, EntitlementSource source, bool family,
      {required bool serverKnown}) {
    if (uid == null && !_sawSignedIn) return null;
    if (uid == null) return CachedEntitlement(cached?.uid, source, cached?.family ?? false);
    if (serverKnown) return CachedEntitlement(uid, source, family);
    if (cached?.uid == uid) return CachedEntitlement(cached!.uid, source, cached.family);
    return null;
  }
}
