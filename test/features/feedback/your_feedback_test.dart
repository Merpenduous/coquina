// Todd's change (1.0.20): Settings > Feedback > "Your feedback" (testers see "Shipped in 1.0.x").
import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException, Timestamp;
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_feedback_status.dart';
import 'package:coquina/domain/feedback/feedback_status.dart';
import 'package:coquina/features/feedback/your_feedback.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/feedback/firestore_feedback_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const AuthUser _ada = AuthUser('u-ada', 'ada@example.com', 'Ada Lovelace', null);

Future<void> _settings(WidgetTester tester, FeedbackStatusReader? reader, {AuthUser? user = _ada}) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: user));
  await pumpApp(tester, c,
      start: Routes.account,
      overrides: <Override>[if (reader != null) feedbackStatusProvider.overrideWithValue(reader)]);
}

Future<void> _seeFeedback(WidgetTester tester) async {
  await waitUntil(tester, () => find.byKey(const ValueKey<String>(yourFeedbackTag)).evaluate().isNotEmpty,
      what: 'Your feedback');
  await tester.ensureVisible(find.byKey(const ValueKey<String>(yourFeedbackTag)));
  await tester.pump();
}

void main() {
  testScreen('lists my own feedback, newest first, with its status', (WidgetTester tester) async {
    final FakeFeedbackStatus reader = FakeFeedbackStatus(byUid: <String, List<MyFeedback>>{
      'u-ada': <MyFeedback>[
        const MyFeedback('a', 'The timer stopped when I locked the phone.', createdAt: 1000, shippedIn: '1.0.20'),
        const MyFeedback('b', 'Could the list merge cups and tablespoons?', createdAt: 3000),
        const MyFeedback('c', 'Dark mode please', createdAt: 2000, closedReason: 'Already there'),
      ],
    });
    await _settings(tester, reader);
    await _seeFeedback(tester);
    expect(reader.asked, contains('u-ada'));
    expect(find.text('Your feedback'), findsOneWidget);
    expect(find.text('Shipped in 1.0.20'), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Received'), findsOneWidget);
    final double newest = tester.getTopLeft(find.text('Could the list merge cups and tablespoons?')).dy;
    final double middle = tester.getTopLeft(find.text('Dark mode please')).dy;
    final double oldest = tester.getTopLeft(find.text('The timer stopped when I locked the phone.')).dy;
    expect(newest < middle && middle < oldest, isTrue);
  });

  testScreen('reads denied (live rules today): a quiet line, no error', (WidgetTester tester) async {
    await _settings(tester, FakeFeedbackStatus(denied: true));
    await _seeFeedback(tester);
    expect(find.text("Status isn't available yet."), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testScreen('a reader that throws is the same quiet line', (WidgetTester tester) async {
    await _settings(tester, FakeFeedbackStatus(throws: true));
    await _seeFeedback(tester);
    expect(find.text("Status isn't available yet."), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testScreen('nothing sent yet says so', (WidgetTester tester) async {
    await _settings(tester, FakeFeedbackStatus());
    await _seeFeedback(tester);
    expect(find.text("You haven't sent any feedback yet."), findsOneWidget);
  });

  testScreen('signed out, or no Firebase in the build: no section at all', (WidgetTester tester) async {
    final FakeFeedbackStatus reader = FakeFeedbackStatus();
    await _settings(tester, reader, user: null);
    await waitForText(tester, 'Sign in to unlock more', substring: true, ignoreCase: true);
    expect(find.byKey(const ValueKey<String>(yourFeedbackTag)), findsNothing);
    expect(reader.asked, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settings(tester, null); // in-memory cloud: NoFeedbackStatus
    await waitForText(tester, 'Ada Lovelace');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey<String>(yourFeedbackTag)), findsNothing);
    expect(find.text('Your feedback'), findsNothing);
  });

  group('MyFeedback', () {
    test('status: shipped wins, then closed, else received; blanks are none', () {
      expect(const MyFeedback('a', 'x', shippedIn: '1.0.20', closedReason: 'dup').statusLabel, 'Shipped in 1.0.20');
      expect(const MyFeedback('a', 'x', shippedIn: '  ', closedReason: 'dup').statusLabel, 'Closed');
      expect(const MyFeedback('a', 'x', closedReason: '').statusLabel, 'Received');
      expect(const MyFeedback('a', 'x').statusLabel, 'Received');
    });

    test('fromFields reads loosely', () {
      final MyFeedback f = MyFeedback.fromFields('id', <String, Object?>{
        'message': 'Hello', 'shippedIn': 20, 'closedReason': 'Fixed elsewhere', 'archived': true, 'uid': 'u',
      }, createdAtMillis: 5);
      expect(f.message, 'Hello');
      expect(f.shippedIn, isNull); // not a string
      expect(f.statusLabel, 'Closed');
      expect(f.createdAt, 5);
      expect(MyFeedback.fromFields('id', const <String, Object?>{}).message, '');
    });

    test('snippet is one line, cut with an ellipsis', () {
      expect(MyFeedback.snippetOf('  two\n\nlines  '), 'two lines');
      final String long = MyFeedback.snippetOf('word ' * 40);
      expect(long.length, lessThanOrEqualTo(MyFeedback.snippetMax));
      expect(long.endsWith('…'), isTrue);
    });

    test('newest first; just sent (no time yet) on top', () {
      final List<MyFeedback> sorted = MyFeedback.newestFirst(const <MyFeedback>[
        MyFeedback('old', 'a', createdAt: 1),
        MyFeedback('pending', 'b'),
        MyFeedback('new', 'c', createdAt: 9),
      ]);
      expect(sorted.map((MyFeedback f) => f.id), <String>['pending', 'new', 'old']);
    });

    test('no Firebase: never available', () async {
      expect(await const NoFeedbackStatus().mine('u'), isNull);
    });
  });

  group('FirestoreFeedbackStatus', () {
    test('asks for my uid only, reads createdAt, sorts newest first', () async {
      final List<String> asked = <String>[];
      final FirestoreFeedbackStatus r = FirestoreFeedbackStatus(
        isAvailable: () => true,
        query: (String uid) async {
          asked.add(uid);
          return <(String, Map<String, Object?>)>[
            ('a', <String, Object?>{'message': 'old', 'createdAt': Timestamp.fromMillisecondsSinceEpoch(1000)}),
            ('b', <String, Object?>{'message': 'new', 'createdAt': Timestamp.fromMillisecondsSinceEpoch(9000), 'shippedIn': '1.0.20'}),
          ];
        },
      );
      final List<MyFeedback>? mine = await r.mine('u-ada');
      expect(asked, <String>['u-ada']);
      expect(mine!.map((MyFeedback f) => f.message), <String>['new', 'old']);
      expect(mine.first.statusLabel, 'Shipped in 1.0.20');
      expect(mine.last.createdAt, 1000);
    });

    test('denied, failing, slow or no Firebase: null, never a throw', () async {
      Future<List<MyFeedback>?> run(FeedbackQuery q, {bool available = true}) => FirestoreFeedbackStatus(
            isAvailable: () => available,
            query: q,
            timeout: const Duration(milliseconds: 50),
          ).mine('u');
      expect(await run((String _) async => throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')), isNull);
      expect(await run((String _) async => throw StateError('x')), isNull);
      expect(
          await run((String _) => Future<List<(String, Map<String, Object?>)>>.delayed(
              const Duration(seconds: 2), () => const <(String, Map<String, Object?>)>[])),
          isNull);
      expect(await run((String _) async => const <(String, Map<String, Object?>)>[], available: false), isNull);
    });
  });
}
