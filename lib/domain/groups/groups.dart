// Port of domain/groups/Groups.kt.
//
// Groups (milestone 2). Firestore layout, shared with Claude/firebase/firestore.rules and functions/groups.js:
//
//   groups/{groupId}                     {name, ownerUid, members: {uid: {name, photoUrl, role, joinedAt}},
//                                         memberUids: [uid], inviteCode, inviteExpiresAt, createdAt}
//   groups/{groupId}/recipes/{recipeId}  a shared COPY of a recipe: recipe fields + ownerUid, ownerName, sharedAt
//   groups/{groupId}/recipes/{id}/ratings/{uid}   {stars, at}: one vote per member
//   invites/{code}                       {groupId, createdBy, expiresAt, createdAt}; read only by joinGroup
//
// Joining is the callable `joinGroup({code})` (the only way to add yourself to `members`).
//
// Names: Kotlin `const val`s are lowerCamel here (the Dart lints refuse SCREAMING_CAPS), so InviteCodes.ALPHABET is
// [InviteCodes.alphabet], GroupNames.MAX is [GroupNames.max], GroupResult.SIGN_IN_MESSAGE is
// [GroupResult.signInMessage]. The nested Kotlin result types are `<Outer><Inner>`: GroupResult.Ok is [GroupResultOk].
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import '../model/models.dart';

Map<String, Object?> _obj(Object? value, String path) => KotlinJson.decodeObject(value, path);

enum GroupRole {
  owner('OWNER'),
  member('MEMBER');

  const GroupRole(this.wire);

  /// The Kotlin enum name, as stored and synced.
  final String wire;

  static GroupRole? fromWire(String wire) {
    for (final GroupRole r in values) {
      if (r.wire == wire) return r;
    }
    return null;
  }

  static GroupRole decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

@immutable
final class GroupMember {
  const GroupMember(this.uid, this.name, {this.photoUrl, this.role = GroupRole.member, this.joinedAt = 0});

  factory GroupMember.fromJson(Map<String, Object?> json) => GroupMember(
        KotlinJson.required(json, 'uid', KotlinJson.decodeString),
        KotlinJson.required(json, 'name', KotlinJson.decodeString),
        photoUrl: KotlinJson.nullable(json, 'photoUrl', KotlinJson.decodeString),
        role: KotlinJson.optional(json, 'role', GroupRole.decode, () => GroupRole.member),
        joinedAt: KotlinJson.optional(json, 'joinedAt', KotlinJson.decodeLong, () => 0),
      );

  static GroupMember decode(Object? value, String path) => GroupMember.fromJson(_obj(value, path));

  final String uid;
  final String name;
  final String? photoUrl;
  final GroupRole role;

  /// Epoch milliseconds (Kotlin Long).
  final int joinedAt;

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'uid': uid,
      'name': name,
      if (d || photoUrl != null) 'photoUrl': photoUrl,
      if (d || role != GroupRole.member) 'role': role.wire,
      if (d || joinedAt != 0) 'joinedAt': joinedAt,
    };
  }

  GroupMember copyWith({String? uid, String? name, Object? photoUrl = unset, GroupRole? role, int? joinedAt}) =>
      GroupMember(
        uid ?? this.uid,
        name ?? this.name,
        photoUrl: copyArg<String?>(photoUrl, this.photoUrl),
        role: role ?? this.role,
        joinedAt: joinedAt ?? this.joinedAt,
      );

  @override
  bool operator ==(Object other) =>
      other is GroupMember &&
      other.uid == uid &&
      other.name == name &&
      other.photoUrl == photoUrl &&
      other.role == role &&
      other.joinedAt == joinedAt;

  @override
  int get hashCode => Object.hash(uid, name, photoUrl, role, joinedAt);

  @override
  String toString() =>
      'GroupMember(uid=$uid, name=$name, photoUrl=${kotlinToString(photoUrl)}, role=$role, joinedAt=$joinedAt)';
}

@immutable
final class Group {
  const Group(
    this.id,
    this.name,
    this.ownerUid, {
    this.members = const <GroupMember>[],
    this.inviteCode,
    this.inviteExpiresAt,
    this.createdAt = 0,
  });

