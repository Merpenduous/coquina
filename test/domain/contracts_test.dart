// Tests for the contract files: lib/domain/contracts.dart, cloud_contracts.dart and account_deletion.dart. There are
// no Kotlin test classes for these; the tests pin the small amount of logic (derived getters, interface defaults) and
// the Kotlin-style equality and toString that fakes and later packages rely on.
import 'package:coquina/domain/account_deletion.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

final class _Auth with AuthService {
  _Auth(AuthUser? user) : _user = MutableStateFlow<AuthUser?>(user);

  final MutableStateFlow<AuthUser?> _user;

  @override
  StateFlow<AuthUser?> get signedInUser => _user;

  @override
  bool get googleSignInAvailable => false;

  @override
  Future<AuthResult> signInWithGoogle(UiHost host) async => const AuthResultNotConfigured();

  @override
  Future<AuthResult> signInWithGoogleIdToken(String idToken) async => const AuthResultCancelled();

  @override
  Future<void> signOut() async => _user.value = null;
}

final class _Billing with BillingGateway {
  _Billing(this.offer);

  final PlusOffer? offer;

  @override
  StateFlow<PlaySubscription?> get activeSubscription => MutableStateFlow<PlaySubscription?>(null);

  @override
  Future<PlusOffer?> plusOffer() async => offer;

  @override
  Future<PurchaseResult> launchPurchase(UiHost host) async => const PurchaseResultCancelled();

  @override
  Future<void> refresh() async {}
}

