// Wire-format evidence for Phase 4: the Dart field maps of every synced collection equal what the Kotlin app writes to
// and reads back from Firestore.
//
// fixtures/sync_wire_parity.json was recorded by tools/parity/port-harnesses/firebase/WireProbe.kt from the real
// compiled :domain models (frozen Kotlin 0.2.13, kotlinx-serialization-json 1.13.0) over corpus.json: for each document
// (recipes, pantry, plan, grocery: valid, legacy, stale, junk), SyncMappers.normalize's output (decode with Room's
// RecipeJson, then the FullJson field map; null = undecodable), the whole-row upload text, and the Firestore value type of
// every field; plus FirestoreFieldSync.toFirestoreValue for raw JSON literals.
//
// Meal trains are built by MealTrainRepository.kt with hand-written JsonObjects (core, Android): their key lists are
// read from the frozen Kotlin source and compared with what the Dart MealTrainRepository queues.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/recipe_decoder.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../design/kotlin_source.dart';

final String _root = Directory.current.path;

Map<String, Object?> _fixture() => jsonDecode(File('$_root/test/services/sync/fixtures/sync_wire_parity.json').readAsStringSync())
    as Map<String, Object?>;

SyncCollection _collection(String kind) => switch (kind) {
      'recipe' => SyncCollection.recipes,
      'pantry' => SyncCollection.pantry,
      'plan' => SyncCollection.plan,
      'grocery' => SyncCollection.grocery,
      _ => throw ArgumentError(kind),
    };

Object _typeTree(Object? v) => switch (v) {
      null => 'null',
      String() => 'string',
      bool() => 'bool',
      int() => 'long',
      double() => 'double',
      final List<Object?> xs => <Object>[for (final Object? x in xs) _typeTree(x)],
      final Map<String, Object?> m => <String, Object>{for (final MapEntry<String, Object?> e in m.entries) e.key: _typeTree(e.value)},
      _ => throw ArgumentError.value(v),
    };

