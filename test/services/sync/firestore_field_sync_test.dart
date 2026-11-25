// The cloud_firestore adapter (FirestoreFieldSync) driven through fake_cloud_firestore: the transaction, the values it
// writes and the conversions back. Not a Kotlin twin (Kotlin tested this only against the emulator, see
// firestore_emulator_sync_test.dart). fake_cloud_firestore 4.5.0's Transaction.set ignores SetOptions (its
// _DummyTransaction calls documentReference.set(data) without them), so the merge of a SECOND push cannot be checked
// here; the per-field merge on a real Firestore is covered by the emulator test (perFieldMergeRoundTripsThroughFirestore).
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:coquina/services/sync/sync_remote.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('push writes typed values and one _ts stamp per field; fetch reads them back as Kotlin does', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    final FirestoreFieldSync remote = FirestoreFieldSync(() => db);
    const String path = 'users/u1/pantry';
    final StampedDoc merged = await remote.push(path, 'p1', StampedDoc.stamped(<String, JsonElement>{
      'name': JsonPrimitive('Salt'),
      'usesSinceRestock': JsonPrimitive(2),
      'fraction': JsonPrimitive(1.0),
      'note': JsonNull.instance,
    }, 1000));
    expect(merged.fields['name'], JsonPrimitive('Salt'));

    final Map<String, dynamic> stored = (await db.collection(path).doc('p1').get()).data()!;
    expect(stored['usesSinceRestock'], isA<int>());
    expect(stored['fraction'], isA<double>());
    expect(stored.containsKey('note') && stored['note'] == null, isTrue);
    expect(stored['_ts'], <String, Object?>{'name': 1000, 'usesSinceRestock': 1000, 'fraction': 1000, 'note': 1000});

    final List<RemoteDoc> fetched = await remote.fetch(path);
    expect(fetched.single.doc, merged);
    expect(fetched.single.doc.fields['fraction'].toString(), '1.0');
  });

  test('an echo that changes nothing writes nothing', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    final FirestoreFieldSync remote = FirestoreFieldSync(() => db);
    final StampedDoc doc = StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Soup')}, 1000);
    await remote.push('users/u1/recipes', 'r1', doc);
    expect(FieldMerge.changes(await remote.push('users/u1/recipes', 'r1', doc), doc).isEmpty, isTrue);
  });
}
