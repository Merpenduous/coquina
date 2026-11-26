// Twins of the Kotlin PlusQuotaOfferTest (app/src/test/.../PlusQuotaOfferTest.kt, 3 tests): the AI quota line offers
// Plus once a free user has used every AI help, and opens the Plus screen.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/common/ai_quota_line.dart';
import 'package:coquina/services/ai/ai_quota_line.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _user = AuthUser('u1', 'cook@example.com', 'Cook', null);

void main() {
  test('offerRules', () {
    expect(showsPlusOffer(const AiQuota(30, 30, null, false)), isTrue);
    expect(showsPlusOffer(const AiQuota(29, 30, null, false)), isFalse);
    expect(showsPlusOffer(const AiQuota(300, 300, null, true)), isFalse);
  });

  testScreen('atTheLimit_lineOffersPlus_andOpensIt', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final FakeAiGateway gw = FakeAiGateway(limit: 3);
    await tester.runAsync(() async {
      for (int i = 0; i < 3; i++) {
        await gw.ask(AiKind.ask, '{}');
      }
    });
    int opened = 0;
    final CloudServices c = await testCloud(tester);
    await pumpScreen(
      tester,
      c,
      Material(child: AiQuotaLine(gateway: gw, auth: FakeAuthService(initialUser: _user), onOpenPlus: () => opened++)),
    );
    await waitForText(tester, 'No advanced feature uses left this month', substring: true);
    await tester.tap(find.text(plusOfferLabel));
    expect(opened, 1);
  });

  testScreen('belowTheLimit_noOffer', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final FakeAiGateway gw = FakeAiGateway(limit: 30);
    final CloudServices c = await testCloud(tester);
    await pumpScreen(
      tester,
      c,
      Material(child: AiQuotaLine(gateway: gw, auth: FakeAuthService(initialUser: _user), onOpenPlus: () {})),
    );
    await waitForText(tester, '30 of 30 advanced feature uses left this month', substring: true);
    expect(shown(plusOfferLabel, substring: true), isFalse);
  });
}
