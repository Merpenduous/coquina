// Family (2026-11-27): on the Plan, "Sounds good" wishes from the family show with Add to a day / Not this time, and a
// family member's recipe that isn't in your box opens from the family's copy (Save a copy to My box).
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/family/fake_family_remote.dart';
import 'package:coquina/domain/family/family.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);

  testScreen("wishes on the Plan; a family member's recipe opens from the family's copy", (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann')..entitled = true;
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'}, isEntitled: true);
    await remote.putRecipe('f1', const FamilyRecipe(id: 'bobs-chili', title: 'Bob Chili',
        ingredients: <String>['2 cups beans'], steps: <String>['Simmer.'], sharedBy: 'bob'));
    await remote.putWish('f1', const MealWish(id: 'w1', recipeId: 'bobs-chili', title: 'Bob Chili', wishedBy: 'bob',
        wishedByName: 'Bob', wishedAt: 1));
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await waitUntil(tester, () => c.family!.routed.value == 'f1', what: 'routed to the family');
    // On this week's Monday, the Plan's first row: "today" put it on Sunday, the last row, out of reach of the scroll
    // below, so the test failed every Sunday (CI, 2026-11-29).
    final DateTime now = DateTime.now();
    final int monday = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(1970)).inDays - (now.weekday - 1);
    await tester.runAsync(() => c.data.plan.upsert(PlanEntry('p1', monday, PlanKind.recipe, 'Bob Chili', recipeId: 'bobs-chili')));

    await pumpApp(tester, c, start: Routes.plan);
    await waitForText(tester, 'Sounds good');
    expect(find.byKey(const ValueKey<String>('wish-w1')), findsOneWidget);
    expect(shown('Add to a day'), isTrue);

    // The planned meal is Bob's recipe: it opens from the family's copy.
    // Scroll until the planned meal is built, if the wishes push Monday's row off screen (the wish is the other one).
    for (int i = 0; i < 12 && find.text('Bob Chili').evaluate().length < 2; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -250));
      await tester.pumpAndSettle();
    }
    expect(find.text('Bob Chili'), findsNWidgets(2), reason: 'the wish and the planned meal');
    final Finder card = find.text('Bob Chili').last;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await waitForText(tester, 'Save a copy to My box');
    expect(shown('2 cups beans', substring: true), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('family-recipe-save')));
    await waitUntilAsync(tester, () async => (await c.data.recipes.observeBox().first).any((Recipe r) => r.title == 'Bob Chili'),
        what: 'saved to my box');
  });

  // Todd's change (1.0.43): "a toggle to go between family and me, basically moving in and out of a profile".
  testScreen('Me | family toggle on the Plan moves out of the family and back in', (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann')..entitled = true;
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'}, isEntitled: true);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await waitUntil(tester, () => c.family!.routed.value == 'f1', what: 'routed to the family');
    await pumpApp(tester, c, start: Routes.plan);
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('family-toggle-me')).evaluate().isNotEmpty,
        what: 'the toggle');
    expect(find.descendant(of: find.byKey(const ValueKey<String>('family-toggle-family')), matching: find.text('Clarks')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('family-toggle-me')));
    await waitUntil(tester, () => remote.memberOf['ann'] == null, what: 'moved to Me');
    await waitUntil(tester, () => c.family!.routed.value == null, what: 'own plan and list');
    expect(find.descendant(of: find.byKey(const ValueKey<String>('family-toggle-family')), matching: find.text('Clarks')),
        findsOneWidget, reason: 'the family side still names the family to go back to');

    await tester.tap(find.byKey(const ValueKey<String>('family-toggle-family')));
    await waitUntil(tester, () => remote.memberOf['ann'] == 'f1', what: 'back in the family');
    await waitUntil(tester, () => c.family!.routed.value == 'f1', what: "the family's plan and list");
  });
}
