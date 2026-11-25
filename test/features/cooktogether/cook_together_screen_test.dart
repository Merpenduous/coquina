// Twins of the Kotlin CookTogetherScreenTest (app/src/test/.../CookTogetherScreenTest.kt): group > Cook Together >
// recipe for the host, Join in the group for cooks, only a badge on the Groups tab. Kotlin's
// `activity.onBackPressedDispatcher.onBackPressed()` is `binding.handlePopRoute()` (the system Back).
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/cooktogether/fake_cook_together_remote.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/cooktogether/cook_together_parts.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const int _t0 = 1700000000000; // CloudServices.inMemory's clock
const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
const AuthUser _bob = AuthUser('bob', 'bob@example.com', 'Bob', null);
const Group _family = Group('g1', 'Family', 'ann',
    members: <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner), GroupMember('bob', 'Bob'), GroupMember('cat', 'Cat')],
    inviteCode: 'ABCD2345',
    inviteExpiresAt: 9223372036854775807);

class _Setup {
  _Setup(this.c, this.groups, this.cook);

  final CloudServices c;
  final FakeGroupsRemote groups;
  final FakeCookTogetherRemote cook;
}

Future<_Setup> _setup(WidgetTester tester, AuthUser user) async {
  final FakeAuthService auth = FakeAuthService(initialUser: user);
  final FakeGroupsRemote groups = FakeGroupsRemote(currentMember: () {
    final AuthUser? u = auth.signedInUser.value;
    return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
  });
  groups.seedGroup(_family);
  final FakeCookTogetherRemote cook = FakeCookTogetherRemote(
    now: () => _t0,
    currentUid: () => auth.signedInUser.value?.uid,
    isGroupOwner: (String g, String uid) => groups.group(g)?.isOwner(uid) ?? false,
    isGroupMember: (String g, String uid) => groups.group(g)?.isMember(uid) ?? false,
  );
  final CloudServices c = await testCloud(tester, auth: auth, groupsRemote: groups, cookTogetherRemote: cook);
  return _Setup(c, groups, cook);
}

CookSession _openSession({String id = 's1', CookSessionStatus status = CookSessionStatus.open}) => CookSession(
      id,
      'g1',
      'r1',
      const SessionRecipe('Tomato Soup', 4, <String>['2 lb tomatoes'], <String>['Chop the tomatoes', 'Simmer', 'Blend']),
      'ann',
      'Ann',
      _t0 - 60000,
      _t0 - 60000 + CookTogetherLimits.sessionMillis,
      status,
    );

/// Case-sensitive: the Groups intro heading says COOK TOGETHER in capitals and must not count as the button.
int _count(String text, {bool substring = false, bool ignoreCase = false}) =>
    textOnScreen(text, substring: substring, ignoreCase: ignoreCase).evaluate().length;

Future<void> _waitFor(WidgetTester tester, String text) =>
    waitUntil(tester, () => _count(text, substring: true, ignoreCase: true) > 0, what: 'text "$text"');

