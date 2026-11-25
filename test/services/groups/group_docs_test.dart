// Port of core/src/test/.../groups/GroupDocsTest.kt and FirestoreGroupsRemoteTest.kt: pure mapping of group documents
// and the write shapes of leaving vs. being removed. FieldValue and Timestamp are cloud_firestore's plain Dart classes.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlinx_json.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/groups/firestore_groups_remote.dart';
import 'package:coquina/services/groups/group_docs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GroupDocsTest', () {
    test('parsesTheGroupLayout', () {
      final Group g = GroupDocs.parseGroup('g1', <String, Object?>{
        'name': 'Fam',
        'ownerUid': 'a',
        'members': <String, Object?>{
          'a': <String, Object?>{'name': 'Ann', 'role': 'owner', 'joinedAt': Timestamp.fromMillisecondsSinceEpoch(5)},
          'b': <String, Object?>{'name': '', 'role': 'member'},
          'c': true, // older shape: still a member
        },
        'memberUids': <String>['a', 'b', 'c'],
        'inviteCode': 'ABCD2345',
        'inviteExpiresAt': Timestamp.fromMillisecondsSinceEpoch(99),
      })!;
      expect(g.name, 'Fam');
      expect(g.members.map((GroupMember it) => it.uid).toList(), <String>['a', 'b', 'c']);
      expect(g.member('a')!.role, GroupRole.owner);
      expect(g.member('a')!.joinedAt, 5);
      expect(g.member('b')!.name, 'Member');
      expect(g.inviteExpiresAt, 99);
      expect(GroupDocs.parseGroup('x', <String, Object?>{'name': 'No owner'}), isNull);
    });

    test('createDataMatchesTheRules', () {
      const GroupMember me = GroupMember('a', 'Ann', role: GroupRole.owner, joinedAt: 1);
      final Map<String, Object?> data = GroupDocs.groupData(
          const Group('g', 'Fam', 'a', members: <GroupMember>[me], inviteCode: 'ABCD2345', inviteExpiresAt: 10), me, 'now');
      expect(data.keys.toSet(),
          <String>{'name', 'ownerUid', 'members', 'memberUids', 'inviteCode', 'inviteExpiresAt', 'createdAt'});
      expect(data['memberUids'], <String>['a']);
      expect(((data['members']! as Map<String, Object?>)['a']! as Map<String, Object?>)['role'], 'owner');
      expect(GroupDocs.inviteData('g', 'a', 10, 'now').keys.toSet(), <String>{'groupId', 'createdBy', 'expiresAt', 'createdAt'});
    });

    test('sharedRecipeRoundTripsAndDeletedIsHidden', () {
      final GroupRecipe gr = GroupRecipe('g', const Recipe('r1', 'Pie', rating: 3, favorite: true), 'a', ownerName: 'Ann', sharedAt: 42);
      final Map<String, JsonElement> fields = GroupDocs.shareFields(gr);
      final GroupRecipe back = GroupDocs.parseRecipe('g', 'r1', fields, <String, int>{'a': 5, 'b': 9})!;
      expect(back.recipe.title, 'Pie');
      expect(back.recipe.boxId, 'g');
      expect(back.recipe.rating, isNull);
      expect(back.recipe.favorite, false);
      expect(back.ownerName, 'Ann');
      expect(back.sharedAt, 42);
      expect(back.average!, closeTo(5.0, 1e-9));
      expect(
          GroupDocs.parseRecipe('g', 'r1', <String, JsonElement>{...fields, 'isDeleted': JsonPrimitive(true)},
              const <String, int>{}),
          isNull);
      expect(GroupDocs.parseVote(<String, Object?>{'stars': 4, 'at': 1}), 4);
      expect(GroupDocs.parseVote(<String, Object?>{'stars': 7}), isNull);
    });
  });

  group('FirestoreGroupsRemoteTest', () {
    test('leavingTouchesOnlyTheLeaversEntry', () {
      final Map<String, Object?> u = GroupRemovalWrites.leaveUpdate('bob');
      expect(u.keys.toSet(), <String>{'members.bob', 'memberUids'});
      expect(u['members.bob'], isA<FieldValue>());
    });

    test('removingSomeoneBarsThemAndRotatesTheInvite', () {
      final Map<String, Object?> u = GroupRemovalWrites.removalUpdate('bob', 'QRST6789', 5000);
      expect(u.keys.toSet(), <String>{'members.bob', 'memberUids', 'removedUids', 'inviteCode', 'inviteExpiresAt'});
      expect(u['inviteCode'], 'QRST6789');
      expect((u['inviteExpiresAt']! as Timestamp).millisecondsSinceEpoch, 5000);
      expect(u['removedUids'], isA<FieldValue>());
    });
  });
}
