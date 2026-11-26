// 1.0.13 store readiness (App Store 2.3.10): on an iPhone no screen names another platform. The main screens are
// rendered as iOS (debugDefaultTargetPlatformOverride, which PlatformWords and the theme read) and every piece of
// text on them is checked for "Google Play", "Play Store" and "Android". "Continue with Google" is fine (a sign-in
// option iOS offers too) and stays.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/feedback/feedback.dart';
import 'package:coquina/features/account/account_screen.dart';
import 'package:coquina/features/account/delete_account.dart';
import 'package:coquina/features/common/platform_words.dart';
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/groups/groups_screen.dart';
import 'package:coquina/features/ideas/ideas_screen.dart';
import 'package:coquina/features/plus/plus_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/billing/packs.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _user = AuthUser('u1', 'cook@example.com', 'Cook', null);
const List<String> _banned = <String>['Google Play', 'Play Store', 'Android'];

/// Every string on screen (Text, rich text, editable text, semantics labels).
List<String> _allText(WidgetTester tester) {
  final List<String> out = <String>[];
  for (final Widget w in tester.allWidgets) {
    if (w is Text) out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
    if (w is RichText) out.add(w.text.toPlainText());
    if (w is EditableText) out.add(w.controller.text);
    if (w is Semantics && w.properties.label != null) out.add(w.properties.label!);
    if (w is Tooltip && w.message != null) out.add(w.message!);
  }
  return out;
}

/// A screen test drawn as an iPhone; the override is put back inside the test (flutter_test checks that).
void iPhoneScreen(String name, Future<void> Function(WidgetTester tester) body) => testScreen(name, (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void _noOtherPlatform(WidgetTester tester, String where) {
  for (final String s in _allText(tester)) {
    for (final String b in _banned) {
      expect(s.contains(b), isFalse, reason: '$where shows "$s" on an iPhone');
    }
  }
}

void main() {
  test('the platform words follow the phone', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(PlatformWords.store, 'the App Store');
    expect(PlatformWords.os, 'iOS');
    expect(PlatformWords.signIn, 'Apple or Google sign-in');
    for (final String s in <String>[deleteAccountBody, FunctionsAiGateway.verifyMessage, PackWords.notAvailable,
        PackWords.signIn, PackWords.failed, PackWords.pending, PackWords.thanks]) {
      for (final String b in _banned) {
        expect(s.contains(b), isFalse, reason: s);
      }
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(PlatformWords.store, 'Google Play');
    expect(deleteAccountBody, contains('Google sign-in'));
  });

  for (final bool signedIn in <bool>[false, true]) {
    iPhoneScreen('settings_${signedIn ? 'signedIn' : 'signedOut'}', (WidgetTester tester) async {
      phone(tester, height: 4000);
      final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: signedIn ? _user : null));
      await pumpScreen(tester, c, AccountScreen(onBack: () {}, onOpenPlus: () {}, onOpenIdeas: () {}));
      await waitForText(tester, 'Privacy policy');
      _noOtherPlatform(tester, 'Settings');
    });
  }

  iPhoneScreen('advancedFeatures_andTheExample', (WidgetTester tester) async {
    phone(tester, height: 6000);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user));
    final List<Override> o = <Override>[packStoreProvider.overrideWithValue(FakePackStore())];
    await pumpScreen(tester, c, PlusScreen(onBack: () {}, onOpenDemo: () {}), overrides: o);
    await waitForText(tester, r'$4.99');
    _noOtherPlatform(tester, 'Advanced features');
    await pumpScreen(tester, c, AdvancedDemoScreen(onBack: () {}), overrides: o);
    await waitForText(tester, demoBanner, substring: true);
    _noOtherPlatform(tester, 'the example');
  });

  iPhoneScreen('feedbackSheet', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user));
    await pumpScreen(
      tester,
      c,
      Material(
        child: FeedbackSheetContent(
          screen: 'Recipes',
          onSend: (FeedbackType t, String m, bool s) async => const FeedbackSendResultSent(),
          onDone: () {},
        ),
      ),
    );
    await waitForText(tester, 'iOS version', substring: true);
    _noOtherPlatform(tester, 'Feedback');
  });

  iPhoneScreen('ideasAndGroups', (WidgetTester tester) async {
    phone(tester, height: 2400);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user));
    await pumpScreen(tester, c, IdeasScreen(onBack: () {}));
    await tester.pump(const Duration(milliseconds: 100));
    _noOtherPlatform(tester, 'Ideas');
    await pumpScreen(tester, c, const GroupsScreen());
    await tester.pump(const Duration(milliseconds: 100));
    _noOtherPlatform(tester, 'Groups');
    final CloudServices out = await testCloud(tester);
    await pumpScreen(tester, out, const GroupsScreen());
    await tester.pump(const Duration(milliseconds: 100));
    _noOtherPlatform(tester, 'Groups (signed out)');
  });
}
