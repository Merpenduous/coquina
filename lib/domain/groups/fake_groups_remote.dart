// Port of domain/groups/FakeGroupsRemote.kt.
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import 'groups.dart';

@immutable
final class _Invite {
  const _Invite(this.groupId, this.createdBy, this.expiresAt);

  final String groupId;
  final String createdBy;
  final int expiresAt;
}

/// In-memory stand-in for Firestore + the joinGroup callable, with the same rules the server enforces (owner-only
/// rename/remove, join only with a live invite code). [currentMember] says who is calling.
/// Listeners fire synchronously, so tests need no waiting.
class FakeGroupsRemote implements GroupsRemote {
  FakeGroupsRemote({this.now = _defaultNow, this.currentMember = _nobody});

  static int _defaultNow() => 1700000000000;

  static GroupMember? _nobody() => null;

  /// Kotlin `FakeGroupsRemote.NOT_FOUND`.
  static const String notFound = "That invite code isn't valid. Check it, or ask for a new one.";

  /// Kotlin `FakeGroupsRemote.EXPIRED`.
  static const String expired = "That invite has expired. Ask the group's owner for a new code.";

  /// Kotlin `FakeGroupsRemote.REMOVED`: joinGroup's permission-denied: the owner removed this person (see removedUids
  /// in firestore.rules).
  static const String removed = 'The group owner removed you from this group.';

  /// Epoch milliseconds "now".
  int Function() now;
  GroupMember? Function() currentMember;

  final Map<String, Group> _groups = <String, Group>{};
  final Map<String, _Invite> _invites = <String, _Invite>{};
  final Map<String, Map<String, GroupRecipe>> _recipes = <String, Map<String, GroupRecipe>>{};
  final Map<String, Set<String>> _removed = <String, Set<String>>{};

  // Records compare by value (uid and the identical callback), like Kotlin's Pair in `remove(entry)`.
  final List<(String, void Function(List<Group>))> _groupListeners = <(String, void Function(List<Group>))>[];
  final List<(String, void Function(List<GroupRecipe>))> _recipeListeners =
      <(String, void Function(List<GroupRecipe>))>[];

  /// Set to make every call fail as if offline.
  bool offline = false;

  int _joinCalls = 0;

  int get joinCalls => _joinCalls;

  Group? group(String id) => _groups[id];

  List<Group> allGroups() => _groups.values.toList();

  String? inviteFor(String code) => _invites[code]?.groupId;

  String _uid() => currentMember()?.uid ?? (throw GroupsException(GroupResult.signInMessage));

  void _checkOnline() {
    if (offline) throw GroupsException("You're offline.", transient: true);
  }

  @override
  AutoCloseable listenGroups(String uid, void Function(List<Group>) onGroups, void Function(Exception) onError) {
    final (String, void Function(List<Group>)) entry = (uid, onGroups);
    _groupListeners.add(entry);
    onGroups(_groupsOf(uid));
    return AutoCloseable(() => _groupListeners.remove(entry));
  }

  @override
  AutoCloseable listenRecipes(
    String groupId,
    void Function(List<GroupRecipe>) onRecipes,
    void Function(Exception) onError,
  ) {
    final (String, void Function(List<GroupRecipe>)) entry = (groupId, onRecipes);
    _recipeListeners.add(entry);
    onRecipes(_recipes[groupId]?.values.toList() ?? <GroupRecipe>[]);
    return AutoCloseable(() => _recipeListeners.remove(entry));
  }

  @override
  Future<void> createGroup(Group group, GroupMember creator) async {
    _checkOnline();
    // Kotlin `require(...)`: IllegalArgumentException.
    if (!(creator.uid == _uid() && group.ownerUid == creator.uid)) {
      throw ArgumentError('Only you can be the owner');
    }
    _groups[group.id] = group.copyWith(members: <GroupMember>[creator.copyWith(role: GroupRole.owner)]);
    final String? code = group.inviteCode;
    if (code != null) _invites[code] = _Invite(group.id, creator.uid, group.inviteExpiresAt ?? longMaxValue);
    _notifyGroups();
  }

