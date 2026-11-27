// Todd's change (1.0.4): "Share with friends pop-up should allow group create".
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
const int _forever = 9223372036854775807;

Future<(CloudServices, FakeGroupsRemote, Recipe)> _setUp(WidgetTester tester, {AuthUser? user = _ann}) async {
  phone(tester);
  final FakeAuthService auth = FakeAuthService(initialUser: user);
  final FakeGroupsRemote remote = FakeGroupsRemote(currentMember: () {
    final AuthUser? u = auth.signedInUser.value;
    return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
  });
  final CloudServices c = await testCloud(tester, auth: auth, groupsRemote: remote);
  final Recipe recipe = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Tomato Soup'))))!;
  return (c, remote, recipe);
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.pumpAndSettle();
  final Finder f = find.text(text).last;
  await revealCentered(tester, f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).last, text);
  await tester.pump();
}

Future<int> _queuedShares(WidgetTester tester, CloudServices c) async =>
    (await tester.runAsync(() => c.data.db.syncOutboxDao().next(50)))!
        .where((SyncOutboxEntity it) => it.collection.startsWith('groups/') && it.collection.endsWith('/recipes'))
        .length;

void main() {
  testScreen('with no group yet, Share with friends starts one and shares the recipe into it', (WidgetTester tester) async {
    final (CloudServices c, FakeGroupsRemote _, Recipe recipe) = await _setUp(tester);
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await waitForText(tester, 'Share with friends');
    await _tap(tester, 'Share with friends');
    await waitForText(tester, 'New group');
    await _type(tester, 'Supper Club');
    await _tap(tester, 'Create and share');
    await waitForText(tester, 'Invite people with the code', substring: true);
    expect(shown('Send invite'), isTrue);
    expect(await _queuedShares(tester, c), 1);
    expect(c.groups.groups.value.single.name, 'Supper Club');
  });

  testScreen('with groups, the pop-up also offers New group', (WidgetTester tester) async {
    final (CloudServices c, FakeGroupsRemote remote, Recipe recipe) = await _setUp(tester);
    remote.seedGroup(const Group('g1', 'Family', 'ann',
        members: <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner)],
        inviteCode: 'ABCD2345',
        inviteExpiresAt: _forever));
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await waitForText(tester, 'Share with Family');
    await _tap(tester, 'Share with Family');
    await waitForText(tester, 'Share with Family?');
    await _tap(tester, 'New group');
    await _type(tester, 'Neighbors');
    await _tap(tester, 'Create and share');
    await waitForText(tester, 'Invite people with the code', substring: true);
    expect(c.groups.groups.value.map((Group g) => g.name).toSet(), <String>{'Family', 'Neighbors'});
  });

  testScreen('an empty name is refused in the pop-up', (WidgetTester tester) async {
    final (CloudServices c, FakeGroupsRemote _, Recipe recipe) = await _setUp(tester);
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await waitForText(tester, 'Share with friends');
    await _tap(tester, 'Share with friends');
    await waitForText(tester, 'New group');
    await _type(tester, '   ');
    await _tap(tester, 'Create and share');
    await tester.pump();
    expect(c.groups.groups.value, isEmpty);
  });

  testScreen('signed out, there is still no share button', (WidgetTester tester) async {
    final (CloudServices c, FakeGroupsRemote _, Recipe recipe) = await _setUp(tester, user: null);
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await waitForText(tester, 'Start cooking');
    expect(shown('Share with friends'), isFalse);
  });
}
