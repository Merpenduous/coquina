// Port of core/src/test/.../groups/GroupsRepositoryTest.kt (Robolectric there; host Dart here). AppContainer.inMemory is
// CloudServices.inMemory.

import 'package:coquina/data/database/entities.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/kotlinx_json.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/groups/firestore_groups_remote.dart';
import 'package:coquina/services/groups/groups_cache.dart';
import 'package:coquina/services/groups/groups_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/part2.dart';

/// Kotlin `object : GroupsRemote by remote { override removeMember(...) }`: rotates to the server's OWN code.
class _Rotating implements GroupsRemote {
  _Rotating(this._r, this._serverCode);

  final FakeGroupsRemote _r;
  final String _serverCode;

  @override
  AutoCloseable listenGroups(String uid, void Function(List<Group>) onGroups, void Function(Exception) onError) =>
      _r.listenGroups(uid, onGroups, onError);

  @override
  AutoCloseable listenRecipes(String groupId, void Function(List<GroupRecipe>) onRecipes, void Function(Exception) onError) =>
      _r.listenRecipes(groupId, onRecipes, onError);

  @override
  Future<void> createGroup(Group group, GroupMember creator) => _r.createGroup(group, creator);

  @override
  Future<void> rename(String groupId, String name) => _r.rename(groupId, name);

  @override
  Future<InviteRotation?> removeMember(String groupId, String uid, {InviteRotation? rotation}) =>
      _r.removeMember(groupId, uid, rotation: rotation!.copyWith(newCode: _serverCode));

  @override
  Future<void> deleteGroup(String groupId, String? inviteCode) => _r.deleteGroup(groupId, inviteCode);

  @override
  Future<void> replaceInvite(String groupId, String? oldCode, String newCode, String createdBy, int expiresAt) =>
      _r.replaceInvite(groupId, oldCode, newCode, createdBy, expiresAt);

  @override
  Future<JoinResponse> join(String code) => _r.join(code);

  @override
  Future<void> clearVote(String groupId, String recipeId, String uid) => _r.clearVote(groupId, recipeId, uid);

  @override
  AutoCloseable listenInvites(String uid, void Function(List<GroupInvite>) onInvites, void Function(Exception) onError) =>
      _r.listenInvites(uid, onInvites, onError);

  @override
  Future<void> invite(String groupId, String toUid) => _r.invite(groupId, toUid);

  @override
  Future<void> dismissInvite(String inviteId) => _r.dismissInvite(inviteId);
}

