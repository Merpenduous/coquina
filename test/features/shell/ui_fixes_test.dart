// Twins of the Kotlin UiFixesTest (app/src/test/.../UiFixesTest.kt, 16 tests): sharedUrl_isHeldUntilFirstRunIsDone_
// thenOpensTheImport (5a, un-skipped in 5e), the Kroger and Google-button ones (5d), and the account, first-run,
// meal-train and Plus ones (5e). Kotlin's LocalAccountDeletion is the accountDeletionProvider override; its
// rule.mainClock is the test's fake clock (tester.pump(duration)).
import 'dart:async';

import 'package:coquina/data/database/entities.dart';
import 'package:coquina/domain/account_deletion.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/features/account/delete_account.dart';
import 'package:coquina/features/firstrun/welcome_screen.dart';
import 'package:coquina/features/mealtrain/meal_train_common.dart';
import 'package:coquina/features/mealtrain/meal_train_detail_screen.dart';
import 'package:coquina/features/mealtrain/meal_train_list_screen.dart';
import 'package:coquina/features/plus/plus_screen.dart';
import 'package:coquina/features/shell/app_router.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:coquina/app.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/google_sign_in_button.dart';
import 'package:coquina/features/grocery/grocery_controller.dart';
import 'package:coquina/features/grocery/grocery_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/meal_trains.dart';

const AuthUser _ada = AuthUser('u-ada', 'ada@example.com', 'Ada Lovelace', null);

/// A delete the test controls: waits until [gate] completes.
class _GatedDeletion implements AccountDeletion {
  final Completer<AccountDeletionResult> gate = Completer<AccountDeletionResult>();
  int calls = 0;

  @override
  Future<AccountDeletionResult> deleteCloudAccount() {
    calls++;
    return gate.future;
  }
}

/// Billing whose offer check the test scripts: answers come from [answers] in order; [gate] can hold one.
class _ScriptedBilling with BillingGateway {
  _ScriptedBilling(List<OfferCheck> answers) : _queue = List<OfferCheck>.of(answers);

  final List<OfferCheck> _queue;
  Completer<void>? gate;
  int checks = 0;

  @override
  final StateFlow<PlaySubscription?> activeSubscription = MutableStateFlow<PlaySubscription?>(null).asStateFlow();

  @override
  Future<PlusOffer?> plusOffer() async {
    final OfferCheck c = await checkOffer();
    return c is OfferCheckOnSale ? c.offer : null;
  }

  @override
  Future<OfferCheck> checkOffer() async {
    checks++;
    await gate?.future;
    return _queue.isEmpty ? const OfferCheckNotOnSale() : _queue.removeAt(0);
  }

  @override
  Future<PurchaseResult> launchPurchase(UiHost host) async => const PurchaseResultCancelled();

  @override
  Future<void> refresh() async {}
}

/// Kotlin `performScrollTo().performClick()`.
Future<void> _scrollTap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

/// Kotlin HangingAuth: Google sign-in is offered, and the sheet never answers.
class _HangingAuth extends FakeAuthService {
  @override
  bool get googleSignInAvailable => true;

  @override
  Future<AuthResult> signInWithGoogle(UiHost host) => Completer<AuthResult>().future;
}

