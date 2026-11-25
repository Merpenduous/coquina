// Port of core/src/test/.../cooktogether/CookTogetherRepositoryTest.kt and StartConfirmTest.kt. StartConfirmTest used
// kotlinx-coroutines-test virtual time; here fake_async.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/cooktogether/fake_cook_together_remote.dart';
import 'package:coquina/domain/cooktogether/progress_writer.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/cooktogether/cook_together_docs.dart';
import 'package:coquina/services/cooktogether/cook_together_repository.dart';
import 'package:coquina/services/cooktogether/firestore_cook_together_remote.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/part2.dart';

void main() {
  group('CookTogetherRepositoryTest', () {
    const int t0 = 1700000000000;
    const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
    const AuthUser bob = AuthUser('bob', 'bob@example.com', 'Bob', null);
    late FakeAuthService auth;
    late FakeGroupsRemote groupsRemote;
    late FakeCookTogetherRemote remote;
    late CloudServices c;
    const Group family = Group('g1', 'Family', 'ann',
        members: <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner), GroupMember('bob', 'Bob')],
        inviteCode: 'ABCD2345',
        inviteExpiresAt: longMaxValue);
    const Recipe soup = Recipe('r1', 'Tomato Soup',
        servings: 4,
        ingredients: <Ingredient>[Ingredient('2 lb tomatoes')],
        steps: <Step>[Step('Chop'), Step('Simmer'), Step('Blend')]);

    setUp(() {
      auth = FakeAuthService(initialUser: ann);
      groupsRemote = FakeGroupsRemote(
        now: () => t0,
        currentMember: () {
          final AuthUser? u = auth.signedInUser.value;
          return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
        },
      );
      remote = FakeCookTogetherRemote(
        now: () => t0,
        currentUid: () => auth.signedInUser.value?.uid,
        isGroupOwner: (String g, String uid) => groupsRemote.group(g)?.isOwner(uid) == true,
        isGroupMember: (String g, String uid) => groupsRemote.group(g)?.isMember(uid) == true,
      );
      c = CloudServices.inMemory(clock: () => t0, auth: auth, groupsRemote: groupsRemote, cookTogetherRemote: remote);
    });

    tearDown(() => c.close());

    Future<void> groupsLoaded() async {
      groupsRemote.seedGroup(family);
      await eventuallyValue(() => c.groups.group('g1'));
    }

    test('theHostStartsASessionWithASnapshot', () async {
      await groupsLoaded();
      final CookTogetherResult r = await c.cookTogether.start('g1', soup);
      expect(r, isA<CookTogetherResultOk>());
      final CookSession s = remote.allSessions().single;
      expect(s.hostUid, 'ann');
      expect(s.hostName, 'Ann');
      expect(s.recipeId, 'r1');
      expect(s.recipe.steps, <String>['Chop', 'Simmer', 'Blend']);
      expect(s.status, CookSessionStatus.open);
      expect(s.endsAt, t0 + 6 * 3600000);
    });

    test('onlyOneOpenSessionPerGroupInTheApp', () async {
      await groupsLoaded();
      expect(await c.cookTogether.start('g1', soup), isA<CookTogetherResultOk>());
      final CookTogetherResult second = await c.cookTogether.start('g1', soup);
      expect(second, const CookTogetherResultFailed(CookTogetherRepository.alreadyRunning));
      expect(remote.allSessions().length, 1);
    });

    test('aCookCannotStartOne', () async {
      await groupsLoaded();
      auth.setUser(bob);
      await eventuallyValue(() => c.groups.group('g1'));
      expect(await c.cookTogether.start('g1', soup), const CookTogetherResultFailed(CookTogetherRepository.hostOnly));
      expect(remote.allSessions(), isEmpty);
    });

    test('aRecipeWithoutStepsIsRefused', () async {
      await groupsLoaded();
      expect(await c.cookTogether.start('g1', soup.copyWith(steps: const <Step>[])), isA<CookTogetherResultFailed>());
    });

    test('saveToMyRecipesNeverDuplicates', () async {
      await groupsLoaded();
      final String id = ((await c.cookTogether.start('g1', soup)) as CookTogetherResultOk).sessionId!;
      final CookSession session = remote.session('g1', id)!;
      auth.setUser(bob);
      expect(await c.cookTogether.isSaved(session), isFalse);
      final SaveOutcome first = await c.cookTogether.saveToMyRecipes(session);
      expect(first, isA<SaveOutcomeSaved>());
      expect(first.recipeId, CookTogetherIds.savedRecipeId('g1', id));
      final SaveOutcome second = await c.cookTogether.saveToMyRecipes(session);
      expect(second, isA<SaveOutcomeAlreadySaved>());
      expect(second.recipeId, first.recipeId);
      expect((await c.data.recipes.all()).where((Recipe it) => it.title == 'Tomato Soup' && it.id == first.recipeId).length, 1);
      expect(await c.cookTogether.isSaved(session), isTrue);
      final Recipe saved = (await c.data.recipes.get(first.recipeId))!;
      expect(saved.steps.length, 3);
      expect(saved.sourceName, 'Cook Together with Ann');
    });

    test('deletingTheSavedCopyLetsItBeSavedAgainOnce', () async {
      await groupsLoaded();
      final String id = ((await c.cookTogether.start('g1', soup)) as CookTogetherResultOk).sessionId!;
      final CookSession session = remote.session('g1', id)!;
      final SaveOutcome saved = await c.cookTogether.saveToMyRecipes(session);
      await c.data.recipes.delete(saved.recipeId);
      expect(await c.cookTogether.saveToMyRecipes(session), isA<SaveOutcomeSaved>());
      expect(await c.cookTogether.saveToMyRecipes(session), isA<SaveOutcomeAlreadySaved>());
    });

    test('theProgressWriterWritesTheCooksOwnDoc', () async {
      await groupsLoaded();
      final String id = ((await c.cookTogether.start('g1', soup)) as CookTogetherResultOk).sessionId!;
      auth.setUser(bob);
      final ProgressWriter? w = c.cookTogether.progressWriter('g1', id);
      expect(w, isNotNull);
      w!.start(0, 3);
      await eventuallyValue(() => remote.progressWrites.isEmpty ? null : true);
      expect(remote.progressWrites.single, ('bob', const ProgressUpdate('Bob', 0, 3, false)));
    });

    test('signedOutHasNoWriter', () {
      auth.setUser(null);
      expect(c.cookTogether.progressWriter('g1', 's1'), isNull);
    });

    // ---------------------------------------------------------------- docs <-> domain

    test('docsUseTheExactKeysTheRulesWant', () {
      const SessionRecipe snap = SessionRecipe('Soup', null, <String>['1 onion'], <String>['Chop']);
      final Map<String, Object?> data = CookTogetherDocs.sessionData('r1', snap, 'ann', 'Ann', t0, 'SERVER_TIME');
      expect(data.keys.toSet(), CookTogetherDocs.sessionKeys.toSet());
      expect((data['recipe']! as Map<String, Object?>).keys.toSet(), CookTogetherDocs.recipeKeys.toSet());
      expect(data['status'], 'open');
      expect(data['startedAt'], 'SERVER_TIME');
      final Map<String, Object?> p = CookTogetherDocs.progressData(const ProgressUpdate('Bob', 9, 3, true), 'SERVER_TIME');
      expect(p.keys.toSet(), CookTogetherDocs.progressKeys.toSet());
      expect(p['step'], 3); // clamped to totalSteps
      expect(p['step'], isA<int>());
      expect(p['done'], true);
    });

    test('docsParseBack', () {
      final Map<String, Object?> data = <String, Object?>{
        'recipeId': 'r1',
        'recipe': <String, Object?>{
          'title': 'Soup',
          'servings': 4,
          'ingredients': <String>['1 onion'],
          'steps': <String>['Chop', 'Blend'],
        },
        'hostUid': 'ann',
        'hostName': 'Ann',
        'startedAt': Timestamp.fromMillisecondsSinceEpoch(t0),
        'endsAt': Timestamp.fromMillisecondsSinceEpoch(t0 + 1000),
        'status': 'ended',
      };
      final CookSession s = CookTogetherDocs.parseSession('g1', 's1', data, 5)!;
      expect(s.status, CookSessionStatus.ended);
      expect(s.totalSteps, 2);
      expect(s.startedAt, t0);
      // A pending server time (local write) reads as "now".
      expect(CookTogetherDocs.parseSession('g1', 's1', <String, Object?>{...data}..remove('startedAt'), 5)!.startedAt, 5);
      expect(CookTogetherDocs.parseSession('g1', 's1', <String, Object?>{...data}..remove('hostUid'), 5), isNull);
      final CookProgress p = CookTogetherDocs.parseProgress('bob', <String, Object?>{
        'name': 'Bob',
        'step': 2,
        'totalSteps': 3,
        'done': false,
        'updatedAt': Timestamp.fromMillisecondsSinceEpoch(t0),
      }, 0)!;
      expect(p.step, 2);
      expect(p.updatedAt, t0);
    });
  });

  group('StartConfirmTest', () {
    test('aConfirmedStart_returnsNormally_andIsNotWithdrawn', () {
      fakeAsync((FakeAsync async) {
        bool withdrawn = false;
        bool finished = false;
        FirestoreCookTogetherRemote.awaitServer(10000,
                write: () => Future<void>.delayed(const Duration(milliseconds: 2000)), withdraw: () => withdrawn = true)
            .then((_) => finished = true);
        async.elapse(const Duration(seconds: 3));
        expect(finished, isTrue);
        expect(withdrawn, isFalse);
      });
    });

    test('anUnconfirmedStart_isWithdrawn_andReportsOffline', () {
      fakeAsync((FakeAsync async) {
        bool withdrawn = false;
        Object? e;
        FirestoreCookTogetherRemote.awaitServer(10000, write: () => Completer<void>().future, withdraw: () => withdrawn = true)
            .then((_) {}, onError: (Object x) {
          e = x;
        });
        async.elapse(const Duration(seconds: 11));
        expect(e, isA<CookTogetherException>());
        expect((e! as CookTogetherException).message, FirestoreCookTogetherRemote.offline);
        expect(withdrawn, isTrue, reason: 'the queued write is cancelled');
      });
    });

    test('aRefusal_passesThrough_withoutWithdrawing', () {
      fakeAsync((FakeAsync async) {
        bool withdrawn = false;
        Object? e;
        FirestoreCookTogetherRemote.awaitServer(10000,
                write: () async => throw CookTogetherException('refused'), withdraw: () => withdrawn = true)
            .then((_) {}, onError: (Object x) {
          e = x;
        });
        async.flushMicrotasks();
        expect((e! as CookTogetherException).message, 'refused');
        expect(withdrawn, isFalse);
      });
    });
  });
}
