// Phase 8 (1.0.13): Settings > Advanced features (packs, balance, family, links) and the made-ahead example.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/plus/plus_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/billing/packs.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _user = AuthUser('u1', 'cook@example.com', 'Cook', null);

/// The 1.0.13 server: a ledger, credited when a pack is "bought" ([credit]).
class LedgerGateway implements AiGateway {
  LedgerGateway({this.balance = 0, this.ledger = true, this.family = false});

  int balance;
  bool ledger;
  bool family;
  int asks = 0;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asks++;
    return const AiResultOk('{}', 0);
  }

  @override
  Future<AiQuota?> remaining() async => family
      ? AiQuota(3, 300, null, true, plusSource: EntitlementSource.family, balance: ledger ? 0 : null)
      : AiQuota(0, balance, null, false, balance: ledger ? balance : null);
}

class _CreditingStore extends FakePackStore {
  _CreditingStore(this.gw);

  final LedgerGateway gw;

  @override
  Future<PackBuyResult> buy(ActionPack pack) async {
    final PackBuyResult r = await super.buy(pack);
    gw.balance += pack.actions; // what the webhook does on the server
    return r;
  }
}

Future<void> _pump(WidgetTester tester, CloudServices c, Widget w, PackStore store) => pumpScreen(tester, c, w,
    overrides: <Override>[packStoreProvider.overrideWithValue(store)]);

void main() {
  testScreen('signedOut_pricesShow_buyNeedsSignIn', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c = await testCloud(tester, aiGateway: LedgerGateway());
    await _pump(tester, c, PlusScreen(onBack: () {}), FakePackStore());
    await waitForText(tester, r'$4.99');
    expect(shown('Sign in to use advanced features'), isTrue);
    expect(shown(PackWords.signIn), isTrue);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey<String>('buy-coquina_pack_75'))).onPressed, isNull);
    expect(shown('best value', substring: true), isTrue);
    expect(shown('Privacy policy'), isTrue);
    expect(shown('Terms of Use'), isTrue);
    // Todd's change (1.0.27): why packs exist, no subscription, and backup comes with any pack.
    expect(shown(packsWhy), isTrue);
    expect(shown(packsBackup), isTrue);
    expect(packsWhy, contains('No subscription, ever.'));
  });

  testScreen('notConfigured_calmNotAvailable_noBuy', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: LedgerGateway());
    await _pump(tester, c, PlusScreen(onBack: () {}), const UnavailablePackStore());
    await waitForText(tester, PackWords.notAvailable);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey<String>('buy-coquina_pack_400'))).onPressed, isNull);
  });

  testScreen('olderServer_noLedger_nothingSold', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c =
        await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: LedgerGateway(ledger: false));
    await _pump(tester, c, PlusScreen(onBack: () {}), FakePackStore());
    await waitForText(tester, PackWords.notAvailable);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey<String>('buy-coquina_pack_75'))).onPressed, isNull);
  });

  testScreen('buy_creditsAndShowsTheNewBalance', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final LedgerGateway gw = LedgerGateway(balance: 2);
    final _CreditingStore store = _CreditingStore(gw);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: gw);
    await _pump(tester, c, PlusScreen(onBack: () {}), store);
    await waitForText(tester, '2 actions left');
    await tester.tap(find.byKey(const ValueKey<String>('buy-coquina_pack_175')));
    await waitForText(tester, '177 actions left');
    expect(store.bought, <ActionPack>[ActionPack.medium]);
    expect(store.uid, 'u1', reason: 'the purchase belongs to the signed-in account');
    await waitForText(tester, PackWords.added(175));
  });

  testScreen('buyCancelled_nothingChanges', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final LedgerGateway gw = LedgerGateway(balance: 0);
    final FakePackStore store = FakePackStore(result: const PackCancelled());
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: gw);
    await _pump(tester, c, PlusScreen(onBack: () {}), store);
    await waitForText(tester, '0 actions left');
    await tester.tap(find.byKey(const ValueKey<String>('buy-coquina_pack_75')));
    await tester.pump();
    await waitForText(tester, '0 actions left');
    expect(shown(PackWords.failed), isFalse);
  });

  testScreen('family_unlimited_noPacks', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c =
        await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: LedgerGateway(family: true));
    await _pump(tester, c, PlusScreen(onBack: () {}), FakePackStore());
    await waitForText(tester, 'Unlimited through your family');
    expect(find.byKey(const ValueKey<String>('buy-coquina_pack_75')), findsNothing);
  });

  testScreen('example_isMarkedAsAnExample_showsEachFeature_thenThePacks_andSendsNothing', (WidgetTester tester) async {
    phone(tester, height: 6000);
    final LedgerGateway gw = LedgerGateway();
    final CloudServices c = await testCloud(tester, aiGateway: gw);
    int opened = 0;
    await _pump(tester, c, PlusScreen(onBack: () {}, onOpenDemo: () => opened++), FakePackStore());
    await tester.tap(find.text(seeExample));
    expect(opened, 1);
    await _pump(tester, c, AdvancedDemoScreen(onBack: () {}), FakePackStore());
    await waitForText(tester, demoBanner, substring: true);
    expect(shown('ROASTED TOMATO BASIL SOUP (The BEST!!)'), isTrue);
    expect(shown('Roasted Tomato Basil Soup'), isTrue);
    expect(shown('9 steps became 5', substring: true), isTrue);
    expect(shown('Italian'), isTrue);
    expect(shown(r'$19.99'), isTrue);
    expect(gw.asks, 0, reason: 'the example never calls advanced features');
  });
}
