// Twins of the Kotlin FirstRunTest (app/src/test/.../FirstRunTest.kt, 9 tests): welcome -> skip sign-in -> herb & spice
// starter -> 3 samples -> Library, and only once; the sign-in step's outcomes. Kotlin's activity back press is
// binding.handlePopRoute(); its StateRestorationTester is Flutter's restartAndRestore (the step is restorable).
// Goldens 20-firstrun-welcome, 21-firstrun-signin, 22-firstrun-samples, 25-firstrun-signin-problem.
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/google_sign_in_button.dart';
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/firstrun/welcome_screen.dart';
import 'package:coquina/features/shell/app_router.dart';
import 'package:coquina/services/auth/auth_messages.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/contrast.dart';
import '../support/goldens.dart';
import '../support/harness.dart';

/// Kotlin `launch(container)`: a null start, so the app decides from settings exactly like a real launch.
Future<void> _launch(WidgetTester tester, CloudServices c) async {
  final bool done = (await tester.runAsync(() => c.data.settings.firstRunDone.first))!;
  await pumpApp(tester, c, start: startLocation(firstRunDone: done));
}

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

bool _noText(String text) => !shown(text, substring: true, ignoreCase: true);

/// Kotlin `onNodeWithText(text, substring = true, ignoreCase = true).performClick()`.
Future<void> _click(WidgetTester tester, String text) async {
  final Finder f = textOnScreen(text, substring: true, ignoreCase: true).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
}

Future<CloudServices> _fresh(WidgetTester tester, {AuthService? auth}) =>
    testCloud(tester, starterDone: false, firstRunDone: false, auth: auth);

