// Phase 8 billing (app 1.0.13): the Advanced features screen's state. Replaces the Coquina Plus subscription
// controller (Plus was never on sale; the family allowlist stays, as "unlimited through your family").
//
// The balance comes from getQuota (the server's ledger). The packs are offered only when the server keeps a ledger
// (getQuota says `ledger: true`): against an older server a purchase could not be credited, so nothing is sold.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../services/billing/packs.dart';
import '../../services/cloud_services.dart';

@immutable
class PacksUiState {
  const PacksUiState({
    this.signedIn = false,
    this.quota,
    this.quotaChecked = false,
    this.offers,
    this.offersChecked = false,
    this.busy,
  });

  final bool signedIn;
  final AiQuota? quota;
  final bool quotaChecked;
  final List<PackOffer>? offers;
  final bool offersChecked;

  /// The pack being bought, while its sheet is up.
  final ActionPack? busy;

  bool get family => quota?.family ?? false;

  /// Packs can be bought now: signed in, the server keeps a ledger, the store has the products.
  bool get canBuy => signedIn && (quota?.ledger ?? false) && (offers?.isNotEmpty ?? false);

  /// Why nothing can be bought (null when it can, or while still checking).
  String? get whyNot {
    if (!offersChecked) return null;
    if (offers == null || offers!.isEmpty) return PackWords.notAvailable;
    if (!signedIn) return PackWords.signIn;
    if (quotaChecked && quota == null) return PackWords.offline;
    if (quotaChecked && !quota!.ledger) return PackWords.notAvailable;
    return null;
  }
}

class PacksController {
  PacksController(this._cloud, this._store, {required this._onMessage, this.pollEvery = const Duration(seconds: 2)}) {
    _sub = _cloud.auth.signedInUser.stream.listen((_) => refresh());
    refresh();
  }

  final CloudServices _cloud;
  final PackStore _store;
  final void Function(String message) _onMessage;
  final Duration pollEvery;
  late final StreamSubscription<AuthUser?> _sub;
  final ValueNotifier<PacksUiState> state = ValueNotifier<PacksUiState>(const PacksUiState());
  bool _disposed = false;
  int _run = 0;

  void _set(PacksUiState s) {
    if (!_disposed) state.value = s;
  }

  PacksUiState _copy({AiQuota? quota, bool? quotaChecked, List<PackOffer>? offers, bool? offersChecked,
          Object? busy = _keep}) =>
      PacksUiState(
        signedIn: _cloud.auth.signedInUser.value != null,
        quota: quota ?? state.value.quota,
        quotaChecked: quotaChecked ?? state.value.quotaChecked,
        offers: offers ?? state.value.offers,
        offersChecked: offersChecked ?? state.value.offersChecked,
        busy: identical(busy, _keep) ? state.value.busy : busy as ActionPack?,
      );

  static const Object _keep = Object();

  /// Reads the balance and the store's packs again.
  Future<void> refresh() async {
    final int run = ++_run;
    final bool signedIn = _cloud.auth.signedInUser.value != null;
    _set(PacksUiState(signedIn: signedIn, offers: state.value.offers, offersChecked: state.value.offersChecked));
    final Future<List<PackOffer>?> offers = _safely(_store.offers);
    AiQuota? q;
    if (signedIn) q = await _safely(_cloud.aiGateway.remaining);
    final List<PackOffer>? o = await offers;
    if (run != _run) return;
    _set(PacksUiState(signedIn: signedIn, quota: q, quotaChecked: true, offers: o, offersChecked: true));
  }

  Future<void> buy(ActionPack pack) async {
    if (state.value.busy != null) return;
    final String? uid = _cloud.auth.signedInUser.value?.uid;
    if (uid == null) {
      _onMessage(PackWords.signIn);
      return;
    }
    final int before = state.value.quota?.balance ?? 0;
    _set(_copy(busy: pack));
    PackBuyResult r;
    try {
      await _store.identify(uid);
      r = await _store.buy(pack);
    } on Object {
      r = const PackFailed(PackWords.failed);
    }
    if (_disposed) return;
    switch (r) {
      case PackBought():
        // The webhook credits the ledger a moment after the store tells RevenueCat: read it until it moves.
        AiQuota? q;
        for (int i = 0; i < 10 && !_disposed; i++) {
          q = await _safely(_cloud.aiGateway.remaining);
          if ((q?.balance ?? 0) >= before + pack.actions) break;
          await Future<void>.delayed(pollEvery);
        }
        // Todd's change (1.0.27): any pack turns cloud backup on: ask the gate again now the ledger moved.
        unawaited(_cloud.syncGate?.recheck());
        if (_disposed) return;
        _set(_copy(quota: q, quotaChecked: true, busy: null));
        _onMessage((q?.balance ?? 0) >= before + pack.actions ? PackWords.added(pack.actions) : PackWords.thanks);
      case PackPending():
        _set(_copy(busy: null));
        _onMessage(PackWords.pending);
      case PackCancelled():
        _set(_copy(busy: null));
      case PackFailed(:final String message):
        _set(_copy(busy: null));
        _onMessage(message);
    }
  }

  static Future<T?> _safely<T>(Future<T?> Function() block) async {
    try {
      return await block();
    } on Object {
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_sub.cancel());
    state.dispose();
  }
}