  @override
  Future<void> rename(String groupId, String name) async {
    _checkOnline();
    final Group g = _ownedGroup(groupId);
    _groups[groupId] = g.copyWith(name: name);
    _notifyGroups();
  }

  @override
  Future<InviteRotation?> removeMember(String groupId, String uid, {InviteRotation? rotation}) async {
    _checkOnline();
    final String me = _uid();
    final Group g = _groups[groupId] ?? (throw GroupsException('That group no longer exists.'));
    if (uid != me && !g.isOwner(me)) throw GroupsException("Only the group's owner can remove people.");
    if (uid == g.ownerUid) throw GroupsException("The owner can't leave while others are in the group.");
    Group updated = g.copyWith(members: g.members.where((GroupMember m) => m.uid != uid).toList());
    InviteRotation? written;
    if (uid != me) {
      // Same as the server: the removed person is barred from rejoining and the invite is rotated.
      _removed.putIfAbsent(groupId, () => <String>{}).add(uid);
      final InviteRotation r =
          rotation ?? InviteRotation(g.inviteCode, InviteCodes.generate(), now() + InviteCodes.expiryMillis);
      final String? old = r.oldCode ?? g.inviteCode;
      if (old != null) _invites.remove(old);
      _invites[r.newCode] = _Invite(groupId, me, r.expiresAt);
      updated = updated.copyWith(inviteCode: r.newCode, inviteExpiresAt: r.expiresAt);
      written = InviteRotation(g.inviteCode, r.newCode, r.expiresAt);
    }
    _groups[groupId] = updated;
    _notifyGroups();
    return written;
  }

  @override
  Future<void> deleteGroup(String groupId, String? inviteCode) async {
    _checkOnline();
    final Group g = _ownedGroup(groupId);
    if (g.members.length > 1) throw GroupsException('Remove the other members first.');
    _groups.remove(groupId);
    if (inviteCode != null) _invites.remove(inviteCode);
    _notifyGroups();
  }

  @override
  Future<void> replaceInvite(String groupId, String? oldCode, String newCode, String createdBy, int expiresAt) async {
    _checkOnline();
    final Group g = _ownedGroup(groupId);
    if (oldCode != null) _invites.remove(oldCode);
    _invites[newCode] = _Invite(groupId, createdBy, expiresAt);
    _groups[groupId] = g.copyWith(inviteCode: newCode, inviteExpiresAt: expiresAt);
    _notifyGroups();
  }

  @override
  Future<JoinResponse> join(String code) async {
    _joinCalls++;
    _checkOnline();
    final GroupMember me = currentMember() ?? (throw GroupsException(GroupResult.signInMessage));
    final String normalized = InviteCodes.normalize(code) ?? (throw GroupsException(GroupResult.badCodeMessage));
    final _Invite invite = _invites[normalized] ?? (throw GroupsException(notFound));
    if (invite.expiresAt <= now()) throw GroupsException(expired);
    final Group? found = _groups[invite.groupId];
    final Group g = (found != null && found.inviteCode == normalized) ? found : (throw GroupsException(notFound));
    if (g.isMember(me.uid)) return JoinResponse(g.id, g.name, true);
    if (_removed[g.id]?.contains(me.uid) ?? false) throw GroupsException(removed);
    _groups[g.id] = g.copyWith(
      members: <GroupMember>[...g.members, me.copyWith(role: GroupRole.member, joinedAt: now())],
    );
    _notifyGroups();
    return JoinResponse(g.id, g.name, false);
  }

  /// Todd's change (1.0.3). Like the rules: a member, and only their own vote.
  @override
  Future<void> clearVote(String groupId, String recipeId, String uid) async {
    _checkOnline();
    final Group g = _groups[groupId] ?? (throw GroupsException('That group no longer exists.'));
    if (!g.isMember(_uid()) || uid != _uid()) throw GroupsException('Missing or insufficient permissions.');
    final GroupRecipe? r = _recipes[groupId]?[recipeId];
    if (r == null || !r.votes.containsKey(uid)) return;
    putRecipe(r.copyWith(votes: <String, int>{...r.votes}..remove(uid)));
  }

