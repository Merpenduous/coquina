// Family (2026-11-27): Settings > Family. Start a family, see yourself, invite (a code), join with a code, remove
// someone and leave. Behind kFamilyEnabled, so the screen is reached by its route here.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/agreements/agreements.dart';
import 'package:coquina/domain/family/fake_family_remote.dart';
import 'package:coquina/domain/family/family.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);

  testScreen('start a family, invite, remove someone, leave', (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await pumpApp(tester, c, start: Routes.family());
    await waitForText(tester, 'Start a family');
    await tester.tap(find.text('Start a family'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey<String>('family-name')), 'Clarks');
    await tester.tap(find.text('Save'));
    await waitForText(tester, 'Clarks');
    await waitForText(tester, 'Ann (you)');
    expect(shown('Your family shares one plan', substring: true), isTrue, reason: 'nobody has a pack yet');

    await tester.tap(find.text('Invite someone'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('family-invite-code')), findsOneWidget);
    expect(remote.invites, hasLength(1));
    await tester.tapAt(const Offset(5, 5)); // close the dialog
    await tester.pumpAndSettle();

    // Bob joins elsewhere; anyone can remove anyone.
    final String fid = remote.memberOf['ann']!;
    remote.seed(fid, 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'});
    await waitForText(tester, 'Bob');
    await tester.tap(find.byKey(const ValueKey<String>('family-remove-bob')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    await waitUntil(tester, () => !remote.memberOf.containsKey('bob'), what: 'Bob removed');

    await tester.tap(find.text('Leave the family'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave').last);
    await waitForText(tester, 'Start a family');
  });

  testScreen('join with a code (a pasted link works too); a bad code says so', (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    remote.seed('f1', 'Clarks', <String, String>{'bob': 'Bob'});
    remote.invites['ABCD2345'] = 'f1';
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await pumpApp(tester, c, start: Routes.family());
    await waitForText(tester, 'Have an invite code?');
    await tester.enterText(find.byKey(const ValueKey<String>('family-code')), 'nope');
    await tester.tap(find.text('Join'));
    await waitForText(tester, "That code doesn't look right.");
    await tester.enterText(
        find.byKey(const ValueKey<String>('family-code')), 'https://coquina.classical.coffee/family/abcd-2345');
    await tester.tap(find.text('Join'));
    await waitForText(tester, 'Ann (you)');
    expect(shown('Bob'), isTrue);
  });

  testScreen("Todd's change (1.0.32): Groups > Create a group > Family; the family card; one Join for both kinds",
      (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await tester.runAsync(() => c.agreements.record('ann', Agreement.terms));
    await pumpApp(tester, c, start: Routes.groups);
    await waitForText(tester, 'Create a group');
    await tester.tap(find.text('Create a group'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'What kind of group?');
    expect(shown('Cooking Class'), isTrue);
    expect(shown('A sign-up calendar: people pick a day to bring someone a meal.'), isTrue, reason: 'Meal Train is back');
    await tester.tap(find.text('Family'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'New family');
    await tester.enterText(find.byType(EditableText), 'Clarks');
    await tester.pump();
    await revealCentered(tester, find.text('Create'));
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    if (find.text('I agree').evaluate().isNotEmpty) {
      await tester.tap(find.text('I agree')); // 1.0.13 (UGC): the Terms of Use once
      await tester.pumpAndSettle();
    }
    await waitUntil(tester, () => remote.memberOf['ann'] != null, what: 'family created');
    await waitForText(tester, 'Your family');
    expect(find.byKey(const ValueKey<String>('family-card')), findsOneWidget);

    // Already in a family: the Family kind says so.
    await tester.tap(find.text('Create a group'));
    await tester.pumpAndSettle();
    await waitForText(tester, "You're already in a family.");

    await tester.tap(find.bySemanticsLabel('Cancel').first);
    await tester.pumpAndSettle();
    // The card opens the family page.
    await revealCentered(tester, find.byKey(const ValueKey<String>('family-card')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('family-card')));
    await waitForText(tester, 'Invite someone');
  });

  testScreen("Todd's change (1.0.32): Groups' Join with a code takes a family invite too", (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    remote.seed('f1', 'Clarks', <String, String>{'bob': 'Bob'});
    remote.invites['ABCD2345'] = 'f1';
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await tester.runAsync(() => c.agreements.record('ann', Agreement.terms));
    await pumpApp(tester, c, start: Routes.groups);
    await waitForText(tester, 'Join with a code');
    await tester.tap(find.text('Join with a code').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'abcd 2345');
    await tester.pump();
    await revealCentered(tester, find.text('Join').last);
    await tester.tap(find.text('Join').last);
    await tester.pumpAndSettle();
    if (find.text('I agree').evaluate().isNotEmpty) {
      await tester.tap(find.text('I agree'));
      await tester.pumpAndSettle();
    }
    await waitForText(tester, 'You joined Clarks.');
    expect(remote.memberOf['ann'], 'f1');
    await waitForText(tester, 'Your family');
  });

  // Todd's queue (after 1.0.41): the Family screen lists every family, each with its own Leave; tap one to show it.
  testScreen('several families: listed with Showing now, tap to switch, Leave one, Just me keeps the list',
      (WidgetTester tester) async {
    phone(tester);
    final FakeFamilyRemote remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'});
    remote.seed('f2', 'Smiths', <String, String>{'ann': 'Ann', 'cat': 'Cat'}); // current: the last one joined
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: ann), familyRemote: remote);
    await pumpApp(tester, c, start: Routes.family());
    await waitForText(tester, 'Your families');
    expect(find.byKey(const ValueKey<String>('family-choice-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('family-choice-f2')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('family-choice-f2')), matching: find.text('Showing now')),
        findsOneWidget);
    expect(shown('Cat'), isTrue, reason: "the current family's people");

    await tester.tap(find.byKey(const ValueKey<String>('family-choice-f1')));
    await waitUntil(tester, () => remote.memberOf['ann'] == 'f1', what: 'switched to Clarks');
    await waitForText(tester, 'Bob');
    expect(find.descendant(of: find.byKey(const ValueKey<String>('family-choice-f1')), matching: find.text('Showing now')),
        findsOneWidget);

    // Leave the one not showing: Clarks stays current, and with one family left the list goes away.
    await tester.tap(find.byKey(const ValueKey<String>('family-leave-f2')));
    await tester.pumpAndSettle();
    expect(shown('your other families stay as they are', substring: true), isTrue);
    await tester.tap(find.text('Leave').last);
    await waitUntil(tester, () => !(remote.families['f2']?.members.any((FamilyMember m) => m.uid == 'ann') ?? false),
        what: 'left Smiths');
    expect(remote.memberOf['ann'], 'f1');
    await waitUntil(tester, () => find.byKey(const ValueKey<String>('family-list')).evaluate().isEmpty,
        what: 'one family showing: no list');
    expect(shown('Bob'), isTrue);

    // Just me: the start/join page, with the family still listed to come back to.
    await tester.runAsync(() => c.family!.switchTo(null));
    await waitForText(tester, 'Start a family');
    expect(find.byKey(const ValueKey<String>('family-choice-f1')), findsOneWidget);
    expect(shown('Showing your own plan and list', substring: true), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('family-choice-f1')));
    await waitForText(tester, 'Bob');
  });
}