  factory Group.fromJson(Map<String, Object?> json) => Group(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'name', KotlinJson.decodeString),
        KotlinJson.required(json, 'ownerUid', KotlinJson.decodeString),
        members: KotlinJson.optional(
          json,
          'members',
          (Object? v, String p) => KotlinJson.decodeList(v, p, GroupMember.decode),
          () => const <GroupMember>[],
        ),
        inviteCode: KotlinJson.nullable(json, 'inviteCode', KotlinJson.decodeString),
        inviteExpiresAt: KotlinJson.nullable(json, 'inviteExpiresAt', KotlinJson.decodeLong),
        createdAt: KotlinJson.optional(json, 'createdAt', KotlinJson.decodeLong, () => 0),
      );

  static Group decode(Object? value, String path) => Group.fromJson(_obj(value, path));

  final String id;
  final String name;
  final String ownerUid;
  final List<GroupMember> members;
  final String? inviteCode;

  /// Epoch milliseconds (Kotlin Long).
  final int? inviteExpiresAt;
  final int createdAt;

  bool isOwner(String? uid) => uid != null && uid == ownerUid;

  bool isMember(String? uid) => uid != null && members.any((GroupMember m) => m.uid == uid);

  GroupMember? member(String? uid) => members.firstWhereOrNull((GroupMember m) => m.uid == uid);

  /// Owner first, then by name (Kotlin `lowercase()`, compared by UTF-16 code unit). Stable, like Kotlin's sortedWith.
  List<GroupMember> get sortedMembers => sortedWith<GroupMember>(members, (GroupMember a, GroupMember b) {
        // Kotlin compareBy { it.role != OWNER }: Boolean order, false (the owner) before true.
        final int c = _compareBool(a.role != GroupRole.owner, b.role != GroupRole.owner);
        if (c != 0) return c;
        return a.name.kotlinLowercase().compareTo(b.name.kotlinLowercase());
      });

  bool inviteValid(int now) => inviteCode != null && (inviteExpiresAt == null || inviteExpiresAt! > now);

  Box get box => Box(id, name, true);

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'name': name,
      'ownerUid': ownerUid,
      if (d || members.isNotEmpty)
        'members': <Map<String, Object?>>[for (final GroupMember m in members) m.toJson(encodeDefaults: d)],
      if (d || inviteCode != null) 'inviteCode': inviteCode,
      if (d || inviteExpiresAt != null) 'inviteExpiresAt': inviteExpiresAt,
      if (d || createdAt != 0) 'createdAt': createdAt,
    };
  }

  Group copyWith({
    String? id,
    String? name,
    String? ownerUid,
    List<GroupMember>? members,
    Object? inviteCode = unset,
    Object? inviteExpiresAt = unset,
    int? createdAt,
  }) =>
      Group(
        id ?? this.id,
        name ?? this.name,
        ownerUid ?? this.ownerUid,
        members: members ?? this.members,
        inviteCode: copyArg<String?>(inviteCode, this.inviteCode),
        inviteExpiresAt: copyArg<int?>(inviteExpiresAt, this.inviteExpiresAt),
        createdAt: createdAt ?? this.createdAt,
      );

  @override
  bool operator ==(Object other) =>
      other is Group &&
      other.id == id &&
      other.name == name &&
      other.ownerUid == ownerUid &&
      const ListEquality<GroupMember>().equals(other.members, members) &&
      other.inviteCode == inviteCode &&
      other.inviteExpiresAt == inviteExpiresAt &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        ownerUid,
        const ListEquality<GroupMember>().hash(members),
        inviteCode,
        inviteExpiresAt,
        createdAt,
      );

  @override
  String toString() => 'Group(id=$id, name=$name, ownerUid=$ownerUid, members=${kotlinToString(members)}, '
      'inviteCode=${kotlinToString(inviteCode)}, inviteExpiresAt=${kotlinToString(inviteExpiresAt)}, '
      'createdAt=$createdAt)';
}

int _compareBool(bool a, bool b) => a == b ? 0 : (a ? 1 : -1);

Map<String, int> _decodeVotes(Object? value, String path) {
  final Map<String, Object?> json = KotlinJson.decodeObject(value, path);
  return Map<String, int>.unmodifiable(<String, int>{
    for (final MapEntry<String, Object?> e in json.entries) e.key: KotlinJson.decodeInt(e.value, '$path.${e.key}'),
  });
}

