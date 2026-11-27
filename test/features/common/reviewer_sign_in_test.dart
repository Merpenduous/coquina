// Todd's change (1.0.23): the "Reviewer sign-in" link on first run and the signed-out Account card. Small and muted,
// below the real sign-in buttons; it opens an email + password form that only signs in (no sign-up, no reset), shows
// a fixed message per failure, and after a success the account is an ordinary one (Settings, Sign out).
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/common/google_sign_in_button.dart';
import 'package:coquina/features/common/reviewer_sign_in.dart';
import 'package:coquina/features/firstrun/welcome_screen.dart';
import 'package:coquina/features/shell/app_router.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const ({String email, String password}) _cred = (email: 'review@example.com', password: 'Review-pass-1');

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<void> _tapText(WidgetTester tester, String text) async {
  final Finder f = find.text(text).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
  await tester.pump();
}

Future<void> _account(WidgetTester tester, FakeAuthService auth) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, auth: auth);
  await pumpApp(tester, c, start: Routes.account);
  await _wait(tester, 'Sign in to unlock more');
}

Future<void> _openForm(WidgetTester tester) async {
  await _tapText(tester, reviewerSignInLabel);
  await _wait(tester, 'For app review');
}

Future<void> _fill(WidgetTester tester, String email, String password) async {
  await tester.enterText(find.byKey(const ValueKey<String>('reviewer-email')), email);
  await tester.enterText(find.byKey(const ValueKey<String>('reviewer-password')), password);
  await tester.pump();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, 'Sign in'));
  await tester.pump();
  await tester.pump();
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('the link sits below Continue with Google, small and muted', (WidgetTester tester) async {
    await _account(tester, FakeAuthService());
    final Finder link = find.widgetWithText(TextButton, reviewerSignInLabel);
    expect(link, findsOneWidget);
    await tester.ensureVisible(link);
    await tester.pump();
    final Finder google = find.text(continueWithGoogle);
    expect(tester.getTopLeft(link).dy, greaterThan(tester.getTopLeft(google).dy));
    final Text label = tester.widget<Text>(find.text(reviewerSignInLabel));
    final Text googleLabel = tester.widget<Text>(google);
    final double small = label.style!.fontSize!;
    final double big = googleLabel.style?.fontSize ?? DefaultTextStyle.of(tester.element(google)).style.fontSize!;
    expect(small, lessThan(big));
    final ColorScheme scheme = Theme.of(tester.element(link)).colorScheme;
    expect(label.style!.color, scheme.onSurfaceVariant);
    expect(tester.getSize(link).height, greaterThanOrEqualTo(48), reason: 'still a full tap target');
  });

  testScreen('the form only signs in: no sign-up, reset or create-account controls', (WidgetTester tester) async {
    await _account(tester, FakeAuthService());
    await _openForm(tester);
    expect(find.byType(TextField), findsNWidgets(2));
    for (final String word in <String>['sign up', 'create', 'forgot', 'reset', 'register', 'new account']) {
      expect(textOnScreen(word, substring: true, ignoreCase: true), findsNothing, reason: word);
    }
    final TextField password = tester.widget<TextField>(find.byKey(const ValueKey<String>('reviewer-password')));
    expect(password.obscureText, isTrue);
    // Nothing to send until both are filled.
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Sign in')).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(ReviewerSignInDialog), findsNothing);
  });

  testScreen('submits exactly what was typed; success closes the form and Settings shows the account', (
    WidgetTester tester,
  ) async {
    final FakeAuthService auth = FakeAuthService()..reviewerCredential = _cred;
    await _account(tester, auth);
    await _openForm(tester);
    await _fill(tester, ' ${_cred.email} ', _cred.password);
    await _submit(tester);
    await _wait(tester, 'Sign out');
    expect(auth.emailSignInCalls.single, (_cred.email, _cred.password));
    expect(auth.signInCalls, 0, reason: 'Google was not asked');
    expect(find.byType(ReviewerSignInDialog), findsNothing);
    // No display name: the profile card says "Signed in" and shows the email, without crashing.
    await _wait(tester, 'Signed in');
    await _wait(tester, _cred.email);
    expect(find.text(reviewerSignInLabel), findsNothing, reason: 'signed in: no sign-in links');
    await _tapText(tester, 'Sign out');
    await _wait(tester, 'Sign in to unlock more');
    expect(auth.signedInUser.value, isNull);
    expect(find.text(reviewerSignInLabel), findsOneWidget);
  });

  testScreen('each failure shows its own plain message and the form stays open', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService()..reviewerCredential = _cred;
    await _account(tester, auth);
    await _openForm(tester);
    for (final String message in <String>[
      EmailSignInMessages.noMatch,
      EmailSignInMessages.badEmail,
      EmailSignInMessages.tooManyTries,
      EmailSignInMessages.offline,
      EmailSignInMessages.disabled,
      EmailSignInMessages.generic,
    ]) {
      auth.scriptedEmailResult = AuthResultError(message);
      await _fill(tester, _cred.email, 'wrong-${message.length}');
      await _submit(tester);
      await _wait(tester, message);
      expect(find.byType(ReviewerSignInDialog), findsOneWidget);
      expect(auth.signedInUser.value, isNull);
      // The password field is obscured, and no label or message repeats it.
      expect(
        find.byWidgetPredicate((Widget w) => w is Text && (w.data ?? '').contains('wrong-${message.length}')),
        findsNothing,
        reason: 'password never shown',
      );
    }
    // The real credential check of the fake: a wrong password does not match.
    auth.scriptedEmailResult = null;
    await _fill(tester, _cred.email, 'nope');
    await _submit(tester);
    await _wait(tester, EmailSignInMessages.noMatch);
  });

  testScreen('not set up in this build says so', (WidgetTester tester) async {
    await _account(tester, FakeAuthService());
    await _openForm(tester);
    await _fill(tester, 'a@b.co', 'x');
    await _submit(tester);
    await _wait(tester, EmailSignInMessages.notSetUp);
  });

  testScreen('first run: the link is under Skip for now, and a success moves on', (WidgetTester tester) async {
    phone(tester);
    final FakeAuthService auth = FakeAuthService()..reviewerCredential = _cred;
    final CloudServices c = await testCloud(tester, starterDone: false, firstRunDone: false, auth: auth);
    final bool done = (await tester.runAsync(() => c.data.settings.firstRunDone.first))!;
    await pumpApp(tester, c, start: startLocation(firstRunDone: done));
    await _wait(tester, 'Get started');
    await _tapText(tester, 'Get started');
    await _wait(tester, signInHeadline);
    final Finder link = find.widgetWithText(TextButton, reviewerSignInLabel);
    expect(link, findsOneWidget);
    expect(tester.getTopLeft(link).dy, greaterThan(tester.getTopLeft(find.text('Skip for now')).dy));
    await _openForm(tester);
    await _fill(tester, _cred.email, _cred.password);
    await _submit(tester);
    await _wait(tester, 'Stock your spice rack');
    expect(auth.signedInUser.value?.email, _cred.email);
  });
}
