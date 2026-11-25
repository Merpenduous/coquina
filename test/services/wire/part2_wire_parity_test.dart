// Wire format of Phase 4 (part 2) against the real Kotlin: fixtures\part2_wire_parity.json was recorded by
// tools\parity\port-harnesses\firebase\WireProbe2.kt (the :core bodies of GroupDocs, GroupRemovalWrites,
// CookTogetherDocs, PhotoBackup.hashOf + the cook doc map, AiBackedRecipeAi and FunctionsAiGateway copied verbatim and
// compiled against the real :domain classes). Every Firestore map is compared key by key, IN ORDER, with its value TYPE
// (an int is never a double), Timestamps by millis and FieldValues by operation; outbox field maps by their exact
// kotlinx text.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/cooktogether/cook_together.dart';
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/kotlinx_json.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/services/ai/ai_backed_recipe_ai.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cooktogether/cook_together_docs.dart';
import 'package:coquina/services/groups/firestore_groups_remote.dart';
import 'package:coquina/services/groups/group_docs.dart';
import 'package:coquina/services/photos/photo_backup.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Kotlin value, rebuilt as the Dart value the port must produce.
Object? untag(Map<String, Object?> t) {
  switch (t['type']) {
    case 'null':
      return null;
    case 'string':
    case 'bool':
      return t['value'];
    case 'int':
    case 'int32':
      return t['value']! as int;
    case 'double':
      return (t['value']! as num).toDouble();
    case 'timestamp':
      return Timestamp.fromMillisecondsSinceEpoch(t['ms']! as int);
    case 'fieldvalue':
      final List<Object?> args = <Object?>[for (final Object? a in t['args']! as List<Object?>) untag(a! as Map<String, Object?>)];
      return switch (t['op']) {
        'delete' => FieldValue.delete(),
        'arrayRemove' => FieldValue.arrayRemove(args),
        'arrayUnion' => FieldValue.arrayUnion(args),
        _ => throw StateError('op ${t['op']}'),
      };
    case 'list':
      return <Object?>[for (final Object? x in t['value']! as List<Object?>) untag(x! as Map<String, Object?>)];
    case 'map':
      final Map<String, Object?> v = t['value']! as Map<String, Object?>;
      return <String, Object?>{for (final Object? k in t['keys']! as List<Object?>) k! as String: untag(v[k]! as Map<String, Object?>)};
  }
  throw StateError('type ${t['type']}');
}

/// Deep, ordered, typed equality (Dart's `==` says 1 == 1.0).
void expectWire(Object? actual, Object? expected, String where) {
  if (expected is Map) {
    expect(actual, isA<Map<Object?, Object?>>(), reason: where);
    final Map<Object?, Object?> a = actual! as Map<Object?, Object?>;
    expect(a.keys.toList(), expected.keys.toList(), reason: '$where keys');
    for (final Object? k in expected.keys) {
      expectWire(a[k], expected[k], '$where.$k');
    }
  } else if (expected is List) {
    expect(actual, isA<List<Object?>>(), reason: where);
    final List<Object?> a = actual! as List<Object?>;
    expect(a.length, expected.length, reason: '$where length');
    for (int i = 0; i < expected.length; i++) {
      expectWire(a[i], expected[i], '$where[$i]');
    }
  } else {
    expect(actual.runtimeType == expected.runtimeType || (actual is int && expected is int), isTrue,
        reason: '$where: ${actual.runtimeType} vs ${expected.runtimeType}');
    expect(actual, expected, reason: where);
  }
}

