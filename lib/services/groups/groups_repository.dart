// Port of core/groups/GroupsRepository.kt: real groups. Follows AuthService.signedInUser: signed out = no groups
// (just "My box"); signed in = the cached copy at once, then live Firestore data.
//
// - Group admin (create, rename, invite, remove, leave) goes through [GroupsRemote] (Firestore batches that its offline
//   cache queues). Joining is the `joinGroup` callable and needs a connection.
// - Sharing a recipe and voting are queued in the sync outbox (`groups/{g}/recipes/{id}`, `.../ratings/{uid}`), shown
//   at once from GroupsSnapshot.pendingShares / pendingVotes until the server copy catches up, so both work offline.
//
// Dart differences: Kotlin's `scope.launch` (cache saves, the auth collector) are un-awaited futures; the cold Flow of
// [recipes] is a Stream that attaches the remote listener on listen and closes it on cancel (Kotlin channelFlow).
import 'dart:async';

import 'package:collection/collection.dart';

import '../../data/sync_outbox_writer.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/sync/field_merge.dart';
import 'group_docs.dart';
import 'groups_cache.dart';

class GroupsRepository {
  GroupsRepository({
    required this._auth,
    required this._remote,
    required this._cache,
    required this._outbox,
    required this._clock,
    KotlinRandom? random,
  }) : _random = random ?? KotlinRandom.secureRandom { // invite codes and group ids (security review 1.0.38)
    // Always the CURRENT account (a late emission must not switch back to an old one).
    String? last;
    bool first = true;
    _authSub = _auth.signedInUser.stream.map((AuthUser? u) => u?.uid).listen((String? u) {
      if (!first && u == last) return;
      first = false;
      last = u;
      unawaited(_switchTo(_auth.signedInUser.value?.uid));
    });
  }

  final AuthService _auth;
  final GroupsRemote? Function() _remote;
  final GroupsCache _cache;
  final SyncOutboxWriter _outbox;
  final Clock _clock;
  final KotlinRandom _random;
  late final StreamSubscription<String?> _authSub;

  final MutableStateFlow<GroupsSnapshot> _state = MutableStateFlow<GroupsSnapshot>(const GroupsSnapshot());
  final MutableStateFlow<String?> _loadedUid = MutableStateFlow<String?>(null);
  final Mutex _switchLock = Mutex();
  AutoCloseable? _groupsHandle;

  final MutableStateFlow<List<Group>> _groups = MutableStateFlow<List<Group>>(const <Group>[]);

  /// My groups, by name. Empty while signed out.
  late final StateFlow<List<Group>> groups = _groups.asStateFlow();

  final MutableStateFlow<List<Box>> _boxes = MutableStateFlow<List<Box>>(const <Box>[myBoxEntry]);

  /// "My box" then one box per group: the Library switcher and meal trains read this.
  late final StateFlow<List<Box>> boxes = _boxes.asStateFlow();

  final MutableStateFlow<String?> _pendingJoin = MutableStateFlow<String?>(null);

  /// A code from an invite link the app was opened with, waiting for the Groups screen.
  late final StateFlow<String?> pendingJoinCode = _pendingJoin.asStateFlow();

  /// The last error from a live listener (e.g. the server refused), for diagnostics; never shown raw.
  Exception? get lastListenError => _lastListenError;
  Exception? _lastListenError;

  String? get uid => _auth.signedInUser.value?.uid;

  /// 1.0.13 (UGC): people the signed-in person blocked; their shared recipes are hidden (CloudServices feeds it from
  /// Safety.blocked).
  final MutableStateFlow<Set<String>> _blocked = MutableStateFlow<Set<String>>(const <String>{});

  void setBlocked(Set<String> uids) {
    if (const SetEquality<String>().equals(uids, _blocked.value)) return;
    _blocked.value = Set<String>.unmodifiable(uids);
  }

  Group? group(String id) => _state.value.groups.firstWhereOrNull((Group it) => it.id == id);

  Stream<Group?> observeGroup(String id) =>
      groups.stream.map((List<Group> list) => list.firstWhereOrNull((Group it) => it.id == id)).distinct();

