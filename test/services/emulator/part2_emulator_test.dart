// Phase 4 (part 2) against the Local Emulator Suite (project demo-coquina ONLY) and the real firestore.rules /
// storage.rules from Claude\firebase: the documents the Dart port builds (GroupDocs, CookTogetherDocs, the shared-recipe
// outbox fields, PhotoRefs + JpegPhotoEncoder) are written over the emulators' REST APIs exactly as the Android SDK would
// send them (Timestamps as timestampValue, FieldValue.serverTimestamp() as a REQUEST_TIME transform, ints as
// integerValue), and the rules must accept them; a broken shape must be refused.
//
// Run: in Claude\firebase `firebase emulators:start --only auth,firestore,storage --project demo-coquina`, then
//   $env:COQUINA_EMULATORS='1'; powershell -NoProfile -File tools\test-locked.ps1 flutter test test/services/emulator
// Without the variable every test here skips.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/cooktogether/cook_together_docs.dart';
import 'package:coquina/services/groups/group_docs.dart';
import 'package:coquina/services/photos/photo_backup.dart';
import 'package:coquina/services/photos/photo_encoder.dart';
import 'package:coquina/services/sync/sync_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../support/emulators.dart';
import '../support/part2.dart';

const String _db = 'http://$emulatorHost:8080/v1/projects/$demoProject/databases/(default)';
const String _docs = 'projects/$demoProject/databases/(default)/documents';
const String _server = 'SERVER_TIME';

/// A Dart Firestore value as the Android SDK sends it; [_server] marks a FieldValue.serverTimestamp().
Map<String, Object?> _value(Object? v) => switch (v) {
      final Timestamp t => <String, Object?>{'timestampValue': t.toDate().toUtc().toIso8601String()},
      final Map<String, Object?> m => <String, Object?>{
          'mapValue': <String, Object?>{'fields': <String, Object?>{for (final MapEntry<String, Object?> e in m.entries) e.key: _value(e.value)}},
        },
      final List<Object?> xs => <String, Object?>{
          'arrayValue': <String, Object?>{'values': <Object?>[for (final Object? x in xs) _value(x)]},
        },
      _ => RestFirestoreRemote.encodeValue(v),
    };

/// One `set` write of [data] at [path] (a full overwrite), server-time fields turned into transforms.
Map<String, Object?> _set(String path, Map<String, Object?> data) {
  final List<String> serverFields = <String>[
    for (final MapEntry<String, Object?> e in data.entries)
      if (e.value == _server) e.key,
  ];
  return <String, Object?>{
    'update': <String, Object?>{
      'name': '$_docs/$path',
      'fields': <String, Object?>{
        for (final MapEntry<String, Object?> e in data.entries)
          if (e.value != _server) e.key: _value(e.value),
      },
    },
    if (serverFields.isNotEmpty)
      'updateTransforms': <Object?>[
        for (final String f in serverFields) <String, Object?>{'fieldPath': f, 'setToServerValue': 'REQUEST_TIME'},
      ],
  };
}

Future<(int, Object?)> _commit(String idToken, List<Map<String, Object?>> writes) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest req = await client.postUrl(Uri.parse('$_db/documents:commit'));
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(<String, Object?>{'writes': writes}));
    final HttpClientResponse res = await req.close();
    final String text = await utf8.decodeStream(res);
    return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
  } finally {
    client.close(force: true);
  }
}

