// Todd's change (1.0.10): the ideas board.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/features/ideas/ideas_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/ideas/ideas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann Lee', null);
const AuthUser _todd = AuthUser('todd', 'todd@bluegrass.digital', 'Todd Clark', null);

Future<InMemoryIdeasRemote> _open(WidgetTester tester, AuthUser? user, {InMemoryIdeasRemote? remote, String? start}) async {
  phone(tester, height: 1000);
  final InMemoryIdeasRemote r = remote ?? InMemoryIdeasRemote();
  final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: user));
  final List<Override> o = <Override>[ideasRemoteProvider.overrideWithValue(r)];
  if (start == null) {
    await pumpScreen(tester, c, IdeasScreen(onBack: () {}), overrides: o);
  } else {
    await pumpApp(tester, c, start: start, overrides: o);
  }
  return r;
}

/// 1.0.13 (UGC): the Terms of Use come up once, before the first post.
Future<void> _agreeToTermsIfAsked(WidgetTester tester) async {
  await waitUntil(tester, () => shown('I agree') || shown('Your idea'), what: 'terms or the post dialog');
  if (shown('I agree')) {
    await tester.tap(find.text('I agree'));
    await waitForText(tester, 'Your idea');
  }
  await tester.pumpAndSettle();
}

void main() {
  test('first names only, and the limits', () {
    expect(IdeaLimits.firstName('Todd Clark'), 'Todd');
    expect(IdeaLimits.firstName(null), 'Someone');
    expect(IdeaLimits.problem('ab', ''), isNotNull);
    expect(IdeaLimits.problem('Dark mode', 'x' * 501), isNotNull);
    expect(IdeaLimits.problem('Dark mode', ''), isNull);
  });

  test('Top sorts by votes then newest; Newest by time', () {
    const List<Idea> l = <Idea>[
      Idea(id: 'a', title: 'A', uid: 'u', firstName: 'U', createdAt: 1, votes: 2),
      Idea(id: 'b', title: 'B', uid: 'u', firstName: 'U', createdAt: 3, votes: 5),
      Idea(id: 'c', title: 'C', uid: 'u', firstName: 'U', createdAt: 2, votes: 2),
    ];
    expect(IdeaLimits.sorted(l, newest: false).map((Idea i) => i.id), <String>['b', 'c', 'a']);
    expect(IdeaLimits.sorted(<Idea>[...l, const Idea(id: 'd', title: 'D', uid: 'u', firstName: 'U', createdAt: 9)], newest: true).first.id, 'd');
  });

  testScreen('post an idea, vote it up, tap again to take the vote back; the note says Todd decides', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = await _open(tester, _ann);
    await waitForText(tester, "they don't decide what gets built", substring: true);
    await waitForText(tester, 'No ideas yet', substring: true);
    await tester.tap(find.text('Share an idea'));
    await _agreeToTermsIfAsked(tester);
    await tester.enterText(find.byType(EditableText).first, 'Dark mode for Cook mode');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await waitForText(tester, 'Dark mode for Cook mode');
    expect(shown('Ann'), isTrue);
    expect(shown('Ann Lee'), isFalse); // first name only
    expect(r.ideas.values.single.firstName, 'Ann');
    final String id = r.ideas.keys.single;
    await tester.tap(find.byKey(ValueKey<String>('vote-$id')));
    await waitUntil(tester, () => r.ideas.values.single.votes == 1, what: 'voted');
    await tester.pump();
    await tester.tap(find.byKey(ValueKey<String>('vote-$id')));
    await waitUntil(tester, () => r.ideas.values.single.votes == 0, what: 'unvoted');
  });

  testScreen('one idea a minute', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote(now: () => 1000);
    await r.post(uid: 'ann', firstName: 'Ann', title: 'First idea', detail: '');
    await _open(tester, _ann, remote: r);
    await waitForText(tester, 'First idea');
    await tester.tap(find.text('Share an idea'));
    await _agreeToTermsIfAsked(tester);
    await tester.enterText(find.byType(EditableText).first, 'Second idea');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await waitForText(tester, 'One idea a minute', substring: true);
  });

  testScreen('hidden ideas are not shown; Todd sees them and sets a status', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Visible idea', detail: '');
    r.lastPost.clear();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Spam idea', detail: '');
    await r.setHidden(r.ideas.keys.last, true);
    await _open(tester, _todd, remote: r);
    await waitForText(tester, 'Spam idea');
    expect(shown('Hidden'), isTrue);
    await tester.longPress(find.text('Visible idea'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Planned'));
    await waitUntil(tester, () => r.ideas.values.first.status == IdeaStatus.planned, what: 'planned');
    await waitForText(tester, 'Planned');
  });

  testScreen('others do not see hidden ideas and have no admin menu', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'bob', firstName: 'Bob', title: 'Visible idea', detail: '');
    r.lastPost.clear();
    await r.post(uid: 'bob', firstName: 'Bob', title: 'Spam idea', detail: '');
    await r.setHidden(r.ideas.keys.last, true);
    await _open(tester, _ann, remote: r);
    await waitForText(tester, 'Visible idea');
    expect(shown('Spam idea'), isFalse);
    await tester.longPress(find.text('Visible idea'));
    await tester.pumpAndSettle();
    expect(shown('Under consideration'), isFalse);
  });

  testScreen('signed out: asked to sign in, nothing to post', (WidgetTester tester) async {
    await _open(tester, null);
    await waitForText(tester, 'Sign in', substring: true);
    expect(shown('Share an idea'), isFalse);
  });

  testScreen('reachable from the Feedback sheet', (WidgetTester tester) async {
    await _open(tester, _ann, start: Routes.library);
    await tester.tap(find.text('Feedback').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text("See others' ideas and vote"));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Ideas', ignoreCase: true);
    expect(isIdeaAdmin(_todd), isTrue);
    expect(isIdeaAdmin(_ann), isFalse);
  });
}