Future<void> _click(WidgetTester tester, String text) async {
  final Finder f = find.text(text).first;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

/// Groups tab > tap the group card > the group screen.
Future<void> _openFamilyFromGroupsTab(WidgetTester tester) async {
  await _waitFor(tester, 'Family');
  await _click(tester, 'Family');
  await _waitFor(tester, 'Invite people');
}

Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testScreen('theGroupsTabHasNoCookTogetherButtonsOnlyTheRunningBadge', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    await pumpApp(tester, s.c, start: Routes.groups);
    await _waitFor(tester, 'Family');
    expect(_count(CookTogetherText.start), 0, reason: 'no start button on the Groups tab');
    expect(_count(CookTogetherText.openHost), 0);
    expect(_count(CookTogetherText.join), 0);
    expect(_count(CookTogetherText.badge, substring: true), 0, reason: 'no badge while nothing runs');

    s.cook.seedSession(_openSession());
    await _waitFor(tester, 'Cooking now: Tomato Soup');
    expect(_count(CookTogetherText.start), 0);
    expect(_count(CookTogetherText.openHost), 0);
    expect(_count(CookTogetherText.join), 0);
  });

  testScreen('aCookOnTheGroupsTabSeesTheBadgeButNoJoin', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _bob);
    s.cook.seedSession(_openSession());
    await pumpApp(tester, s.c, start: Routes.groups);
    await _waitFor(tester, 'Cooking now: Tomato Soup');
    expect(_count(CookTogetherText.join), 0);
    expect(_count(CookTogetherText.start), 0);
  });

  testScreen('aCookSeesJoinInTheGroupNotStart', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _bob);
    await pumpApp(tester, s.c, start: Routes.groups);
    await _openFamilyFromGroupsTab(tester);
    await _waitFor(tester, 'when Ann (the host) starts one');
    expect(_count(CookTogetherText.start), 0, reason: 'a cook never gets the start button');
    expect(_count(CookTogetherText.join), 0);

    s.cook.seedSession(_openSession());
    await _waitFor(tester, CookTogetherText.join);
    await _waitFor(tester, 'Cooking now: Tomato Soup');
    expect(_count(CookTogetherText.start), 0, reason: 'a cook never gets the start button');
    expect(_count(CookTogetherText.openHost), 0);

    await _click(tester, CookTogetherText.join);
    await _waitFor(tester, 'Chop 2 lb tomatoes'); // 0.2.10: amount inline in the big step text
    await _waitFor(tester, 'Cooking together with Ann');
  });

  testScreen('anEndedSessionIsNotJoinable', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _bob);
    s.cook.seedSession(_openSession(status: CookSessionStatus.ended));
    await pumpApp(tester, s.c, start: Routes.groupDetail('g1'));
    await _waitFor(tester, 'when Ann (the host) starts one');
    expect(_count(CookTogetherText.join), 0);
    expect(_count(CookTogetherText.start), 0);
  });

  testScreen('theHostTapsGroupThenCookTogetherThenARecipe', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    await tester.runAsync(() => s.c.data.recipes
        .save(const Recipe('r1', 'Tomato Soup', steps: <Step>[Step('Chop'), Step('Simmer')])));
    await pumpApp(tester, s.c, start: Routes.groups);
    await _openFamilyFromGroupsTab(tester);
    await _waitFor(tester, CookTogetherText.start);
    expect(_count(CookTogetherText.join), 0, reason: "the host doesn't get Join");
    await _click(tester, CookTogetherText.start);
    await _waitFor(tester, CookTogetherText.pickTitle);
    await _waitFor(tester, '2 steps');
    await _click(tester, 'Tomato Soup');
    // No extra confirm step: the tap starts it and opens the host's live screen.
    await _waitFor(tester, CookTogetherText.nobodyYet);
    final CookSession session = s.cook.allSessions().single;
    expect(session.hostUid, 'ann');
    expect(session.recipe.steps, <String>['Chop', 'Simmer']);
    await _waitFor(tester, CookTogetherText.end);
    await _waitFor(tester, CookTogetherText.cookAlong);
  });

  testScreen('backFromTheHostScreenReturnsToTheGroupThenTheGroupsTab', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    await tester.runAsync(() => s.c.data.recipes
        .save(const Recipe('r1', 'Tomato Soup', steps: <Step>[Step('Chop'), Step('Simmer')])));
    await pumpApp(tester, s.c, start: Routes.groups);
    await _openFamilyFromGroupsTab(tester);
    await _click(tester, CookTogetherText.start);
    await _waitFor(tester, CookTogetherText.pickTitle);
    await _click(tester, 'Tomato Soup');
    await _waitFor(tester, CookTogetherText.nobodyYet);

    await _systemBack(tester);
    await _waitFor(tester, 'Invite people');
    await _waitFor(tester, CookTogetherText.openHost);
    expect(_count(CookTogetherText.pickTitle), 0, reason: 'the picker is not left behind on the stack');
    expect(s.cook.allSessions().length, 1);

    await _systemBack(tester);
    await _waitFor(tester, 'Cooking now: Tomato Soup');
    expect(_count('Invite people'), 0);
    expect(_count(CookTogetherText.openHost), 0);
  });

  testScreen('cancellingThePickerStaysInTheGroupAndStartsNothing', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    await tester.runAsync(() => s.c.data.recipes.save(const Recipe('r1', 'Tomato Soup', steps: <Step>[Step('Chop')])));
    await pumpApp(tester, s.c, start: Routes.groups);
    await _openFamilyFromGroupsTab(tester);
    await _click(tester, CookTogetherText.start);
    await _waitFor(tester, CookTogetherText.pickTitle);
    await _click(tester, 'Cancel');
    await waitUntil(tester, () => _count(CookTogetherText.pickTitle) == 0, what: 'picker closed', timeout: const Duration(seconds: 5));
    await _waitFor(tester, 'Invite people');
    expect(_count(CookTogetherText.start), 1);
    expect(s.cook.allSessions(), isEmpty, reason: 'nothing started');
  });

  testScreen('whileRunningTheHostSeesOpenCookTogetherInTheGroup', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    s.cook.seedSession(_openSession());
    await pumpApp(tester, s.c, start: Routes.groupDetail('g1'));
    await _waitFor(tester, CookTogetherText.openHost);
    expect(_count(CookTogetherText.start), 0, reason: 'one session at a time: no second start');
    expect(_count(CookTogetherText.join), 0);
    await _click(tester, CookTogetherText.openHost);
    await _waitFor(tester, 'Cooks (');
    await _waitFor(tester, CookTogetherText.end);
  });

  testScreen('theHostSeesEveryCookStuckAndDoneThenEnds', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _ann);
    s.cook.seedSession(_openSession());
    s.cook.seedProgress('g1', 's1', const CookProgress('bob', 'Bob', 1, 3, false, _t0 - 10 * 60000)); // stuck
    s.cook.seedProgress('g1', 's1', const CookProgress('cat', 'Cat', 3, 3, true, _t0 - 20 * 60000)); // done
    s.cook.seedProgress('g1', 's1', const CookProgress('dan', 'Dan', 0, 3, false, _t0 - 30000)); // fine
    await pumpApp(tester, s.c, start: Routes.cookTogetherHost('g1', 's1'));
    await _waitFor(tester, 'Tomato Soup');
    await _waitFor(tester, 'Cooks (3)');
    await _waitFor(tester, 'Step 2 of 3');
    await _waitFor(tester, 'Step 1 of 3');
    expect(_count(CookTogetherText.stuck), 1, reason: 'only Bob is stuck');
    expect(find.bySemanticsLabel('Bob, Step 2 of 3, ${CookTogetherText.stuck}'), findsWidgets);
    expect(find.bySemanticsLabel('Cat, Done'), findsWidgets);
    expect(find.bySemanticsLabel('Done'), findsWidgets);

    // Live: Bob moves on, the highlight goes.
    s.cook.seedProgress('g1', 's1', const CookProgress('bob', 'Bob', 2, 3, false, _t0));
    await _waitFor(tester, 'Step 3 of 3');
    await waitUntil(tester, () => _count(CookTogetherText.stuck) == 0, what: 'no stuck', timeout: const Duration(seconds: 5));

    await _click(tester, CookTogetherText.end);
    await _waitFor(tester, CookTogetherText.endConfirm);
    await _click(tester, CookTogetherText.endForEveryone);
    await waitUntil(tester, () => s.cook.session('g1', 's1')?.status == CookSessionStatus.ended,
        what: 'ended', timeout: const Duration(seconds: 5));
    await _waitFor(tester, CookTogetherText.ended);
  });

  testScreen('aCookCannotOpenTheHostView', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _bob);
    s.cook.seedSession(_openSession());
    await pumpApp(tester, s.c, start: Routes.cookTogetherHost('g1', 's1'));
    await _waitFor(tester, CookTogetherText.hostOnlyView);
    expect(_count(CookTogetherText.end), 0);
  });

  testScreen('joiningShowsTheRecipeAndWritesProgress', (WidgetTester tester) async {
    phone(tester);
    final _Setup s = await _setup(tester, _bob);
    s.cook.seedSession(_openSession());
    await pumpApp(tester, s.c, start: Routes.cookTogetherCook('g1', 's1'));
    // 0.2.10: the amount is written into the big step text ("2 lb tomatoes" from the session's ingredient line).
    await _waitFor(tester, 'Chop 2 lb tomatoes');
    await _waitFor(tester, 'Cooking together with Ann');
    await waitUntil(tester, () => s.cook.progressWrites.isNotEmpty, what: 'a progress write', timeout: const Duration(seconds: 5));
    final (String uid, ProgressUpdate first) = s.cook.progressWrites.first;
    expect(uid, 'bob');
    expect(first.step, 0);
    expect(first.totalSteps, 3);
    expect(first.name, 'Bob');
    await _click(tester, 'Next step');
    await waitUntil(tester, () => s.cook.progressWrites.any(((String, ProgressUpdate) w) => w.$2.step == 1),
        what: 'step 1 written', timeout: const Duration(seconds: 5));
  });
}