void main() {
  testScreen('sharedUrl_isHeldUntilFirstRunIsDone_thenOpensTheImport', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, firstRunDone: false);
    await pumpApp(tester, c, start: startLocation(firstRunDone: false));
    final PendingShare share =
        ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider);
    // Kotlin sharedUrl = "https://example.com/cookies"; consumed = PendingShare handing it over (url back to null).
    share.url = 'https://example.com/cookies';
    await waitForText(tester, 'Get started');
    await tester.pump();
    expect(share.url, 'https://example.com/cookies', reason: 'held during first run');
    await _scrollTap(tester, find.text('Get started'));
    await _scrollTap(tester, find.text('Skip for now'));
    await waitForDescription(tester, 'Close');
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    await waitForText(tester, 'Here are 3 recipes', substring: true, ignoreCase: true);
    expect(share.url, isNotNull);
    await _scrollTap(tester, find.text('Open my recipe box'));
    await waitUntil(tester, () => share.url == null, what: 'the link to be handed over');
    await waitForText(tester, 'Oatmeal Chocolate Chip Cookies', substring: true, ignoreCase: true);
  });

  // ------------------------------------------------------------------------------------------- 6. Kroger

  test('krogerUrl_usesTheCleanedQuery_percentEncoded', () {
    expect(KrogerSearch.url('roma tomatoes'), 'https://www.kroger.com/search?query=roma%20tomatoes');
    expect(KrogerSearch.url('mac & cheese'), 'https://www.kroger.com/search?query=mac%20%26%20cheese');
    const GroceryItem item =
        GroceryItem('g1', 'roma tomatoes', 'Roma tomatoes, 2 lb', category: AisleCategory.produce);
    expect(KrogerSearch.urlForItem(item), KrogerSearch.searchUrl + MeijerSearch.query(item).replaceAll(' ', '%20'));
    expect(KrogerSearch.urlForItem(item).startsWith('https://www.kroger.com/search?query='), isTrue);
    expect(KrogerSearch.urlForItem(item).contains(' '), isFalse);
  });

  testScreen('grocery_krogerPreferred_hasSearchAtKrogerPerItem_andNoSendToKrogerCart', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await tester.runAsync(() => c.data.grocery.addItems(const <GroceryItem>[
          GroceryItem('g1', 'roma tomatoes', 'Roma tomatoes', category: AisleCategory.produce, manual: true),
        ]));
    await pumpScreen(tester, c, const GroceryScreen(), platform: platform);
    await waitForText(tester, 'Roma tomatoes', substring: true, ignoreCase: true);
    expect(shown('Send to Kroger', substring: true, ignoreCase: true), isFalse);
    // Todd's change (1.0.8): the search is in the row's hold menu (rows carry a store chip, not two icons).
    await tester.longPress(textOnScreen('Roma tomatoes', substring: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search at Kroger'));
    await tester.pumpAndSettle();
    expect(platform.opened.last, KrogerSearch.url('roma tomatoes'));
  });

  // ------------------------------------------------------------------------------------------- 2. sign-in button

  testScreen('googleButton_isNotStuckBusyAfterStateRestore', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, auth: _HangingAuth());
    await pumpScreen(tester, c, const Scaffold(body: GoogleSignInButton(key: ValueKey<int>(1), primary: true)));
    await tester.tap(find.text(continueWithGoogle));
    await tester.pump();
    await waitForText(tester, 'Signing in…');
    // Kotlin StateRestorationTester.emulateSavedInstanceStateRestore(): the screen is built again from saved state.
    // Flutter keeps no saved state for the button (busy was never saved, as Kotlin's plain remember), so a fresh
    // State is the restored one.
    await pumpScreen(tester, c, const Scaffold(body: GoogleSignInButton(key: ValueKey<int>(2), primary: true)));
    await waitForText(tester, continueWithGoogle);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });

  // ------------------------------------------------------------------------------------------- 1. delete account (5e)

  testScreen('deleteAccount_keepsRunningAfterTheScreenIsGone_andHidesBackWhileWorking', (WidgetTester tester) async {
    phone(tester);
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final CloudServices c = await testCloud(tester, auth: auth, seed: true);
    expect((await tester.runAsync(c.data.recipes.count))! > 0, isTrue);
    final _GatedDeletion deletion = _GatedDeletion();
    await pumpApp(tester, c, start: Routes.account, overrides: <Override>[accountDeletionProvider.overrideWithValue(deletion)]);
    await waitForText(tester, 'Ada Lovelace', substring: true, ignoreCase: true);
    expect(described('Back'), isTrue);
    await _scrollTap(tester, find.text('Delete account').first);
    await waitUntil(tester, () => find.text('Delete account').evaluate().length > 1, what: 'the confirm dialog');
    await tester.tap(find.text('Delete account').last);
    await tester.pump();
    await waitForText(tester, 'Deleting…');
    // Back is gone while the delete runs (arrow hidden; the system back is swallowed by a PopScope).
    expect(described('Back'), isFalse);
    expect(AccountDeletionRunner.forContainer(c).state.value, const DeletionWorking());

    // The screen leaves the tree mid-delete: a screen-scoped future would be dropped here.
    await tester.pumpWidget(const SizedBox.shrink());
    deletion.gate.complete(const AccountDeletionResultDeleted());
    await waitUntil(tester, () => AccountDeletionRunner.forContainer(c).state.value is DeletionFinished,
        what: 'the delete to finish');
    expect(AccountDeletionRunner.forContainer(c).state.value, const DeletionFinished(DeleteOutcomeDone()));
    expect(await tester.runAsync(c.data.recipes.count), 0);
    expect(auth.signedInUser.value, isNull);
    expect(deletion.calls, 1);
  });

  testScreen('deleteAccount_saysStillWorkingOnALongDelete', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _ada));
    final _GatedDeletion deletion = _GatedDeletion();
    await pumpApp(tester, c, start: Routes.account, overrides: <Override>[accountDeletionProvider.overrideWithValue(deletion)]);
    await waitForText(tester, 'Ada Lovelace', substring: true, ignoreCase: true);
    await _scrollTap(tester, find.text('Delete account').first);
    await waitUntil(tester, () => find.text('Delete account').evaluate().length > 1, what: 'the confirm dialog');
    await tester.tap(find.text('Delete account').last);
    await tester.pump();
    await waitForText(tester, 'Deleting…');
    expect(shown(stillWorkingText, substring: true), isFalse);
    // Kotlin rule.mainClock.advanceTimeBy(STILL_WORKING_AFTER_MS + 1_000).
    await tester.pump(const Duration(milliseconds: stillWorkingAfterMs + 1000));
    await waitForText(tester, stillWorkingText, substring: true);
    deletion.gate.complete(const AccountDeletionResultOffline());
    await waitForText(tester, 'Connect to the internet', substring: true, ignoreCase: true);
  });

  testScreen('deletionRunner_refusesASecondStartWhileWorking', (WidgetTester tester) async {
    final CloudServices c = await testCloud(tester);
    final AccountDeletionRunner runner = AccountDeletionRunner.forContainer(c);
    final Completer<DeleteOutcome> gate = Completer<DeleteOutcome>();
    int started = 0;
    expect(runner.start(() {
      started++;
      return gate.future;
    }), isTrue);
    expect(runner.start(() async {
      started++;
      return const DeleteOutcomeDone();
    }), isFalse);
    gate.complete(const DeleteOutcomeDone());
    await waitUntil(tester, () => runner.state.value is DeletionFinished, what: 'the runner to finish');
    expect(started, 1);
    runner.consume();
    expect(runner.state.value, const DeletionIdle());
  });

  // ------------------------------------------------------------------------------------------- 3. first run (5e)

  testScreen('seedFirstRunSamples_returnsWhatWasStored_andTheScreenSaysSoWhenNothingWasAdded', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, firstRunDone: false);
    await tester.runAsync(() => c.data.recipes.save(const Recipe('', "Grandma's chili")));
    expect(await tester.runAsync(c.data.seedFirstRunSamples), isEmpty);
    expect(await tester.runAsync(c.data.recipes.count), 1);

    await pumpApp(tester, c, start: startLocation(firstRunDone: false));
    await waitForText(tester, 'Get started');
    await _scrollTap(tester, find.text('Get started'));
    await waitForText(tester, 'Skip for now');
    await _scrollTap(tester, find.text('Skip for now'));
    await waitForDescription(tester, 'Close');
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    await waitForText(tester, noSamplesHeadline, substring: true, ignoreCase: true);
    expect(shown('Here are 3 recipes', substring: true, ignoreCase: true), isFalse);
    expect(shown('Roasted Tomato Basil Soup', substring: true, ignoreCase: true), isFalse);
  });

  testScreen('seedFirstRunSamples_repeatCallReturnsTheSameStoredSamples', (WidgetTester tester) async {
    final CloudServices c = await testCloud(tester, firstRunDone: false);
    await tester.runAsync(() async {
      expect((await c.data.seedFirstRunSamples()).length, 3);
      expect((await c.data.seedFirstRunSamples()).length, 3); // a recreated screen on the samples step
      await c.data.recipes.delete('sample-tomato-soup');
      expect((await c.data.seedFirstRunSamples()).length, 2);
    });
  });

  // ------------------------------------------------------------------------------------------- 4. meal trains (5e)

  testScreen('mealTrains_signedOutNoGroups_trainIsListedAndOpens', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    String? opened;
    String? createdIn = 'unset';
    await pumpScreen(
      tester,
      c,
      MealTrainListScreen(onBack: () {}, onOpenTrain: (String it) => opened = it, onCreate: (String? it) => createdIn = it),
    );
    await waitForText(tester, 'Start a meal train');
    await tester.tap(find.text('Start a meal train'));
    await tester.pump();
    expect(createdIn, phoneGroupId);

    // A train started on the phone (the create screen uses the same id) and an old stub-group train both list.
    final int day = todayOf(c).plusDays(2).toEpochDay();
    await upsertTrain(tester, c,
        MealTrainEntity('t-phone', phoneGroupId, 'local-me', 'The Parkers', null, null, 4, null, null, day, day + 3, 127, false, 1, 1));
    await upsertTrain(tester, c,
        MealTrainEntity('t-old', 'group-family', 'local-me', 'The Lees', null, null, 2, null, null, day, day + 3, 127, false, 1, 1));
    await waitForText(tester, 'The Parkers');
    await waitForText(tester, 'The Lees');
    await tester.tap(find.text('The Parkers'));
    await tester.pump();
    expect(opened, 't-phone');
  });

  testScreen('mealTrains_startPassesTheSelectedGroupId', (WidgetTester tester) async {
    phone(tester);
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final FakeGroupsRemote remote = FakeGroupsRemote(currentMember: () {
      final AuthUser? u = auth.signedInUser.value;
      return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
    });
    final CloudServices c = await testCloud(tester, auth: auth, groupsRemote: remote);
    await tester.runAsync(() async {
      await c.groups.create('Supper Club');
      await c.groups.create('Cousins');
    });
    String? createdIn;
    await pumpScreen(
      tester,
      c,
      MealTrainListScreen(onBack: () {}, onOpenTrain: (_) {}, onCreate: (String? it) => createdIn = it),
    );
    await waitForText(tester, 'Cousins');
    await tester.tap(find.text('Cousins'));
    await tester.pump();
    await tester.tap(find.text('Start a meal train'));
    await tester.pump();
    final String cousins = remote.allGroups().singleWhere((Group it) => it.name == 'Cousins').id;
    expect(createdIn, cousins);
  });

  testScreen('mealTrainDetail_pastDaysArePassed_andCannotBeClaimed', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final LocalDate today = todayOf(c);
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t1', phoneGroupId, 'someone-else', 'The Parkers', null, null, 4, null, null,
          today.minusDays(2).toEpochDay(), today.plusDays(1).toEpochDay(), 127, false, 1, 1),
    );
    await upsertSlots(tester, c, openSlots('t1', today, <int>[-2, -1, 0, 1]));
    await pumpScreen(tester, c, MealTrainDetailScreen(trainId: 't1', onBack: () {}, onOpenSummary: (_) {}));
    await waitForText(tester, 'For the Parkers', substring: true, ignoreCase: true);
    await waitForText(tester, passedLabel);
    // 4 needed days: 2 passed, today and tomorrow still claimable.
    expect(find.text('Bring a meal').evaluate().length, 2);
    await waitForText(tester, '2 days open');
    // The repository refuses a past day too.
    final ClaimResult? r = await tester.runAsync(() => c.data.mealTrains.claim('t1', today.minusDays(1), 'Soup', ClaimKind.meal));
    expect(r, const ClaimResultPastDay());
  });

  testScreen('mealTrainDetail_neverFlashesRemovedWhileLoading', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final int day = todayOf(c).plusDays(1).toEpochDay();
    await upsertTrain(tester, c,
        MealTrainEntity('t2', phoneGroupId, 'local-me', 'The Parkers', null, null, 4, null, null, day, day + 2, 127, false, 1, 1));
    await pumpScreen(tester, c, MealTrainDetailScreen(trainId: 't2', onBack: () {}, onOpenSummary: (_) {}));
    // pumpScreen draws exactly one frame: the database has not answered yet.
    expect(shown('Nothing here yet', substring: true), isFalse, reason: 'first frame must not claim the train was removed');
    await waitForText(tester, 'For the Parkers', substring: true, ignoreCase: true);
    expect(shown('Nothing here yet', substring: true), isFalse);
  });

  testScreen('mealTrainDetail_missingTrainStillSaysRemoved', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpScreen(tester, c, MealTrainDetailScreen(trainId: 'nope', onBack: () {}, onOpenSummary: (_) {}));
    await waitForText(tester, 'Nothing here yet', substring: true);
  });

  // ------------------------------------------------------------------------------------------- 5. Plus (5e)

  testScreen('plus_cantReachPlay_isNotNotOnSale_andRetryFindsTheOffer', (WidgetTester tester) async {
    phone(tester);
    final _ScriptedBilling billing = _ScriptedBilling(<OfferCheck>[
      const OfferCheckUnreachable("Couldn't reach Google Play. Check your connection and try again."),
      const OfferCheckOnSale(PlusOffer(BillingGateway.plusProductId, r'$2.99', 'P1M')),
    ]);
    final CloudServices c = await testCloud(tester, billing: billing);
    await pumpScreen(tester, c, PlusScreen(onBack: () {}));
    await waitForText(tester, plusUnreachable, substring: true);
    expect(shown(plusNotOnSale, substring: true), isFalse);
    await _scrollTap(tester, find.text('Try again'));
    await waitForText(tester, r'$2.99 a month', substring: true);
    expect(shown(plusUnreachable, substring: true), isFalse);
  });

  testScreen('plus_checkAgainShowsBusyAndIgnoresDoubleTaps', (WidgetTester tester) async {
    phone(tester);
    final _ScriptedBilling billing = _ScriptedBilling(<OfferCheck>[const OfferCheckNotOnSale()]);
    final CloudServices c = await testCloud(tester, billing: billing);
    await pumpScreen(tester, c, PlusScreen(onBack: () {}));
    await waitForText(tester, plusNotOnSale, substring: true);
    final Completer<void> gate = Completer<void>();
    billing.gate = gate;
    await _scrollTap(tester, find.text('Check again'));
    await waitForText(tester, 'Checking…');
    expect(
      tester.widget<OutlinedButton>(find.ancestor(of: find.text('Checking…'), matching: find.byType(OutlinedButton))).onPressed,
      isNull,
    );
    await tester.tap(find.text('Checking…'), warnIfMissed: false); // a double tap does nothing
    await tester.pump();
    expect(billing.checks, 2);
    gate.complete();
    await waitForText(tester, 'Check again');
    await waitForText(tester, plusNotOnSale, substring: true);
  });
}
