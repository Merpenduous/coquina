// Port of ui/plus/PlusViewModel.kt. Billing stays on the fake gateway until Phase 8 (Plus comes from getQuota's family
// answer, as on a Kotlin build with no product in Play Console).
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../services/cloud_services.dart';

/// AI helps a month on each plan. The server (getQuota) is the real counter; these are the advertised numbers.
const int freeAiHelps = 30;
const int plusAiHelps = 300;
const String cantReachPlay = "Couldn't reach Google Play. Check your connection and try again.";

enum PlusStatus {
  free('Free'),
  family('Plus via family'),
  play('Plus via Google Play');

  const PlusStatus(this.label);

  final String label;
}

@immutable
class PlusUiState {
  const PlusUiState({
    this.status = PlusStatus.free,
    this.offer,
    this.offerChecked = false,
    this.notOnSale = false,
    this.unreachable,
    this.checking = false,
    this.alsoPayingOnPlay = false,
    this.busy = false,
  });

  final PlusStatus status;

  /// Null until Play answers, or when Plus isn't on sale yet / Play couldn't be reached.
  final PlusOffer? offer;

  /// Play has been asked at least once.
  final bool offerChecked;

  /// Play answered and the product isn't set up yet.
  final bool notOnSale;

  /// Play couldn't be asked (offline / error): the message to show next to a retry.
  final String? unreachable;

  /// A "Check again" is running.
  final bool checking;

  /// On family Plus while also paying through Play (they could cancel the subscription).
  final bool alsoPayingOnPlay;
  final bool busy;
}

class PlusController {
  PlusController(this._cloud, {required this._onMessage}) {
    _subs
      ..add(_cloud.entitlements.plus.stream.listen((_) => _emit()))
      ..add(_cloud.billing.activeSubscription.stream.listen((_) => _emit()));
    _emit();
    refresh();
  }

  final CloudServices _cloud;
  final void Function(String message) _onMessage;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  final ValueNotifier<PlusUiState> state = ValueNotifier<PlusUiState>(const PlusUiState());

  /// Null = not asked yet.
  OfferCheck? _check;
  bool _checking = false;
  bool _busy = false;
  bool _disposed = false;

  void _emit() {
    if (_disposed) return;
    final PlusStatus status = switch (_cloud.entitlements.plus.value.source) {
      EntitlementSource.none => PlusStatus.free,
      EntitlementSource.family => PlusStatus.family,
      EntitlementSource.play => PlusStatus.play,
    };
    final OfferCheck? c = _check;
    state.value = PlusUiState(
      status: status,
      offer: c is OfferCheckOnSale ? c.offer : null,
      offerChecked: c != null,
      notOnSale: c is OfferCheckNotOnSale,
      unreachable: c is OfferCheckUnreachable ? c.message : null,
      checking: _checking,
      alsoPayingOnPlay: status == PlusStatus.family && _cloud.billing.activeSubscription.value != null,
      busy: _busy,
    );
  }

  /// "Check again" / "Try again": one check at a time; a second tap while one runs is ignored.
  void refresh() {
    if (_checking) return;
    _checking = true;
    _emit();
    unawaited(() async {
      try {
        _check = await _safely(_cloud.billing.checkOffer) ?? const OfferCheckUnreachable(cantReachPlay);
        await _safely(_cloud.entitlements.refresh);
      } finally {
        _checking = false;
        _emit();
      }
    }());
  }

  void buy(UiHost? host) {
    if (_busy) return;
    if (host == null) {
      _onMessage("Couldn't open Google Play from here.");
      return;
    }
    _busy = true;
    _emit();
    unawaited(() async {
      PurchaseResult result;
      try {
        result = await _cloud.billing.launchPurchase(host);
      } on Object {
        result = const PurchaseResultError('Google Play couldn\'t finish the purchase. Nothing was charged.');
      }
      _busy = false;
      _emit();
      if (_disposed) return;
      switch (result) {
        case PurchaseResultPurchased():
          await _safely(_cloud.entitlements.refresh);
          _onMessage('Welcome to Coquina Plus!');
        case PurchaseResultAlreadyOwned():
          await _safely(_cloud.entitlements.refresh);
          _onMessage('You already have Plus on this Google account.');
        case PurchaseResultCancelled():
          break;
        case PurchaseResultUnavailable(:final String message):
          _onMessage(message);
        case PurchaseResultError(:final String message):
          _onMessage(message);
      }
    }());
  }

  static Future<T?> _safely<T>(Future<T> Function() block) async {
    try {
      return await block();
    } on Object {
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
  }
}