  /// Stops following auth (tests; the app's repository lives as long as the process).
  Future<void> dispose() async {
    await _authSub.cancel();
    _groupsHandle?.close();
    _groupsHandle = null;
  }

  // ------------------------------------------------------------------ invite links

  /// Called with an opened link (coquina://join/CODE or the https invite page). Returns true if it was one.
  bool offerJoinLink(String? link) {
    final String? code = InviteCodes.fromLink(link);
    if (code == null) return false;
    _pendingJoin.value = code;
    return true;
  }

  String? consumeJoinCode() {
    final String? code = _pendingJoin.value;
    _pendingJoin.value = null;
    return code;
  }

  // ------------------------------------------------------------------ reading

  static const ListEquality<GroupRecipe> _recipeListEq = ListEquality<GroupRecipe>();

  /// A group's shared recipes (newest first), with my not-yet-synced shares and votes applied.
  Stream<List<GroupRecipe>> recipes(String groupId) => _switchMap<String?, List<GroupRecipe>>(
        _loadedUid.stream,
        (String? uid) => uid == null ? Stream<List<GroupRecipe>>.value(const <GroupRecipe>[]) : _recipesFor(uid, groupId),
      );

  Stream<List<GroupRecipe>> _recipesFor(String uid, String groupId) {
    late StreamController<List<GroupRecipe>> out;
    AutoCloseable? handle;
    StreamSubscription<GroupsSnapshot>? sub;
    StreamSubscription<Set<String>>? blockedSub;
    out = StreamController<List<GroupRecipe>>(
      onListen: () {
        try {
          handle = _remote()?.listenRecipes(
            groupId,
            (List<GroupRecipe> list) => _onRemoteRecipes(uid, groupId, list),
            (Exception e) => _lastListenError = e,
          );
        } on Object {
          handle = null;
        }
        List<GroupRecipe>? last;
        void push(GroupsSnapshot s) {
          final List<GroupRecipe> now = _visibleRecipes(s, groupId, uid);
          if (last != null && _recipeListEq.equals(last, now)) return;
          last = now;
          out.add(now);
        }

        sub = _state.stream.listen(push, onError: out.addError);
        // 1.0.13: blocking someone hides their recipes at once.
        blockedSub = _blocked.stream.listen((_) => push(_state.value));
      },
      onCancel: () async {
        handle?.close();
        await sub?.cancel();
        await blockedSub?.cancel();
      },
    );
    return out.stream;
  }

  Stream<GroupRecipe?> recipe(String groupId, String recipeId) => recipes(groupId)
      .map((List<GroupRecipe> list) => list.firstWhereOrNull((GroupRecipe it) => it.id == recipeId))
      .distinct();

  // ------------------------------------------------------------------ actions

  Future<GroupResult> create(String name) => _withUser((AuthUser user, GroupsRemote remote) async {
        final String? clean = GroupNames.clean(name);
        if (clean == null) return const GroupResultFailed('Give the group a name.');
        final int now = _clock();
        final GroupMember me = _memberFor(user, GroupRole.owner, now);
        final Group group = Group(
          _newGroupId(),
          clean,
          user.uid,
          members: <GroupMember>[me],
          inviteCode: InviteCodes.generate(random: _random),
          inviteExpiresAt: now + InviteCodes.expiryMillis,
          createdAt: now,
        );
        await remote.createGroup(group, me);
        _upsertGroup(user.uid, group);
        return GroupResultOk(
          group: group,
          message: 'Made "${group.name}". Invite people with the code ${InviteCodes.display(group.inviteCode!)}.',
        );
      });

  Future<GroupResult> join(String input) async {
    final String? code = InviteCodes.normalize(input);
    if (code == null) {
      return uid == null ? const GroupResultNeedsSignIn() : const GroupResultFailed(GroupResult.badCodeMessage);
    }
    return _withUser((AuthUser user, GroupsRemote remote) async {
      final JoinResponse r;
      try {
        r = await remote.join(code);
      } on GroupsException catch (e) {
        return GroupResultFailed(e.transient ? GroupResult.offlineJoinMessage : e.message);
      }
      final Group? g = group(r.groupId);
      return GroupResultOk(
        group: g,
        // Feedback syz3YiYaQNFzoDTlE0xQ: say where the group's recipes are and how yours get there.
        message: r.alreadyMember
            ? 'You\'re already in "${r.name}".'
            : 'You joined "${r.name}". Its recipes are under Recipes > ${r.name}. Share yours with Share recipes.',
      );
    });
  }