void main() {
  final Map<String, Object?> f = jsonDecode(File('test/services/wire/fixtures/part2_wire_parity.json').readAsStringSync())
      as Map<String, Object?>;
  List<Map<String, Object?>> cases(String k) => <Map<String, Object?>>[for (final Object? o in f[k]! as List<Object?>) o! as Map<String, Object?>];
  Map<String, Object?> m(Object? o) => o! as Map<String, Object?>;
  Recipe recipe(Object? json) => Recipe.fromJson(m(json));

  test('groupDocumentsMatchKotlin', () {
    for (final Map<String, Object?> c in cases('groupData')) {
      final Group g = Group.fromJson(m(c['group']));
      final GroupMember creator = GroupMember.fromJson(m(c['creator']));
      expectWire(GroupDocs.groupData(g, creator, 'SERVER'), untag(m(c['data'])), 'groupData ${g.id}');
    }
    for (final Map<String, Object?> c in cases('memberData')) {
      expectWire(GroupDocs.memberData(GroupMember.fromJson(m(c['member']))), untag(m(c['data'])), 'memberData');
    }
    for (final Map<String, Object?> c in cases('inviteData')) {
      expectWire(
          GroupDocs.inviteData(c['groupId']! as String, c['createdBy']! as String, c['expiresAt']! as int, 'SERVER'),
          untag(m(c['data'])),
          'inviteData');
    }
    expectWire(GroupRemovalWrites.leaveUpdate('bob'), untag(m(f['leaveUpdate'])), 'leaveUpdate');
    expectWire(GroupRemovalWrites.removalUpdate('bob', 'QRST6789', 5000), untag(m(f['removalUpdate'])), 'removalUpdate');
  });

  test('sharedRecipeAndVoteOutboxFieldsMatchKotlinText', () {
    for (final Map<String, Object?> c in cases('shareFields')) {
      final Recipe r = recipe(c['recipe']);
      final GroupRecipe gr = GroupRecipe('g1', r, 'ann',
          ownerName: c['ownerName'] as String?, sharedAt: c['sharedAt']! as int, votes: const <String, int>{'ann': 4});
      final Map<String, JsonElement> fields = GroupDocs.shareFields(gr);
      expect(JsonObject(fields).toString(), c['text'], reason: 'shareFields ${r.id}');
      final GroupRecipe? back = GroupDocs.parseRecipe('g1', r.id, fields, const <String, int>{'ann': 5});
      final Map<String, Object?> want = m(c['parsedBack']);
      expect(back!.recipe, recipe(want['recipe']), reason: 'parsedBack ${r.id}');
      expect(back.ownerName, want['ownerName']);
      expect(back.sharedAt, want['sharedAt']);
    }
    for (final Map<String, Object?> c in cases('voteFields')) {
      expect(JsonObject(GroupDocs.voteFields(c['stars']! as int, c['at']! as int)).toString(), c['text']);
    }
  });

  test('cookTogetherDocumentsMatchKotlin', () {
    for (final Map<String, Object?> c in cases('sessionFrom')) {
      final SessionRecipe s = SessionRecipe.from(recipe(c['recipe']));
      expect(s.title, c['title']);
      expect(s.servings, c['servings']);
      expect(s.ingredients, c['ingredients']);
      expect(s.steps, c['steps']);
    }
    for (final Map<String, Object?> c in cases('sessionData')) {
      final SessionRecipe s = SessionRecipe(c['title']! as String, c['servings'] as int?,
          List<String>.from(c['ingredients']! as List<Object?>), List<String>.from(c['steps']! as List<Object?>));
      expectWire(CookTogetherDocs.sessionData(c['recipeId']! as String, s, 'ann', 'Ann', 1700021600000, 'SERVER'),
          untag(m(c['data'])), 'sessionData ${c['recipeId']}');
    }
    for (final Map<String, Object?> c in cases('progressData')) {
      final ProgressUpdate u =
          ProgressUpdate(c['name']! as String, c['step']! as int, c['totalSteps']! as int, c['done']! as bool);
      expectWire(CookTogetherDocs.progressData(u, 'SERVER'), untag(m(c['data'])), 'progressData ${c['name']}');
    }
  });

  test('photoReferencesAndCookDocsMatchKotlin', () {
    for (final Map<String, Object?> c in cases('photoRefs')) {
      final String hash = PhotoBackup.hashOf(Uint8List.fromList(utf8.encode(c['content']! as String)));
      expect(hash, c['hash']);
      final PhotoRefsKind kind = PhotoRefsKind.fromWire(c['kind']! as String)!;
      expect(PhotoRefs.of(c['uid']! as String, kind, c['docId']! as String, hash), c['ref']);
    }
    final List<String> cook = <String>[for (final Object? o in f['cookFields']! as List<Object?>) o! as String];
    expect(JsonObject(PhotoBackup.cookDocFields(const CookLogEntity('c1', 'r1', 77, 4, 'good', null), 'REF')).toString(), cook[0]);
    expect(JsonObject(PhotoBackup.cookDocFields(const CookLogEntity('c2', 'r2', 1700000000000, null, null, null), 'REF2')).toString(),
        cook[1]);
  });

  test('aiPayloadsAndAnswersMatchKotlin', () {
    for (final Map<String, Object?> c in cases('simplifyPayload')) {
      expect(AiBackedRecipeAi.simplifyPayload(recipe(c['recipe'])), c['payload']);
    }
    for (final Map<String, Object?> c in cases('parseSteps')) {
      final List<Step>? steps = AiBackedRecipeAi.parseSteps(c['text']! as String);
      final Object? want = c['steps'];
      if (want == null) {
        expect(steps, isNull, reason: c['text'] as String?);
      } else {
        expect(<Object?>[for (final Step s in steps!) <String, Object?>{'text': s.text, 'detail': s.detail}], want,
            reason: c['text'] as String?);
      }
    }
    for (final Map<String, Object?> c in cases('requestData')) {
      final AiKind kind = AiKind.fromWire(c['kind']! as String)!;
      expectWire(<String, Object?>{'kind': FunctionsAiGateway.serverKind(kind), 'payload': '{"title":"Soup"}'},
          untag(m(c['data'])), 'requestData ${kind.wire}');
    }
    for (final Map<String, Object?> c in cases('toQuota')) {
      final AiQuota? q = AiResponses.toQuota(untag(m(c['input'])));
      final Object? want = c['quota'];
      if (want == null) {
        expect(q, isNull);
        continue;
      }
      final Map<String, Object?> w = m(want);
      final String? source = w['plusSource'] as String?;
      expect(
          q,
          AiQuota(w['used']! as int, w['limit']! as int, w['resetsOn'] == null ? null : LocalDate.parse(w['resetsOn']! as String),
              w['plus']! as bool,
              plusSource: source == null ? null : EntitlementSource.fromWire(source),
              usedToday: w['usedToday'] as int?,
              dailyLimit: w['dailyLimit'] as int?),
          reason: '${c['input']}');
    }
  });
}
