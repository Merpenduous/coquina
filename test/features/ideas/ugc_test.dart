// 1.0.13 store readiness (Play UGC policy, App Store 1.2): Terms of Use before the first post, the word filter,
// Report (reason + note -> reports/*), Block (their ideas and shared group recipes hidden), Unblock.
import 'dart:async';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/safety/content_filter.dart';
import 'package:coquina/features/ideas/ideas_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/agreements/agreements.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/ideas/ideas.dart';
import 'package:coquina/services/safety/safety.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann Lee', null);

Future<(InMemoryIdeasRemote, InMemorySafetyRemote, CloudServices)> _open(WidgetTester tester) async {
  phone(tester, height: 1400);
  final InMemoryIdeasRemote ideas = InMemoryIdeasRemote(now: () => 1000);
  final InMemorySafetyRemote safety = InMemorySafetyRemote();
  final CloudServices c = CloudServices.inMemory(auth: FakeAuthService(initialUser: _ann), safetyRemote: safety);
  addTearDown(() => tester.runAsync(c.close));
  await ideas.post(uid: 'bob', firstName: 'Bob', title: 'Bigger timers', detail: 'Easier to see');
  final List<Override> o = <Override>[ideasRemoteProvider.overrideWithValue(ideas)];
  await pumpScreen(tester, c, IdeasScreen(onBack: () {}), overrides: o);
  await waitForText(tester, 'Bigger timers');
  return (ideas, safety, c);
}

void main() {
  test('the filter is part of the idea limits', () {
    expect(IdeaLimits.problem('This app is shit', ''), ContentFilter.message);
    expect(IdeaLimits.problem('Dark mode', 'f u c k'), isNull, reason: 'spaced-out letters are left to reports');
    expect(IdeaLimits.problem('Spotted dick recipes', ''), isNull);
  });

  testScreen('termsOnce_beforeTheFirstPost_cancelPostsNothing', (WidgetTester tester) async {
    final (InMemoryIdeasRemote ideas, _, CloudServices c) = await _open(tester);
    await tester.tap(find.text('Share an idea'));
    await waitForText(tester, 'Terms of Use');
    expect(shown('zero tolerance', substring: true), isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(shown('Your idea'), isFalse, reason: 'no post dialog without agreeing');
    await tester.tap(find.text('Share an idea'));
    await waitForText(tester, 'I agree');
    await tester.tap(find.text('I agree'));
    await waitForText(tester, 'Your idea');
    expect(await tester.runAsync(() => c.agreements.has('ann', Agreement.terms)), isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share an idea'));
    await tester.pumpAndSettle();
    expect(shown('I agree'), isFalse, reason: 'asked only once');
    expect(shown('Your idea'), isTrue);
    expect(ideas.ideas.length, 1);
  });

  testScreen('theFilterStopsAPost', (WidgetTester tester) async {
    final (InMemoryIdeasRemote ideas, _, CloudServices c) = await _open(tester);
    await tester.runAsync(() => c.agreements.record('ann', Agreement.terms));
    await tester.tap(find.text('Share an idea'));
    await waitForText(tester, 'Your idea');
    await tester.enterText(find.byType(EditableText).first, 'What a sh1tty timer');
    await tester.pump();
    expect(shown(ContentFilter.message), isTrue);
    final TextButton post = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Post'));
    expect(post.onPressed, isNull);
    expect(ideas.ideas.length, 1);
  });

  testScreen('reportSomeoneElsesIdea_withAReasonAndANote', (WidgetTester tester) async {
    final (_, InMemorySafetyRemote safety, _) = await _open(tester);
    await tester.tap(find.byTooltip('Report or block'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('idea-report')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('report-spam')));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Selling stuff');
    await tester.tap(find.byKey(const ValueKey<String>('report-send')));
    await waitUntil(tester, () => safety.reports.isNotEmpty, what: 'the report');
    final (String who, ContentReport r) = safety.reports.single;
    expect(who, 'ann');
    expect(r.target, ReportTarget.idea);
    expect(r.targetOwnerUid, 'bob');
    expect(r.reason, ReportReason.spam);
    expect(r.note, 'Selling stuff');
    expect(r.targetPath, startsWith('ideas/'));
    final Map<String, Object?> f = r.fields('ann');
    expect(f.keys.toSet(), <String>{'reporterUid', 'targetType', 'targetPath', 'targetOwnerUid', 'reason', 'note',
      'excerpt', 'kind', 'status'}, reason: 'the rules want exactly these (+ createdAt)');
  });

  testScreen('blockHidesTheirIdeas_unblockBringsThemBack', (WidgetTester tester) async {
    final (_, InMemorySafetyRemote safety, CloudServices c) = await _open(tester);
    expect(find.byTooltip('Report or block'), findsOneWidget, reason: "only on someone else's idea");
    await tester.tap(find.byTooltip('Report or block'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('idea-block')));
    await waitForText(tester, 'Block Bob?');
    await tester.tap(find.byKey(const ValueKey<String>('block-confirm')));
    await waitGone(tester, 'Bigger timers');
    expect(safety.blocked['ann'], <String, String>{'bob': 'Bob'});
    await tester.runAsync(() => c.safety.unblock('bob'));
    await waitForText(tester, 'Bigger timers');
  });

  test("a blocked person's shared recipes are hidden in every group", () async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ann);
    final FakeGroupsRemote groups = FakeGroupsRemote(
      now: () => 1700000000000,
      currentMember: () => GroupMember(auth.signedInUser.value!.uid, 'Ann'),
    );
    final InMemorySafetyRemote safety = InMemorySafetyRemote();
    final CloudServices c = CloudServices.inMemory(auth: auth, groupsRemote: groups, safetyRemote: safety);
    addTearDown(c.close);
    final Group g = ((await c.groups.create('Supper Club')) as GroupResultOk).group!;
    groups.putRecipe(GroupRecipe(g.id, const Recipe('r1', 'Bob pie'), 'bob', ownerName: 'Bob', sharedAt: 2));
    groups.putRecipe(GroupRecipe(g.id, const Recipe('r2', 'Cy soup'), 'cy', ownerName: 'Cy', sharedAt: 1));
    final List<List<String>> seen = <List<String>>[];
    final StreamSubscription<List<GroupRecipe>> sub =
        c.groups.recipes(g.id).listen((List<GroupRecipe> l) => seen.add(<String>[for (final GroupRecipe r in l) r.recipe.title]));
    addTearDown(sub.cancel);
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));
    await settle();
    expect(seen.last, <String>['Bob pie', 'Cy soup']);
    await c.safety.block('bob', 'Bob');
    await settle();
    expect(seen.last, <String>['Cy soup']);
    await c.safety.unblock('bob');
    await settle();
    expect(seen.last, <String>['Bob pie', 'Cy soup']);
    await expectLater(c.safety.block('ann', 'Me'), throwsA(isA<SafetyProblem>()));
  });
}
