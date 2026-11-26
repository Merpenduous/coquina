// Twins of the Kotlin M2NavTest (app/src/test/.../M2NavTest.kt, 3 tests): first-run start decision, Account entry,
// every stub route renders. Phase 5e un-skipped the two that waited on the Welcome and Account screens.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/features/shell/app_router.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  testScreen('firstRunShowsWelcomeThenLibrary', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, firstRunDone: false);
    // Kotlin show(c): RecipeNavHost decides the start from settings.
    final bool done = (await tester.runAsync(() => c.data.settings.firstRunDone.first))!;
    await pumpApp(tester, c, start: startLocation(firstRunDone: done));
    await waitForText(tester, 'Latin for kitchen', substring: true, ignoreCase: true);
    await _tap(tester, 'Get started');
    await waitForText(tester, 'Skip for now', substring: true, ignoreCase: true);
    await _tap(tester, 'Skip for now');
    await waitForDescription(tester, 'Close');
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump();
    await waitForText(tester, 'Here are 3 recipes', substring: true, ignoreCase: true);
    await _tap(tester, 'Meijer');
    await _tap(tester, 'Open my recipe box');
    await waitForDescription(tester, 'Recipes');
    expect(await tester.runAsync(() => c.data.settings.firstRunDone.first), isTrue);
    expect(await tester.runAsync(() => c.data.settings.storePreference.first), GroceryStorePreference.meijer);
    // Tabs still work once the FirstRun start destination has been popped.
    await _tap(tester, 'Plan');
    await _tap(tester, 'Recipes');
    await waitForDescription(tester, 'Recipes');
  });

  testScreen('firstRunDoneStartsOnLibraryAndAvatarOpensAccount', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c, start: startLocation(firstRunDone: true));
    await waitForDescription(tester, 'Not signed in');
    await tester.tap(find.bySemanticsLabel('Not signed in'));
    await tester.pump();
    await waitForText(tester, 'Continue with Google', substring: true, ignoreCase: true);
    await _tap(tester, 'Continue with Google');
    await waitForText(tester, 'Google sign-in is being set up', substring: true, ignoreCase: true);
  });

  testScreen('everyStubRouteRenders', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final List<(String, String)> routes = <(String, String)>[
      (Routes.plus, 'Advanced features'),
      (Routes.advancedDemo, 'Example'),
      (Routes.mealTrains, 'Meal trains'),
      (Routes.mealTrainDetail('t1'), 'Meal train'),
      (Routes.mealTrainCreate(), 'New meal train'),
      (Routes.mealTrainSummary('t1'), 'Summary'),
      (Routes.shopMode, 'Shop the list'),
      (Routes.account, 'Settings'),
    ];
    for (final (String route, String title) in routes) {
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpApp(tester, c, start: route);
      await waitForText(tester, title, substring: true, ignoreCase: true);
    }
  });

  // ---- extra ----

  testScreen('the start destination follows firstRunDone', (WidgetTester tester) async {
    expect(startLocation(firstRunDone: true), Routes.library);
    expect(startLocation(firstRunDone: false), Routes.firstRun);
  });

  testScreen('the avatar and the gear open Settings', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c);
    await waitForDescription(tester, 'Not signed in');
    await tester.tap(find.bySemanticsLabel('Not signed in'));
    await waitForText(tester, 'SETTINGS');
    await tester.tap(find.bySemanticsLabel('Back'));
    await waitForDescription(tester, 'Settings');
    await tester.tap(find.bySemanticsLabel('Settings'));
    await waitForText(tester, 'SETTINGS');
  });
}

/// Kotlin `onNodeWithText(text, useUnmergedTree = true).performScrollTo().performClick()`.
Future<void> _tap(WidgetTester tester, String text) async {
  final Finder f = find.text(text).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}