/// A recipe shared into a group box, with every member's vote (uid -> 1..5).
@immutable
final class GroupRecipe {
  const GroupRecipe(
    this.groupId,
    this.recipe,
    this.ownerUid, {
    this.ownerName,
    this.sharedAt = 0,
    this.votes = const <String, int>{},
  });

  factory GroupRecipe.fromJson(Map<String, Object?> json) => GroupRecipe(
        KotlinJson.required(json, 'groupId', KotlinJson.decodeString),
        KotlinJson.required(json, 'recipe', Recipe.decode),
        KotlinJson.required(json, 'ownerUid', KotlinJson.decodeString),
        ownerName: KotlinJson.nullable(json, 'ownerName', KotlinJson.decodeString),
        sharedAt: KotlinJson.optional(json, 'sharedAt', KotlinJson.decodeLong, () => 0),
        votes: KotlinJson.optional(json, 'votes', _decodeVotes, () => const <String, int>{}),
      );

  static GroupRecipe decode(Object? value, String path) => GroupRecipe.fromJson(_obj(value, path));

  final String groupId;
  final Recipe recipe;
  final String ownerUid;
  final String? ownerName;

  /// Epoch milliseconds (Kotlin Long).
  final int sharedAt;

  /// uid -> stars (1..5; anything else is ignored by [average], [voteCount] and [myVote]).
  final Map<String, int> votes;

  String get id => recipe.id;

  double? get average => Ratings.average(votes.values);

  int get voteCount => votes.values.where(_inStars).length;

  int? myVote(String? uid) {
    if (uid == null) return null;
    final int? v = votes[uid];
    return v != null && _inStars(v) ? v : null;
  }

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'groupId': groupId,
      'recipe': recipe.toJson(encodeDefaults: d),
      'ownerUid': ownerUid,
      if (d || ownerName != null) 'ownerName': ownerName,
      if (d || sharedAt != 0) 'sharedAt': sharedAt,
      if (d || votes.isNotEmpty) 'votes': Map<String, int>.of(votes),
    };
  }

  GroupRecipe copyWith({
    String? groupId,
    Recipe? recipe,
    String? ownerUid,
    Object? ownerName = unset,
    int? sharedAt,
    Map<String, int>? votes,
  }) =>
      GroupRecipe(
        groupId ?? this.groupId,
        recipe ?? this.recipe,
        ownerUid ?? this.ownerUid,
        ownerName: copyArg<String?>(ownerName, this.ownerName),
        sharedAt: sharedAt ?? this.sharedAt,
        votes: votes ?? this.votes,
      );

  @override
  bool operator ==(Object other) =>
      other is GroupRecipe &&
      other.groupId == groupId &&
      other.recipe == recipe &&
      other.ownerUid == ownerUid &&
      other.ownerName == ownerName &&
      other.sharedAt == sharedAt &&
      const MapEquality<String, int>().equals(other.votes, votes);

  @override
  int get hashCode =>
      Object.hash(groupId, recipe, ownerUid, ownerName, sharedAt, const MapEquality<String, int>().hash(votes));

  @override
  String toString() => 'GroupRecipe(groupId=$groupId, recipe=$recipe, ownerUid=$ownerUid, '
      'ownerName=${kotlinToString(ownerName)}, sharedAt=$sharedAt, votes=${kotlinToString(votes)})';
}

bool _inStars(int v) => v >= 1 && v <= 5;

abstract final class Ratings {
  /// Mean of the 1..5 values (others ignored); null when there are none.
  static double? average(Iterable<int> values) {
    final List<int> valid = values.where(_inStars).toList();
    if (valid.isEmpty) return null;
    final int sum = valid.fold(0, (int a, int b) => toInt32(a + b));
    return sum.toDouble() / valid.length;
  }

  /// "4.5" / "4" (one decimal, trailing .0 dropped).
  static String format(double avg) {
    final double r = javaMathRound(avg * 10) / 10.0;
    return r.remainder(1.0) == 0.0 ? kotlinDoubleToLong(r).toString() : kotlinDoubleToString(r);
  }

  /// "4.5 · 3 votes · you 5", "No votes yet · tap to vote".
  static String summary(GroupRecipe recipe, String? uid) {
    final double? avg = recipe.average;
    final int? mine = recipe.myVote(uid);
    final int count = recipe.voteCount;
    final String base = avg == null ? 'No votes yet' : '${format(avg)} · $count vote${count == 1 ? '' : 's'}';
    return mine != null ? '$base · you $mine' : '$base · tap to vote';
  }
}

