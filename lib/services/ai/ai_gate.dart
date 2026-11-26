// 1.0.13 store readiness: the one door every advanced feature goes through (Simplify, Clean up, Organize, Snap, Learn
// this layout: they all call CloudServices.aiGateway, which is this gate round FunctionsAiGateway).
//
//  1. No actions left (the server's ledger says 0 and the person is not on the family allowlist): nothing is sent; the
//     app opens Settings > Advanced features, which starts with the made-ahead example (no AI, no cost).
//  2. AI disclosure + consent (App Store 5.1.2(i)): before a person's first real use, a sheet says what is sent and to
//     whom (Claude, from Anthropic). "Not now" = nothing is sent and the feature does not run. The answer is kept per
//     account (services/agreements/agreements.dart).
//  3. Then the request goes to the server, which still decides (balance, caps) and charges nothing for a failure.
//
// Against an older server (no ledger in getQuota), step 1 never blocks and the old monthly allowance applies there.
import 'dart:async';

import '../../domain/cloud_contracts.dart';
import '../agreements/agreements.dart';
import 'functions_ai_gateway.dart';

class AiGate implements AiGateway, AiServerStatus {
  AiGate(this._inner, {required this._agreements, required this._uid});

  final AiGateway _inner;
  final AccountAgreements _agreements;
  final String? Function() _uid;

  /// Shows the advanced features sheet and answers true for Allow. The app sets it once a navigator exists (app.dart);
  /// unset = nobody to ask, so nothing is sent.
  Future<bool> Function()? askConsent;

  /// Opens Settings > Advanced features (the example + packs) when a person with no actions taps a feature. Set by
  /// the app (app.dart).
  void Function()? onOutOfActions;

  AiQuota? _quota;
  String? _quotaUid;
  Future<bool>? _asking;

  @override
  bool get serverMissing {
    final AiGateway g = _inner;
    return g is AiServerStatus && g.serverMissing;
  }

  /// The last quota known for [uid] (null when it was never read or the account changed).
  AiQuota? knownQuota(String uid) => _quotaUid == uid ? _quota : null;

  @override
  Future<AiQuota?> remaining() async {
    final String? uid = _uid();
    final AiQuota? q = await _inner.remaining();
    if (q != null && uid != null) {
      _quota = q;
      _quotaUid = uid;
    }
    return q;
  }

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    final String? uid = _uid();
    // Signed out: the inner gateway answers "sign in" without the network.
    if (uid == null) return _inner.ask(kind, payload);

    AiQuota? q = knownQuota(uid);
    if (q == null) {
      try {
        q = await remaining();
      } on Object {
        q = null;
      }
    }
    if (q != null && q.ledger && !q.family && (q.balance ?? 0) <= 0) {
      onOutOfActions?.call();
      return const AiResultLimitReached(FunctionsAiGateway.outOfActionsMessage, null, outOfActions: true);
    }

    if (!await _consented(uid)) return const AiResultError(FunctionsAiGateway.notAllowedMessage);

    final AiResult r = await _inner.ask(kind, payload);
    final AiQuota? now = knownQuota(uid);
    if (now != null && now.ledger && !now.family) {
      if (r is AiResultLimitReached && r.outOfActions) _quota = now.copyWith(balance: 0);
      if (r is AiResultOk && r.remaining != null) _quota = now.copyWith(balance: r.remaining);
    }
    return r;
  }

  Future<bool> _consented(String uid) async {
    if (await _agreements.has(uid, Agreement.aiConsent)) return true;
    // One sheet at a time (a Tidy run and a tap can both be waiting on it).
    final Future<bool> asking = _asking ??= () async {
      try {
        final Future<bool> Function()? ask = askConsent;
        if (ask == null) return false;
        final bool yes = await ask();
        if (yes) await _agreements.record(uid, Agreement.aiConsent);
        return yes;
      } on Object {
        return false;
      } finally {
        _asking = null;
      }
    }();
    return asking;
  }

  /// Account changed or local data wiped: forget the remembered quota.
  void forget() {
    _quota = null;
    _quotaUid = null;
  }
}
