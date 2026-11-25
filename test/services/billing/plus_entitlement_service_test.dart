// Port of core/src/test/.../billing/PlusEntitlementServiceTest.kt and PlayBillingOfferCheckTest.kt. Kotlin's
// UnconfinedTestDispatcher ran start()'s collectors eagerly; here each step is followed by pumpEventQueue().
import 'package:coquina/data/settings/entitlement_cache.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/services/billing/play_billing_gateway.dart';
import 'package:coquina/services/billing/plus_entitlement_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// getQuota stand-in: [answer] null = offline (the call can't be made), [fail] = it throws.
class _QuotaGateway implements AiGateway {
  _QuotaGateway({this.answer, this.fail = false});

  AiQuota? answer;
  bool fail;
  int calls = 0;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async => const AiResultError('not used');

  @override
  Future<AiQuota?> remaining() async {
    calls++;
    if (fail) throw StateError('offline');
    return answer;
  }
}

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);

  AiQuota quota(bool plus, [EntitlementSource? source]) => AiQuota(3, plus ? 300 : 30, null, plus, plusSource: source);

  Future<void> buyPlay(FakeBillingGateway billing) async {
    billing.available = true;
    expect(await billing.launchPurchase(FakeUiHost.instance), isA<PurchaseResultPurchased>());
  }

  PlusEntitlementService service({
    FakeBillingGateway? billing,
    FakeAuthService? auth,
    _QuotaGateway? ai,
    InMemoryEntitlementCache? cache,
  }) =>
      PlusEntitlementService(billing: billing ?? FakeBillingGateway(), cache: cache ?? InMemoryEntitlementCache())
        ..attach(auth ?? FakeAuthService(initialUser: user), ai ?? _QuotaGateway());

  group('PlusEntitlementServiceTest', () {
    // ------------------------------------------------------------------------------------------- combinations

    test('neither_isFree', () async {
      final PlusEntitlementService s = service(ai: _QuotaGateway(answer: quota(false)));
      await s.refresh();
      expect(s.plus.value, Entitlement.none);
      expect(s.plus.value.active, isFalse);
    });

    test('playOnly', () async {
      final FakeBillingGateway billing = FakeBillingGateway();
      await buyPlay(billing);
      final PlusEntitlementService s = service(billing: billing, ai: _QuotaGateway(answer: quota(false)));
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.play);
    });

    test('playOnly_signedOut', () async {
      final FakeBillingGateway billing = FakeBillingGateway();
      await buyPlay(billing);
      final _QuotaGateway ai = _QuotaGateway(answer: quota(true, EntitlementSource.family));
      final PlusEntitlementService s = service(billing: billing, auth: FakeAuthService(), ai: ai);
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.play);
      expect(ai.calls, 0, reason: "signed out: the server isn't asked");
    });

    test('familyOnly', () async {
      final PlusEntitlementService s = service(ai: _QuotaGateway(answer: quota(true, EntitlementSource.family)));
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.family);
    });

    test('familyOnly_serverOmitsSource', () async {
      final PlusEntitlementService s = service(ai: _QuotaGateway(answer: quota(true)));
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.family);
    });

    test('both_familyWins', () async {
      final FakeBillingGateway billing = FakeBillingGateway();
      await buyPlay(billing);
      final PlusEntitlementService s =
          service(billing: billing, ai: _QuotaGateway(answer: quota(true, EntitlementSource.family)));
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.family);
    });

    test('serverVerifiedPlay_notVisibleOnThisDevice', () async {
      final PlusEntitlementService s = service(ai: _QuotaGateway(answer: quota(true, EntitlementSource.play)));
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.play);
    });

    test('signedOut_noFamily', () async {
      final PlusEntitlementService s =
          service(auth: FakeAuthService(), ai: _QuotaGateway(answer: quota(true, EntitlementSource.family)));
      await s.refresh();
      expect(s.plus.value, Entitlement.none);
    });

    // ------------------------------------------------------------------------------------------- offline cache

    test('offline_usesCachedFamily', () async {
      final InMemoryEntitlementCache cache = InMemoryEntitlementCache();
      final _QuotaGateway ai = _QuotaGateway(answer: quota(true, EntitlementSource.family));
      await service(ai: ai, cache: cache).refresh();
      expect(cache.value, const CachedEntitlement('u1', EntitlementSource.family, true));

      // New process, no network: getQuota answers null.
      final PlusEntitlementService offline = service(ai: _QuotaGateway(), cache: cache);
      await offline.refresh();
      expect(offline.plus.value.source, EntitlementSource.family);
    });

    test('offline_whenGetQuotaThrows_usesCache', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('u1', EntitlementSource.family, true));
      final PlusEntitlementService s = service(ai: _QuotaGateway(fail: true), cache: cache);
      await s.refresh();
      expect(s.plus.value.source, EntitlementSource.family);
    });

    test('offline_cacheForAnotherAccountIsIgnored', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('someone-else', EntitlementSource.family, true));
      final PlusEntitlementService s = service(ai: _QuotaGateway(), cache: cache);
      await s.refresh();
      expect(s.plus.value, Entitlement.none);
    });

    test('online_answerReplacesStaleCache', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('u1', EntitlementSource.family, true));
      final PlusEntitlementService s = service(ai: _QuotaGateway(answer: quota(false)), cache: cache);
      await s.refresh();
      expect(s.plus.value, Entitlement.none);
      expect(cache.value!.family, isFalse);
    });

    test('start_recomputesAfterLoadingCache', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('u1', EntitlementSource.play, false));
      final PlusEntitlementService s = service(cache: cache, ai: _QuotaGateway(fail: true));
      s.start();
      addTearDown(s.stop);
      await pumpEventQueue();
      // Cache said PLAY; Play (fake) has no subscription and the server is unreachable -> recomputed to NONE.
      expect(s.plus.value, Entitlement.none);
    });

    // Review fix: auth's first emission is "signed out" until it has read its saved session. That placeholder must not
    // overwrite the cached family answer, or an offline cold start loses family Plus.
    test('coldStart_initialSignedOutEmissionKeepsCache_thenUserGetsCachedFamilyOffline', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('u1', EntitlementSource.family, true));
      final FakeAuthService auth = FakeAuthService(); // placeholder: signed out
      final PlusEntitlementService s = service(auth: auth, ai: _QuotaGateway(), cache: cache);
      s.start();
      addTearDown(s.stop);
      await pumpEventQueue();
      expect(cache.value, const CachedEntitlement('u1', EntitlementSource.family, true));
      expect(cache.writes, 0);
      auth.setUser(user); // session restored, still offline
      await pumpEventQueue();
      expect(s.plus.value.source, EntitlementSource.family);
      expect(cache.value!.family, isTrue);
    });

    test('offline_anotherAccountNeverWritesFamilyFalse', () async {
      final InMemoryEntitlementCache cache =
          InMemoryEntitlementCache(const CachedEntitlement('someone-else', EntitlementSource.family, true));
      await service(ai: _QuotaGateway(), cache: cache).refresh();
      expect(cache.value, const CachedEntitlement('someone-else', EntitlementSource.family, true));
      await service(ai: _QuotaGateway(fail: true), cache: cache).refresh();
      expect(cache.writes, 0);
    });

    test('realSignOut_updatesSourceButKeepsTheAccountsFamilyAnswer', () async {
      final InMemoryEntitlementCache cache = InMemoryEntitlementCache();
      final FakeAuthService auth = FakeAuthService(initialUser: user);
      final PlusEntitlementService s =
          service(auth: auth, ai: _QuotaGateway(answer: quota(true, EntitlementSource.family)), cache: cache);
      s.start();
      addTearDown(s.stop);
      await pumpEventQueue();
      expect(s.plus.value.source, EntitlementSource.family);
      auth.setUser(null);
      await pumpEventQueue();
      expect(s.plus.value, Entitlement.none);
      expect(cache.value, const CachedEntitlement('u1', EntitlementSource.none, true));
      await s.clearCache();
      expect(cache.value, null);
    });

    // ------------------------------------------------------------------------------------------- pure rules

    test('rules_table', () {
      EntitlementSource c(bool play, bool signedIn, AiQuota? server, {required bool cached}) =>
          EntitlementRules.combine(play, signedIn, server, cached).source;
      expect(c(false, true, quota(false), cached: true), EntitlementSource.none);
      expect(c(true, true, null, cached: false), EntitlementSource.play);
      expect(c(false, true, null, cached: true), EntitlementSource.family);
      expect(c(false, false, null, cached: true), EntitlementSource.none);
      expect(c(true, true, quota(true, EntitlementSource.family), cached: false), EntitlementSource.family);
      expect(c(true, true, quota(true), cached: false), EntitlementSource.play);
    });

    test('playResponseCodesMapToPlainEnglish', () {
      expect(PlayBillingGateway.launchFailure(1), const PurchaseResultCancelled());
      expect(PlayBillingGateway.launchFailure(7), const PurchaseResultAlreadyOwned());
      expect(PlayBillingGateway.launchFailure(4), const PurchaseResultUnavailable(PlayBillingGateway.notOnSale));
      expect(PlayBillingGateway.launchFailure(3), const PurchaseResultUnavailable(PlayBillingGateway.notAvailable));
      expect(PlayBillingGateway.launchFailure(12), isA<PurchaseResultError>());
    });
  });

  group('PlayBillingOfferCheckTest', () {
    test('okWithTheProductIsOnSale', () {
      expect(PlayBillingGateway.offerCheckFor(BillingResponseCode.ok, productFound: true), isNull);
    });

    test('okWithoutTheProductIsNotOnSale', () {
      expect(PlayBillingGateway.offerCheckFor(BillingResponseCode.ok, productFound: false), const OfferCheckNotOnSale());
      expect(PlayBillingGateway.offerCheckFor(BillingResponseCode.itemUnavailable, productFound: false),
          const OfferCheckNotOnSale());
    });

    test('networkAndServiceErrorsAreUnreachable_notNotOnSale', () {
      for (final int code in <int>[
        BillingResponseCode.networkError,
        BillingResponseCode.serviceUnavailable,
        BillingResponseCode.serviceDisconnected,
        BillingResponseCode.error,
        BillingResponseCode.developerError,
      ]) {
        expect(PlayBillingGateway.offerCheckFor(code, productFound: false),
            const OfferCheckUnreachable(PlayBillingGateway.cantReachPlay),
            reason: 'code $code');
      }
      // A product in the list doesn't count when Play reported an error.
      expect(PlayBillingGateway.offerCheckFor(BillingResponseCode.networkError, productFound: true),
          isA<OfferCheckUnreachable>());
    });

    test('noBillingOnThePhoneSaysSo', () {
      expect(PlayBillingGateway.offerCheckFor(BillingResponseCode.billingUnavailable, productFound: false),
          const OfferCheckUnreachable(PlayBillingGateway.notAvailable));
    });
  });
}