/// The invite that replaces [oldCode] when the owner removes someone.
@immutable
final class InviteRotation {
  const InviteRotation(this.oldCode, this.newCode, this.expiresAt);

  final String? oldCode;
  final String newCode;

  /// Epoch milliseconds (Kotlin Long).
  final int expiresAt;

  InviteRotation copyWith({Object? oldCode = unset, String? newCode, int? expiresAt}) => InviteRotation(
        copyArg<String?>(oldCode, this.oldCode),
        newCode ?? this.newCode,
        expiresAt ?? this.expiresAt,
      );

  @override
  bool operator ==(Object other) =>
      other is InviteRotation && other.oldCode == oldCode && other.newCode == newCode && other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(oldCode, newCode, expiresAt);

  @override
  String toString() => 'InviteRotation(oldCode=${kotlinToString(oldCode)}, newCode=$newCode, expiresAt=$expiresAt)';
}

/// Invite codes: 8 characters from an alphabet with no look-alikes (no 0/O, 1/I/L).
abstract final class InviteCodes {
  /// Kotlin `ALPHABET`. Must equal functions/groups.js INVITE_ALPHABET.
  static const String alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// Kotlin `LENGTH`.
  static const int length = 8;

  /// Kotlin `EXPIRY_DAYS`.
  static const int expiryDays = 30;

  /// Kotlin `EXPIRY_MILLIS` (a Long): 2,592,000,000.
  static const int expiryMillis = expiryDays * 24 * 60 * 60 * 1000;

  /// Todd's change (1.0.33): invite links point at the web app. Kotlin's `LINK_BASE` was [oldLinkBase], whose links
  /// keep working.
  static const String linkBase = 'https://coquina.classical.coffee/join/';

  /// Kotlin `LINK_BASE`: links shared before 1.0.33.
  static const String oldLinkBase = 'https://recipe-14bb2.web.app/join/';

  /// Kotlin `APP_LINK_BASE`.
  static const String appLinkBase = 'coquina://join/';

  /// Kotlin `PLAY_URL`.
  static const String playUrl = 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina';

  static final RegExp _shape = RegExp('^[$alphabet]{$length}\$');

  /// [random] defaults to a secure source ([KotlinRandom.secureRandom], security review 1.0.38): the code is the
  /// only key to the group, so it must not be guessable from the phone's ordinary random numbers.
  static String generate({KotlinRandom? random}) {
    final KotlinRandom r = random ?? KotlinRandom.secureRandom;
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < length; i++) {
      sb.write(alphabet[r.nextInt(alphabet.length)]);
    }
    return sb.toString();
  }

  static bool isValidShape(String code) => code.kotlinMatches(_shape);

  /// What a person typed or pasted -> a code, or null. Case, spaces and dashes are ignored ("abcd-2345" works);
  /// a full invite link or app link works too.
  static String? normalize(String? input) {
    if (input == null) return null;
    final String trimmed = input.kotlinTrim();
    final String? fromLinkCode = fromLink(trimmed);
    if (fromLinkCode != null) return fromLinkCode;
    // Space, dash and NO-BREAK SPACE (U+00A0) are dropped.
    final String cleaned = _filterNot(trimmed.kotlinUppercase(), (int c) => c == 0x20 || c == 0x2D || c == 0xA0);
    return isValidShape(cleaned) ? cleaned : null;
  }

  /// `https://recipe-14bb2.web.app/join/CODE` or `coquina://join/CODE` (query, slash and fragment ignored).
  static String? fromLink(String? link) {
    if (link == null) return null;
    final String s = link.kotlinTrim();
    final String rest;
    if (s.startsWithIgnoreCase(appLinkBase)) {
      rest = s.substring(appLinkBase.length);
    } else if (s.startsWithIgnoreCase(linkBase)) {
      rest = s.substring(linkBase.length);
    } else if (s.startsWithIgnoreCase(linkBase.replaceAll('https://', 'http://'))) {
      rest = s.substring(linkBase.length - 1);
    } else if (s.startsWithIgnoreCase(oldLinkBase)) {
      rest = s.substring(oldLinkBase.length);
    } else if (s.startsWithIgnoreCase(oldLinkBase.replaceAll('https://', 'http://'))) {
      rest = s.substring(oldLinkBase.length - 1);
    } else {
      return null;
    }
    final String code = _filterNot(
      rest.substringBefore('?').substringBefore('#').trimEndChars('/').kotlinUppercase(),
      (int c) => c == 0x2D,
    );
    return isValidShape(code) ? code : null;
  }

  static String link(String code) => linkBase + code;

  /// The text the share sheet sends.
  static String shareText(String groupName, String code) => 'Join "$groupName" on Coquina, our shared recipe box: '
      '${link(code)}\n'
      'No link? Open Coquina > Groups > Join with a code, and type $code';

  /// "ABCD 2345", easier to read aloud.
  static String display(String code) =>
      code.length == length ? '${code.substring(0, 4)} ${code.substring(4)}' : code;
}