void main() {
  const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
  const AuthUser bob = AuthUser('bob', 'bob@example.com', 'Bob', null);
  late FakeAuthService auth;
  late FakeGroupsRemote remote;
  late CloudServices c;

  setUp(() {
    auth = FakeAuthService();
    remote = FakeGroupsRemote(
      now: () => 1700000000000,
      currentMember: () {
        final AuthUser? u = auth.signedInUser.value;
        return u == null ? null : GroupMember(u.uid, u.displayName ?? '?');
      },
    );
    c = CloudServices.inMemory(auth: auth, groupsRemote: remote);
  });

  tearDown(() => c.close());

  Map<String, JsonElement> fieldsOf(SyncOutboxEntity e) => (parseToJsonElement(e.fieldsJson) as JsonObject).content;

  test('signedOutHasOnlyMyBoxAndNeedsSignIn', () async {
    expect(c.boxes.boxes.value.map((Box it) => it.id).toList(), <String>[myBox]);
    expect(await c.groups.create('Family'), const GroupResultNeedsSignIn());
    expect(await c.groups.join('ABCD2345'), const GroupResultNeedsSignIn());
    expect(await c.groups.shareRecipe('g', const Recipe('r', 'Pie')), const GroupResultNeedsSignIn());
    expect(await c.data.db.syncOutboxDao().count(), 0);
  });

  test('createMakesYouOwnerWithAnInviteAndABox', () async {
    auth.setUser(ann);
    final GroupResultOk r = await c.groups.create('  Family  ') as GroupResultOk;
    final Group g = r.group!;
    expect(g.name, 'Family');
    expect(g.isOwner('ann'), isTrue);
    expect(g.members.single.role, GroupRole.owner);
    expect(InviteCodes.isValidShape(g.inviteCode!), isTrue);
    expect(g.inviteExpiresAt, 1700000000000 + InviteCodes.expiryMillis);
    expect(g.id.startsWith('group-'), isFalse); // meal trains treat "group-" ids as local-only
    expect(remote.inviteFor(g.inviteCode!), g.id);
    expect(c.boxes.boxes.value.map((Box it) => it.name).toList(), <String>['My box', 'Family']);
    expect(await c.groups.create('   '), isA<GroupResultFailed>());
  });

  test('joinByCodeLeaveAndOwnerAdmin', () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Supper Club')) as GroupResultOk).group!;
    final String code = g.inviteCode!;

    auth.setUser(bob);
    expect(await c.groups.join('nope'), const GroupResultFailed(GroupResult.badCodeMessage));
    expect(await c.groups.join('ZZZZ2345'), isA<GroupResultFailed>());
    final GroupResultOk joined = await c.groups.join(InviteCodes.display(code).kotlinLowercase()) as GroupResultOk;
    expect(joined.message,
        'You joined "Supper Club". Its recipes are under Recipes > Supper Club. Share yours with Share recipes.');
    await eventuallyValue(() => c.groups.groups.value.where((Group it) => it.id == g.id).firstOrNull);
    expect(await c.groups.rename(g.id, 'Mine'), isA<GroupResultFailed>()); // not the owner
    expect(await c.groups.regenerateInvite(g.id), isA<GroupResultFailed>());

    auth.setUser(ann);
    await eventuallyValue(() {
      final Group? x = c.groups.group(g.id);
      return x != null && x.isMember('bob') ? x : null;
    });
    final Group rotated = ((await c.groups.regenerateInvite(g.id)) as GroupResultOk).group!;
    expect(rotated.inviteCode != code, isTrue);
    expect(remote.inviteFor(code), isNull);
    expect(await c.groups.leave(g.id), isA<GroupResultFailed>()); // owner with members can't leave
    final String beforeRemoval = c.groups.group(g.id)!.inviteCode!;
    final Group afterRemoval = ((await c.groups.removeMember(g.id, 'bob')) as GroupResultOk).group!;
    expect(remote.group(g.id)!.members.map((GroupMember it) => it.uid).toList(), <String>['ann']);
    // Regression: the owner's copy shows the rotated code at once, not the dead one the removed person knows.
    expect(afterRemoval.inviteCode != beforeRemoval, isTrue);
    expect(afterRemoval.inviteCode, remote.group(g.id)!.inviteCode);
    expect(c.groups.group(g.id)!.inviteCode, afterRemoval.inviteCode);
    expect(remote.inviteFor(beforeRemoval), isNull);
    auth.setUser(bob);
    expect(await c.groups.join(afterRemoval.inviteCode!), const GroupResultFailed(FakeGroupsRemote.removed));
    auth.setUser(ann);
    expect(await c.groups.rename(g.id, 'Sunday Supper'), isA<GroupResultOk>());
    expect(remote.group(g.id)!.name, 'Sunday Supper');
    expect(await c.groups.leave(g.id), isA<GroupResultOk>()); // alone -> deleted
    expect(remote.group(g.id), isNull);
    expect(c.boxes.boxes.value.map((Box it) => it.id).toList(), <String>[myBox]);
  });

  test('joinRefusedForARemovedMemberSaysWhy', () {
    expect(FirestoreGroupsRemote.joinMessage('permission-denied'), 'The group owner removed you from this group.');
  });

  test('removeMemberTakesTheInviteCodeFromTheRemoteNotTheStaleCopy', () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Supper Club')) as GroupResultOk).group!;
    auth.setUser(bob);
    await c.groups.join(g.inviteCode!);
    auth.setUser(ann);
    await eventuallyValue(() {
      final Group? x = c.groups.group(g.id);
      return x != null && x.isMember('bob') ? x : null;
    });
    // A remote that rotates to its OWN code (ignores the suggested one), as a server-side rotation would.
    const String serverCode = 'QRST2345';
    final CloudServices c2 = CloudServices.inMemory(auth: auth, groupsRemote: _Rotating(remote, serverCode));
    try {
      await eventuallyValue(() {
        final Group? x = c2.groups.group(g.id);
        return x != null && x.isMember('bob') ? x : null;
      });
      final Group after = ((await c2.groups.removeMember(g.id, 'bob')) as GroupResultOk).group!;
      expect(after.inviteCode, serverCode);
      expect(c2.groups.group(g.id)!.inviteCode, serverCode);
      expect(after.members.map((GroupMember it) => it.uid).toList(), <String>['ann']);
    } finally {
      await c2.close();
    }
  });

  test('offlineJoinSaysSo', () async {
    auth.setUser(bob);
    remote.offline = true;
    expect(await c.groups.join('ABCD2345'), const GroupResultFailed(GroupResult.offlineJoinMessage));
  });

  test('shareAndVoteQueueInTheOutboxAndShowAtOnce', () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    final Recipe mine = await c.data.recipes.save(const Recipe('', 'Tomato soup',
        favorite: true, rating: 2, notes: 'secret', photo: 'content://x', ingredients: <Ingredient>[Ingredient('2 tomatoes')]));

    final GroupResultOk shared = await c.groups.shareRecipe(g.id, mine) as GroupResultOk;
    expect(shared.message, 'Shared with "Family".');
    final GroupRecipe shown = await eventuallyValue(() async => (await c.groups.recipes(g.id).first).firstOrNull);
    expect(shown.recipe.title, 'Tomato soup');
    expect(shown.ownerUid, 'ann');
    expect(shown.ownerName, 'Ann');

    await c.groups.vote(g.id, mine.id, 5);
    await eventuallyValue(() async {
      final GroupRecipe? r = (await c.groups.recipes(g.id).first).firstOrNull;
      return r != null && r.myVote('ann') == 5 ? r : null;
    });

    final List<SyncOutboxEntity> queued = await c.data.db.syncOutboxDao().next(10);
    final SyncOutboxEntity share = queued.singleWhere((SyncOutboxEntity it) => it.collection == 'groups/${g.id}/recipes');
    expect(share.docId, mine.id);
    final Map<String, JsonElement> fields = fieldsOf(share);
    expect(fields['ownerUid'], JsonPrimitive('ann'));
    expect(fields['title'], JsonPrimitive('Tomato soup'));
    expect(fields.containsKey('favorite') && fields['favorite'] == JsonPrimitive(true), isFalse); // personal bits stay home
    // Synced field maps carry every field, defaults included (sync review fix): blank means "" or JSON null.
    expect(fields['notes'] == null || fields['notes'] == JsonPrimitive(''), isTrue);
    expect(fields['rating'] == null || fields['rating'] == JsonNull.instance, isTrue);
    expect(fields['photo'] == null || fields['photo'] == JsonNull.instance, isTrue); // a local photo means nothing elsewhere
    final SyncOutboxEntity vote =
        queued.singleWhere((SyncOutboxEntity it) => it.collection == 'groups/${g.id}/recipes/${mine.id}/ratings');
    expect(vote.docId, 'ann');
    expect(fieldsOf(vote)['stars'], JsonPrimitive(5));

    // The personal copy is untouched.
    expect((await c.data.recipes.get(mine.id))!.favorite, true);
  });

  test('serverCopyReplacesPendingAndOthersVotesAverage', () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    const Recipe r = Recipe('r1', 'Pie');
    await c.groups.shareRecipe(g.id, r);
    await c.groups.vote(g.id, 'r1', 4);
    final int pendingAt =
        (await eventuallyValue(() async => (await c.groups.recipes(g.id).first).firstOrNull)).sharedAt;

    // The outbox delivered; another member voted too.
    remote.putRecipe(GroupRecipe(g.id, r.copyWith(boxId: g.id), 'ann',
        ownerName: 'Ann', sharedAt: pendingAt, votes: const <String, int>{'ann': 4, 'cat': 2}));
    final List<GroupRecipe> list = await c.groups
        .recipes(g.id)
        .firstWhere((List<GroupRecipe> l) => l.firstOrNull?.voteCount == 2)
        .timeout(const Duration(seconds: 5));
    final GroupRecipe seen = list.first;
    expect(seen.average!, closeTo(3.0, 1e-9));
    expect(seen.myVote('ann'), 4);
  });

  test('inviteLinksBecomePendingJoins', () {
    expect(c.groups.offerJoinLink('https://example.com'), isFalse);
    expect(c.groups.offerJoinLink(null), isFalse);
    expect(c.groups.offerJoinLink('coquina://join/ABCD2345'), isTrue);
    expect(c.groups.consumeJoinCode(), 'ABCD2345');
    expect(c.groups.pendingJoinCode.value, isNull);
  });

  test('groupsComeFromTheCacheForTheSameAccount', () async {
    final InMemoryGroupsCache cache = InMemoryGroupsCache();
    await cache.save(
        'ann',
        const GroupsSnapshot(groups: <Group>[
          Group('cached1', 'Cached', 'ann', members: <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner)]),
        ]));
    final FakeAuthService offlineAuth = FakeAuthService(initialUser: ann);
    final GroupsRepository repo = GroupsRepository(
        auth: offlineAuth, remote: () => null, cache: cache, outbox: c.data.syncOutbox, clock: () => 0);
    addTearDown(repo.dispose);
    await eventuallyValue(() => repo.groups.value.firstOrNull);
    expect(repo.boxes.value.map((Box it) => it.name).toList(), <String>['My box', 'Cached']);
    // No server reachable: admin says so instead of failing silently.
    expect(await repo.create('Another'), const GroupResultFailed(GroupsRepository.noServer));
    offlineAuth.setUser(null);
    await eventuallyValue(() => repo.groups.value.isEmpty ? true : null);
  });

  // ------------------------------------------------------------------ Phase 5d (Fable-pass fix): unshare

  test('Fable-pass fix: unshare queues an isDeleted tombstone and hides the recipe at once', () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    const Recipe r = Recipe('r1', 'Pie');
    await c.groups.shareRecipe(g.id, r);
    final int sharedAt = (await eventuallyValue(() async => (await c.groups.recipes(g.id).first).firstOrNull)).sharedAt;
    // The share reached the server.
    remote.putRecipe(GroupRecipe(g.id, r.copyWith(boxId: g.id), 'ann', ownerName: 'Ann', sharedAt: sharedAt));

    final GroupResultOk out = await c.groups.unshareRecipe(g.id, 'r1') as GroupResultOk;
    expect(out.message, 'Took "Pie" out of "Family".');
    // Hidden at once, though the server copy is still there until the tombstone is pushed.
    expect(await c.groups.recipes(g.id).first, isEmpty);
    final List<SyncOutboxEntity> queued = await c.data.db.syncOutboxDao().next(10);
    final SyncOutboxEntity tomb = queued.lastWhere((SyncOutboxEntity it) => it.collection == 'groups/${g.id}/recipes');
    expect(tomb.docId, 'r1');
    // Only isDeleted: the rules let the group's owner change nothing else on someone's copy.
    expect(fieldsOf(tomb), <String, JsonElement>{'isDeleted': JsonPrimitive(true)});

    // Sharing again brings it back.
    await c.groups.shareRecipe(g.id, r);
    await eventuallyValue(() async => (await c.groups.recipes(g.id).first).firstOrNull);
  });

  test('Fable-pass fix: the owner may take out anyone\'s copy; another member may not', () async {
    auth.setUser(bob);
    remote.seedGroup(Group('g1', 'Family', 'ann',
        members: const <GroupMember>[GroupMember('ann', 'Ann', role: GroupRole.owner), GroupMember('bob', 'Bob'), GroupMember('cat', 'Cat')],
        inviteCode: 'ABCD2345',
        inviteExpiresAt: 9223372036854775807));
    remote.putRecipe(const GroupRecipe('g1', Recipe('r1', 'Pie', boxId: 'g1'), 'cat', ownerName: 'Cat', sharedAt: 5));
    await eventuallyValue(() async => (await c.groups.recipes('g1').first).firstOrNull);
    expect(await c.groups.unshareRecipe('g1', 'r1'), const GroupResultFailed(GroupsRepository.unshareNotYours));
    expect(await c.groups.recipes('g1').first, isNotEmpty);

    auth.setUser(ann);
    await eventuallyValue(() async => c.groups.group('g1'));
    await eventuallyValue(() async => (await c.groups.recipes('g1').first).firstOrNull);
    expect(await c.groups.unshareRecipe('g1', 'r1'), isA<GroupResultOk>());
    expect(await c.groups.recipes('g1').first, isEmpty);
  });

  test('unshare needs sign-in and a group on this phone', () async {
    expect(await c.groups.unshareRecipe('g', 'r'), const GroupResultNeedsSignIn());
    auth.setUser(ann);
    expect(await c.groups.unshareRecipe('nope', 'r'), const GroupResultFailed(GroupsRepository.gone));
  });

  // ------------------------------------------------------------------ Todd's change (1.0.3): clearing a group vote

  Future<List<SyncOutboxEntity>> ratingRows(String groupId, String recipeId) async =>
      (await c.data.db.syncOutboxDao().next(100))
          .where((SyncOutboxEntity it) => it.collection == 'groups/$groupId/recipes/$recipeId/ratings')
          .toList();

  Future<int?> myVoteShown(String groupId) async =>
      (await c.groups.recipes(groupId).first).firstOrNull?.myVote('ann');

  test("Todd's change (1.0.3): clearVote drops the queued vote, its pending copy, and deletes it on the server",
      () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    const Recipe r = Recipe('r1', 'Pie');
    await c.groups.shareRecipe(g.id, r);
    remote.putRecipe(GroupRecipe(g.id, r.copyWith(boxId: g.id), 'ann',
        ownerName: 'Ann', sharedAt: 1, votes: const <String, int>{'ann': 3, 'cat': 2}));
    await c.groups.vote(g.id, 'r1', 5);
    expect(await ratingRows(g.id, 'r1'), hasLength(1));
    await eventuallyValue(() async => await myVoteShown(g.id) == 5 ? true : null);

    expect(await c.groups.clearVote(g.id, 'r1'), isA<GroupResultOk>());
    expect(await ratingRows(g.id, 'r1'), isEmpty, reason: 'a queued vote must not recreate the doc');
    await eventuallyValue(() async => await myVoteShown(g.id) == null ? true : null);
    final GroupRecipe onServer = (await c.groups.recipes(g.id).first).single;
    expect(onServer.votes, const <String, int>{'cat': 2}, reason: "only my vote went; Cat's stays");
    // The share row is untouched.
    expect((await c.data.db.syncOutboxDao().next(100)).where((SyncOutboxEntity it) => it.collection == 'groups/${g.id}/recipes'),
        hasLength(1));
  });

  test("Todd's change (1.0.3): offline, clearVote fails and the vote keeps showing (still queued)", () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    const Recipe r = Recipe('r1', 'Pie');
    await c.groups.shareRecipe(g.id, r);
    await c.groups.vote(g.id, 'r1', 4);
    await eventuallyValue(() async => await myVoteShown(g.id) == 4 ? true : null);

    remote.offline = true;
    expect(await c.groups.clearVote(g.id, 'r1'), const GroupResultFailed(GroupsRepository.clearVoteFailed));
    expect(await myVoteShown(g.id), 4);
    final List<SyncOutboxEntity> rows = await ratingRows(g.id, 'r1');
    expect(rows, hasLength(1), reason: 'the unsent vote waits to be sent again');
    expect(rows.single.docId, 'ann');
    expect(fieldsOf(rows.single)['stars'], JsonPrimitive(4));
  });

  test("Todd's change (1.0.3): clearVote needs sign-in and a group", () async {
    expect(await c.groups.clearVote('g', 'r'), const GroupResultNeedsSignIn());
    auth.setUser(ann);
    expect(await c.groups.clearVote('nope', 'r'), const GroupResultFailed(GroupsRepository.gone));
  });

  test("Todd's change (1.0.3): the fake server lets a member delete only their own vote", () async {
    auth.setUser(ann);
    final Group g = ((await c.groups.create('Family')) as GroupResultOk).group!;
    remote.putRecipe(GroupRecipe(g.id, const Recipe('r1', 'Pie'), 'ann', sharedAt: 1, votes: const <String, int>{'cat': 2}));
    await expectLater(remote.clearVote(g.id, 'r1', 'cat'), throwsA(isA<GroupsException>()));
  });
}
