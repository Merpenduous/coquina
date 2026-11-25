// Phase 7 (iPhone): "Continue with Apple" beside "Continue with Google" on first run, Account and the signed-out Groups
// tab. Shown only when the auth service offers it (iOS with Firebase); never on Android, so the Android screens and
// their goldens are unchanged (the FakeAuthService default is off, as every existing screen test uses).
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/common/apple_sign_in_button.dart';
import 'package:coquina/features/common/google_sign_in_button.dart';
import 'package:coquina/features/firstrun/welcome_screen.dart';
import 'package:coquina/features/shell/app_router.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<void> _tap(WidgetTester tester, String text) async {
  final Finder f = textOnScreen(text, substring: true, ignoreCase: true).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<CloudServices> _account(WidgetTester tester, FakeAuthService auth) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, auth: auth);
  await pumpApp(tester, c, start: Routes.account);
  await _wait(tester, 'Sign in to unlock more');
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('android_andTheDefault_neverShowAppleSignIn', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true);
    await _account(tester, auth);
    await _wait(tester, continueWithGoogle);
    expect(find.text(continueWithApple), findsNothing);
    expect(find.byType(AppleSignInButton), findsNothing);
  });

  testScreen('account_offersAppleFirst_andSignsIn', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..appleSignInAllowed = true;
    await _account(tester, auth);
    await _wait(tester, continueWithApple);
    // Apple's guideline 4.8: at least as prominent as Google, so it comes first.
    final double apple = tester.getTopLeft(find.text(continueWithApple)).dy;
    final double google = tester.getTopLeft(find.text(continueWithGoogle)).dy;
    expect(apple, lessThan(google));
    await _tap(tester, continueWithApple);
    await _wait(tester, auth.demoUser.displayName!);
    expect(auth.appleSignInCalls, 1);
    expect(auth.signInCalls, 0, reason: 'Google is not asked');
    expect(auth.signedInUser.value, auth.demoUser);
  });

  testScreen('account_aClosedSheetSaysNothing_aFailureSaysWhy', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()
      ..appleSignInAllowed = true
      ..scriptedAppleResult = const AuthResultCancelled();
    await _account(tester, auth);
    await _tap(tester, continueWithApple);
    await tester.pump(const Duration(milliseconds: 100));
    expect(textOnScreen(AuthMessages.appleSheetFailed, substring: true), findsNothing);
    expect(auth.signedInUser.value, isNull);

    auth.scriptedAppleResult = const AuthResultError(AuthMessages.appleSheetFailed);
    await _tap(tester, continueWithApple);
    await _wait(tester, AuthMessages.appleSheetFailed);
    expect(auth.signedInUser.value, isNull);
  });

  testScreen('account_appleNotEnabledYet_saysBeingSetUp', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()
      ..appleSignInAllowed = true
      ..scriptedAppleResult = const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage);
    await _account(tester, auth);
    await _tap(tester, continueWithApple);
    await _wait(tester, 'Sign in with Apple is being set up');
  });

  testScreen('groups_signedOut_offersAppleThenGoogle', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..appleSignInAllowed = true;
    phone(tester);
    final CloudServices c = await testCloud(tester, auth: auth);
    await pumpApp(tester, c, start: Routes.groups);
    await _wait(tester, continueWithApple);
    expect(textOnScreen(continueWithGoogle), findsOneWidget);
    expect(tester.getTopLeft(find.text(continueWithApple)).dy,
        lessThan(tester.getTopLeft(find.text(continueWithGoogle)).dy));
  });

  testScreen('firstRun_signInStep_appleAdvancesToTheStarter', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..appleSignInAllowed = true;
    phone(tester);
    final CloudServices c = await testCloud(tester, starterDone: false, firstRunDone: false, auth: auth);
    await pumpApp(tester, c, start: startLocation(firstRunDone: false));
    await _wait(tester, 'Get started');
    await _tap(tester, 'Get started');
    await _wait(tester, signInHeadline);
    await _tap(tester, continueWithApple);
    await _wait(tester, 'Stock your spice rack');
    expect(auth.appleSignInCalls, 1);
  });

  testScreen('appleButton_darkTheme_isWhiteWithBlackText', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..appleSignInAllowed = true;
    phone(tester);
    final CloudServices c = await testCloud(tester, auth: auth);
    await pumpApp(tester, c, start: Routes.account, brightness: Brightness.dark);
    await _wait(tester, continueWithApple);
    final FilledButton button =
        tester.widget<FilledButton>(find.ancestor(of: find.text(continueWithApple), matching: find.byType(FilledButton)));
    expect(button.style!.backgroundColor!.resolve(<WidgetState>{}), Colors.white);
    expect(button.style!.foregroundColor!.resolve(<WidgetState>{}), Colors.black);
  });
}