/// Kotlin `String.filterNot { predicate(char) }`, per UTF-16 code unit.
String _filterNot(String s, bool Function(int c) predicate) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (!predicate(c)) sb.writeCharCode(c);
  }
  return sb.toString();
}

abstract final class GroupNames {
  /// Kotlin `MAX`.
  static const int max = 40;

  static final RegExp _spaces = RegExp('${JavaRegex.whitespace}+');

  /// Trimmed, inner whitespace (Java `\s`, ASCII only) collapsed, at most [max] characters; null when empty.
  static String? clean(String input) {
    final String s = input.kotlinTrim().replaceAll(_spaces, ' ');
    final String out = s.take(max).kotlinTrim();
    return out.isNotEmpty ? out : null;
  }
}

/// Outcome of a group action, in words a person can read.
sealed class GroupResult {
  const GroupResult();

  /// Kotlin `GroupResult.SIGN_IN_MESSAGE`.
  // 1.0.13 (App Store 2.3.10): no sign-in provider named (iPhone offers Apple too).
  static const String signInMessage = 'Sign in (Settings) to use groups.';

  /// Kotlin `GroupResult.OFFLINE_JOIN_MESSAGE`.
  static const String offlineJoinMessage =
      "You're offline. Joining a group needs a connection; try again when you're back online.";

  /// Kotlin `GroupResult.BAD_CODE_MESSAGE`.
  static const String badCodeMessage =
      "That code doesn't look right. Codes are 8 letters and numbers, like ABCD 2345.";
}

/// Kotlin `GroupResult.Ok`.
@immutable
final class GroupResultOk extends GroupResult {
  const GroupResultOk({this.group, this.message});

  final Group? group;
  final String? message;

  GroupResultOk copyWith({Object? group = unset, Object? message = unset}) =>
      GroupResultOk(group: copyArg<Group?>(group, this.group), message: copyArg<String?>(message, this.message));

  @override
  bool operator ==(Object other) => other is GroupResultOk && other.group == group && other.message == message;

  @override
  int get hashCode => Object.hash(group, message);

  @override
  String toString() => 'Ok(group=${kotlinToString(group)}, message=${kotlinToString(message)})';
}

/// Kotlin `GroupResult.NeedsSignIn` (a data object: every instance is equal).
@immutable
final class GroupResultNeedsSignIn extends GroupResult {
  const GroupResultNeedsSignIn();

  @override
  bool operator ==(Object other) => other is GroupResultNeedsSignIn;

  @override
  int get hashCode => 0x4E534921;

  @override
  String toString() => 'NeedsSignIn';
}

/// Kotlin `GroupResult.Failed`.
@immutable
final class GroupResultFailed extends GroupResult {
  const GroupResultFailed(this.message);

  final String message;

  GroupResultFailed copyWith({String? message}) => GroupResultFailed(message ?? this.message);

  @override
  bool operator ==(Object other) => other is GroupResultFailed && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Failed(message=$message)';
}

/// What joinGroup answered.
@immutable
/// App 1.0.43 (feedback rn6tEHKwllnbVmHG5yrd): an in-app invite to a group, from someone you share a group or family
/// with. Written only by the server (groupInvites/{toUid}_{groupId}); you join with [code] through joinGroup.
@immutable
final class GroupInvite {
  const GroupInvite(this.id, this.groupId, this.groupName, this.fromName, this.code);

  final String id;
  final String groupId;
  final String groupName;
  final String fromName;
  final String code;

