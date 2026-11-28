// Twins of the Kotlin GroupsScreenTest (app/src/test/.../GroupsScreenTest.kt): signed-out explanation, create, join by
// code, share from the recipe page, vote in the group box. Plus tests for the Phase 5d Fable-pass fixes (share is
// confirmed and can be undone, the average shown apart from your vote, a missing group recipe, US spelling).
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/design/components.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/common/feature_flags.dart';
import 'package:coquina/features/groups/group_recipe_screen.dart';
import 'package:coquina/features/groups/group_vote_row.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
const int _forever = 9223372036854775807; // Kotlin Long.MAX_VALUE

Group _family({String owner = 'ann', List<GroupMember>? members}) => Group('g1', 'Family', owner,
    members: members ?? const <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner)],
    inviteCode: 'ABCD2345',
    inviteExpiresAt: _forever);

Future<(CloudServices, FakeGroupsRemote)> _container(WidgetTester tester, AuthUser? user) async {
  final FakeAuthService auth = FakeAuthService(initialUser: user);
  final FakeGroupsRemote remote = FakeGroupsRemote(currentMember: () {
    final AuthUser? u = auth.signedInUser.value;
    return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
  });
  final CloudServices c = await testCloud(tester, auth: auth, groupsRemote: remote);
  return (c, remote);
}

