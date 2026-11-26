// Twins of the Kotlin AccountScreenTest (app/src/test/.../AccountScreenTest.kt, 6 tests): the Account ("Settings")
// screen with a fake AuthService, signed out (benefits, being set up, sign in) and signed in (details, sign out).
// Goldens 23-account-signed-out, 24-account-signed-in, 26-account-last-sign-in-problem.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

const AuthUser _ada = AuthUser('u-ada', 'ada@example.com', 'Ada Lovelace', null);

Future<CloudServices> _show(
  WidgetTester tester,
  FakeAuthService auth, {
  FakeSyncService? sync,
  FakeEntitlementService? plus,
  String start = Routes.account,
}) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, auth: auth, sync: sync, entitlements: plus);
  await pumpApp(tester, c, start: start);
  return c;
}

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<void> _scrollTap(WidgetTester tester, String text) async {
  final Finder f = find.text(text).first;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('signedOutExplainsWhatSignInUnlocksAndSaysBeingSetUp', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService();
    await _show(tester, auth);
    await _wait(tester, 'Sign in to unlock more');
    await _wait(tester, 'Sync between phones');
    await _wait(tester, 'Advanced features'); // Todd's change (1.0.6): was "AI help"
    expect(find.text('Groups'), findsOneWidget);
    await _wait(tester, 'Advanced features');
    await shot(tester, '23-account-signed-out');
    await _scrollTap(tester, 'Continue with Google');
    await _wait(tester, 'Google sign-in is being set up');
    // Not configured: the service is not even asked (no sheet, no crash).
    expect(auth.signInCalls, 0);
  });

  testScreen('signInFromAccountShowsTheProfile', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true);
    await _show(tester, auth);
    await _scrollTap(tester, 'Continue with Google');
    await _wait(tester, 'Demo Cook');
    await _wait(tester, 'cook@example.com');
    await _wait(tester, 'Sign out');
    expect(auth.signInCalls, 1);
  });

  testScreen('accountShowsTheLastSignInProblemAsAMutedLine', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..setLastSignInProblem('NoCredentialException (No credentials available)');
    await _show(tester, auth);
    await _wait(tester, 'Last sign-in problem: NoCredentialException (No credentials available)');
    await shot(tester, '26-account-last-sign-in-problem');
  });

  testScreen('failedSignInFromAccountNamesWhatGoogleSaid', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true)
      ..scriptedResult = AuthResultError(AuthMessages.didNotFinish('GetCredentialCancellationException (16: Account reauth failed.)'));
    await _show(tester, auth);
    await _scrollTap(tester, 'Continue with Google');
    await _wait(tester, "Sign-in didn't finish. Google said: GetCredentialCancellationException (16: Account reauth failed.)");
    await _wait(tester, 'Sign in to unlock more');
    expect(auth.signedInUser.value, isNull);
  });

  testScreen('signedInShowsDetailsSyncPlusAndSignsOut', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final FakeEntitlementService plus = FakeEntitlementService(initial: const Entitlement(source: EntitlementSource.family));
    await _show(tester, auth, sync: FakeSyncService(initial: const SyncStatusIdle()), plus: plus);
    await _wait(tester, 'Ada Lovelace');
    await _wait(tester, 'ada@example.com');
    await _wait(tester, 'Up to date');
    await _wait(tester, 'Advanced features: unlimited (family)');
    await shot(tester, '24-account-signed-in');
    await _scrollTap(tester, 'Sign out');
    await _wait(tester, 'Sign in to unlock more');
    expect(auth.signedInUser.value, isNull);
  });

  testScreen('libraryAvatarShowsInitialAndGroupsOpensAccount', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    await _show(tester, auth, start: Routes.library);
    await waitForDescription(tester, 'Signed in as Ada Lovelace');
    expect(find.text('A'), findsWidgets);
    await tester.tap(find.text('Groups').last);
    await tester.pump();
    await waitForDescription(tester, 'Account');
    await tester.tap(find.bySemanticsLabel('Account').last);
    await tester.pump();
    await _wait(tester, 'Ada Lovelace');
  });

  // ---- extra ----

  testScreen('the Sign out question names the changes still waiting', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    await _show(tester, auth, sync: FakeSyncService(initial: const SyncStatusPending(2)));
    await _wait(tester, '2 changes waiting to sync');
    await _scrollTap(tester, 'Sign out');
    await _wait(tester, "2 changes haven't uploaded yet");
    // Phase 6 prep (Fable-pass fix): another account signing in parks them for this one instead of losing them.
    expect(find.textContaining("they wait on this phone for you and are never sent to that person's account"), findsOneWidget);
    expect(find.textContaining("they're lost"), findsNothing);
    await tester.tap(find.text('Stay signed in'));
    await tester.pump();
    expect(auth.signedInUser.value, isNotNull);
    await _scrollTap(tester, 'Sign out');
    await _wait(tester, "2 changes haven't uploaded yet");
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await _wait(tester, 'Sign in to unlock more');
    expect(auth.signedInUser.value, isNull);
  });
}