void main() {
  final bool up = emulatorsUp;
  int seq = DateTime.now().millisecondsSinceEpoch;
  String unique(String prefix) => '$prefix${seq++}';

  /// A group owned by [uid] (and its invite), written in one batch as FirestoreGroupsRemote.createGroup does.
  Future<(Group, int)> createGroup(String uid, String idToken) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final GroupMember me = GroupMember(uid, 'Ann', role: GroupRole.owner, joinedAt: now);
    final Group g = Group(unique('g'), 'Family', uid,
        members: <GroupMember>[me], inviteCode: InviteCodes.generate(), inviteExpiresAt: now + InviteCodes.expiryMillis, createdAt: now);
    final (int code, Object? body) = await _commit(idToken, <Map<String, Object?>>[
      _set('${GroupDocs.groups}/${g.id}', GroupDocs.groupData(g, me, _server)),
      _set('${GroupDocs.invites}/${g.inviteCode}', GroupDocs.inviteData(g.id, uid, g.inviteExpiresAt!, _server)),
    ]);
    return (g, code == 200 ? 200 : throw StateError('group create refused: $code $body'));
  }

  test('groupCreateBatchPassesTheRules_andAForeignOwnerIsRefused', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final (Group g, int code) = await createGroup(uid, token);
    expect(code, 200);
    // The invite rotation write shape (replaceInvite): accepted for the owner.
    final String next = InviteCodes.generate();
    final int expires = DateTime.now().millisecondsSinceEpoch + InviteCodes.expiryMillis;
    final (int rotated, Object? body) = await _commit(token, <Map<String, Object?>>[
      <String, Object?>{
        'update': <String, Object?>{
          'name': '$_docs/groups/${g.id}',
          'fields': <String, Object?>{'inviteCode': _value(next), 'inviteExpiresAt': _value(GroupDocs.timestampOf(expires))},
        },
        'updateMask': <String, Object?>{'fieldPaths': <String>['inviteCode', 'inviteExpiresAt']},
      },
      _set('invites/$next', GroupDocs.inviteData(g.id, uid, expires, _server)),
    ]);
    expect(rotated, 200, reason: '$body');
    // Someone making a group in another person's name is refused.
    final GroupMember other = const GroupMember('someone-else', 'X', role: GroupRole.owner);
    final Group forged = Group(unique('g'), 'Forged', 'someone-else', members: <GroupMember>[other]);
    final (int refused, _) =
        await _commit(token, <Map<String, Object?>>[_set('groups/${forged.id}', GroupDocs.groupData(forged, other, _server))]);
    expect(refused, 403);
  }, skip: up ? false : emulatorsSkipReason);

  test('cookSessionAndProgressPassTheRules_andAnExtraKeyIsRefused', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final (Group g, _) = await createGroup(uid, token);
    const Recipe soup = Recipe('r1', 'Tomato Soup',
        servings: 4, ingredients: <Ingredient>[Ingredient('2 lb tomatoes')], steps: <Step>[Step('Chop'), Step('Simmer')]);
    final SessionRecipe snap = SessionRecipe.from(soup);
    final int endsAt = DateTime.now().millisecondsSinceEpoch + CookTogetherLimits.sessionMillis;
    final String sid = unique('s');
    final Map<String, Object?> data = CookTogetherDocs.sessionData('r1', snap, uid, 'Ann', endsAt, _server);
    final (int started, Object? body) =
        await _commit(token, <Map<String, Object?>>[_set('${CookTogetherDocs.sessionsPath(g.id)}/$sid', data)]);
    expect(started, 200, reason: '$body');
    final (int extra, _) = await _commit(token, <Map<String, Object?>>[
      _set('${CookTogetherDocs.sessionsPath(g.id)}/${unique('s')}', <String, Object?>{...data, 'extra': 1}),
    ]);
    expect(extra, 403, reason: 'the rules want the exact key set');
    final (int progressed, Object? pbody) = await _commit(token, <Map<String, Object?>>[
      _set('${CookTogetherDocs.progressPath(g.id, sid)}/$uid',
          CookTogetherDocs.progressData(const ProgressUpdate('Ann', 9, 2, false), _server)),
    ]);
    expect(progressed, 200, reason: '$pbody (step clamped to totalSteps, ints as integerValue)');
    final (int ended, Object? ebody) = await _commit(token, <Map<String, Object?>>[
      <String, Object?>{
        'update': <String, Object?>{
          'name': '$_docs/${CookTogetherDocs.sessionsPath(g.id)}/$sid',
          'fields': <String, Object?>{'status': _value(CookSessionStatus.ended.wire)},
        },
        'updateMask': <String, Object?>{'fieldPaths': <String>['status']},
      },
    ]);
    expect(ended, 200, reason: '$ebody');
  }, skip: up ? false : emulatorsSkipReason);

  test('sharedRecipeAndVoteThroughTheOutboxPassTheRules', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final (Group g, _) = await createGroup(uid, token);
    final RestFirestoreRemote remote = RestFirestoreRemote(token);
    final GroupRecipe gr = GroupRecipe(g.id, const Recipe('r1', 'Pie', rating: 3, favorite: true, servings: 4), uid,
        ownerName: 'Ann', sharedAt: 42);
    await remote.push(GroupDocs.recipesPath(g.id), 'r1', StampedDoc.stamped(GroupDocs.shareFields(gr), 1000));
    final GroupRecipe back = GroupDocs.parseRecipe(
        g.id, 'r1', (await remote.fetch(GroupDocs.recipesPath(g.id))).single.doc.fields, const <String, int>{})!;
    expect(back.recipe.title, 'Pie');
    expect(back.recipe.servings, 4);
    expect(back.recipe.favorite, isFalse);
    expect(back.sharedAt, 42);
    await remote.push(GroupDocs.ratingsPath(g.id, 'r1'), uid, StampedDoc.stamped(GroupDocs.voteFields(5, 1000), 1000));
    final List<int?> votes = <int?>[
      for (final RemoteDoc d in await remote.fetch(GroupDocs.ratingsPath(g.id, 'r1')))
        GroupDocs.parseVote(<String, Object?>{
          for (final MapEntry<String, JsonElement> e in d.doc.fields.entries) e.key: e.value.toDart(),
        }),
    ];
    expect(votes, <int?>[5]);
  }, skip: up ? false : emulatorsSkipReason);

  // Todd's change (1.0.3): clearing a group vote deletes the member's own ratings doc (FirestoreGroupsRemote.clearVote).
  test('aMemberDeletesTheirOwnVote_butNobodyElsesVote', () async {
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final (Group g, _) = await createGroup(uid, token);
    final RestFirestoreRemote remote = RestFirestoreRemote(token);
    await remote.push(GroupDocs.ratingsPath(g.id, 'r1'), uid, StampedDoc.stamped(GroupDocs.voteFields(4, 1000), 1000));
    final String path = '${GroupDocs.ratingsPath(g.id, 'r1')}/$uid';
    final (String other, String otherToken) = await AuthEmulator.signUpAnonymously();
    expect(other, isNot(uid));
    final (int refused, _) = await _commit(otherToken, <Map<String, Object?>>[<String, Object?>{'delete': '$_docs/$path'}]);
    expect(refused, isNot(200), reason: "a non-member must not delete someone's vote");
    final (int ok, Object? body) = await _commit(token, <Map<String, Object?>>[<String, Object?>{'delete': '$_docs/$path'}]);
    expect(ok, 200, reason: '$body');
    expect(await remote.fetch(GroupDocs.ratingsPath(g.id, 'r1')), isEmpty);
  }, skip: up ? false : emulatorsSkipReason);

  test('anEncodedPhotoPassesTheStorageRules_onceOnly_andOnlyForItsOwner', () async {
    final Directory tmp = tempDir('emu_photo');
    addTearDown(() => deleteQuietly(tmp));
    final img.Image picture = img.Image(width: 900, height: 600);
    img.fill(picture, color: img.ColorRgb8(200, 80, 40));
    final File f = File(p.join(tmp.path, 'p.jpg'))..writeAsBytesSync(img.encodeJpg(picture, quality: 95));
    final Uint8List jpeg = JpegPhotoEncoder.instance.encode(f)!;
    final (String uid, String token) = await AuthEmulator.signUpAnonymously();
    final String ref = PhotoRefs.of(uid, PhotoRefsKind.recipe, 'r1', PhotoBackup.hashOf(jpeg))!;
    expect(await StorageEmulator.upload(ref, jpeg, token), 200);
    expect(await StorageEmulator.upload(ref, jpeg, token), 403, reason: 'create-once: FirebasePhotoStore then reads it');
    final (int got, List<int> bytes) = await StorageEmulator.download(ref, token);
    expect(got, 200);
    expect(bytes, jpeg);
    final (String _, String otherToken) = await AuthEmulator.signUpAnonymously();
    expect((await StorageEmulator.download(ref, otherToken)).$1, 403);
    expect(await StorageEmulator.delete(ref, token), 204);
  }, skip: up ? false : emulatorsSkipReason);
}
