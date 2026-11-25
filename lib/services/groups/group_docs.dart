// Port of core/groups/GroupDocs.kt: group documents <-> domain objects. Pure (no Firestore instance), so it is tested on
// the host. Firestore values: timestamps are cloud_firestore [Timestamp]s, server times are whatever the caller passes
// (FieldValue.serverTimestamp() in the app, a marker string in tests), exactly as Kotlin passes `Any`.
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

import '../../data/sync_outbox_writer.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/sync/field_merge.dart';
import '../sync/firestore_field_sync.dart';

abstract final class GroupDocs {
  static const String groups = 'groups';
  static const String invites = 'invites';
  static const String ownerUid = 'ownerUid';
  static const String ownerName = 'ownerName';
  static const String sharedAt = 'sharedAt';
  static const String stars = 'stars';
  static const String at = 'at';

  static String recipesPath(String groupId) => '$groups/$groupId/recipes';

  static String ratingsPath(String groupId, String recipeId) => '$groups/$groupId/recipes/$recipeId/ratings';

  /// Kotlin `millis(v)`: Timestamp / Date -> epoch millis, Number -> toLong (a double truncates), anything else 0.
  static int millis(Object? v) => switch (v) {
        final Timestamp t => t.millisecondsSinceEpoch,
        final DateTime d => d.millisecondsSinceEpoch,
        final int i => i,
        final double d => kotlinDoubleToLong(d),
        _ => 0,
      };

  /// Kotlin `Timestamp(Date(ms))`.
  static Timestamp timestampOf(int ms) => Timestamp.fromMillisecondsSinceEpoch(ms);

  static Group? parseGroup(String id, Map<String, Object?> data) {
    final Object? name = data['name'];
    if (name is! String) return null;
    final Object? owner = data[ownerUid];
    if (owner is! String) return null;
    final Object? rawMembers = data['members'];
    final List<GroupMember> members = <GroupMember>[];
    if (rawMembers is Map) {
      for (final MapEntry<Object?, Object?> e in rawMembers.entries) {
        final Object? uid = e.key;
        if (uid is! String) continue;
        final Object? v = e.value;
        final Map<Object?, Object?>? m = v is Map ? v : null;
        final Object? n = m?['name'];
        final Object? photo = m?['photoUrl'];
        members.add(GroupMember(
          uid,
          (n is String && n.kotlinIsNotBlank) ? n : 'Member',
          photoUrl: photo is String ? photo : null,
          role: (uid == owner || m?['role'] == 'owner') ? GroupRole.owner : GroupRole.member,
          joinedAt: millis(m?['joinedAt']),
        ));
      }
    }
    final Object? code = data['inviteCode'];
    final Object? expires = data['inviteExpiresAt'];
    final int? expiresMs = expires == null ? null : millis(expires);
    return Group(
      id,
      name,
      owner,
      members: members,
      inviteCode: code is String ? code : null,
      inviteExpiresAt: (expiresMs != null && expiresMs > 0) ? expiresMs : null,
      createdAt: millis(data['createdAt']),
    );
  }

  /// The new group document (Firestore values; timestamps as [Timestamp]).
  static Map<String, Object?> groupData(Group group, GroupMember creator, Object createdAt) => <String, Object?>{
        'name': group.name,
        ownerUid: group.ownerUid,
        'members': <String, Object?>{creator.uid: memberData(creator.copyWith(role: GroupRole.owner))},
        'memberUids': <String>[creator.uid],
        'inviteCode': group.inviteCode,
        'inviteExpiresAt': group.inviteExpiresAt == null ? null : timestampOf(group.inviteExpiresAt!),
        'createdAt': createdAt,
      };

  static Map<String, Object?> memberData(GroupMember m) => <String, Object?>{
        'name': m.name,
        'photoUrl': m.photoUrl,
        'role': m.role == GroupRole.owner ? 'owner' : 'member',
        'joinedAt': timestampOf(m.joinedAt),
      };

  static Map<String, Object?> inviteData(String groupId, String createdBy, int expiresAt, Object createdAt) =>
      <String, Object?>{
        'groupId': groupId,
        'createdBy': createdBy,
        'expiresAt': timestampOf(expiresAt),
        'createdAt': createdAt,
      };

  /// The copy that goes to the group: nothing personal (favourite, own rating, notes, cook count, local photo).
  static Recipe forGroup(Recipe r) {
    final String? photo = r.photo;
    return r.copyWith(
      favorite: false,
      rating: null,
      notes: '',
      cookedCount: 0,
      boxId: myBox,
      photoRef: null, // a backed-up photo is in the owner's private folder: members could not read it
      photo: (photo != null && (photo.startsWith('https://') || photo.startsWith('http://'))) ? photo : null,
    );
  }

  /// Fields queued in the sync outbox for `groups/{g}/recipes/{id}` (per-field last-write-wins like every synced doc).
  static Map<String, JsonElement> shareFields(GroupRecipe gr) {
    final Map<String, JsonElement> out = Map<String, JsonElement>.of(SyncMappers.recipeFields(forGroup(gr.recipe)))
      ..remove(SyncMappers.photoRef);
    out[ownerUid] = JsonPrimitive(gr.ownerUid);
    out[ownerName] = gr.ownerName != null ? JsonPrimitive(gr.ownerName) : JsonPrimitive('');
    out[sharedAt] = JsonPrimitive(gr.sharedAt);
    out[FieldMerge.deleted] = JsonPrimitive(false);
    return out;
  }

  static Map<String, JsonElement> voteFields(int stars, int at) =>
      <String, JsonElement>{GroupDocs.stars: JsonPrimitive(stars), GroupDocs.at: JsonPrimitive(at)};

  /// A shared recipe doc (already converted to JSON fields). Null when deleted or unreadable.
  static GroupRecipe? parseRecipe(String groupId, String id, Map<String, JsonElement> fields, Map<String, int> votes) {
    final JsonElement? del = fields[FieldMerge.deleted];
    if (del is JsonPrimitive && del.booleanOrNull == true) return null;
    final String? owner = _content(fields[ownerUid]);
    if (owner == null) return null;
    final Recipe? recipe = SyncMappers.decodeRecipe(id, <String, JsonElement>{
      for (final MapEntry<String, JsonElement> e in fields.entries)
        if (e.key != ownerUid && e.key != ownerName && e.key != sharedAt) e.key: e.value,
    });
    if (recipe == null) return null;
    final String? name = _content(fields[ownerName]);
    final JsonElement? at = fields[sharedAt];
    return GroupRecipe(
      groupId,
      recipe.copyWith(boxId: groupId, photoRef: null), // never believed: it could name a photo of the reader's own
      owner,
      ownerName: (name != null && name.kotlinIsNotBlank) ? name : null,
      sharedAt: SyncMappers.longOrNull(at) ?? 0,
      votes: votes,
    );
  }

  /// Kotlin `(e as? JsonPrimitive)?.contentOrNull`.
  static String? _content(JsonElement? e) => e is JsonPrimitive ? e.contentOrNull : null;

  /// Firestore doc data -> JSON fields (drops `_ts`).
  static Map<String, JsonElement> jsonFields(Map<String, Object?> data) => FirestoreFieldSync.fromFirestore(data).fields;

  /// Kotlin `(data[STARS] as? Number)?.toInt()?.takeIf { it in 1..5 }`.
  static int? parseVote(Map<String, Object?> data) {
    final Object? s = data[stars];
    final int? n = s is int ? toInt32(s) : (s is double ? kotlinDoubleToInt(s) : null);
    return (n != null && n >= 1 && n <= 5) ? n : null;
  }
}
