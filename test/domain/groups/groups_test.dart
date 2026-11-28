// Port of domain/src/test/.../groups/GroupsTest.kt: InviteCodesTest (4), GroupModelsTest (2), FakeGroupsRemoteTest (3),
// plus a Dart-only group checking the invite contract against functions/groups.js and firestore.rules.
import 'dart:io';

import 'package:coquina/domain/groups/fake_groups_remote.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

void main() {
  group('InviteCodesTest', () {
    // Kotlin's test asserts only properties of the codes (never the exact strings). The exact Random(42) codes are
    // checked against the JVM in dartOnly_inviteContract/generateWithRandom42MatchesKotlinExactly.
    test('generatedCodesUseTheUnambiguousAlphabet', () {
      final KotlinRandom r = KotlinRandom(42);
      for (int i = 0; i < 500; i++) {
        final String c = InviteCodes.generate(random: r);
        expect(c.length, 8);
        expect(InviteCodes.isValidShape(c), isTrue, reason: c);
        expect(c.split('').any((String ch) => '01ILO'.contains(ch)), isFalse);
      }
      expect(InviteCodes.alphabet.length, 31);
    });

    test('normalizeAcceptsWhatPeopleType', () {
      expect(InviteCodes.normalize('abcd 2345'), 'ABCD2345');
      expect(InviteCodes.normalize(' ABCD-2345 '), 'ABCD2345');
      expect(InviteCodes.normalize('https://recipe-14bb2.web.app/join/ABCD2345'), 'ABCD2345');
      expect(InviteCodes.normalize('coquina://join/abcd2345/'), 'ABCD2345');
      expect(InviteCodes.normalize('ABCD234'), isNull);
      expect(InviteCodes.normalize('ABCD23456'), isNull);
      expect(InviteCodes.normalize('ABCD234O'), isNull); // O is not in the alphabet
      expect(InviteCodes.normalize(''), isNull);
      expect(InviteCodes.normalize(null), isNull);
    });

    test('fromLinkOnlyTakesInviteLinks', () {
      expect(InviteCodes.fromLink('https://recipe-14bb2.web.app/join/HJKM2345?utm=x'), 'HJKM2345');
      expect(InviteCodes.fromLink('coquina://join/HJKM2345#x'), 'HJKM2345');
      expect(InviteCodes.fromLink('https://example.com/join/HJKM2345'), isNull);
      expect(InviteCodes.fromLink('https://recipe-14bb2.web.app/privacy'), isNull);
      expect(InviteCodes.fromLink('coquina://join/<script>'), isNull);
      expect(InviteCodes.fromLink(null), isNull);
    });

    test('linkShareTextAndDisplay', () {
      // Todd's change (1.0.33): links point at the web app; the old ones (above) still read.
      expect(InviteCodes.link('ABCD2345'), 'https://coquina.classical.coffee/join/ABCD2345');
      expect(InviteCodes.fromLink('https://coquina.classical.coffee/join/abcd2345'), 'ABCD2345');
      final String text = InviteCodes.shareText('Family', 'ABCD2345');
      expect(text.contains('https://coquina.classical.coffee/join/ABCD2345'), isTrue);
      expect(text.contains('ABCD2345'), isTrue);
      expect(InviteCodes.display('ABCD2345'), 'ABCD 2345');
      expect('ABCD2345', InviteCodes.normalize(InviteCodes.display('ABCD2345')));
    });
  });

  group('GroupModelsTest', () {
    const Recipe recipe = Recipe('r1', 'Pie');

    test('averageVotesAndSummary', () {
      const GroupRecipe gr = GroupRecipe('g', recipe, 'a', votes: <String, int>{'a': 5, 'b': 4, 'c': 4});
      expect(gr.average!, closeTo(13.0 / 3, 1e-9));
      expect(gr.voteCount, 3);
      expect(gr.myVote('a'), 5);
      expect(gr.myVote('z'), isNull);
      expect(Ratings.summary(gr, 'a'), '4.3 · 3 votes · you 5');
      expect(Ratings.summary(gr, 'z'), '4.3 · 3 votes · tap to vote');
      const GroupRecipe none = GroupRecipe('g', recipe, 'a');
      expect(none.average, isNull);
      expect(Ratings.summary(none, 'a'), 'No votes yet · tap to vote');
      expect(Ratings.format(4.0), '4');
      expect(Ratings.format(4.5), '4.5');
      // Out-of-range values never count
      expect(Ratings.average(<int>[3, 0, 9])!, closeTo(3.0, 1e-9));
    });

    test('groupRolesAndNames', () {
      const Group g = Group(
        'g',
        'Fam',
        'a',
        members: <GroupMember>[GroupMember('b', 'Bee'), GroupMember('a', 'Ann', role: GroupRole.owner)],
      );
      expect(g.isOwner('a'), isTrue);
      expect(g.isOwner('b'), isFalse);
      expect(g.isMember('b'), isTrue);
      expect(g.isMember(null), isFalse);
      expect(g.sortedMembers.map((GroupMember m) => m.uid).toList(), <String>['a', 'b']);
      expect(GroupNames.clean('  Supper   Club '), 'Supper Club');
      expect(GroupNames.clean('   '), isNull);
      expect(GroupNames.clean('x' * 100)!.length, GroupNames.max);
      expect(g.copyWith(inviteCode: 'ABCD2345', inviteExpiresAt: 10).inviteValid(5), isTrue);
      expect(g.copyWith(inviteCode: 'ABCD2345', inviteExpiresAt: 10).inviteValid(10), isFalse);
      expect(g.inviteValid(0), isFalse);
    });
  });

  group('FakeGroupsRemoteTest', () {
    // JUnit makes a new test-class instance per test, so these start fresh each time.
    late GroupMember? me;
    late int now;
    late FakeGroupsRemote remote;

    setUp(() {
      me = const GroupMember('owner', 'Ann');
      now = 1000;
      remote = FakeGroupsRemote(now: () => now, currentMember: () => me);
    });

    Group group0({String code = 'ABCD2345', int expires = 10000}) => Group(
          'g1',
          'Fam',
          'owner',
          members: const <GroupMember>[GroupMember('owner', 'Ann', role: GroupRole.owner)],
          inviteCode: code,
          inviteExpiresAt: expires,
        );

    Future<void> assertFails(String message, Future<Object?> Function() block) async {
      try {
        await block();
      } on GroupsException catch (e) {
        expect(e.message, message);
        return;
      }
      fail('expected: $message');
    }

    test('joinWithValidExpiredAndGarbageCodes', () async {
      await remote.createGroup(group0(), const GroupMember('owner', 'Ann'));
      me = const GroupMember('bob', 'Bob');
      await assertFails(GroupResult.badCodeMessage, () => remote.join('garbage'));
      await assertFails(FakeGroupsRemote.notFound, () => remote.join('ZZZZ2345'));
      final JoinResponse r = await remote.join('abcd 2345');
      expect(r, const JoinResponse('g1', 'Fam', false));
      expect((await remote.join('ABCD2345')).alreadyMember, isTrue);
      me = const GroupMember('cat', 'Cat');
      now = 10000;
      await assertFails(FakeGroupsRemote.expired, () => remote.join('ABCD2345'));
      expect(remote.group('g1')!.members.map((GroupMember m) => m.uid).toList(), <String>['owner', 'bob']);
    });

    test('onlyOwnerRenamesRemovesAndRotates', () async {
      await remote.createGroup(group0(), const GroupMember('owner', 'Ann'));
      me = const GroupMember('bob', 'Bob');
      await remote.join('ABCD2345');
      await assertFails("Only the group's owner can do that.", () => remote.rename('g1', 'Mine'));
      await assertFails("Only the group's owner can remove people.", () => remote.removeMember('g1', 'owner'));
      me = const GroupMember('owner', 'Ann');
      await remote.replaceInvite('g1', 'ABCD2345', 'HJKM2345', 'owner', 50000);
      expect(remote.inviteFor('ABCD2345'), isNull);
      await remote.removeMember('g1', 'bob');
      await remote.rename('g1', 'Supper');
      expect(remote.group('g1')!.name, 'Supper');
      expect(remote.group('g1')!.members.map((GroupMember m) => m.uid).toList(), <String>['owner']);
    });

    test('removedMemberIsBarredAndTheInviteRotatesButLeaverCanRejoin', () async {
      await remote.createGroup(group0(), const GroupMember('owner', 'Ann'));
      me = const GroupMember('bob', 'Bob');
      await remote.join('ABCD2345');
      me = const GroupMember('cat', 'Cat');
      await remote.join('ABCD2345');
      me = const GroupMember('owner', 'Ann');
      await remote.removeMember('g1', 'bob', rotation: const InviteRotation('ABCD2345', 'HJKM2345', 50000));
      expect(remote.inviteFor('ABCD2345'), isNull);
      expect(remote.inviteFor('HJKM2345'), 'g1');
      expect(remote.group('g1')!.inviteCode, 'HJKM2345');
      me = const GroupMember('bob', 'Bob');
      await assertFails(FakeGroupsRemote.removed, () => remote.join('HJKM2345'));
      // Leaving on your own is not a ban and does not rotate the code.
      me = const GroupMember('cat', 'Cat');
      await remote.removeMember('g1', 'cat');
      expect(remote.group('g1')!.inviteCode, 'HJKM2345');
      expect(!(await remote.join('HJKM2345')).alreadyMember, isTrue);
    });
  });

  // ---- Dart-only (not in GroupsTest.kt): the invite contract the server and old phones share.
  group('dartOnly_inviteContract', () {
    test('constantsAreKotlins', () {
      expect(InviteCodes.alphabet, 'ABCDEFGHJKMNPQRSTUVWXYZ23456789');
      expect(InviteCodes.length, 8);
      expect(InviteCodes.expiryDays, 30);
      expect(InviteCodes.expiryMillis, 2592000000);
      expect(InviteCodes.linkBase, 'https://coquina.classical.coffee/join/');
      expect(InviteCodes.oldLinkBase, 'https://recipe-14bb2.web.app/join/');
      expect(InviteCodes.appLinkBase, 'coquina://join/');
      expect(InviteCodes.playUrl, 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina');
      expect(GroupNames.max, 40);
      expect(
        InviteCodes.shareText('Family', 'ABCD2345'),
        'Join "Family" on Coquina, our shared recipe box: https://coquina.classical.coffee/join/ABCD2345\n'
        'No link? Open Coquina > Groups > Join with a code, and type ABCD2345',
      );
    });

    // Reference codes from kotlin-stdlib 2.4.21 on JDK 21.0.13 (2026-11-24): a Java mirror of InviteCodes.generate
    // calling kotlin.random.RandomKt.Random(42).nextInt(31) 8 times per code, 500 codes, as the Kotlin test does.
    test('generateWithRandom42MatchesKotlinExactly', () {
      final KotlinRandom r = KotlinRandom(42);
      final List<String> codes = <String>[for (int i = 0; i < 500; i++) InviteCodes.generate(random: r)];
      expect(codes.take(5).toList(), <String>['F7TQVN76', '76SSSFSV', 'W956HCC4', 'MP7SZ3SN', 'FC9DWZ6Z']);
      expect(codes[499], 'BMPFVK4P');
      expect(javaStringHash(codes.join()), 1938607923);
    });

    // Reference strings from JDK 21.0.13: a Java mirror of Ratings.format (Math.round(avg * 10) / 10.0, then
    // r.toLong().toString() or Double.toString(r)).
    test('ratingsFormatMatchesTheJvm', () {
      final Map<double, String> cases = <double, String>{
        13.0 / 3: '4.3',
        4.25: '4.3',
        4.35: '4.4',
        4.95: '5',
        4.05: '4.1',
        1.0: '1',
        5.0: '5',
        2.5: '2.5',
        14.0 / 3: '4.7',
        11.0 / 3: '3.7',
        3.45: '3.5',
        0.05: '0.1',
        1.15: '1.2',
        2.675: '2.7',
      };
      cases.forEach((double avg, String expected) => expect(Ratings.format(avg), expected, reason: '$avg'));
    });

    final File groupsJs = File(File('firebase/functions/groups.js').existsSync() ? 'firebase/functions/groups.js' : '../firebase/functions/groups.js');
    final File rulesFile = File(File('firebase/firestore.rules').existsSync() ? 'firebase/firestore.rules' : '../firebase/firestore.rules');
    test('alphabetAndLengthMatchJoinGroupAndTheRules', () {
      final String js = groupsJs.readAsStringSync();
      expect(RegExp(r"const INVITE_ALPHABET = '([A-Z0-9]+)';").firstMatch(js)!.group(1), InviteCodes.alphabet);
      expect(int.parse(RegExp(r'const INVITE_LENGTH = (\d+);').firstMatch(js)!.group(1)!), InviteCodes.length);
      final String rules = rulesFile.readAsStringSync();
      final String pattern = RegExp(r"code\.matches\('([^']+)'\)").firstMatch(rules)!.group(1)!;
      final RegExp ruleShape = RegExp(pattern);
      for (final int c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'.codeUnits) {
        final String ch = String.fromCharCode(c);
        expect(ruleShape.hasMatch(ch * 8), InviteCodes.alphabet.contains(ch), reason: ch);
        expect(InviteCodes.isValidShape(ch * 8), InviteCodes.alphabet.contains(ch), reason: ch);
      }
      expect(ruleShape.hasMatch('ABCD234'), isFalse);
      expect(ruleShape.hasMatch('ABCD23456'), isFalse);
      // The rules let an invite live at most 31 days; the app asks for 30.
      final int maxDays = int.parse(RegExp(r"duration\.value\((\d+), 'd'\)").firstMatch(rules)!.group(1)!);
      expect(InviteCodes.expiryDays, lessThanOrEqualTo(maxDays));
    },
        skip: groupsJs.existsSync() && rulesFile.existsSync()
            ? false
            : 'functions/groups.js or firestore.rules not found next to the Flutter project');

    // Expected text written by hand from kotlinx's rules (declaration order, defaults omitted unless encodeDefaults),
    // NOT produced on a JVM; the model package's JVM-checked tests cover the machinery these classes reuse.
    test('jsonShapesAndDefaults', () {
      const Group bare = Group('g', 'Fam', 'a');
      expect(kotlinJsonEncode(bare.toJson()), '{"id":"g","name":"Fam","ownerUid":"a"}');
      expect(
        kotlinJsonEncode(bare.toJson(encodeDefaults: true)),
        '{"id":"g","name":"Fam","ownerUid":"a","members":[],"inviteCode":null,"inviteExpiresAt":null,"createdAt":0}',
      );
      const Group full = Group(
        'g',
        'Fam',
        'a',
        members: <GroupMember>[
          GroupMember('a', 'Ann', role: GroupRole.owner, joinedAt: 5),
          GroupMember('b', 'Bee', photoUrl: 'p'),
        ],
        inviteCode: 'ABCD2345',
        inviteExpiresAt: 2592000000,
        createdAt: 7,
      );
      expect(
        kotlinJsonEncode(full.toJson()),
        '{"id":"g","name":"Fam","ownerUid":"a","members":[{"uid":"a","name":"Ann","role":"OWNER","joinedAt":5},'
        '{"uid":"b","name":"Bee","photoUrl":"p"}],"inviteCode":"ABCD2345","inviteExpiresAt":2592000000,"createdAt":7}',
      );
      expect(Group.fromJson(full.toJson()), full);
      expect(Group.fromJson(full.toJson(encodeDefaults: true)), full);
      expect(Group.fromJson(<String, Object?>{'id': 'g', 'name': 'Fam', 'ownerUid': 'a', 'extra': 1}), bare);
      expect(() => Group.fromJson(<String, Object?>{'id': 'g', 'name': 'Fam'}), throwsA(isA<SerializationException>()));
      expect(
        () => GroupMember.fromJson(<String, Object?>{'uid': 'a', 'name': 'A', 'role': 'ADMIN'}),
        throwsA(isA<SerializationException>()),
      );

      const GroupRecipe gr = GroupRecipe('g', Recipe('r1', 'Pie'), 'a', votes: <String, int>{'a': 5, 'b': 4});
      expect(
        kotlinJsonEncode(gr.toJson()),
        '{"groupId":"g","recipe":{"id":"r1","title":"Pie"},"ownerUid":"a","votes":{"a":5,"b":4}}',
      );
      expect(GroupRecipe.fromJson(gr.toJson()), gr);
      expect(GroupRecipe.fromJson(gr.toJson(encodeDefaults: true)), gr);
      expect(
        () => GroupRecipe.fromJson(<String, Object?>{
          'groupId': 'g',
          'recipe': <String, Object?>{'id': 'r1', 'title': 'Pie'},
          'ownerUid': 'a',
          'votes': <String, Object?>{'a': 4.0},
        }),
        throwsA(isA<SerializationException>()),
      );
    });

    test('fakeListenersFireSynchronouslyAndStopOnClose', () async {
      GroupMember? me = const GroupMember('owner', 'Ann');
      final FakeGroupsRemote remote = FakeGroupsRemote(currentMember: () => me);
      final List<List<String>> seen = <List<String>>[];
      final AutoCloseable groups =
          remote.listenGroups('owner', (List<Group> gs) => seen.add(gs.map((Group g) => g.name).toList()), (_) {});
      expect(seen, <List<String>>[<String>[]]);
      await remote.createGroup(
        const Group('g1', 'Fam', 'owner', inviteCode: 'ABCD2345'),
        const GroupMember('owner', 'Ann'),
      );
      expect(seen.last, <String>['Fam']);
      expect(remote.group('g1')!.members.single.role, GroupRole.owner);
      expect(remote.inviteFor('ABCD2345'), 'g1');
      groups.close();
      await remote.rename('g1', 'Supper');
      expect(seen.length, 2);

      final List<Map<String, int>> votes = <Map<String, int>>[];
      final AutoCloseable recipes = remote.listenRecipes(
        'g1',
        (List<GroupRecipe> rs) => votes.add(rs.isEmpty ? <String, int>{} : rs.single.votes),
        (_) {},
      );
      remote.putRecipe(const GroupRecipe('g1', Recipe('r1', 'Pie'), 'owner'));
      remote.setVote('g1', 'r1', 'owner', 4);
      remote.setVote('g1', 'nope', 'owner', 4);
      expect(votes, <Map<String, int>>[<String, int>{}, <String, int>{}, <String, int>{'owner': 4}]);
      recipes.close();
      remote.setVote('g1', 'r1', 'owner', 5);
      expect(votes.length, 3);

      remote.offline = true;
      try {
        await remote.join('ABCD2345');
        fail('expected offline');
      } on GroupsException catch (e) {
        expect(e.transient, isTrue);
      }
      expect(remote.joinCalls, 1);
      me = null;
      remote.offline = false;
      await expectLater(remote.join('ABCD2345'), throwsA(isA<GroupsException>()));
    });

    test('noBreakSpaceIsDroppedAndOtherWhitespaceIsNot', () {
      // Kotlin filterNot { it == ' ' || it == '-' || it == ' ' } after trim().
      expect(InviteCodes.normalize('ABCD 2345'), 'ABCD2345');
      expect(InviteCodes.normalize('ABCD\t2345'), isNull);
      expect(InviteCodes.normalize(' abcd-2345 '), 'ABCD2345');
      expect(InviteCodes.normalize('HTTP://RECIPE-14BB2.WEB.APP/JOIN/ab-cd-2345/'), 'ABCD2345');
      expect(InviteCodes.display('ABC'), 'ABC');
    });
  });
}