void main() {
  final Map<String, Object?> fixture = _fixture();
  final List<Map<String, Object?>> docs = <Map<String, Object?>>[
    for (final Object? d in fixture['docs']! as List<Object?>) d! as Map<String, Object?>,
  ];

  test('the fixture covers all four collections, decodable and refused documents', () {
    expect(docs.length, 46);
    expect(<String>{for (final Map<String, Object?> d in docs) d['kind']! as String}, <String>{'recipe', 'pantry', 'plan', 'grocery'});
    expect(docs.where((Map<String, Object?> d) => d['normalized'] == null).length, greaterThanOrEqualTo(10));
  });

  group('SyncMappers.normalize equals Kotlin (decode + full field map, key order and number text included)', () {
    for (final Map<String, Object?> d in docs) {
      test(d['name']! as String, () {
        final Map<String, JsonElement> fields = (parseToJsonElement(d['fieldsText']! as String) as JsonObject).content;
        final Map<String, JsonElement>? got = SyncMappers.normalize(_collection(d['kind']! as String), d['id']! as String, fields);
        final String? want = d['normalized'] as String?;
        expect(got == null ? null : JsonObject(got).toString(), want);
        if (got != null) {
          // Idempotent: a Kotlin-written document read back by Dart writes exactly the same fields again.
          final Map<String, JsonElement> again = SyncMappers.normalize(_collection(d['kind']! as String), d['id']! as String, got)!;
          expect(JsonObject(again).toString(), want);
        }
      });
    }
  });

  group('Firestore value types per field equal Kotlin (int64 vs double vs string ...)', () {
    for (final Map<String, Object?> d in docs.where((Map<String, Object?> d) => d['normalized'] != null)) {
      test(d['name']! as String, () {
        final Map<String, JsonElement> normalized = (parseToJsonElement(d['normalized']! as String) as JsonObject).content;
        final Map<String, Object?> data = FirestoreFieldSync.toFirestore(StampedDoc.stamped(normalized, 1));
        final Map<String, Object?> want = d['firestoreTypes']! as Map<String, Object?>;
        expect(<String, Object>{for (final String k in want.keys) k: _typeTree(data[k])}, want);
        // And `_ts` is a map of int64 stamps, one per field written.
        expect(_typeTree(data[FieldMerge.tsField]), <String, Object>{for (final String k in normalized.keys) k: 'long'});
      });
    }
  });

  test('a new recipe saved signed in is queued with exactly the Kotlin whole-row text (no photoRef)', () async {
    final DataContainer c =
        DataContainer.inMemory(auth: FakeAuthService(initialUser: const AuthUser('u1', null, null, null)));
    addTearDown(c.close);
    for (final Map<String, Object?> d in docs.where((Map<String, Object?> d) => d['newObjectUpload'] != null)) {
      final Recipe r = RecipeJson.decodeRecipe(
          JsonObject(<String, JsonElement>{...(parseToJsonElement(d['normalized']! as String) as JsonObject).content, 'id': JsonPrimitive(d['id']! as String)})
              .toString());
      await c.db.syncOutboxDao().clear();
      await c.syncOutbox.recipe(null, r, at: 1);
      final String queued = (await c.db.syncOutboxDao().next(1)).single.fieldsJson;
      expect(queued, d['newObjectUpload'], reason: d['name']! as String);
    }
  });

  test('FirestoreFieldSync.toFirestoreValue types raw JSON literals as Kotlin does', () {
    for (final Object? l in fixture['literals']! as List<Object?>) {
      final Map<String, Object?> lit = l! as Map<String, Object?>;
      final Object? v = FirestoreFieldSync.toFirestoreValue(parseToJsonElement(lit['text']! as String));
      final Map<String, Object?> got = switch (v) {
        null => <String, Object?>{'type': 'null'},
        final String s => <String, Object?>{'type': 'string', 'value': s},
        final bool b => <String, Object?>{'type': 'bool', 'value': '$b'},
        final int i => <String, Object?>{'type': 'long', 'value': '$i'},
        final double x => <String, Object?>{'type': 'double', 'value': kotlinDoubleToString(x)},
        _ => throw ArgumentError.value(v),
      };
      expect(got, lit['firestore'], reason: lit['text']! as String);
    }
  });

  test('FirestoreFieldSync.fromFirestore reads what Firestore hands back as Kotlin does', () {
    // Kotlin FirestoreFieldSync.toJson: Long stays Long, Double stays Double (1.0 is not 1), Timestamp -> millis, and
    // `_ts` keys without a field are dropped; a double stamp is truncated.
    final StampedDoc doc = FirestoreFieldSync.fromFirestore(<String, Object?>{
      'servings': 4,
      'fraction': 1.0,
      'when': DateTime.fromMillisecondsSinceEpoch(1763930000123, isUtc: true),
      'amount': <String, Object?>{'min': 2.0, 'max': null},
      'tags': <Object?>['a', 'b'],
      '_ts': <String, Object?>{'servings': 5, 'fraction': 6.9, 'gone': 7},
    });
    expect(doc.fields['servings'].toString(), '4');
    expect(doc.fields['fraction'].toString(), '1.0');
    expect(doc.fields['when'].toString(), '1763930000123');
    expect(doc.fields['amount'].toString(), '{"min":2.0,"max":null}');
    expect(doc.ts, <String, int>{'servings': 5, 'fraction': 6});
  });

  group('meal-train payloads carry the Kotlin key lists (MealTrainRepository.kt)', () {
    // Read only when the frozen Kotlin tree is beside this project; a standalone checkout (Codemagic) skips the group.
    final String kotlin = kotlinTreePresent()
        ? File('$_root/../android/core/src/main/java/digital/bluegrass/coquina/core/data/MealTrainRepository.kt')
            .readAsStringSync()
            .replaceAll('\r', '')
        : '';

    List<String> keysOf(String function, int which) {
      final int start = kotlin.indexOf('private suspend fun $function(');
      expect(start, greaterThanOrEqualTo(0), reason: '$function not found in MealTrainRepository.kt');
      int at = start;
      for (int i = 0; i <= which; i++) {
        at = kotlin.indexOf('obj(', at + 1);
      }
      final String body = kotlin.substring(at, kotlin.indexOf('outbox.enqueue', at));
      final List<String> keys = <String>[for (final RegExpMatch m in RegExp(r'"([A-Za-z]+)" to ').allMatches(body)) m.group(1)!];
      expect(keys.length, greaterThanOrEqualTo(2), reason: '$function obj #$which');
      return keys;
    }

    late DataContainer c;
    late String trainId;

    setUp(() async {
      c = DataContainer.inMemory(auth: FakeAuthService(initialUser: const AuthUser('u1', null, 'Ann', null)));
      final LocalDate mon = LocalDate.of(2026, 3, 2);
      trainId = await c.mealTrains.create(
        MealTrain('', 'g42', '', 'The Parkers', mon, mon.plusDays(6), householdSize: 4, address: '1 Main St'),
        <LocalDate>[mon, mon.plusDays(1)],
      );
      await c.mealTrains.claim(trainId, mon, 'Lasagna', ClaimKind.meal);
    });
    tearDown(() => c.close());

    Future<List<String>> queuedKeys(String collection) async {
      final List<SyncOutboxEntity> rows = <SyncOutboxEntity>[
        for (final SyncOutboxEntity r in await c.db.syncOutboxDao().next(100))
          if (r.collection == collection) r,
      ];
      expect(rows, isNotEmpty, reason: collection);
      return LocalSyncStore.parseFields(rows.last.fieldsJson).keys.toList();
    }

    test('train', () async {
      expect(await queuedKeys('groups/g42/mealTrains'), keysOf('enqueueTrain', 0));
    });

    test('private/details', () async {
      expect(await queuedKeys('groups/g42/mealTrains/$trainId/private'), keysOf('enqueueTrain', 1));
    });

    test('slots', () async {
      expect(await queuedKeys('groups/g42/mealTrains/$trainId/slots'), keysOf('enqueueSlot', 0));
    });

    test('claims', () async {
      expect(await queuedKeys('groups/g42/mealTrains/$trainId/claims'), keysOf('enqueueClaimIndex', 0));
    });

    test('values: real uid, epoch days as int64, takeoutOk from giftCardOk', () async {
      final SyncOutboxEntity train =
          (await c.db.syncOutboxDao().next(100)).firstWhere((SyncOutboxEntity r) => r.collection == 'groups/g42/mealTrains');
      final Map<String, JsonElement> f = LocalSyncStore.parseFields(train.fieldsJson);
      expect(f['organizerUid'], JsonPrimitive('u1'));
      expect(f['startEpochDay'].toString(), '${LocalDate.of(2026, 3, 2).toEpochDay()}');
      expect(f['householdSize'].toString(), '4');
      expect(f['takeoutOk'], JsonPrimitive(false));
      expect(f['isDeleted'], JsonPrimitive(false));
    });
  }, skip: kotlinSkip());
}