  static GroupInvite? fromDoc(String id, Map<String, Object?> d) {
    final Object? groupId = d['groupId'], code = d['code'];
    if (groupId is! String || code is! String) return null;
    final Object? name = d['groupName'], from = d['fromName'];
    return GroupInvite(id, groupId, name is String && name.isNotEmpty ? name : 'A group',
        from is String && from.isNotEmpty ? from : 'Someone', code);
  }

  @override
  bool operator ==(Object other) =>
      other is GroupInvite &&
      other.id == id &&
      other.groupId == groupId &&
      other.groupName == groupName &&
      other.fromName == fromName &&
      other.code == code;

  @override
  int get hashCode => Object.hash(id, groupId, groupName, fromName, code);
}

final class JoinResponse {
  const JoinResponse(this.groupId, this.name, this.alreadyMember);

  final String groupId;
  final String name;
  final bool alreadyMember;

  JoinResponse copyWith({String? groupId, String? name, bool? alreadyMember}) =>
      JoinResponse(groupId ?? this.groupId, name ?? this.name, alreadyMember ?? this.alreadyMember);

  @override
  bool operator ==(Object other) =>
      other is JoinResponse && other.groupId == groupId && other.name == name && other.alreadyMember == alreadyMember;

  @override
  int get hashCode => Object.hash(groupId, name, alreadyMember);

  @override
  String toString() => 'JoinResponse(groupId=$groupId, name=$name, alreadyMember=$alreadyMember)';
}

/// A failure from the server side, already in plain words. [transient] = offline / try again later.
class GroupsException implements Exception {
  GroupsException(this.message, {this.transient = false});

  final String message;
  final bool transient;

  @override
  String toString() => 'GroupsException: $message';
}

/// The server side of groups. Firestore in the app (core FirestoreGroupsRemote), `FakeGroupsRemote` in tests.
/// Shared recipes and votes do NOT go through here: they are queued in the sync outbox, so they work offline.
/// Writes here are fire-and-forget on Firestore (its own offline cache queues them); [join] needs the network.
abstract interface class GroupsRemote {
  /// Every group [uid] is a member of; called again on each change. Close to stop.
  AutoCloseable listenGroups(String uid, void Function(List<Group>) onGroups, void Function(Exception) onError);

  /// Live shared recipes of one group, each with its votes. Deleted ones are left out.
  AutoCloseable listenRecipes(
    String groupId,
    void Function(List<GroupRecipe>) onRecipes,
    void Function(Exception) onError,
  );

  /// Creates the group (you are the owner and only member) and its invite in one write.
  Future<void> createGroup(Group group, GroupMember creator);

  Future<void> rename(String groupId, String name);

  /// Owner removes someone, or a member removes themselves (leave). When the owner removes someone else, the
  /// invite is rotated to [rotation] so the code the removed person knows stops working (and the caller can show
  /// the new code at once); a null [rotation] lets the remote pick one itself.
  /// Returns the rotation actually written (null when nothing was rotated, e.g. a member leaving), so the caller
  /// never has to guess the group's invite code from its own, possibly stale, copy.
  Future<InviteRotation?> removeMember(String groupId, String uid, {InviteRotation? rotation});

  /// Owner only, when they are the last member.
  Future<void> deleteGroup(String groupId, String? inviteCode);

  /// Owner: replace the invite code (the old one stops working at once).
  Future<void> replaceInvite(String groupId, String? oldCode, String newCode, String createdBy, int expiresAt);

  /// The callable joinGroup. Throws [GroupsException].
  Future<JoinResponse> join(String code);

  /// Todd's change (1.0.3): takes back [uid]'s vote on a shared recipe by deleting its ratings doc (the rules let a
  /// member delete only their own). Unlike voting this needs the network: the outbox only merges fields. Throws when
  /// it could not be done.
  Future<void> clearVote(String groupId, String recipeId, String uid);

  /// App 1.0.43: in-app invites addressed to [uid] (groupInvites where toUid == uid).
  AutoCloseable listenInvites(String uid, void Function(List<GroupInvite>) onInvites, void Function(Exception) onError);

  /// The callable inviteToGroup: invite [toUid] (someone you share a group or family with). Throws [GroupsException].
  Future<void> invite(String groupId, String toUid);

  /// Deletes an invite addressed to you (joined, or "No thanks").
  Future<void> dismissInvite(String inviteId);
}