Future<void> _openSignInStep(WidgetTester tester, CloudServices c) async {
  phone(tester);
  await _launch(tester, c);
  await _wait(tester, 'Get started');
  await _click(tester, 'Get started');
  await _wait(tester, signInHeadline);
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('fullFlowSeedsThreeSamplesAndRunsOnlyOnce', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await _fresh(tester);
    // App start must not seed on its own while first run is pending.
    await tester.runAsync(c.data.seedIfNeeded);
    expect(await tester.runAsync(c.data.recipes.count), 0);

    await _launch(tester, c);
    await _wait(tester, 'Latin for kitchen');
    await shot(tester, '20-firstrun-welcome');
    await _click(tester, 'Get started');

    await _wait(tester, 'Cook with family and friends');
    expect(_noText('Bring your family along'), isTrue);
    expect(find.text(continueWithGoogle), findsOneWidget);
    await shot(tester, '21-firstrun-signin');
    await _click(tester, 'Skip for now');

    // The real herb & spice starter, three pages.
    await _wait(tester, 'Stock your spice rack');
    await _click(tester, 'Next: pantry staples');
    await _wait(tester, 'Next: fridge');
    await _click(tester, 'Next: fridge');
    await _wait(tester, 'to my pantry');
    await _click(tester, 'to my pantry');

    await _wait(tester, 'Here are 3 recipes to get you started');
    for (final Recipe it in SampleRecipes.starters()) {
      await _wait(tester, it.title);
    }
    await tester.pump(const Duration(milliseconds: 300)); // the button's enable animation
    await shot(tester, '22-firstrun-samples');
    await _click(tester, 'Open my recipe box');
    await waitForDescription(tester, 'Recipes');

    await tester.runAsync(() async {
      expect(await c.data.settings.firstRunDone.first, isTrue);
      expect(await c.data.settings.starterDone.first, isTrue);
      expect(await c.data.recipes.count(), 3);
      expect((await c.data.pantry.all()).isNotEmpty, isTrue, reason: 'starter filled the pantry');
    });
    await _wait(tester, 'Roasted Tomato Basil Soup');

    // Relaunch: straight to Library, no welcome, no re-seed.
    await tester.pumpWidget(const SizedBox.shrink());
    await _launch(tester, c);
    await waitForDescription(tester, 'Recipes');
    expect(find.text('Get started'), findsNothing);
    await tester.runAsync(() async {
      await c.data.seedIfNeeded();
      await c.data.seedFirstRunSamples();
      expect(await c.data.recipes.count(), 3);
    });
  });

  testScreen('deletedSamplesAreNeverReseeded', (WidgetTester tester) async {
    final CloudServices c = await _fresh(tester);
    await tester.runAsync(() async {
      expect((await c.data.seedFirstRunSamples()).length, 3);
      expect(await c.data.recipes.count(), 3);
      for (final Recipe it in SampleRecipes.starters()) {
        await c.data.recipes.delete(it.id);
      }
      await c.data.settings.setFirstRunDone(true);
      await c.data.seedIfNeeded();
      await c.data.seedFirstRunSamples();
      expect(await c.data.recipes.count(), 0);
    });
  });

  // ------------------------------------------------------------------------------------- sign-in step (0.2.2)

  testScreen('headingIsCookWithFamilyAndFriends', (WidgetTester tester) async {
    expect(signInHeadline, 'Cook with family and friends');
    await _openSignInStep(tester, await _fresh(tester));
    expect(textOnScreen('Cook with family and friends', ignoreCase: true), findsOneWidget);
    expect(_noText('Bring your family along'), isTrue);
  });

  testScreen('successfulSignInAdvancesToTheStarter', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true);
    await _openSignInStep(tester, await _fresh(tester, auth: auth));
    await _click(tester, 'Continue with Google');
    await _wait(tester, 'Stock your spice rack');
    expect(auth.signInCalls, 1);
    expect(auth.signedInUser.value, auth.demoUser);
  });

  testScreen('googleFailingFastShowsWhatGoogleSaidAndStays', (WidgetTester tester) async {
    const String code = 'GetCredentialCancellationException (16: Account reauth failed.)';
    final FakeAuthService auth = FakeAuthService(signInAllowed: true)
      ..scriptedResult = AuthResultError(AuthMessages.didNotFinish(code))
      ..scriptedProblem = code;
    await _openSignInStep(tester, await _fresh(tester, auth: auth));
    await _click(tester, 'Continue with Google');
    await _wait(tester, "Sign-in didn't finish. Google said: $code");
    expect(_noText(lastSignInProblemPrefix), isTrue, reason: 'the muted line is not repeated under the same warning');
    expect(textOnScreen(signInHeadline, ignoreCase: true), findsOneWidget);
    await shot(tester, '25-firstrun-signin-problem');

    // Back to Welcome and in again: the warning is gone, the muted "last problem" line stays.
    await _back(tester);
    await _wait(tester, 'Get started');
    await _click(tester, 'Get started');
    await _wait(tester, lastSignInProblemPrefix + code);
    expect(_noText("Sign-in didn't finish"), isTrue);
  });

  testScreen('aRealCancelSaysNothing', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true)..scriptedResult = const AuthResultCancelled();
    await _openSignInStep(tester, await _fresh(tester, auth: auth));
    await _click(tester, 'Continue with Google');
    await waitUntil(tester, () => auth.signInCalls == 1, what: 'one sign-in call');
    await tester.pump();
    expect(_noText("Sign-in didn't"), isTrue);
    expect(_noText(lastSignInProblemPrefix), isTrue);
    expect(find.text(continueWithGoogle), findsOneWidget);
    expect(textOnScreen(signInHeadline, ignoreCase: true), findsOneWidget);
  });

  testScreen('signInThatLandsAfterRecreationStillAdvances', (WidgetTester tester) async {
    phone(tester);
    final FakeAuthService auth = FakeAuthService(signInAllowed: true);
    final CloudServices c = await _fresh(tester, auth: auth);
    await pumpScreen(tester, c, WelcomeScreen(onDone: () {}), restorationScopeId: 'app');
    await _wait(tester, 'Get started');
    await _click(tester, 'Get started');
    await _wait(tester, signInHeadline);

    // Recreated (rotation / process death): saved state comes back, the button's future does not.
    await tester.restartAndRestore();
    await _wait(tester, signInHeadline);
    // Firebase finishes the sign-in anyway: the step follows the auth state and moves on by itself.
    auth.setUser(auth.demoUser);
    await _wait(tester, 'Stock your spice rack');
  });

  testScreen('backFromTheStarterWhileSignedInStaysOnSignIn', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(signInAllowed: true);
    await _openSignInStep(tester, await _fresh(tester, auth: auth));
    await _click(tester, 'Continue with Google');
    await _wait(tester, 'Stock your spice rack');
    expect(described('Close'), isTrue);
    await _back(tester);
    await _wait(tester, 'Signed in as Demo Cook');
    await tester.pump();
    expect(_noText('Stock your spice rack'), isTrue, reason: 'not bounced forward again');
  });

  testScreen('backFromSignInReturnsToWelcomeAndStarterCloseStillReachesSamples', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await _fresh(tester);
    await _launch(tester, c);
    await _wait(tester, 'Get started');
    await _click(tester, 'Get started');
    await _wait(tester, 'Skip for now');
    await _back(tester);
    await _wait(tester, 'Get started');
    await _click(tester, 'Get started');
    await _click(tester, 'Skip for now');
    await waitForDescription(tester, 'Close');
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    await _wait(tester, 'Here are 3 recipes');
    await tester.runAsync(() async {
      // 0.2.3: closing the starter no longer hides the Pantry's "Stock your spice rack" card for good.
      expect(await c.data.settings.starterDone.first, isFalse);
      expect((await c.data.pantry.all()).isEmpty, isTrue, reason: 'pantry untouched when the starter is closed');
      expect(await c.data.settings.firstRunDone.first, isFalse);
    });
  });

  // ---- extra: the Fable-pass fix (WelcomeScreen contrast) ----

  test('the promise and the Feedback label sit on a band that gives white text AA contrast', () {
    const Color tomato = Color(0xFFF0493E);
    final Color band = Color.alphaBlend(welcomeTextBand, tomato);
    expect(contrastRatio(Colors.white, tomato), lessThan(4.5)); // the leftover: 3.67:1
    expect(contrastRatio(Colors.white, tomato), greaterThanOrEqualTo(3.0)); // enough for "COQUINA" (large text)
    expect(contrastRatio(Colors.white, band), greaterThanOrEqualTo(4.5));
  });

  testScreen('the promise is drawn on the darker band', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await _fresh(tester);
    await _launch(tester, c);
    await _wait(tester, firstRunPromise);
    final Container band = tester.widget<Container>(
        find.ancestor(of: find.text(firstRunPromise), matching: find.byType(Container)).first);
    expect((band.decoration! as ShapeDecoration).color, welcomeTextBand);
    expect(FeedbackButtonFill.maybeOf(tester.element(find.text('Feedback'))), welcomeTextBand);
    // Todd's change (1.0.25): "Lose the white circle around the feedback pill": no outline anywhere.
    final Material pill = tester.widget<Material>(
        find.ancestor(of: find.text('Feedback'), matching: find.byType(Material)).first);
    expect(pill.shape, isA<StadiumBorder>());
    expect((pill.shape! as StadiumBorder).side, BorderSide.none);
  });
}