  Future<GroupResult> rename(String groupId, String name) => _withUser((AuthUser user, GroupsRemote remote) async {
        final Group? g = group(groupId);
        if (g == null) return const GroupResultFailed(gone);
        if (!g.isOwner(user.uid)) return const GroupResultFailed(ownerOnly);
        final String? clean = GroupNames.clean(name);
        if (clean == null) return const GroupResultFailed('Give the group a name.');
        await remote.rename(groupId, clean);
        final Group renamed = g.copyWith(name: clean);
        _upsertGroup(user.uid, renamed);
        return GroupResultOk(group: renamed);
      });

  Future<GroupResult> removeMember(String groupId, String memberUid) =>
      _withUser((AuthUser user, GroupsRemote remote) async {
        final Group? g = group(groupId);
        if (g == null) return const GroupResultFailed(gone);
        if (!g.isOwner(user.uid)) return const GroupResultFailed(ownerOnly);
        if (memberUid == user.uid) return const GroupResultFailed("You can't remove yourself; use Leave group.");
        // The invite rotates with the removal; keep the NEW code locally so the owner never shares a dead one.
        final InviteRotation rotation = InviteRotation(
            g.inviteCode, InviteCodes.generate(random: _random), _clock() + InviteCodes.expiryMillis);
        final InviteRotation? written = await remote.removeMember(groupId, memberUid, rotation: rotation);
        // Re-read after the await: the live listener may have delivered a newer copy meanwhile.
        final Group latest = group(groupId) ?? g;
        final Group updated = latest.copyWith(
          members: latest.members.where((GroupMember it) => it.uid != memberUid).toList(),
          inviteCode: written?.newCode ?? latest.inviteCode,
          inviteExpiresAt: written?.expiresAt ?? latest.inviteExpiresAt,
        );
        _upsertGroup(user.uid, updated);
        return GroupResultOk(group: updated);
      });

  /// A member leaves. The owner can only leave once alone, which deletes the group.
  Future<GroupResult> leave(String groupId) => _withUser((AuthUser user, GroupsRemote remote) async {
        final Group? g = group(groupId);
        if (g == null) return const GroupResultFailed(gone);
        if (g.isOwner(user.uid)) {
          if (g.members.any((GroupMember it) => it.uid != user.uid)) {
            return const GroupResultFailed(
                'You own this group. Remove the other members first, then you can delete it.');
          }
          await remote.deleteGroup(groupId, g.inviteCode);
        } else {
          await remote.removeMember(groupId, user.uid);
        }
        _update(user.uid, (GroupsSnapshot s) => s.copyWith(
              groups: s.groups.where((Group it) => it.id != groupId).toList(),
              recipes: Map<String, List<GroupRecipe>>.of(s.recipes)..remove(groupId),
            ));
        return GroupResultOk(message: 'You left "${g.name}".');
      });

  Future<GroupResult> regenerateInvite(String groupId) => _withUser((AuthUser user, GroupsRemote remote) async {
        final Group? g = group(groupId);
        if (g == null) return const GroupResultFailed(gone);
        if (!g.isOwner(user.uid)) return const GroupResultFailed(ownerOnly);
        final String code = InviteCodes.generate(random: _random);
        final int expires = _clock() + InviteCodes.expiryMillis;
        await remote.replaceInvite(groupId, g.inviteCode, code, user.uid, expires);
        final Group updated = g.copyWith(inviteCode: code, inviteExpiresAt: expires);
        _upsertGroup(user.uid, updated);
        return GroupResultOk(group: updated, message: 'New code ${InviteCodes.display(code)}. The old one no longer works.');
      });

