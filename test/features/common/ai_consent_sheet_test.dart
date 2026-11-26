// 1.0.13 (App Store 5.1.2(i)): the advanced features sheet names the AI provider, says what is sent and that it is
// not used for training, links the privacy policy, and answers Allow / Not now (dismissing = Not now).
import 'package:coquina/features/common/ai_consent_sheet.dart';
import 'package:coquina/features/common/legal_links.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  for (final (String key, bool expected) in <(String, bool)>[('ai-consent-allow', true), ('ai-consent-not-now', false)]) {
    testScreen('the sheet says who and what, and $key answers $expected', (WidgetTester tester) async {
      phone(tester, height: 1200);
      final CloudServices c = await testCloud(tester);
      final FakePlatformActions platform = FakePlatformActions();
      bool? answer;
      await pumpScreen(
        tester,
        c,
        Builder(
          builder: (BuildContext context) => Scaffold(
            body: TextButton(onPressed: () async => answer = await showAiConsentSheet(context), child: const Text('go')),
          ),
        ),
        platform: platform,
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(shown(aiConsentProvider), isTrue);
      expect(shown('Anthropic', substring: true), isTrue);
      expect(shown(aiConsentSent), isTrue);
      expect(shown(aiConsentTraining), isTrue);
      await tester.tap(find.text('Read the privacy policy'));
      await tester.pump();
      expect(platform.opened, contains(LegalLinks.privacy));
      await tester.tap(find.byKey(ValueKey<String>(key)));
      await tester.pumpAndSettle();
      expect(answer, expected);
    });
  }

  testScreen('dismissing the sheet counts as Not now', (WidgetTester tester) async {
    phone(tester, height: 1200);
    final CloudServices c = await testCloud(tester);
    bool? answer;
    await pumpScreen(
      tester,
      c,
      Builder(
        builder: (BuildContext context) => Scaffold(
          body: TextButton(onPressed: () async => answer = await showAiConsentSheet(context), child: const Text('go')),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10)); // the scrim
    await tester.pumpAndSettle();
    expect(answer, isFalse);
  });
}