Future<void> _waitFor(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<void> _click(WidgetTester tester, String text) async {
  final Finder f = find.text(text).first;
  await revealCentered(tester, f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<List<SyncOutboxEntity>> _outbox(WidgetTester tester, CloudServices c) async =>
    (await tester.runAsync(() => c.data.db.syncOutboxDao().next(10)))!;

/// 1.0.13 (UGC): the Terms of Use dialog, agreed to.
Future<void> _agreeToTerms(WidgetTester tester) async {
  await waitForText(tester, 'I agree');
  await tester.tap(find.text('I agree'));
  await tester.pumpAndSettle();
}

void main() {
  testScreen('signedOutExplainsSignInAndKeepsMealTrains', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, _) = await _container(tester, null);
    await pumpApp(tester, c, start: Routes.groups);
    await _waitFor(tester, 'Groups need you to sign in');
    await _waitFor(tester, 'Continue with Google');
    // Todd's change (1.0.2): "Drop meal train for now". With kMealTrainsEnabled off the Groups screen offers no meal
    // train (Kotlin's twin waited for "Start a meal train"); with it back on, this is Kotlin's expectation again.
    if (kMealTrainsEnabled) {
      await _waitFor(tester, 'Start a meal train');
    } else {
      expect(shown('Start a meal train'), isFalse);
      expect(shown('Meal trains'), isFalse);
    }
    expect(shown('Create a group'), isFalse);
  });

  testScreen('createAGroupShowsTheInviteCode', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    await pumpApp(tester, c, start: Routes.groups);
    await _waitFor(tester, 'Create a group');
    await _click(tester, 'Create a group');
    // Todd's change (1.0.32): first the kind (Family, Cooking Class, Meal Train).
    await _waitFor(tester, 'What kind of group?');
    await _click(tester, 'Cooking Class');
    await _waitFor(tester, 'New cooking class');
    await tester.enterText(find.byType(EditableText), 'Family');
    await tester.pump();
    await _click(tester, 'Create');
    await _agreeToTerms(tester); // 1.0.13 (UGC): once, before the first group create / join
    await _waitFor(tester, 'Invite code');
    final Group g = remote.allGroups().single;
    expect(g.name, 'Family');
    expect(g.ownerUid, 'ann');
    await _waitFor(tester, g.inviteCode!.substring(0, 4));
    await _waitFor(tester, 'Share invite');
    await _waitFor(tester, 'Ann (you)');
    await _waitFor(tester, 'Delete group'); // owner, alone
  });

  testScreen('joinWithATypedCode', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(const Group('g7', 'Supper Club', 'zed',
        members: <GroupMember>[GroupMember('zed', 'Zed', role: GroupRole.owner)],
        inviteCode: 'HJKM2345',
        inviteExpiresAt: _forever));
    await pumpApp(tester, c, start: Routes.groups);
    await _waitFor(tester, 'Join with a code');
    await _click(tester, 'Join with a code');
    await _waitFor(tester, 'Join a group');
    await tester.enterText(find.byType(EditableText), 'nope');
    await tester.pump();
    await _click(tester, 'Join');
    await _agreeToTerms(tester); // 1.0.13 (UGC): once, before the first group create / join
    await _waitFor(tester, "doesn't look right");
    await tester.enterText(find.byType(EditableText), 'hjkm 2345');
    await tester.pump();
    await _click(tester, 'Join');
    await _waitFor(tester, 'You joined "Supper Club"');
    await _waitFor(tester, '2 members');
    expect(remote.group('g7')!.isMember('ann'), isTrue);
  });

  // Feedback syz3YiYaQNFzoDTlE0xQ: share recipes from the group's own page (several at once).
  testScreen('Share recipes on the group page shares the ones picked, and leaves out what is already there',
      (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    final Recipe soup = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Tomato Soup'))))!;
    await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Apple Pie')));
    final Recipe there = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Bean Chili'))))!;
    remote.putRecipe(GroupRecipe('g1', there.copyWith(boxId: 'g1'), 'ann', ownerName: 'Ann', sharedAt: 0));
    await pumpApp(tester, c, start: Routes.groupDetail('g1'));
    await _waitFor(tester, 'Share recipes');
    await revealCentered(tester, find.byKey(const ValueKey<String>('group-share-recipes')));
    await tester.tap(find.byKey(const ValueKey<String>('group-share-recipes')));
    await _waitFor(tester, 'Share with Family');
    expect(find.byKey(ValueKey<String>('share-${there.id}')), findsNothing, reason: 'already in the group');
    await tester.tap(find.byKey(ValueKey<String>('share-${soup.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('share-picked')));
    await _waitFor(tester, 'Shared 1 recipe with "Family"');
    final List<SyncOutboxEntity> out = await _outbox(tester, c);
    expect(out.where((SyncOutboxEntity it) => it.collection == 'groups/g1/recipes').map((SyncOutboxEntity it) => it.docId),
        <String>[soup.id]);
  });

  // App 1.0.43 (feedback rn6tEHKwllnbVmHG5yrd): invites come through the app.
  testScreen('an in-app invite shows in Groups; Join makes you a member and clears it; No thanks clears it',
      (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family(owner: 'bob', members: const <GroupMember>[GroupMember('bob', 'Bob', role: GroupRole.owner)]));
    remote.seedGroup(Group('g2', 'Book Club', 'cat',
        members: const <GroupMember>[GroupMember('cat', 'Cat', role: GroupRole.owner)],
        inviteCode: 'QRST6789', inviteExpiresAt: _forever));
    remote.putInvite('ann', const GroupInvite('ann_g1', 'g1', 'Family', 'Bob', 'ABCD2345'));
    remote.putInvite('ann', const GroupInvite('ann_g2', 'g2', 'Book Club', 'Cat', 'QRST6789'));
    remote.putInvite('zed', const GroupInvite('zed_g1', 'g1', 'Family', 'Bob', 'ABCD2345'));
    await pumpApp(tester, c, start: Routes.groups);
    await _waitFor(tester, 'Bob invited you to Family');
    expect(shown('Cat invited you to Book Club'), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('group-invite-join-ann_g1')));
    await _waitFor(tester, 'You joined "Family"');
    expect(remote.inbox.containsKey('ann_g1'), isFalse);
    await waitGone(tester, 'Bob invited you to Family');
    await tester.tap(find.byKey(const ValueKey<String>('group-invite-no-ann_g2')));
    await waitGone(tester, 'Cat invited you to Book Club');
    expect(remote.inbox.keys, <String>['zed_g1'], reason: "someone else's invite is untouched");
  });

  testScreen('Invite someone you know lists people from your other groups (not this group) and sends the invite',
      (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family(members: const <GroupMember>[
      GroupMember('ann', 'Ann', role: GroupRole.owner),
      GroupMember('dee', 'Dee'),
    ]));
    remote.seedGroup(Group('g2', 'Book Club', 'cat',
        members: const <GroupMember>[
          GroupMember('cat', 'Cat', role: GroupRole.owner),
          GroupMember('ann', 'Ann'),
          GroupMember('dee', 'Dee'),
        ],
        inviteCode: 'QRST6789', inviteExpiresAt: _forever));
    await pumpApp(tester, c, start: Routes.groupDetail('g1'));
    await _waitFor(tester, 'Invite someone you know');
    await revealCentered(tester, find.byKey(const ValueKey<String>('group-invite-known')));
    await tester.tap(find.byKey(const ValueKey<String>('group-invite-known')));
    await _waitFor(tester, 'Invite to Family');
    expect(find.byKey(const ValueKey<String>('invite-cat')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('invite-dee')), findsNothing, reason: 'already in Family');
    expect(find.byKey(const ValueKey<String>('invite-ann')), findsNothing, reason: 'not yourself');
    await tester.tap(find.byKey(const ValueKey<String>('invite-cat')));
    await _waitFor(tester, 'Invited Cat');
    expect(remote.sentInvites, <(String, String)>[('g1', 'cat')]);
  });

  testScreen('shareFromDetailThenVoteInTheGroupBox', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    final Recipe recipe = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Tomato Soup'))))!;
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await _waitFor(tester, 'Share with Family');
    await _click(tester, 'Share with Family');
    // Fable-pass fix: Kotlin shared on this one tap; the share is now confirmed in a dialog naming the group.
    await _waitFor(tester, 'Share with Family?');
    await _click(tester, 'Share');
    await _waitFor(tester, 'Shared with "Family"');
    expect((await _outbox(tester, c)).where((SyncOutboxEntity it) => it.collection == 'groups/g1/recipes').length, 1);

    // Someone else votes 2 (as if their phone synced).
    remote.putRecipe(GroupRecipe('g1', recipe.copyWith(boxId: 'g1'), 'ann',
        ownerName: 'Ann', sharedAt: 0, votes: const <String, int>{'cat': 2}));
  });

  testScreen('groupBoxCardsShowVotesAndTapToVote', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    remote.putRecipe(const GroupRecipe('g1', Recipe('r1', "Grandma's Pie", boxId: 'g1'), 'cat',
        ownerName: 'Cat', sharedAt: 5, votes: <String, int>{'cat': 2}));
    await pumpApp(tester, c, start: Routes.library);
    await _waitFor(tester, 'Family');
    await _click(tester, 'Family');
    await _waitFor(tester, "Grandma's Pie");
    // Fable-pass fix: the line reads "Group 2 · 1 vote · tap to vote" (the average, apart from your stars).
    await _waitFor(tester, '2 · 1 vote · tap to vote');
    await tester.tap(find.bySemanticsLabel('4 of 5, liked it').first);
    await tester.pump();
    await _waitFor(tester, '3 · 2 votes · you 4');
    final SyncOutboxEntity vote =
        (await _outbox(tester, c)).singleWhere((SyncOutboxEntity it) => it.collection == 'groups/g1/recipes/r1/ratings');
    expect(vote.docId, 'ann');

    // Open it: shared by Cat, save a copy into My box.
    await _click(tester, "Grandma's Pie");
    await _waitFor(tester, 'Shared by Cat');
    await _click(tester, 'Save a copy to My box');
    await _waitFor(tester, 'Start cooking'); // opened as my own recipe
    expect((await tester.runAsync(() => c.data.recipes.all()))!.any((Recipe it) => it.title == "Grandma's Pie"), isTrue);
  });

  // ------------------------------------------------------------------------------- Phase 5d Fable-pass fixes

  testScreen('Fable-pass fix: a shared recipe can be taken out of the group again', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    final Recipe recipe = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Tomato Soup'))))!;
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await _click(tester, 'Share with Family');
    await _click(tester, 'Share');
    await _waitFor(tester, 'Shared with "Family"');

    await _click(tester, 'Share with Family');
    await _waitFor(tester, 'Already in Family');
    expect(find.text('Take out'), findsOneWidget);
    await _click(tester, 'Take out');
    await _waitFor(tester, 'Took "Tomato Soup" out of "Family".');
    expect((await tester.runAsync(() => c.groups.recipes('g1').first))!, isEmpty);
    expect(
        (await _outbox(tester, c))
            .where((SyncOutboxEntity it) => it.collection == 'groups/g1/recipes' && it.fieldsJson.contains('"isDeleted":true')),
        hasLength(1));
  });

  testScreen('Fable-pass fix: cancelling the share dialog shares nothing', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    final Recipe recipe = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Tomato Soup'))))!;
    await pumpApp(tester, c, start: Routes.detail(recipe.id));
    await _click(tester, 'Share with Family');
    await _waitFor(tester, 'Share with Family?');
    await _click(tester, 'Cancel');
    await tester.pumpAndSettle();
    expect(shown('Shared with "Family"', substring: true), isFalse);
    expect((await _outbox(tester, c)).where((SyncOutboxEntity it) => it.collection.startsWith('groups/')), isEmpty);
  });

  testScreen('Fable-pass fix: the stars are your vote only; the average is its own line', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    const GroupRecipe gr = GroupRecipe('g1', Recipe('r1', 'Pie'), 'cat', votes: <String, int>{'cat': 4, 'dan': 5});
    await pumpScreen(tester, c, Scaffold(body: GroupVoteRow(recipe: gr, myUid: 'ann', onVote: (_) {})));
    // Not voted: no face is picked (all five in colour, none greyed), although the group's average is 4.5.
    for (int i = 1; i <= 5; i++) {
      expect(tester.widget<Icon>(find.byKey(ValueKey<String>('vote-face-$i'))).color, ratingFaceColors[i - 1]);
    }
    expect(shown('Group 4.5 · 2 votes · tap to vote'), isTrue);
    expect(find.bySemanticsLabel(RegExp('^Group average 4.5')), findsOneWidget);
    // Each face is a 48dp-high target.
    expect(tester.getSize(find.bySemanticsLabel('1 of 5, did not like it')).height, greaterThanOrEqualTo(48));
  });

  testScreen('Fable-pass fix: a missing group recipe says so instead of Loading forever', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    remote.putRecipe(const GroupRecipe('g1', Recipe('r1', 'Pie', boxId: 'g1'), 'ann', ownerName: 'Ann', sharedAt: 5));
    await pumpApp(tester, c, start: Routes.groupRecipe('g1', 'gone'));
    await _waitFor(tester, groupRecipeGone);
    expect(shown('Loading…'), isFalse);
    expect(find.text('Back'), findsOneWidget);
  });

  testScreen('Fable-pass fix: in an empty group box, a missing recipe says so after a short wait', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    await pumpApp(tester, c, start: Routes.groupRecipe('g1', 'gone'));
    await _waitFor(tester, 'Loading…');
    await tester.pump(const Duration(seconds: 3));
    await _waitFor(tester, groupRecipeGone);
  });

  testScreen('Fable-pass fix: the Groups copy uses US spelling', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, _) = await _container(tester, null);
    await pumpApp(tester, c, start: Routes.groups);
    await _waitFor(tester, 'vote on favorites');
    // Todd's change (1.0.2): the "Organize dinners" line belongs to the meal-train section, parked with it.
    if (kMealTrainsEnabled) await _waitFor(tester, 'Organize dinners');
    expect(shown('favourites', substring: true), isFalse);
    expect(shown('Organise', substring: true), isFalse);
  });

  // ------------------------------------------------------------------ Todd's change (1.0.3): clearing a group vote

  testScreen("Todd's change (1.0.3): tapping the star you gave again clears your vote (library card)",
      (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    remote.putRecipe(const GroupRecipe('g1', Recipe('r1', "Grandma's Pie", boxId: 'g1'), 'cat',
        ownerName: 'Cat', sharedAt: 5, votes: <String, int>{'cat': 2, 'ann': 4}));
    await pumpApp(tester, c, start: Routes.library);
    await _waitFor(tester, 'Family');
    await _click(tester, 'Family');
    await _waitFor(tester, '3 · 2 votes · you 4');
    await tester.tap(find.bySemanticsLabel('4 of 5, liked it').first);
    await tester.pump();
    await _waitFor(tester, '2 · 1 vote · tap to vote');
    expect((await _outbox(tester, c)).where((SyncOutboxEntity it) => it.collection == 'groups/g1/recipes/r1/ratings'),
        isEmpty);
    // Another star still votes.
    await tester.tap(find.bySemanticsLabel('5 of 5, loved it').first);
    await tester.pump();
    await _waitFor(tester, 'you 5');
  });

  testScreen("Todd's change (1.0.3): offline, the vote stays and the page says why (group recipe page)",
      (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, FakeGroupsRemote remote) = await _container(tester, _ann);
    remote.seedGroup(_family());
    remote.putRecipe(const GroupRecipe('g1', Recipe('r1', "Grandma's Pie", boxId: 'g1'), 'cat',
        ownerName: 'Cat', sharedAt: 5, votes: <String, int>{'cat': 2, 'ann': 4}));
    await pumpApp(tester, c, start: Routes.groupRecipe('g1', 'r1'));
    await _waitFor(tester, 'you 4');
    remote.offline = true;
    await tester.tap(find.bySemanticsLabel('4 of 5, liked it').first);
    await tester.pump();
    await _waitFor(tester, "Couldn't clear your vote");
    expect(shown('you 4', substring: true), isTrue);
    remote.offline = false;
    await tester.pump(const Duration(seconds: 5)); // let the toast go
  });
}