  /// Copies [recipe] into the group's box (queued in the outbox; shows at once). Sharing again updates the copy.
  Future<GroupResult> shareRecipe(String groupId, Recipe recipe) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const GroupResultNeedsSignIn();
    await _switchTo(user.uid);
    final Group? g = group(groupId);
    if (g == null) return const GroupResultFailed(gone);
    final int now = _clock();
    final GroupRecipe? existing = _state.value.recipes[groupId]?.firstWhereOrNull((GroupRecipe it) => it.id == recipe.id);
    final GroupRecipe shared = GroupRecipe(
      groupId,
      GroupDocs.forGroup(recipe).copyWith(boxId: groupId),
      user.uid,
      ownerName: _displayName(user),
      sharedAt: now,
      votes: existing?.votes ?? const <String, int>{},
    );
    await _outbox.enqueue(GroupDocs.recipesPath(groupId), recipe.id, GroupDocs.shareFields(shared), now);
    _unshared.remove((groupId, recipe.id));
    _update(user.uid, (GroupsSnapshot s) => s.copyWith(pendingShares: <GroupRecipe>[
          ...s.pendingShares.where((GroupRecipe it) => !(it.groupId == groupId && it.id == recipe.id)),
          shared,
        ]));
    return GroupResultOk(group: g, message: 'Shared with "${g.name}".');
  }

  /// Phase 5d, Fable-pass fix (Todd: "fix all leftovers"; Kotlin had no unshare): takes [recipeId] back out of the
  /// group's box. Allowed for the member who shared it and for the group's owner, which is exactly what the current
  /// firestore.rules let write the `isDeleted` tombstone on `groups/{g}/recipes/{id}` (the owner may change only
  /// isDeleted and _ts; the per-field outbox push sends just those). Queued in the outbox like a share, so it works
  /// offline, and hidden at once. Sharing it again brings it back (shareFields sets isDeleted = false).
  Future<GroupResult> unshareRecipe(String groupId, String recipeId) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const GroupResultNeedsSignIn();
    await _switchTo(user.uid);
    final Group? g = group(groupId);
    if (g == null) return const GroupResultFailed(gone);
    final GroupRecipe? shared =
        _visibleRecipes(_state.value, groupId, user.uid).firstWhereOrNull((GroupRecipe it) => it.id == recipeId);
    if (shared != null && shared.ownerUid != user.uid && !g.isOwner(user.uid)) {
      return const GroupResultFailed(unshareNotYours);
    }
    final int now = _clock();
    await _outbox.enqueue(
        GroupDocs.recipesPath(groupId), recipeId, <String, JsonElement>{FieldMerge.deleted: JsonPrimitive(true)}, now);
    _unshared[(groupId, recipeId)] = now;
    _update(user.uid, (GroupsSnapshot s) => s.copyWith(
          pendingShares:
              s.pendingShares.where((GroupRecipe it) => !(it.groupId == groupId && it.id == recipeId)).toList(),
          recipes: <String, List<GroupRecipe>>{
            ...s.recipes,
            if (s.recipes[groupId] case final List<GroupRecipe> list)
              groupId: list.where((GroupRecipe it) => it.id != recipeId).toList(),
          },
        ));
    final String? title = shared?.recipe.title;
    return GroupResultOk(
      group: g,
      message: title == null ? 'Taken out of "${g.name}".' : 'Took "$title" out of "${g.name}".',
    );
  }

  /// Unshared here and not yet gone from the server copy: (group, recipe) -> when. Kept in memory only; a server copy
  /// shared again later than this shows again.
  final Map<(String, String), int> _unshared = <(String, String), int>{};

  static const String unshareNotYours = "Only the person who shared it, or the group's owner, can take it out.";

  /// One vote per member; voting again changes it.
  Future<GroupResult> vote(String groupId, String recipeId, int stars) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const GroupResultNeedsSignIn();
    if (stars < 1 || stars > 5) return const GroupResultFailed('Pick 1 to 5 stars.');
    await _switchTo(user.uid);
    final Group? g = group(groupId);
    if (g == null) return const GroupResultFailed(gone);
    final int now = _clock();
    await _outbox.enqueue(GroupDocs.ratingsPath(groupId, recipeId), user.uid, GroupDocs.voteFields(stars, now), now);
    _update(user.uid, (GroupsSnapshot s) => s.copyWith(pendingVotes: <PendingVote>[
          ...s.pendingVotes.where((PendingVote it) => !(it.groupId == groupId && it.recipeId == recipeId)),
          PendingVote(groupId, recipeId, stars, now),
        ]));
    return GroupResultOk(group: g);
  }

  /// Todd's change (1.0.3): takes back my vote on a shared recipe. A queued (not yet sent) vote is dropped first, so it
  /// cannot recreate the ratings doc after the delete; the delete itself needs the network. When it fails the vote is
  /// put back as it was (still queued if it was) and keeps showing.
  Future<GroupResult> clearVote(String groupId, String recipeId) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const GroupResultNeedsSignIn();
    await _switchTo(user.uid);
    final Group? g = group(groupId);
    if (g == null) return const GroupResultFailed(gone);
    final String path = GroupDocs.ratingsPath(groupId, recipeId);
    final PendingVote? pending = _state.value.pendingVotes
        .where((PendingVote it) => it.groupId == groupId && it.recipeId == recipeId)
        .lastOrNull;
    await _outbox.dropQueued(path, user.uid);
    _update(user.uid, (GroupsSnapshot s) => s.copyWith(
          pendingVotes: <PendingVote>[
            ...s.pendingVotes.where((PendingVote it) => !(it.groupId == groupId && it.recipeId == recipeId)),
          ],
        ));
    final GroupResult result = await _withUser((AuthUser me, GroupsRemote remote) async {
      try {
        await remote.clearVote(groupId, recipeId, me.uid);
      } on Object {
        return const GroupResultFailed(clearVoteFailed);
      }
      return GroupResultOk(group: g);
    });
    if (result is! GroupResultOk && pending != null) {
      // Not cleared: the vote that was waiting to be sent waits again.
      await _outbox.enqueue(path, user.uid, GroupDocs.voteFields(pending.stars, pending.at), pending.at);
      _update(user.uid, (GroupsSnapshot s) => s.copyWith(pendingVotes: <PendingVote>[...s.pendingVotes, pending]));
    }
    return result;
  }

  // ------------------------------------------------------------------ internals

  // ------------------------------------------------------------------ in-app invites (app 1.0.43)

  /// Invites addressed to the signed-in person (feedback rn6tEHKwllnbVmHG5yrd), newest server order.
  Stream<List<GroupInvite>> invites() => _switchMap<String?, List<GroupInvite>>(
        _loadedUid.stream,
        (String? uid) => uid == null ? Stream<List<GroupInvite>>.value(const <GroupInvite>[]) : _invitesFor(uid),
      );

  Stream<List<GroupInvite>> _invitesFor(String uid) {
    late StreamController<List<GroupInvite>> out;
    AutoCloseable? handle;
    out = StreamController<List<GroupInvite>>(
      onListen: () {
        final GroupsRemote? remote = _remote();
        if (remote == null) {
          out.add(const <GroupInvite>[]);
          return;
        }
        try {
          handle = remote.listenInvites(uid, (List<GroupInvite> l) {
            if (!out.isClosed) out.add(List<GroupInvite>.unmodifiable(l));
          }, (Exception e) => _lastListenError = e);
        } on Object {
          out.add(const <GroupInvite>[]);
        }
      },
      onCancel: () {
        handle?.close();
        handle = null;
      },
    );
    return out.stream;
  }

  /// People you could invite to [groupId] from inside the app: members of your other groups and [family], minus the
  /// group's members and you. (uid, name), by name.
  List<(String, String)> invitable(String groupId, {Iterable<(String, String)> family = const <(String, String)>[]}) {
    final String? me = uid;
    final Group? g = group(groupId);
    final Map<String, String> people = <String, String>{};
    for (final Group other in _state.value.groups) {
      if (other.id == groupId) continue;
      for (final GroupMember m in other.sortedMembers) {
        people[m.uid] = m.name;
      }
    }
    for (final (String u, String name) in family) {
      people.putIfAbsent(u, () => name);
    }
    people.removeWhere((String u, String _) => u == me || (g?.isMember(u) ?? false));
    return <(String, String)>[for (final MapEntry<String, String> e in people.entries) (e.key, e.value)]
      ..sort(((String, String) a, (String, String) b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
  }

  Future<GroupResult> inviteFriend(String groupId, String toUid, String toName) =>
      _withUser((AuthUser user, GroupsRemote remote) async {
        await remote.invite(groupId, toUid);
        return GroupResultOk(group: group(groupId), message: 'Invited $toName. They will see it in Groups.');
      });

  /// Joins with the invite's code, then clears the invite.
  Future<GroupResult> acceptInvite(GroupInvite invite) async {
    final GroupResult r = await join(invite.code);
    if (r is GroupResultOk) {
      try {
        await _remote()?.dismissInvite(invite.id);
      } on Object {
        // it is cleared next time; joining again just says "already in"
      }
    }
    return r;
  }

  Future<void> dismissInvite(GroupInvite invite) async {
    try {
      await _remote()?.dismissInvite(invite.id);
    } on Object {
      // offline: it comes back next time
    }
  }

  Future<GroupResult> _withUser(Future<GroupResult> Function(AuthUser user, GroupsRemote remote) block) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const GroupResultNeedsSignIn();
    await _switchTo(user.uid);
    final GroupsRemote? remote = _remote();
    if (remote == null) return const GroupResultFailed(noServer);
    try {
      return await block(user, remote);
    } on GroupsException catch (e) {
      return GroupResultFailed(e.message);
    } on Object {
      // Kotlin `catch (e: Exception)`: require() failures (IllegalArgumentException) land here too.
      return const GroupResultFailed(generic);
    }
  }

  /// Loads [uid]'s cached groups and (re)attaches the live listener. Idempotent.
  Future<void> _switchTo(String? uid) => _switchLock.withLock(() async {
        if (uid == _loadedUid.value && (uid == null || _groupsHandle != null || _remote() == null)) return;
        _groupsHandle?.close();
        _groupsHandle = null;
        final GroupsSnapshot snapshot = uid == null
            ? const GroupsSnapshot()
            : (uid == _loadedUid.value ? _state.value : await _cache.load(uid) ?? const GroupsSnapshot());
        _state.value = snapshot;
        _loadedUid.value = uid;
        _publish();
        if (uid != null) {
          try {
            _groupsHandle = _remote()?.listenGroups(
              uid,
              (List<Group> list) => _onRemoteGroups(uid, list),
              (Exception e) => _lastListenError = e,
            );
          } on Object {
            _groupsHandle = null;
          }
        }
      });

  void _onRemoteGroups(String uid, List<Group> list) {
    _update(uid, (GroupsSnapshot s) {
      final Set<String> ids = list.map((Group it) => it.id).toSet();
      return s.copyWith(
        groups: list,
        recipes: <String, List<GroupRecipe>>{
          for (final MapEntry<String, List<GroupRecipe>> e in s.recipes.entries)
            if (ids.contains(e.key)) e.key: e.value,
        },
      );
    });
  }

  void _onRemoteRecipes(String uid, String groupId, List<GroupRecipe> list) {
    // An unshare has landed once the server copy is gone (or was shared again since).
    _unshared.removeWhere(((String, String) k, int at) =>
        k.$1 == groupId && !list.any((GroupRecipe r) => r.id == k.$2 && r.sharedAt <= at));
    _update(uid, (GroupsSnapshot s) {
      final Map<String, GroupRecipe> byId = <String, GroupRecipe>{for (final GroupRecipe r in list) r.id: r};
      return s.copyWith(
        recipes: <String, List<GroupRecipe>>{...s.recipes, groupId: list},
        // Our share has landed once the server copy is at least as new.
        pendingShares: s.pendingShares
            .where((GroupRecipe p) => !(p.groupId == groupId && (byId[p.id]?.sharedAt ?? -1) >= p.sharedAt))
            .toList(),
        pendingVotes: s.pendingVotes
            .where((PendingVote v) => !(v.groupId == groupId && byId[v.recipeId]?.votes[uid] == v.stars))
            .toList(),
      );
    });
  }

  void _upsertGroup(String uid, Group g) {
    _update(uid, (GroupsSnapshot s) => s.copyWith(groups: <Group>[...s.groups.where((Group it) => it.id != g.id), g]));
  }

  void _update(String uid, GroupsSnapshot Function(GroupsSnapshot) change) {
    if (_loadedUid.value != uid) return;
    _state.update(change);
    _publish();
    final GroupsSnapshot snap = _state.value;
    unawaited(() async {
      try {
        if (_loadedUid.value == uid) await _cache.save(uid, snap);
      } on Object {
        // Kotlin runCatching.
      }
    }());
  }

  void _publish() {
    final List<Group> sorted = sortedBy<Group>(_state.value.groups, (Group it) => it.name.kotlinLowercase());
    _groups.value = List<Group>.unmodifiable(sorted);
    _boxes.value = List<Box>.unmodifiable(<Box>[myBoxEntry, ...sorted.map((Group it) => it.box)]);
  }

  List<GroupRecipe> _visibleRecipes(GroupsSnapshot s, String groupId, String uid) {
    final Map<String, GroupRecipe> merged = <String, GroupRecipe>{};
    for (final GroupRecipe r in s.recipes[groupId] ?? const <GroupRecipe>[]) {
      final int? unsharedAt = _unshared[(groupId, r.id)];
      if (unsharedAt != null && r.sharedAt <= unsharedAt) continue;
      if (_blocked.value.contains(r.ownerUid)) continue;
      merged[r.id] = r;
    }
    for (final GroupRecipe p in s.pendingShares.where((GroupRecipe it) => it.groupId == groupId)) {
      final GroupRecipe? remote = merged[p.id];
      if (remote == null || remote.sharedAt < p.sharedAt) merged[p.id] = p.copyWith(votes: remote?.votes ?? p.votes);
    }
    for (final PendingVote v in s.pendingVotes.where((PendingVote it) => it.groupId == groupId)) {
      final GroupRecipe? r = merged[v.recipeId];
      if (r != null) merged[v.recipeId] = r.copyWith(votes: <String, int>{...r.votes, uid: v.stars});
    }
    return sortedByDescending<GroupRecipe>(merged.values.toList(), (GroupRecipe it) => it.sharedAt);
  }

  GroupMember _memberFor(AuthUser user, GroupRole role, int now) =>
      GroupMember(user.uid, _displayName(user), photoUrl: user.photoUrl, role: role, joinedAt: now);

  String _displayName(AuthUser user) {
    final String? d = user.displayName;
    if (d != null && d.kotlinIsNotBlank) return d;
    final String? local = user.email?.substringBefore('@');
    if (local != null && local.kotlinIsNotBlank) return local;
    return 'Me';
  }

  /// Firestore-style id: 20 letters and digits (never starts with the old stub prefix "group-").
  String _newGroupId() {
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < 20; i++) {
      sb.write(_idChars[_random.nextInt(_idChars.length)]);
    }
    return sb.toString();
  }

  static const Box myBoxEntry = Box(myBox, 'My box', false);
  static const String _idChars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  static const String generic = 'Something went wrong with the group. Try again in a minute.';
  static const String gone = "That group isn't on this phone any more.";
  static const String ownerOnly = "Only the group's owner can do that.";
  static const String noServer = "Groups can't reach the server from this phone yet.";

  /// Todd's change (1.0.3).
  static const String clearVoteFailed = "Couldn't clear your vote. Check your connection and try again.";
}

/// Kotlin `flatMapLatest`: each value of [source] starts [f]'s stream and cancels the previous one.
Stream<R> _switchMap<T, R>(Stream<T> source, Stream<R> Function(T) f) {
  late StreamController<R> out;
  StreamSubscription<T>? outer;
  StreamSubscription<R>? inner;
  out = StreamController<R>(
    onListen: () {
      outer = source.listen((T v) {
        final StreamSubscription<R>? old = inner;
        inner = null;
        unawaited(old?.cancel());
        inner = f(v).listen(out.add, onError: out.addError);
      }, onError: out.addError);
    },
    onCancel: () async {
      await inner?.cancel();
      await outer?.cancel();
    },
  );
  return out.stream;
}