  // ---- App 1.0.43: in-app invites ----

  /// Invites on the "server", by id ({toUid}_{groupId}), with who they are for.
  final Map<String, (String, GroupInvite)> inbox = <String, (String, GroupInvite)>{};

  /// (groupId, toUid) for every invite sent.
  final List<(String, String)> sentInvites = <(String, String)>[];
  final List<(String, void Function(List<GroupInvite>))> _inviteListeners = <(String, void Function(List<GroupInvite>))>[];

  void _emitInvites() {
    for (final (String uid, void Function(List<GroupInvite>) f) in List<(String, void Function(List<GroupInvite>))>.of(_inviteListeners)) {
      f(<GroupInvite>[for (final (String to, GroupInvite i) in inbox.values) if (to == uid) i]);
    }
  }

  /// An invite for [toUid] arrives (as if someone invited them).
  void putInvite(String toUid, GroupInvite invite) {
    inbox[invite.id] = (toUid, invite);
    _emitInvites();
  }

  @override
  AutoCloseable listenInvites(String uid, void Function(List<GroupInvite>) onInvites, void Function(Exception) onError) {
    final (String, void Function(List<GroupInvite>)) entry = (uid, onInvites);
    _inviteListeners.add(entry);
    onInvites(<GroupInvite>[for (final (String to, GroupInvite i) in inbox.values) if (to == uid) i]);
    return AutoCloseable(() => _inviteListeners.remove(entry));
  }

  @override
  Future<void> invite(String groupId, String toUid) async {
    _checkOnline();
    final Group g = _groups[groupId] ?? (throw GroupsException("That group isn't there any more."));
    if (!g.isMember(_uid())) throw GroupsException("You're not in that group.");
    if (g.isMember(toUid)) throw GroupsException("They're already in the group.");
    sentInvites.add((groupId, toUid));
    putInvite(toUid, GroupInvite('${toUid}_$groupId', groupId, g.name, currentMember()?.name ?? 'Someone', g.inviteCode ?? ''));
  }

  @override
  Future<void> dismissInvite(String inviteId) async {
    _checkOnline();
    inbox.remove(inviteId);
    _emitInvites();
  }

  // ---- test helpers: what other members do on their phones ----

  /// Puts a group on the "server" directly (another person's group).
  void seedGroup(Group group) {
    _groups[group.id] = group;
    final String? code = group.inviteCode;
    if (code != null) _invites[code] = _Invite(group.id, group.ownerUid, group.inviteExpiresAt ?? longMaxValue);
    _notifyGroups();
  }

  /// Another member shares or updates a recipe (or the outbox delivered ours).
  void putRecipe(GroupRecipe recipe) {
    _recipes.putIfAbsent(recipe.groupId, () => <String, GroupRecipe>{})[recipe.id] = recipe;
    _notifyRecipes(recipe.groupId);
  }

  void setVote(String groupId, String recipeId, String uid, int stars) {
    final GroupRecipe? r = _recipes[groupId]?[recipeId];
    if (r == null) return;
    putRecipe(r.copyWith(votes: <String, int>{...r.votes, uid: stars}));
  }

  Group _ownedGroup(String groupId) {
    final Group g = _groups[groupId] ?? (throw GroupsException('That group no longer exists.'));
    if (!g.isOwner(_uid())) throw GroupsException("Only the group's owner can do that.");
    return g;
  }

  List<Group> _groupsOf(String uid) => _groups.values.where((Group g) => g.isMember(uid)).toList();

  void _notifyGroups() {
    for (final (String uid, void Function(List<Group>) cb) in _groupListeners.toList()) {
      cb(_groupsOf(uid));
    }
  }

  void _notifyRecipes(String groupId) {
    final List<GroupRecipe> list = _recipes[groupId]?.values.toList() ?? <GroupRecipe>[];
    for (final (String id, void Function(List<GroupRecipe>) cb) in _recipeListeners.toList()) {
      if (id == groupId) cb(list);
    }
  }
}
