// Port of core/groups/FirestoreGroupsRemote.kt: groups on Firestore + the `joinGroup` callable
// (Claude/firebase/functions/groups.js).
//
// Writes are Firestore batches. Firestore's offline cache applies them locally at once (listeners see them) and sends
// them when the phone is back online, so a write is only awaited for [writeWaitMs]: a refusal from the rules comes back
// in that window, an offline phone just keeps the write queued.
//
// Dart differences: Kotlin `withTimeoutOrNull` cancels only the wait, never the write; here the wait is
// `Future.timeout` and the still-pending write is `ignore()`d (its later error, if any, is dropped, as Kotlin drops it).
import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../../domain/groups/fake_groups_remote.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import '../firebase/firebase_provider.dart';
import 'group_docs.dart';

class FirestoreGroupsRemote implements GroupsRemote {
  FirestoreGroupsRemote(this._firebase, {int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FirebaseProvider _firebase;
  final int Function() _now;

  FirebaseFirestore get _db => _firebase.firestore;

  DocumentReference<Map<String, dynamic>> _groupRef(String id) => _db.collection(GroupDocs.groups).doc(id);

  DocumentReference<Map<String, dynamic>> _inviteRef(String code) => _db.collection(GroupDocs.invites).doc(code);

  static Exception _asException(Object e) => e is Exception ? e : Exception(e.toString());

  @override
  AutoCloseable listenGroups(String uid, void Function(List<Group>) onGroups, void Function(Exception) onError) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection(GroupDocs.groups).where('memberUids', arrayContains: uid).snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        onGroups(<Group>[
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
            if (GroupDocs.parseGroup(d.id, d.data()) case final Group g) g,
        ]);
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenRecipes(
    String groupId,
    void Function(List<GroupRecipe>) onRecipes,
    void Function(Exception) onError,
  ) {
    final Map<String, Map<String, JsonElement>> docs = <String, Map<String, JsonElement>>{};
    final Map<String, Map<String, int>> votes = <String, Map<String, int>>{};
    final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>> ratingSubs =
        <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};
    bool closed = false;

    void emit() {
      onRecipes(<GroupRecipe>[
        for (final MapEntry<String, Map<String, JsonElement>> e in docs.entries)
          if (GroupDocs.parseRecipe(groupId, e.key, e.value, votes[e.key] ?? const <String, int>{})
              case final GroupRecipe r)
            r,
      ]);
    }

    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection(GroupDocs.recipesPath(groupId)).snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        if (closed) return;
        docs.clear();
        for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs) {
          docs[d.id] = GroupDocs.jsonFields(d.data());
        }
        for (final String gone in ratingSubs.keys.where((String k) => !docs.containsKey(k)).toList()) {
          unawaited(ratingSubs.remove(gone)?.cancel());
          votes.remove(gone);
        }
        for (final String id in docs.keys.where((String k) => !ratingSubs.containsKey(k)).toList()) {
          ratingSubs[id] = _db.collection(GroupDocs.ratingsPath(groupId, id)).snapshots().listen(
            (QuerySnapshot<Map<String, dynamic>> rs) {
              if (closed) return;
              votes[id] = <String, int>{
                for (final QueryDocumentSnapshot<Map<String, dynamic>> d in rs.docs)
                  if (GroupDocs.parseVote(d.data()) case final int v) d.id: v,
              };
              emit();
            },
            onError: (Object _) {},
          );
        }
        emit();
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() {
      closed = true;
      unawaited(sub.cancel());
      for (final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> s in ratingSubs.values) {
        unawaited(s.cancel());
      }
      ratingSubs.clear();
    });
  }

  @override
  Future<void> createGroup(Group group, GroupMember creator) async {
    final WriteBatch batch = _db.batch();
    batch.set(_groupRef(group.id), GroupDocs.groupData(group, creator, FieldValue.serverTimestamp()));
    final String? code = group.inviteCode;
    if (code != null) {
      batch.set(_inviteRef(code),
          GroupDocs.inviteData(group.id, creator.uid, group.inviteExpiresAt ?? 0, FieldValue.serverTimestamp()));
    }
    await _settle(batch.commit());
  }

  @override
  Future<void> rename(String groupId, String name) => _settle(_groupRef(groupId).update(<String, Object?>{'name': name}));

  /// Leaving (uid = me): just my entry goes. Removing SOMEONE ELSE (the owner): in one batch their entry goes, they are
  /// added to `removedUids` (joinGroup refuses them from then on) and the invite is rotated like [replaceInvite].
  @override
  Future<InviteRotation?> removeMember(String groupId, String uid, {InviteRotation? rotation}) async {
    String? me;
    try {
      me = _firebase.auth.currentUser?.uid;
    } on Object {
      me = null;
    }
    if (me == null || me == uid) {
      await _settle(_groupRef(groupId).update(GroupRemovalWrites.leaveUpdate(uid)));
      return null;
    }
    String? oldCode = rotation?.oldCode;
    if (oldCode == null) {
      try {
        final DocumentSnapshot<Map<String, dynamic>> cached = await _groupRef(groupId)
            .get(const GetOptions(source: Source.cache))
            .timeout(const Duration(milliseconds: cacheReadMs));
        final Object? c = cached.data()?['inviteCode'];
        oldCode = c is String ? c : null;
      } on Object {
        oldCode = null;
      }
    }
    final String newCode = rotation?.newCode ?? InviteCodes.generate();
    final int expiresAt = rotation?.expiresAt ?? (_now() + InviteCodes.expiryMillis);
    final WriteBatch batch = _db.batch();
    batch.update(_groupRef(groupId), GroupRemovalWrites.removalUpdate(uid, newCode, expiresAt));
    if (oldCode != null && oldCode != newCode) batch.delete(_inviteRef(oldCode));
    batch.set(_inviteRef(newCode), GroupDocs.inviteData(groupId, me, expiresAt, FieldValue.serverTimestamp()));
    await _settle(batch.commit());
    return InviteRotation(oldCode, newCode, expiresAt);
  }

  @override
  Future<void> deleteGroup(String groupId, String? inviteCode) async {
    final WriteBatch batch = _db.batch();
    batch.delete(_groupRef(groupId));
    if (inviteCode != null) batch.delete(_inviteRef(inviteCode));
    await _settle(batch.commit());
  }

  @override
  Future<void> replaceInvite(String groupId, String? oldCode, String newCode, String createdBy, int expiresAt) async {
    final WriteBatch batch = _db.batch();
    batch.update(_groupRef(groupId), <String, Object?>{
      'inviteCode': newCode,
      'inviteExpiresAt': GroupDocs.timestampOf(expiresAt),
    });
    if (oldCode != null) batch.delete(_inviteRef(oldCode));
    batch.set(_inviteRef(newCode), GroupDocs.inviteData(groupId, createdBy, expiresAt, FieldValue.serverTimestamp()));
    await _settle(batch.commit());
  }

  /// Todd's change (1.0.3): delete my ratings doc. A server read first, so an offline phone fails here (the vote stays
  /// showing and the person is told) instead of queueing a delete in the cache that would land some time later.
  @override
  Future<void> clearVote(String groupId, String recipeId, String uid) async {
    final DocumentReference<Map<String, dynamic>> ref =
        _db.collection(GroupDocs.ratingsPath(groupId, recipeId)).doc(uid);
    await ref.get(const GetOptions(source: Source.server)).timeout(const Duration(milliseconds: writeWaitMs));
    await _settle(ref.delete());
  }

  @override
  AutoCloseable listenInvites(String uid, void Function(List<GroupInvite>) onInvites, void Function(Exception) onError) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection('groupInvites').where('toUid', isEqualTo: uid).snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) => onInvites(<GroupInvite>[
        for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
          if (GroupInvite.fromDoc(d.id, d.data()) case final GroupInvite i) i,
      ]),
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  Future<void> invite(String groupId, String toUid) async {
    try {
      final HttpsCallable ref = _firebase.functions
          .httpsCallable('inviteToGroup', options: HttpsCallableOptions(timeout: const Duration(seconds: joinTimeoutS)));
      await ref
          .call<Object?>(<String, Object?>{'groupId': groupId, 'toUid': toUid}).timeout(const Duration(seconds: joinTimeoutS + 5));
    } on FirebaseFunctionsException catch (e) {
      // The server's own words (fixed wording in functions/groups.js); 'not-found' also = an older server without it.
      final String? m = e.message;
      throw GroupsException(
          e.code == 'not-found' && (m == null || !m.contains('group'))
              ? "In-app invites aren't ready yet. Use Share invite to send the link."
              : (m ?? generic),
          transient: transientFunctions.contains(e.code));
    } on TimeoutException {
      throw GroupsException(GroupResult.offlineJoinMessage, transient: true);
    } on IOException {
      throw GroupsException(GroupResult.offlineJoinMessage, transient: true);
    }
  }

  @override
  Future<void> dismissInvite(String inviteId) => _settle(_db.collection('groupInvites').doc(inviteId).delete());

  @override
  Future<JoinResponse> join(String code) async {
    try {
      final HttpsCallable ref = _firebase.functions
          .httpsCallable('joinGroup', options: HttpsCallableOptions(timeout: const Duration(seconds: joinTimeoutS)));
      final HttpsCallableResult<Object?> result = await ref
          .call<Object?>(<String, Object?>{'code': code}).timeout(const Duration(seconds: joinTimeoutS + 5));
      return parseJoin(result.data);
    } on FirebaseFunctionsException catch (e) {
      throw GroupsException(joinMessage(e.code), transient: transientFunctions.contains(e.code));
    } on TimeoutException {
      throw GroupsException(GroupResult.offlineJoinMessage, transient: true);
    } on IOException {
      throw GroupsException(GroupResult.offlineJoinMessage, transient: true);
    }
  }

  /// The callable's answer: `{groupId, name, alreadyMember}`.
  static JoinResponse parseJoin(Object? data) {
    if (data is! Map) throw GroupsException(generic);
    final Object? groupId = data['groupId'];
    if (groupId is! String) throw GroupsException(generic);
    final Object? name = data['name'];
    return JoinResponse(groupId, name is String ? name : 'the group', data['alreadyMember'] == true);
  }

  /// Waits briefly for the server; offline = stays queued (fine); a rules refusal becomes a [GroupsException].
  static Future<void> _settle(Future<void> task) async {
    try {
      await task.timeout(const Duration(milliseconds: writeWaitMs));
    } on TimeoutException {
      task.ignore();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') throw GroupsException(refused);
      if (e.code == 'not-found') throw GroupsException('That group no longer exists.');
      throw GroupsException(generic, transient: true);
    }
  }

  static const int writeWaitMs = 4000;
  static const int cacheReadMs = 1000;
  static const int joinTimeoutS = 15;
  static const String generic = 'Something went wrong with the group. Try again in a minute.';
  static const String refused = "The server didn't allow that change.";
  static const String removedMessage = FakeGroupsRemote.removed;

  /// Flutter's codes for Kotlin's UNAVAILABLE, DEADLINE_EXCEEDED, CANCELLED, INTERNAL.
  static const Set<String> transientFunctions = <String>{'unavailable', 'deadline-exceeded', 'cancelled', 'internal'};

  /// Fixed client wording per error code (server text is never shown). [code] is cloud_functions' code
  /// ("permission-denied" for Kotlin's PERMISSION_DENIED).
  static String joinMessage(String code) => switch (code) {
        'not-found' => FakeGroupsRemote.notFound,
        'failed-precondition' => FakeGroupsRemote.expired,
        'invalid-argument' => GroupResult.badCodeMessage,
        'unauthenticated' => GroupResult.signInMessage,
        'resource-exhausted' => 'That group is full.',
        // joinGroup refuses someone on the group's removedUids list with permission-denied.
        'permission-denied' => removedMessage,
        _ when transientFunctions.contains(code) => GroupResult.offlineJoinMessage,
        _ => generic,
      };
}

/// Write shapes for leaving vs. being removed.
abstract final class GroupRemovalWrites {
  /// A member leaving: only their own entry (all the rules let a non-owner change).
  static Map<String, Object?> leaveUpdate(String uid) => <String, Object?>{
        'members.$uid': FieldValue.delete(),
        'memberUids': FieldValue.arrayRemove(<String>[uid]),
      };

  /// The owner removing [uid]: entry gone, uid barred from rejoining, invite rotated to [newCode].
  static Map<String, Object?> removalUpdate(String uid, String newCode, int expiresAt) => <String, Object?>{
        ...leaveUpdate(uid),
        'removedUids': FieldValue.arrayUnion(<String>[uid]),
        'inviteCode': newCode,
        'inviteExpiresAt': GroupDocs.timestampOf(expiresAt),
      };
}
