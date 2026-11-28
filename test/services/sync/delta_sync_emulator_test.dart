// Delta sync (1.0.36) against the real Firestore emulator (project demo-coquina ONLY): a push really stores `_m` as
// the server's commit time, a `where('_m', '>', cursor)` query returns only what changed (no index to create), a
// document without `_m` never matches, and the read counts show the saving. Admin token ('owner'), so it needs only
// the Firestore emulator; the rules' read side is the same `isUser(uid)` as for a full read.
//
//   cd D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase
//   firebase emulators:start --only firestore --project demo-coquina
//   cd ..\coquina_flutter ; $env:COQUINA_EMULATORS = '1'
//   powershell -NoProfile -File tools\test-locked.ps1 flutter test test/services/sync/delta_sync_emulator_test.dart
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/services/sync/firestore_field_sync.dart';
import 'package:coquina/services/sync/sync_remote.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/emulators.dart';

void main() {
  final Object skip = emulatorsUp ? false : emulatorsSkipReason;

  test('deltaQuery_returnsOnlyChangedDocuments_onRealFirestore', () async {
    final RestFirestoreRemote remote = RestFirestoreRemote('owner');
    final String uid = 'delta-${DateTime.now().microsecondsSinceEpoch}';
    final String path = 'users/$uid/recipes';
    StampedDoc doc(String title, int at) => StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive(title)}, at);

    for (int i = 0; i < 100; i++) {
      await remote.push(path, 'r$i', doc('Recipe $i', 1000));
    }
    remote.reads = 0;
    final List<RemoteDoc> all = await remote.fetch(path);
    final int fullReads = remote.reads;
    expect(all.length, 100);
    expect(all.every((RemoteDoc d) => d.modifiedMicros != null), isTrue, reason: 'every push stamps _m');
    expect(all.every((RemoteDoc d) => !d.doc.fields.containsKey(FirestoreFieldSync.modifiedField)), isTrue);
    final int cursor = all.map((RemoteDoc d) => d.modifiedMicros!).reduce((int a, int b) => a > b ? a : b);

    // Nothing changed: a delta read returns nothing (billed as one read).
    remote.reads = 0;
    expect(await remote.fetchChangedSince(path, cursor), isEmpty);
    expect(remote.reads, 1);

    // Three edits by a new app, one by an old app that does not stamp _m (simulated with a plain REST patch).
    for (final int i in <int>[3, 50, 97]) {
      await remote.push(path, 'r$i', doc('Edited $i', 2000));
    }
    await RestFirestoreRemote('owner', stampsM: false).push(path, 'r10', doc('Old app', 2000));
    // A push that changes nothing writes nothing, so _m does not move.
    await remote.push(path, 'r20', doc('Recipe 20', 1000));

    remote.reads = 0;
    final List<RemoteDoc> changed = await remote.fetchChangedSince(path, cursor);
    final int deltaReads = remote.reads;
    expect(changed.map((RemoteDoc d) => d.id).toSet(), <String>{'r3', 'r50', 'r97'});
    expect(changed.every((RemoteDoc d) => d.modifiedMicros! > cursor), isTrue);
    // ignore: avoid_print
    print('Emulator reads: full $fullReads, delta after 3 edits $deltaReads');
    expect(deltaReads, 3);

    // The old app's edit is there for the daily full read.
    final List<RemoteDoc> again = await remote.fetch(path);
    expect(again.singleWhere((RemoteDoc d) => d.id == 'r10').doc.fields['title'], JsonPrimitive('Old app'));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
