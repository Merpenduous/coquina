// Todd's change (1.0.10): the ideas board.
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_feedback_status.dart';
import 'package:coquina/features/feedback/your_feedback.dart';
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
  final List<Override> o = <Override>[
    ideasRemoteProvider.overrideWithValue(r),
    // 1.0.22: Settings shows Your feedback (and its ideas link) only when feedback status can be read.
    feedbackStatusProvider.overrideWithValue(FakeFeedbackStatus()),
  ];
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

  // Todd's change (1.0.22): Top sorts by the net score (up - down), not by up votes alone.
  test('Top sorts by score then newest; Newest by time', () {
    const List<Idea> l = <Idea>[
      Idea(id: 'a', title: 'A', uid: 'u', firstName: 'U', createdAt: 1, up: 2),
      Idea(id: 'b', title: 'B', uid: 'u', firstName: 'U', createdAt: 3, up: 9, down: 4),
      Idea(id: 'c', title: 'C', uid: 'u', firstName: 'U', createdAt: 2, up: 3, down: 1),
      Idea(id: 'e', title: 'E', uid: 'u', firstName: 'U', createdAt: 8, up: 6, down: 7),
    ];
    expect(l[1].score, 5);
    expect(l[3].score, -1);
    expect(IdeaLimits.sorted(l, newest: false).map((Idea i) => i.id), <String>['b', 'c', 'a', 'e']);
    expect(IdeaLimits.sorted(l, newest: true).map((Idea i) => i.id), <String>['e', 'b', 'c', 'a']);
    expect(IdeaLimits.sorted(<Idea>[...l, const Idea(id: 'd', title: 'D', uid: 'u', firstName: 'U', createdAt: 9)], newest: true).first.id, 'd');
  });

  test('1.0.22: one vote each: the same arrow clears it, the other switches it; the counts follow', () {
    expect(IdeaVote.next(IdeaVote.none, IdeaVote.up), IdeaVote.up);
    expect(IdeaVote.next(IdeaVote.up, IdeaVote.up), IdeaVote.none);
    expect(IdeaVote.next(IdeaVote.up, IdeaVote.down), IdeaVote.down);
    expect(IdeaVote.next(IdeaVote.down, IdeaVote.down), IdeaVote.none);
    expect(IdeaVote.next(IdeaVote.down, IdeaVote.up), IdeaVote.up);
    expect(IdeaVote.delta(0, 1), (1, 0));
    expect(IdeaVote.delta(1, -1), (-1, 1));
    expect(IdeaVote.delta(-1, 0), (0, -1));
    const Idea i = Idea(id: 'a', title: 'A', uid: 'u', firstName: 'U', createdAt: 1, up: 2, down: 1, oldShape: true);
    final Idea switched = i.withVote(1, -1);
    expect((switched.up, switched.down, switched.score, switched.oldShape), (1, 2, -1, false));
    // a stored vote: an old {at} doc (no value) is up
    expect(IdeaVote.of(null), IdeaVote.up);
    expect(IdeaVote.of(1), IdeaVote.up);
    expect(IdeaVote.of(-1), IdeaVote.down);
    expect(IdeaVote.of('x'), IdeaVote.none);
  });

  test('1.0.22: reading idea docs: the new shape, and the old one (up = votes, down = 0)', () {
    final Idea n = FirestoreIdeasRemote.fromFields('a', <String, dynamic>{
      'title': 'A', 'uid': 'u', 'firstName': 'U', 'votes': -1, 'up': 2, 'down': 3, 'score': -1, 'hidden': false,
    });
    expect((n.up, n.down, n.score, n.oldShape), (2, 3, -1, false));
    final Idea o = FirestoreIdeasRemote.fromFields('b', <String, dynamic>{'title': 'B', 'votes': 4, 'hidden': false});
    expect((o.up, o.down, o.score, o.oldShape), (4, 0, 4, true));
  });

  test('1.0.22: the in-memory board refuses a vote that is not the one on record, and hidden ideas', () async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Bigger timers', detail: '');
    Idea idea() => r.ideas.values.single;
    await r.vote('bob', idea(), from: 0, to: 1);
    await expectLater(r.vote('bob', idea(), from: 0, to: 1), throwsA(isA<IdeaProblem>()), reason: 'twice');
    await expectLater(r.vote('bob', idea(), from: 1, to: 1), throwsA(isA<IdeaProblem>()), reason: 'no change');
    await r.vote('cy', idea(), from: 0, to: -1);
    expect((idea().up, idea().down, idea().score), (1, 1, 0));
    expect(await r.myVotes('bob', <String>[idea().id]), <String, int>{idea().id: 1});
    expect(await r.myVotes('dee', <String>[idea().id]), isEmpty);
    await r.setHidden(idea().id, true);
    await expectLater(r.vote('bob', idea(), from: 1, to: 0), throwsA(isA<IdeaProblem>()), reason: 'hidden');
  });

  test('1.0.22: feedback text as an idea: first line the title, the rest the detail, within the limits', () {
    expect(IdeaLimits.fromText('  Dark mode for Cook mode  '), ('Dark mode for Cook mode', ''));
    expect(IdeaLimits.fromText('Bigger timers\nThey are hard to see\nfrom the stove.'),
        ('Bigger timers', 'They are hard to see\nfrom the stove.'));
    final (String t, String d) = IdeaLimits.fromText('${'word ' * 30}end');
    expect(t.length, lessThanOrEqualTo(IdeaLimits.titleMax));
    expect(t.endsWith('…'), isTrue);
    expect(d.startsWith('…'), isTrue);
    expect(d.endsWith('end'), isTrue);
    final (_, String long) = IdeaLimits.fromText('Title\n${'x' * 2000}');
    expect(long.length, lessThanOrEqualTo(IdeaLimits.detailMax));
    expect(IdeaLimits.problem(t, d), isNull);
  });

  testScreen('post an idea; vote up, clear, down, switch, clear; the note says Todd decides', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = await _open(tester, _ann);
    await waitForText(tester, 'Votes help us decide what gets built.', substring: true); // 1.0.28: no name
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
    // Todd's change (1.0.22): up, clear, down, switch, clear; the score on screen follows.
    Future<void> tapAndWait(String arrow, (int, int) want, String score) async {
      await tester.tap(find.byKey(ValueKey<String>('vote-$arrow-$id')));
      await waitUntil(tester, () => (r.ideas.values.single.up, r.ideas.values.single.down) == want, what: '$arrow -> $want');
      await waitUntil(tester, () => (tester.widget<Text>(find.byKey(ValueKey<String>('score-$id'))).data == score),
          what: 'score $score');
      await waitUntil(tester, () => tester.widget<InkWell>(find.byKey(ValueKey<String>('vote-up-$id'))).onTap != null,
          what: 'ready again');
    }

    await tapAndWait('up', (1, 0), '1');
    expect(r.votes[id], <String, int>{'ann': 1});
    await tapAndWait('up', (0, 0), '0'); // the same arrow again: cleared
    expect(r.votes[id], isEmpty);
    await tapAndWait('down', (0, 1), '-1');
    expect(r.votes[id], <String, int>{'ann': -1});
    await tapAndWait('up', (1, 0), '1'); // the other arrow: switched
    expect(r.votes[id], <String, int>{'ann': 1});
    await tapAndWait('down', (0, 1), '-1');
    await tapAndWait('down', (0, 0), '0');
    expect(r.votes[id], isEmpty);
  });

  testScreen('1.0.22: Top puts the highest score first, Newest the latest', (WidgetTester tester) async {
    int t = 1000;
    final InMemoryIdeasRemote r = InMemoryIdeasRemote(now: () => t += 61000);
    await r.post(uid: 'bob', firstName: 'Bob', title: 'Older but loved', detail: '');
    await r.post(uid: 'bob', firstName: 'Bob', title: 'Newer and disliked', detail: '');
    final String older = r.ideas.keys.first;
    final String newer = r.ideas.keys.last;
    await r.vote('cy', r.ideas[older]!, from: 0, to: 1);
    await r.vote('dee', r.ideas[older]!, from: 0, to: 1);
    await r.vote('cy', r.ideas[newer]!, from: 0, to: -1);
    await _open(tester, _ann, remote: r);
    await waitForText(tester, 'Older but loved');
    double y(String s) => tester.getTopLeft(find.text(s)).dy;
    expect(y('Older but loved') < y('Newer and disliked'), isTrue, reason: 'Top: score 2 above score -1');
    await tester.tap(find.text('Newest'));
    await tester.pumpAndSettle();
    expect(y('Newer and disliked') < y('Older but loved'), isTrue, reason: 'Newest: the latest first');
  });

  testScreen('1.0.22: Todd sees hidden ideas but their arrows are off', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Spam idea', detail: '');
    final String id = r.ideas.keys.single;
    await r.setHidden(id, true);
    await _open(tester, _todd, remote: r);
    await waitForText(tester, 'Spam idea');
    expect(tester.widget<InkWell>(find.byKey(ValueKey<String>('vote-up-$id'))).onTap, isNull);
    expect(tester.widget<InkWell>(find.byKey(ValueKey<String>('vote-down-$id'))).onTap, isNull);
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
    await tester.tap(find.text('Ideas from everyone')); // Todd's change (1.0.22): the link's new name
    await tester.pumpAndSettle();
    expect(find.byType(IdeasScreen), findsOneWidget);
    expect(isIdeaAdmin(_todd), isTrue);
    expect(isIdeaAdmin(_ann), isFalse);
  });

  testScreen('1.0.22: reachable from Settings > Your feedback ("Ideas from everyone" at the top)', (WidgetTester tester) async {
    await _open(tester, _ann, start: Routes.account,
        remote: InMemoryIdeasRemote()..ideas['x'] = const Idea(id: 'x', title: 'Bigger timers', uid: 'bob', firstName: 'Bob', createdAt: 1));
    await waitUntil(tester, () => find.byKey(const ValueKey<String>(yourFeedbackIdeasTag)).evaluate().isNotEmpty,
        what: 'the link');
    await tester.ensureVisible(find.byKey(const ValueKey<String>(yourFeedbackIdeasTag)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>(yourFeedbackIdeasTag)));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Bigger timers');
  });

  // Todd's change (moderation, 2026-11-27): new ideas wait for review; the author sees that; Todd approves or rejects.
  testScreen('moderation: my idea waiting for review shows only to me, with the note', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Pending idea of mine', detail: '');
    final String id = r.ideas.keys.single;
    r.ideas[id] = r.ideas[id]!.copyWith(hidden: true, moderation: 'pending');
    await _open(tester, _ann, remote: r);
    await waitForText(tester, 'Pending idea of mine');
    expect(find.byKey(ValueKey<String>('idea-waiting-$id')), findsOneWidget);
    expect(shown(ideaWaitingForReview), isTrue);
    expect(tester.widget<InkWell>(find.byKey(ValueKey<String>('vote-up-$id'))).onTap, isNull, reason: 'no votes yet');
  });

  testScreen("moderation: someone else's pending idea is not shown", (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'bob', firstName: 'Bob', title: 'Bob pending idea', detail: '');
    final String id = r.ideas.keys.single;
    r.ideas[id] = r.ideas[id]!.copyWith(hidden: true, moderation: 'needs_human');
    await _open(tester, _ann, remote: r);
    await waitForText(tester, 'No ideas yet', substring: true);
    expect(shown('Bob pending idea'), isFalse);
  });

  testScreen('moderation: Todd reviews held ideas and approves one', (WidgetTester tester) async {
    final InMemoryIdeasRemote r = InMemoryIdeasRemote();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Approved already', detail: '');
    r.lastPost.clear();
    await r.post(uid: 'ann', firstName: 'Ann', title: 'Held for a link', detail: '');
    final String held = r.ideas.keys.last;
    r.ideas[held] = r.ideas[held]!.copyWith(hidden: true, moderation: 'needs_human');
    await _open(tester, _todd, remote: r);
    await waitForText(tester, 'Held for a link');
    expect(shown('Hidden: needs your review'), isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('ideas-review')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(shown('Approved already'), isFalse, reason: 'Review ideas lists only what waits');
    await tester.longPress(find.text('Held for a link'));
    await waitForText(tester, 'Approve: show it to everyone');
    await tester.pump(const Duration(seconds: 1)); // the sheet slides up
    await tester.tap(find.byKey(const ValueKey<String>('idea-approve')));
    await waitUntil(tester, () => r.ideas[held]!.moderation == 'approved', what: 'approved');
    expect(r.ideas[held]!.hidden, isFalse);
  });
}
