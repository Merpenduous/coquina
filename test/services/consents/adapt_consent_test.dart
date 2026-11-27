// Todd's change (1.0.22): the Adapt disclaimer acceptance. The server record is written (or found) before the phone
// copy; the phone copy then answers offline; a new disclaimer version asks again; a failed write keeps nothing.
import 'dart:io';

import 'package:coquina/domain/tidy/adapt.dart';
import 'package:coquina/services/consents/adapt_consent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('adapt-consent'));
  tearDown(() => dir.deleteSync(recursive: true));

  AdaptConsentStore store(InMemoryConsentRemote remote) => AdaptConsentStore(
        file: AdaptConsentStore.fileIn(dir),
        remote: remote,
        platform: () => 'android',
        version: () => '1.0.22 (122)',
      );

  test('the record: exactly the fields the rules allow, the hash of the exact text (same as the server)', () {
    expect(AdaptConsentStore.docId, 'adapt_v1');
    // functions config.js ADAPT_DISCLAIMER.textHash (functions test/model.test.js pins the same value).
    expect(AdaptConsentStore.textHash, 'b3d92b068425d377c7d124a4a2d12654764426adc17bdb5120e0445d35982211');
    expect(store(InMemoryConsentRemote()).fields(), <String, Object?>{
      'disclaimerVersion': AdaptLogic.disclaimerVersion,
      'textHash': AdaptConsentStore.textHash,
      'appVersion': '1.0.22 (122)',
      'platform': 'android',
    });
    final AdaptConsentStore long =
        AdaptConsentStore(remote: InMemoryConsentRemote(), platform: () => 'ios', version: () => 'x' * 60);
    expect((long.fields()['appVersion']! as String).length, 40);
  });

  test('accept writes the server record first, then the phone copy; later the phone copy answers offline', () async {
    final InMemoryConsentRemote remote = InMemoryConsentRemote();
    final AdaptConsentStore s = store(remote);
    expect(await s.acceptedHere('u1'), isFalse);
    await s.accept('u1');
    expect(remote.docs.keys, <String>['users/u1/consents/adapt_v1']);
    expect(remote.docs.values.single['acceptedAt'], 'server time');
    expect(await s.acceptedHere('u1'), isTrue);
    expect(await s.acceptedHere('u2'), isFalse, reason: 'per account');

    // A new start of the app, offline: read from the file, no server needed.
    remote.offline = true;
    expect(await store(remote).acceptedHere('u1'), isTrue);
  });

  test('offline at "I understand": nothing is kept, so the next Adapt asks again', () async {
    final InMemoryConsentRemote remote = InMemoryConsentRemote()..offline = true;
    final AdaptConsentStore s = store(remote);
    await expectLater(s.accept('u1'), throwsA(isA<AdaptConsentException>()));
    expect(await s.acceptedHere('u1'), isFalse);
    expect(remote.docs, isEmpty);
    // No Firebase at all: never accepted.
    await expectLater(AdaptConsentStore().accept('u1'), throwsA(isA<AdaptConsentException>()));
  });

  test('a record already on the server (another phone) is kept, never written again (create-only)', () async {
    final InMemoryConsentRemote remote = InMemoryConsentRemote();
    await store(remote).accept('u1');
    final Directory other = Directory.systemTemp.createTempSync('adapt-consent-2');
    addTearDown(() => other.deleteSync(recursive: true));
    final AdaptConsentStore phone2 = AdaptConsentStore(file: AdaptConsentStore.fileIn(other), remote: remote);
    expect(await phone2.acceptedHere('u1'), isFalse, reason: 'remembered per phone');
    await phone2.accept('u1');
    expect(remote.creates, 1);
    expect(await phone2.acceptedHere('u1'), isTrue);
  });

  test('forget and clear ask again', () async {
    final AdaptConsentStore s = store(InMemoryConsentRemote());
    await s.accept('u1');
    await s.accept('u2');
    await s.forget('u1');
    expect((await s.acceptedHere('u1'), await s.acceptedHere('u2')), (false, true));
    await s.clear();
    expect(await s.acceptedHere('u2'), isFalse);
    expect(AdaptConsentStore.fileIn(dir).existsSync(), isFalse);
  });

  test('an older version on the phone asks again', () async {
    AdaptConsentStore.fileIn(dir).writeAsStringSync('{"u1":0}');
    expect(await store(InMemoryConsentRemote()).acceptedHere('u1'), isFalse);
    AdaptConsentStore.fileIn(dir).writeAsStringSync('not json');
    expect(await store(InMemoryConsentRemote()).acceptedHere('u1'), isFalse);
  });
}