void main() {
  group('Contracts.kt', () {
    test('DisplayIngredient.full joins the non-blank parts', () {
      expect(const DisplayIngredient('4½ lb', 'ripe tomatoes').full, '4½ lb ripe tomatoes');
      expect(const DisplayIngredient('', 'salt').full, 'salt');
      expect(const DisplayIngredient(' \u2003', 'salt').full, 'salt'); // Kotlin isBlank: an em space is blank
      expect(const DisplayIngredient('2', '\u00A0').full, '2');
      expect(const DisplayIngredient('', '').full, '');
      expect(const DisplayIngredient('a', 'b').toString(), 'DisplayIngredient(amountText=a, rest=b)');
    });

    test('DetectedTimer.phrase is start until endExclusive', () {
      const DetectedTimer t = DetectedTimer('Bake', 1500, 4, 18);
      expect(t.phrase, (first: 4, last: 17));
      expect(t, const DetectedTimer('Bake', 1500, 4, 18));
      expect(t.copyWith(seconds: 60), const DetectedTimer('Bake', 60, 4, 18));
      expect(t.toString(), 'DetectedTimer(label=Bake, seconds=1500, start=4, endExclusive=18)');
    });

    test('RecipeDraft defaults, copyWith (null clears) and deep equality', () {
      const RecipeDraft d = RecipeDraft();
      expect(d.title, '');
      expect(d.ingredients, isEmpty);
      final RecipeDraft full = d.copyWith(title: 'Soup', servings: 4, ingredients: <String>['1 leek'], tags: <String>['Quick']);
      expect(full, RecipeDraft(title: 'Soup', servings: 4, ingredients: <String>['1 leek'], tags: <String>['Quick']));
      expect(full.copyWith(servings: null).servings, isNull);
      expect(full.copyWith().servings, 4);
      expect(full.hashCode, RecipeDraft(title: 'Soup', servings: 4, ingredients: <String>['1 leek'], tags: <String>['Quick']).hashCode);
      expect(
        full.toString(),
        'RecipeDraft(title=Soup, description=, servings=4, yieldText=null, prepMinutes=null, cookMinutes=null, '
        'totalMinutes=null, ingredients=[1 leek], steps=[], sourceUrl=null, sourceName=null, photo=null, tags=[Quick])',
      );
    });

    test('DuplicateMatch, PantryMark and CleanUpResult', () {
      const Recipe r = Recipe('1', 'Chili');
      expect(const DuplicateMatch(r, DuplicateMatchReason.sameTitle), const DuplicateMatch(Recipe('1', 'Chili'), DuplicateMatchReason.sameTitle));
      expect(DuplicateMatchReason.values.map((DuplicateMatchReason e) => e.wire),
          <String>['SAME_SOURCE_URL', 'SAME_TITLE', 'SIMILAR_TITLE_AND_INGREDIENTS']);
      expect(DuplicateMatchReason.fromWire('SAME_TITLE'), DuplicateMatchReason.sameTitle);
      expect(PantryMark.values.map((PantryMark e) => '$e'), <String>['HAVE_IT', 'LOW', 'NEED', 'UNKNOWN']);
      expect(PantryMark.fromWire('NEED'), PantryMark.need);
      expect(const CleanUpResult(r, 2, 'Tidied'), const CleanUpResult(Recipe('1', 'Chili'), 2, 'Tidied'));
      expect(const CleanUpResult(r, 2, 'Tidied'), isNot(const CleanUpResult(r, 3, 'Tidied')));
    });
  });

  group('CloudContracts.kt', () {
    test('AuthService defaults: the user name snapshot and one shared null sign-in problem', () async {
      final _Auth signedOut = _Auth(null);
      expect(signedOut.signedInUserName, isNull);
      expect(_Auth(const AuthUser('u', 'a@b.c', 'Ann', null)).signedInUserName, 'Ann');
      expect(_Auth(const AuthUser('u', 'a@b.c', null, null)).signedInUserName, 'a@b.c');
      expect(signedOut.lastSignInProblem.value, isNull);
      expect(identical(signedOut.lastSignInProblem, _Auth(null).lastSignInProblem), isTrue);
      expect(await signedOut.signInWithGoogleIdToken('t'), const AuthResultCancelled());
    });

    test('AuthResult family', () {
      expect(const AuthResultNotConfigured().message, AuthService.notConfiguredMessage);
      expect(AuthService.notConfiguredMessage, 'Google sign-in is being set up. Everything else works without an account.');
      expect(const AuthResultNotConfigured(), const AuthResultNotConfigured(message: AuthService.notConfiguredMessage));
      expect(const AuthResultSuccess(AuthUser('u', null, null, null)).toString(),
          'Success(user=AuthUser(uid=u, email=null, displayName=null, photoUrl=null))');
      expect(const AuthResultCancelled().toString(), 'Cancelled');
      expect(const AuthResultError('x'), isNot(const AuthResultNotConfigured(message: 'x')));
      expect(const AuthUser('u', 'e', 'n', 'p').copyWith(email: null), const AuthUser('u', null, 'n', 'p'));
    });

    test('SyncStatus family', () {
      String label(SyncStatus s) => switch (s) {
            SyncStatusSignedOut() => 'out',
            SyncStatusIdle() => 'idle',
            SyncStatusPending(:final int count) => 'pending $count',
            SyncStatusSyncing() => 'syncing',
            SyncStatusOffline() => 'offline',
            SyncStatusError(:final String message) => 'error $message',
          };
      expect(label(const SyncStatusPending(3)), 'pending 3');
      expect(label(const SyncStatusError('x')), 'error x');
      expect(const SyncStatusPending(3), const SyncStatusPending(3));
      expect(const SyncStatusPending(3).toString(), 'Pending(count=3)');
      expect(const SyncStatusIdle(), isNot(const SyncStatusSyncing()));
    });

    test('AiQuota.remaining and remainingToday', () {
      expect(const AiQuota(3, 10, null, false).remaining, 7);
      expect(const AiQuota(12, 10, null, false).remaining, 0);
      expect(const AiQuota(3, 10, null, false).remainingToday, isNull);
      expect(const AiQuota(3, 10, null, false, usedToday: 2).remainingToday, isNull);
      expect(const AiQuota(3, 10, null, false, usedToday: 2, dailyLimit: 5).remainingToday, 3);
      expect(const AiQuota(3, 10, null, false, usedToday: 9, dailyLimit: 5).remainingToday, 0);
      // Kotlin Int arithmetic wraps: Int.MAX_VALUE - (-1) is Int.MIN_VALUE, coerced to 0.
      expect(const AiQuota(-1, intMaxValue, null, false).remaining, 0);
    });

    test('AiQuota and AiResult values', () {
      final AiQuota q = AiQuota(1, 20, LocalDate.of(2026, 12, 1), true, plusSource: EntitlementSource.family);
      expect(q, AiQuota(1, 20, LocalDate.of(2026, 12, 1), true, plusSource: EntitlementSource.family));
      expect(q.toString(),
          'AiQuota(used=1, limit=20, resetsOn=2026-12-01, plus=true, plusSource=FAMILY, usedToday=null, dailyLimit=null)');
      expect(q.copyWith(resetsOn: null).resetsOn, isNull);
      expect(const AiResultOk('{}', null).toString(), 'Ok(text={}, remaining=null)');
      expect(AiResultLimitReached('wait', LocalDate.of(2026, 12, 1)).toString(), 'LimitReached(message=wait, resetsOn=2026-12-01)');
      expect(AiKind.values.map((AiKind k) => k.wire).toList(),
          <String>['CLEAN_UP', 'SIMPLIFY', 'SUGGEST_TAGS', 'SUBSTITUTE', 'FILL_WEEK', 'MEAL_TRAIN_IDEAS', 'ASK', 'ORGANIZE', 'TIDY',
            // Todd's changes (1.0.10 / 1.0.11): not in Kotlin.
            'SCAN', 'LEARN_FORMAT',
            // Todd's change (1.0.21): "Adapt to my preferences".
            'ADAPT',
            // Todd's change (1.0.22): Save of a "partly" Adapt answer.
            'ADAPT_SAVE',
            // Todd's change (1.0.38): batch Clean up.
            'TIDY_BATCH']);
      expect(AiKind.fromWire('MEAL_TRAIN_IDEAS'), AiKind.mealTrainIdeas);
    });

    test('Entitlement', () {
      expect(Entitlement.none.active, isFalse);
      expect(Entitlement.none, const Entitlement());
      expect(const Entitlement(source: EntitlementSource.play, expiresAt: 5).active, isTrue);
      expect(Entitlement.none.toString(), 'Entitlement(source=NONE, expiresAt=null)');
      expect(EntitlementSource.fromWire('FAMILY'), EntitlementSource.family);
      expect(EntitlementSource.fromWire('family'), isNull);
    });

    test('BillingGateway.checkOffer default: an offer is on sale, none is not on sale', () async {
      const PlusOffer offer = PlusOffer(BillingGateway.plusProductId, r'$2.99', 'P1M');
      expect(await _Billing(offer).checkOffer(), const OfferCheckOnSale(offer));
      expect(await _Billing(null).checkOffer(), const OfferCheckNotOnSale());
      expect(BillingGateway.plusProductId, 'coquina_plus');
      expect(const OfferCheckOnSale(offer).toString(), r'OnSale(offer=PlusOffer(productId=coquina_plus, priceText=$2.99, billingPeriod=P1M))');
    });

    test('PurchaseResult family and PlaySubscription', () {
      const PlaySubscription sub = PlaySubscription('coquina_plus', 'tok', true, false);
      expect(const PurchaseResultPurchased(sub), const PurchaseResultPurchased(PlaySubscription('coquina_plus', 'tok', true, false)));
      expect(const PurchaseResultAlreadyOwned().toString(), 'AlreadyOwned');
      expect(const PurchaseResultUnavailable('x'), isNot(const PurchaseResultError('x')));
      expect(sub.copyWith(acknowledged: true).acknowledged, isTrue);
    });

    test('GroceryStorePreference', () {
      expect(GroceryStorePreference.values.map((GroceryStorePreference p) => p.label), <String>['Kroger', 'Meijer', 'Instacart']);
      expect(GroceryStorePreference.fromWire('MEIJER'), GroceryStorePreference.meijer);
      expect('${GroceryStorePreference.kroger}', 'KROGER');
    });
  });

  group('AccountDeletion.kt', () {
    test('constants and results', () {
      expect(AccountDeletion.callable, 'deleteAccount');
      // 1.0.16: every failure says first that the account was NOT deleted.
      for (final String m in <String>[AccountDeletionMessages.offline, AccountDeletionMessages.signInAgain,
        AccountDeletionMessages.failed, AccountDeletionMessages.notVerified]) {
        expect(m, startsWith('Your account was NOT deleted'));
      }
      expect(AccountDeletionMessages.offline, contains('no internet connection'));
      expect(AccountDeletionMessages.notReady, contains('todd@bluegrass.digital'));
      expect(const AccountDeletionResultFailed('x'), const AccountDeletionResultFailed('x'));
      expect(const AccountDeletionResultFailed('x').toString(), 'Failed(message=x)');
      expect(const AccountDeletionResultDeleted(), isNot(const AccountDeletionResultOffline()));
      final List<String> names = <AccountDeletionResult>[
        const AccountDeletionResultDeleted(),
        const AccountDeletionResultOffline(),
        const AccountDeletionResultSignInAgain(),
        const AccountDeletionResultFailed('m'),
      ].map((AccountDeletionResult r) => switch (r) {
            AccountDeletionResultDeleted() => 'Deleted',
            AccountDeletionResultOffline() => 'Offline',
            AccountDeletionResultSignInAgain() => 'SignInAgain',
            AccountDeletionResultFailed(:final String message) => 'Failed $message',
          }).toList();
      expect(names, <String>['Deleted', 'Offline', 'SignInAgain', 'Failed m']);
    });
  });

  test('the interfaces can be implemented', () {
    expect(_Auth(null), isA<AuthService>());
    expect(_Billing(null), isA<BillingGateway>());
  });
}
