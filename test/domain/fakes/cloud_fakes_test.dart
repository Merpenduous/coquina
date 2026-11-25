// Port of domain/src/test/.../fakes/CloudFakesTest.kt (5 tests, same names, inputs and expected values; Kotlin
// `runTest` -> async tests). The 'Dart: ...' groups pin the rest of the fakes' knobs (no Kotlin test class covers
// them in :domain; the app's screen tests rely on them).
import 'dart:typed_data';

import 'package:coquina/domain/account_deletion.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_account_deletion.dart';
import 'package:coquina/domain/fakes/fake_feedback_sender.dart';
import 'package:coquina/domain/fakes/fake_photo_store.dart';
import 'package:coquina/domain/fakes/fakes.dart';
import 'package:coquina/domain/feedback/feedback.dart'
    show FeedbackPayload, FeedbackSendResultFailed, FeedbackSendResultSent;
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:test/test.dart';

void main() {
  group('CloudFakesTest', () {
    test('authDefaultsToSignedOutAndNotConfigured', () async {
      final FakeAuthService auth = FakeAuthService();
      expect(auth.signedInUser.value, isNull);
      expect(auth.signedInUserName, isNull);
      expect(auth.googleSignInAvailable, isFalse);
      final AuthResult r = await auth.signInWithGoogle(FakeUiHost.instance);
      expect(r is AuthResultNotConfigured, isTrue);
      expect((r as AuthResultNotConfigured).message.startsWith('Google sign-in is being set up'), isTrue);
      expect(auth.signedInUser.value, isNull);
    });

    test('authSignsInAndOutWhenAllowed', () async {
      final FakeAuthService auth = FakeAuthService(signInAllowed: true);
      final AuthResult r = await auth.signInWithGoogleIdToken('fake');
      expect(r is AuthResultSuccess, isTrue);
      expect(auth.signedInUserName, 'Demo Cook');
      await auth.signOut();
      expect(auth.signedInUser.value, isNull);
    });

    test('syncStartsSignedOut', () async {
      final FakeSyncService sync = FakeSyncService();
      expect(sync.status.value, const SyncStatusSignedOut());
      expect(await sync.syncNow(), isTrue);
      sync.setStatus(const SyncStatusOffline());
      expect(await sync.syncNow(), isFalse);
      sync.start();
      expect(sync.started, isTrue);
      sync.stop();
      expect(sync.started, isFalse);
    });

    test('aiCountsDownThenHitsTheLimit', () async {
      final FakeAiGateway ai = FakeAiGateway(limit: 2, today: () => LocalDate.of(2026, 11, 22));
      expect(((await ai.ask(AiKind.simplify, '{}')) as AiResultOk).remaining, 1);
      expect(((await ai.ask(AiKind.simplify, '{}')) as AiResultOk).remaining, 0);
      final AiResult limited = await ai.ask(AiKind.ask, '{}');
      expect(limited is AiResultLimitReached, isTrue);
      expect((limited as AiResultLimitReached).resetsOn, LocalDate.of(2026, 12, 1));
      expect((await ai.remaining()).remaining, 0);
    });

    test('entitlementAndBilling', () async {
      final FakeEntitlementService ent = FakeEntitlementService();
      expect(ent.plus.value.active, isFalse);
      ent.grant(EntitlementSource.family);
      expect(ent.plus.value.source, EntitlementSource.family);
      ent.setEntitlement(Entitlement.none);
      expect(ent.plus.value.active, isFalse);

      final FakeBillingGateway billing = FakeBillingGateway();
      expect(await billing.plusOffer(), isNull);
      expect(await billing.launchPurchase(FakeUiHost.instance) is PurchaseResultUnavailable, isTrue);
      billing.available = true;
      expect((await billing.plusOffer())?.productId, BillingGateway.plusProductId);
      expect(await billing.launchPurchase(FakeUiHost.instance) is PurchaseResultPurchased, isTrue);
      expect(await billing.launchPurchase(FakeUiHost.instance), const PurchaseResultAlreadyOwned());
    });
  });

  group('Dart: FakeAuthService knobs', () {
    test('scripted results, problems, counters and setUser', () async {
      final FakeAuthService auth = FakeAuthService(signInAllowed: true);
      expect(auth.googleSignInAvailable, isTrue);
      expect(auth.demoUser, const AuthUser('demo-uid', 'cook@example.com', 'Demo Cook', null));

      auth.scriptedResult = const AuthResultError('NoCredentialException (long text)');
      auth.scriptedProblem = 'NoCredentialException';
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultError('NoCredentialException (long text)'));
      expect(auth.lastSignInProblem.value, 'NoCredentialException');
      expect(auth.signedInUser.value, isNull);

      auth.scriptedProblem = null;
      expect(await auth.signInWithGoogleIdToken('t'), const AuthResultError('NoCredentialException (long text)'));
      expect(auth.lastSignInProblem.value, 'NoCredentialException (long text)');

      auth.scriptedResult = const AuthResultCancelled();
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultCancelled());
      expect(auth.lastSignInProblem.value, 'NoCredentialException (long text)'); // Cancelled leaves it alone

      const AuthUser ada = AuthUser('u-ada', null, null, null);
      auth.scriptedResult = const AuthResultSuccess(ada);
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultSuccess(ada));
      expect(auth.lastSignInProblem.value, isNull);
      expect(auth.signedInUser.value, ada);
      expect(auth.signedInUserName, isNull); // no display name, no email

      auth.scriptedResult = null;
      auth.setLastSignInProblem('x');
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultSuccess(_demo));
      expect(auth.lastSignInProblem.value, isNull);
      expect(auth.signedInUser.value, _demo);
      expect(auth.signInCalls, 5);

      auth.setUser(ada);
      expect(auth.signedInUser.value, ada);
      auth.signInAllowed = false;
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultNotConfigured());
      expect(auth.signedInUser.value, ada); // NotConfigured never touches the user
      expect(auth.signInCalls, 6);
    });

    test('initialUser and a custom demoUser', () async {
      const AuthUser ada = AuthUser('u1', 'ada@example.com', null, null);
      final FakeAuthService auth = FakeAuthService(initialUser: ada, signInAllowed: true, demoUser: ada);
      expect(auth.signedInUserName, 'ada@example.com');
      expect(await auth.signInWithGoogle(FakeUiHost.instance), const AuthResultSuccess(ada));
    });

    test('signInCalls counts synchronously at the call, like the non-suspending Kotlin body', () {
      final FakeAuthService auth = FakeAuthService();
      final Future<AuthResult> pending = auth.signInWithGoogle(FakeUiHost.instance);
      expect(auth.signInCalls, 1);
      return pending;
    });
  });

  group('Dart: FakeSyncService, FakeAiGateway, FakeEntitlementService, FakeBillingGateway', () {
    test('sync: Error also fails, other states succeed; calls are counted', () async {
      final FakeSyncService sync = FakeSyncService(initial: const SyncStatusIdle());
      expect(sync.status.value, const SyncStatusIdle());
      expect(await sync.syncNow(), isTrue);
      sync.setStatus(const SyncStatusError('boom'));
      expect(await sync.syncNow(), isFalse);
      sync.setStatus(const SyncStatusPending(3));
      expect(await sync.syncNow(), isTrue);
      expect(sync.syncCalls, 3);
    });

    test('ai: canned text, asked log, Plus never runs out, December rolls into January', () async {
      final FakeAiGateway ai = FakeAiGateway(limit: 1, today: () => LocalDate.of(2026, 12, 31));
      expect(await ai.ask(AiKind.cleanUp, '{"a":1}'), const AiResultOk('(demo) clean_up ok', 0));
      expect(
        await ai.ask(AiKind.mealTrainIdeas, '{}'),
        AiResultLimitReached(
            "You've used this month's 1 AI helps. They come back on the 1st.", LocalDate.of(2027, 1, 1)),
      );
      ai.plus = true;
      expect(await ai.ask(AiKind.mealTrainIdeas, 'p'), const AiResultOk('(demo) meal_train_ideas ok', null));
      expect(ai.used, 2);
      expect(ai.asked, <(AiKind, String)>[(AiKind.cleanUp, '{"a":1}'), (AiKind.mealTrainIdeas, 'p')]);
      expect(await ai.remaining(), AiQuota(2, 1, LocalDate.of(2027, 1, 1), true));
      expect((await ai.remaining()).remaining, 0);
      final FakeAiGateway defaults = FakeAiGateway();
      expect(defaults.limit, 20);
      expect(defaults.plus, isFalse);
      expect((await defaults.remaining()).resetsOn!.dayOfMonth, 1);
    });

    test('entitlement: grant defaults to PLAY; billing offer and subscription', () async {
      final FakeEntitlementService ent = FakeEntitlementService(initial: const Entitlement(source: EntitlementSource.family));
      expect(ent.plus.value.source, EntitlementSource.family);
      ent.grant();
      expect(ent.plus.value, const Entitlement(source: EntitlementSource.play));
      await ent.refresh();

      final FakeBillingGateway billing = FakeBillingGateway(available: true);
      expect(await billing.plusOffer(), const PlusOffer('coquina_plus', r'$2.99', 'P1M'));
      expect(await billing.checkOffer(), const OfferCheckOnSale(PlusOffer('coquina_plus', r'$2.99', 'P1M')));
      expect(billing.activeSubscription.value, isNull);
      expect(
        await billing.launchPurchase(FakeUiHost.instance),
        const PurchaseResultPurchased(PlaySubscription('coquina_plus', 'fake-token', true, true)),
      );
      expect(billing.activeSubscription.value, const PlaySubscription('coquina_plus', 'fake-token', true, true));
      expect(await FakeBillingGateway().checkOffer(), const OfferCheckNotOnSale());
      expect(
        await FakeBillingGateway().launchPurchase(FakeUiHost.instance),
        const PurchaseResultUnavailable("Coquina Plus isn't on sale yet."),
      );
      await billing.refresh();
      expect(FakeUiHost.instance, const FakeUiHost());
    });
  });

  group('Dart: FakeAccountDeletion, FakeFeedbackSender, FakeKroger', () {
    test('account deletion answers result and counts calls', () async {
      final FakeAccountDeletion d = FakeAccountDeletion();
      expect(await d.deleteCloudAccount(), const AccountDeletionResultDeleted());
      d.result = const AccountDeletionResultFailed('nope');
      expect(await d.deleteCloudAccount(), const AccountDeletionResultFailed('nope'));
      expect(d.calls, 2);
      expect(await FakeAccountDeletion(result: const AccountDeletionResultOffline()).deleteCloudAccount(),
          const AccountDeletionResultOffline());
    });

    test('feedback sender records payloads and answers result', () async {
      final FakeFeedbackSender s = FakeFeedbackSender();
      const FeedbackPayload p = FeedbackPayload('bug', 'm', 'Library', '1.0', 'Pixel', 'Android 16', null, null);
      expect(await s.send(p), const FeedbackSendResultSent());
      s.result = const FeedbackSendResultFailed();
      expect(await s.send(p), const FeedbackSendResultFailed());
      expect(s.sent, <FeedbackPayload>[p, p]);
    });

    test('kroger: made-up prices', () async {
      final FakeKroger k = FakeKroger();
      expect(k.storeName, 'Kroger (demo)');
      expect(await k.estimateTotalCents(<String>[]), isNull);
      expect(await k.estimateTotalCents(<String>['a', 'b', 'c']), 867);
      expect(await k.aisleFor('milk'), isNull);
      expect(await k.sendToCart(<String>['milk']), isFalse);
    });
  });

  group('Dart: FakePhotoStore', () {
    test('put/get/delete keep every call and answer like Storage', () async {
      final FakePhotoStore store = FakePhotoStore();
      final Uint8List jpeg = Uint8List.fromList(<int>[1, 2, 3]);
      expect(await store.put('r1', jpeg), const PhotoStoreResultOk<void>(null));
      expect(await store.get('r1', 10), PhotoStoreResultOk<Uint8List>(jpeg));
      expect(await store.get('missing', 10), const PhotoStoreResultNotFound());
      expect(await store.delete('r1'), const PhotoStoreResultOk<void>(null));
      expect(await store.delete('r1'), const PhotoStoreResultNotFound());
      expect(store.puts, <String>['r1']);
      expect(store.gets, <String>['r1', 'missing']);
      expect(store.deletes, <String>['r1', 'r1']);
      expect(store.objects, isEmpty);
    });

    test('failWith answers every call (after recording it); a failed put stores nothing', () async {
      final FakePhotoStore store = FakePhotoStore();
      store.objects['old'] = Uint8List(1);
      store.failWith = const PhotoStoreResultTryLater();
      expect(await store.put('r1', Uint8List(2)), const PhotoStoreResultTryLater());
      expect(await store.get('old', 10), const PhotoStoreResultTryLater());
      expect(await store.delete('old'), const PhotoStoreResultTryLater());
      expect(store.objects.keys, <String>['old']);
      expect(store.puts, <String>['r1']);
      expect(store.gets, <String>['old']);
      expect(store.deletes, <String>['old']);
    });

    test('beforePut sees the puts so far; a throwing hook stops the put before it is recorded', () async {
      final FakePhotoStore store = FakePhotoStore();
      final List<int> seen = <int>[];
      store.beforePut = (int n) async {
        seen.add(n);
        if (n == 2) throw StateError('signed out');
      };
      await store.put('a', Uint8List(1));
      await store.put('b', Uint8List(1));
      await expectLater(store.put('c', Uint8List(1)), throwsStateError);
      expect(seen, <int>[0, 1, 2]);
      expect(store.puts, <String>['a', 'b']);
      store.beforePut = (int n) {
        store.failWith = const PhotoStoreResultNotAvailable();
      };
      final Future<PhotoStoreResult<void>> pending = store.put('d', Uint8List(1));
      expect(store.puts, <String>['a', 'b', 'd']); // a hook with no Future runs inline
      expect(await pending, const PhotoStoreResultNotAvailable());
    });
  });
}

const AuthUser _demo = AuthUser('demo-uid', 'cook@example.com', 'Demo Cook', null);
