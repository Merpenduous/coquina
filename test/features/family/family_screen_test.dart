// Family (2026-11-27): Settings > Family. Start a family, see yourself, invite (a code), join with a code, remove
// someone and leave. Behind kFamilyEnabled, so the screen is reached by its route here.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/family/fake_family_remote.dart';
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
}
