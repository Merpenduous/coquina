// Port of core/src/test/.../photos/PhotoBackupTest.kt: photo backup against an in-memory Storage (FakePhotoStore) and
// an in-memory Firestore (FakeSyncRemote); the encoder is a stub (jpeg_photo_encoder_test.dart has the real one).
// Kotlin's File(path).toURI() ("file:/D:/x" on Windows) is spelled out by [fileUri].
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/database/recipe_database.dart' show RecipeDatabase;
import 'package:coquina/data/local_data_wipe.dart';
import 'package:coquina/data/repositories.dart';
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_photo_store.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/domain/tidy/duplicates.dart';
import 'package:coquina/services/groups/group_docs.dart';
import 'package:coquina/services/photos/photo_backup.dart';
import 'package:coquina/services/photos/photo_backup_scheduler.dart';
import 'package:coquina/services/photos/photo_encoder.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_remote.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/part2.dart';
import '../sync/fake_sync_remote.dart';

class _Jobs implements PhotoBackupScheduler {
  final List<(bool, bool)> asked = <(bool, bool)>[];
  int cancels = 0;

  @override
  void schedule(bool anyNetwork, {required bool replace}) => asked.add((anyNetwork, replace));

  @override
  void cancel() => cancels++;
}

class _Killed implements Exception {}

/// Kotlin `File(path).toURI().toString()`.
String fileUri(String path) {
  final String slashed = path.replaceAll(r'\', '/');
  return slashed.startsWith('/') ? 'file:$slashed' : 'file:/$slashed';
}

void main() {
  late Directory root;
  late Directory files;
  const AuthUser ann = AuthUser('ann', null, 'Ann', null);
  const AuthUser bob = AuthUser('bob', null, 'Bob', null);
  int now = 1000000;
  late RecipeDatabase db;
  late InMemorySettings settings;
  late FakeAuthService auth;
  late RecipeRepository recipes;
  late SyncOutboxWriter outbox;
  late FakeSyncRemote remote;
  late FirestoreSyncService sync;
  late FakePhotoStore store;
  late _Jobs jobs;
  List<RemoteDoc>? cookDocs;
  int encodes = 0;
  int pulls = 0;
  const String path = 'users/ann/recipes';
  final List<PhotoBackup> started = <PhotoBackup>[];

  setUp(() async {
    root = tempDir('backup');
    files = Directory(p.join(root.path, 'backup-test'))..createSync();
    now = 1000000;
    cookDocs = null;
    encodes = 0;
    pulls = 0;
    db = RecipeDatabase.inMemory();
    settings = InMemorySettings();
    await settings.setPhotoBackupTold(true);
    auth = FakeAuthService();
    outbox = SyncOutboxWriter(db, () => auth.signedInUser.value?.uid, () => now);
    recipes = RecipeRepository(db, () => now, outbox);
    remote = FakeSyncRemote();
    store = FakePhotoStore();
    jobs = _Jobs();
    sync = FirestoreSyncService(
      db: db,
      settings: settings,
      auth: auth,
      clock: () => now,
      remote: () => remote,
      scheduler: SyncScheduler.of(() {}),
      observeAuth: false,
    );
  });

  tearDown(() async {
    for (final PhotoBackup b in started) {
      await b.stop();
    }
    started.clear();
    await sync.dispose();
    await db.close();
    deleteQuietly(root);
  });

  PhotoBackup backup({PhotoStore? s, bool noStore = false}) => PhotoBackup(
        db: db,
        recipes: recipes,
        settings: settings,
        auth: auth,
        outbox: outbox,
        filesDir: files,
        store: () => noStore ? null : (s ?? store),
        clock: () => now,
        scheduler: jobs,
        encoder: PhotoEncoder.of((File f) {
          encodes++;
          final Uint8List b = f.readAsBytesSync();
          return utf8.decode(b, allowMalformed: true) == 'bad' ? null : b;
        }),
        cookDocs: (String _) async => cookDocs,
        pulled: (String uid) async {
          pulls++;
          return sync.pullFresh(uid);
        },
      );

  Future<void> signIn([AuthUser u = ann]) async {
    auth.setUser(u);
    await sync.onUserChanged(u.uid);
  }

  String file(String name, {String? content, String dir = 'recipe-photos'}) {
    final Directory d = Directory(p.join(files.path, dir))..createSync(recursive: true);
    final File f = File(p.join(d.path, '$name.jpg'))..writeAsStringSync(content ?? name);
    return f.absolute.path;
  }

  const Object own = Object();
  Future<Recipe> add(String id, [Object? photo = own]) =>
      recipes.save(Recipe(id, 'Recipe $id', photo: identical(photo, own) ? file(id) : photo as String?));

  String refOf(String id, {String? content, PhotoRefsKind kind = PhotoRefsKind.recipe, String uid = 'ann'}) =>
      PhotoRefs.of(uid, kind, id, PhotoBackup.hashOf(Uint8List.fromList(utf8.encode(content ?? id))))!;

  String cookPhoto(String name) => file(name, dir: LocalDataWipe.cookPhotosDir);
  Future<void> cook(String id, String recipe) =>
      recipes.logCook(CookLog(id, recipe, 77, rating: 4, note: 'for Mum', photo: cookPhoto(id)));

  test('uploadsOwnPhotos_writesTheReference_andSyncsIt', () async {
    await signIn();
    await add('a');
    final Recipe before = (await recipes.get('a'))!;
    expect(await backup().runOnce(), PhotoBackupOutcome.done);
    expect(store.objects.keys.toSet(), <String>{refOf('a')});
    final Recipe after = (await recipes.get('a'))!;
    expect(after, before.copyWith(photoRef: refOf('a'))); // updatedAt too: backing up is not an edit
    expect(await sync.drainOnce(), isTrue);
    final StampedDoc doc = remote.doc(path, 'a')!;
    expect(doc.fields['photoRef'], JsonPrimitive(refOf('a')));
    expect(doc.fields.containsKey('photo'), isFalse); // never a path of this phone
  });

  test('neverUploadsSamplesLinksOtherFilesOrNothing', () async {
    await signIn();
    await add('sample', SamplePhotos.uri('sample_tomato_soup'));
    await add('link', 'https://example.com/p.jpg');
    await add('none', null);
    await add('dead', File(p.join(files.path, 'recipe-photos', 'gone.jpg')).absolute.path);
    await add('content', 'content://media/1');
    final File outside = File(p.join(files.path, 'secret.jpg'))..writeAsStringSync('x');
    await add('outside', outside.absolute.path);
    await add('dots', p.join(files.path, 'recipe-photos', '..', 'secret.jpg'));
    final PhotoBackup b = backup();
    await b.runOnce();
    expect(store.puts, <String>[]);
    expect(b.status.value.total, 0);
  });

  test('signedOutOffOrNotSetUp_touchesNothing', () async {
    await add('a');
    await backup().runOnce();
    await signIn();
    await settings.setPhotoBackupOn(false);
    final PhotoBackup off = backup();
    await off.runOnce();
    expect(off.status.value.state, PhotoBackupState.off);
    await settings.setPhotoBackupOn(true);
    final PhotoBackup none = backup(noStore: true);
    expect(await none.refresh(), isFalse);
    await none.runOnce();
    expect(none.status.value.state, PhotoBackupState.notAvailable);
    expect(store.puts, <String>[]);
    expect((await recipes.get('a'))!.photoRef, isNull);
  });

  test('noBucketOrRulesYet_asksOnceThenWaitsHours_andTheSwitchAsksAgain', () async {
    await signIn();
    for (int i = 0; i < 30; i++) {
      await add('r$i');
    }
    store.failWith = const PhotoStoreResultNotAvailable();
    final PhotoBackup b = backup();
    for (int i = 0; i < 5; i++) {
      expect(await b.runOnce(), PhotoBackupOutcome.done);
    }
    expect(store.puts.length, 1);
    expect(b.status.value.state, PhotoBackupState.notAvailable);
    expect(await b.refresh(), isFalse); // nothing is scheduled while waiting
    expect((await recipes.all()).every((Recipe it) => it.photoRef == null), isTrue);
    store.failWith = null;
    await b.setOn(false);
    await b.setOn(true);
    expect(jobs.asked.last, (false, true));
    await b.runOnce();
    expect(store.objects.length, 30);
  });

  test('theHoldEndsByItself', () async {
    await signIn();
    await add('a');
    store.failWith = const PhotoStoreResultNotAvailable();
    final PhotoBackup b = backup();
    await b.runOnce();
    store.failWith = null;
    now += PhotoBackup.holdMs + 1;
    expect(await b.refresh(), isTrue);
    await b.runOnce();
    expect((await recipes.get('a'))!.photoRef, isNotNull);
  });

  test('offline_givesUpAfterThreeInARow_andKeepsWhatIsDone', () async {
    await signIn();
    for (int i = 0; i < 10; i++) {
      await add('r$i');
    }
    store.beforePut = (int n) {
      if (n == 4) store.failWith = const PhotoStoreResultTryLater();
    };
    final PhotoBackup b = backup();
    expect(await b.runOnce(), PhotoBackupOutcome.retry);
    expect(store.puts.length, 7); // 4 done, 3 tries
    expect((await recipes.all()).where((Recipe it) => it.photoRef != null).length, 4);
    expect((b.status.value.done, b.status.value.total), (4, 10));
    store.failWith = null;
    store.beforePut = null;
    expect(await b.runOnce(), PhotoBackupOutcome.done);
    expect(store.objects.length, 10);
    expect(store.puts.length, 13); // the four were not sent again
    expect(b.status.value.state, PhotoBackupState.done);
  });

  test('aThousandPhotos_killedHalfway_resumes_eachOnce_inFewDatabaseWrites', () async {
    await signIn();
    await recipes.saveAll(<Recipe>[for (int i = 0; i < 1000; i++) Recipe('r$i', 'Recipe $i', photo: file('r$i'), updatedAt: 5)]);
    await db.syncOutboxDao().clear();
    store.beforePut = (int n) {
      if (n == 412) throw _Killed();
    };
    final PhotoBackup first = backup();
    Object? killed;
    try {
      await first.runOnce();
    } on Object catch (e) {
      killed = e;
    }
    expect(killed, isA<_Killed>());
    store.beforePut = null;
    final PhotoBackup b = backup(); // a new process
    await b.refresh();
    expect((b.status.value.done, b.status.value.total), (412, 1000));
    final Stopwatch started = Stopwatch()..start();
    expect(await b.runOnce(), PhotoBackupOutcome.done);
    // ignore: avoid_print
    print('588 photos in ${started.elapsedMilliseconds} ms');
    expect(store.objects.length, 1000);
    expect(store.puts.length, 1000);
    expect(store.puts.toSet().length, 1000);
    expect((await recipes.all()).every((Recipe it) => it.photoRef == refOf(it.id)), isTrue);
    expect((await db.syncOutboxDao().docIds(path)).length, 1000);
    expect(await sync.drainOnce(), isTrue);
    expect(remote.docs[path]!.length, 1000);
    // A further pass, and the echo of the push, cost nothing.
    final int encoded = encodes;
    expect(await b.runOnce(), PhotoBackupOutcome.done);
    expect(store.puts.length, 1000);
    expect(encodes, encoded);
    expect(await db.syncOutboxDao().count(), 0);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('killedBetweenUploadAndRecord_isRecognisedByItsHash', () async {
    await signIn();
    await add('a');
    store.objects[refOf('a')] = Uint8List.fromList(utf8.encode('a'));
    await backup().runOnce();
    expect(store.objects.length, 1);
    expect((await recipes.get('a'))!.photoRef, refOf('a'));
  });

  test('longBackupsRunInStretches', () async {
    await signIn();
    for (int i = 0; i < 5; i++) {
      await add('r$i');
    }
    store.beforePut = (int _) => now += 10;
    final int until = now + 25;
    final PhotoBackup b = backup();
    expect(await b.runOnce(until: until), PhotoBackupOutcome.more);
    expect((await recipes.all()).where((Recipe it) => it.photoRef != null).length, 3);
    expect(b.status.value.state, PhotoBackupState.waiting);
    expect(await b.runOnce(), PhotoBackupOutcome.done);
    expect(store.puts.length, 5);
  });

  test('anUnreadableFileIsCountedOnce_andNeverTriedAgain', () async {
    await signIn();
    await add('a', file('a', content: 'bad'));
    await add('b');
    final PhotoBackup b = backup();
    await b.runOnce();
    await b.runOnce();
    expect(encodes, 2);
    expect(<int>[b.status.value.done, b.status.value.total, b.status.value.unreadable], <int>[1, 2, 1]);
    expect(b.status.value.state, PhotoBackupState.done);
  });

  test('switchingOffMidway_stops', () async {
    await signIn();
    for (int i = 0; i < 10; i++) {
      await add('r$i');
    }
    store.beforePut = (int n) async {
      if (n == 3) await settings.setPhotoBackupOn(false);
    };
    final PhotoBackup b = backup();
    await b.runOnce();
    expect(store.puts.length, 4);
    expect(b.status.value.state, PhotoBackupState.off);
    expect(b.status.value.done, 4);
  });

  test('accountSwitch_neverUploadsTheOthersPhotos', () async {
    await signIn();
    await add('a');
    await sync.drainOnce();
    // Bob is signed in, but sync has not cleared Ann's rows yet.
    auth.setUser(bob);
    expect(await backup().runOnce(), PhotoBackupOutcome.retry);
    expect(store.puts, <String>[]);
    await sync.onUserChanged('bob');
    await backup().runOnce();
    expect(store.puts, <String>[]);
    // Midway: what Ann uploaded is not filed under Bob, and nothing more goes.
    auth.setUser(ann);
    await sync.onUserChanged('ann');
    await sync.pullAll();
    final String again = file('again');
    await add('again', again);
    await add('again2', file('again2'));
    await db.syncOutboxDao().clear();
    store.beforePut = (int _) => auth.setUser(bob);
    await backup().runOnce();
    expect(store.puts.length, 1);
    expect(await db.syncOutboxDao().docIds('users/bob/recipes'), isEmpty);
  });

  test('signingBackIn_bringsTheLocalPhotoAndTheReferenceBack', () async {
    await signIn();
    final String photo = file('a');
    await add('a', photo);
    await backup().runOnce();
    await sync.drainOnce();
    await signIn(bob);
    expect(await recipes.get('a'), isNull);
    await signIn();
    await sync.pullAll();
    final Recipe back = (await recipes.get('a'))!;
    expect((back.photo, back.photoRef), (photo, refOf('a')));
    expect(store.puts.length, 1);
  });

  test('newPhone_getsTheReferenceOnly_andTheOldVersionCannotWipeIt', () async {
    await signIn();
    remote.remoteWrite(path, 'a',
        StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Soup'), 'updatedAt': JsonPrimitive(50)}, 50));
    remote.remoteWrite(path, 'a', StampedDoc.stamped(<String, JsonElement>{'photoRef': JsonPrimitive(refOf('a'))}, 51));
    // 0.2.11 wrote the whole recipe later: it knows no photoRef, so the field is simply not in what it sends.
    remote.remoteWrite(
        path, 'a', StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Better soup'), 'photo': JsonNull.instance}, 90));
    await sync.pullAll();
    final Recipe r = (await recipes.get('a'))!;
    expect(<String?>[r.title, r.photo, r.photoRef], <String?>['Better soup', null, refOf('a')]);
    final PhotoBackup b = backup();
    await b.refresh();
    expect((b.status.value.done, b.status.value.total), (1, 1));
  });

  test('wholeRowUploads_neverClearAReferenceAnotherPhoneWrote', () async {
    await add('a', null); // signed out: uploaded whole, defaults included, at the next sign-in
    remote.remoteWrite(path, 'a', StampedDoc.stamped(<String, JsonElement>{'photoRef': JsonPrimitive(refOf('a'))}, 10));
    await signIn();
    await sync.drainOnce();
    expect(remote.doc(path, 'a')!.fields['photoRef'], JsonPrimitive(refOf('a')));
    expect((await recipes.get('a'))!.photoRef, refOf('a'));
  });

  test('aLateBackup_neverBringsBackARecipeDeletedElsewhere', () async {
    await signIn();
    await add('a');
    await sync.drainOnce();
    now += 10;
    remote.remoteWrite(path, 'a', StampedDoc.deleted(now)); // another phone; this one hasn't heard
    now += 1000;
    await backup().runOnce();
    await sync.drainOnce();
    expect(remote.doc(path, 'a')!.isDeleted, isTrue);
    expect(await recipes.get('a'), isNull);
  });

  test('aStaleCopySavedByAScreen_keepsTheReference_aNewPhotoDropsIt', () async {
    await signIn();
    final Recipe stale = await add('a');
    await backup().runOnce();
    now++;
    await recipes.save(stale.copyWith(title: 'Edited'));
    expect((await recipes.get('a'))!.photoRef, refOf('a'));
    await recipes.saveAll(<Recipe>[stale.copyWith(title: 'Again', updatedAt: now)]);
    expect((await recipes.get('a'))!.photoRef, refOf('a'));
    now++;
    await recipes.update('a', (Recipe it) => it.copyWith(photo: file('a2')));
    expect((await recipes.get('a'))!.photoRef, isNull);
    await backup().runOnce();
    expect((await recipes.get('a'))!.photoRef, refOf('a', content: 'a2'));
    await sync.drainOnce();
    expect(remote.doc(path, 'a')!.fields['photoRef'], JsonPrimitive(refOf('a', content: 'a2')));
  });

  test('replacedPhoto_isDeletedAfterTheGraceTime_onlyWhenNothingUsesIt_andOfflineJustWaits', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    await b.runOnce();
    final String old = refOf('a');
    now++;
    await recipes.update('a', (Recipe it) => it.copyWith(photo: file('a2')));
    await b.runOnce();
    expect(store.objects.keys.toSet(), <String>{old, refOf('a', content: 'a2')});
    // A merged copy still shows it: kept, however old.
    await recipes.save(Recipe('b', 'Merged', photoRef: old));
    now += PhotoBackup.graceMs + 1;
    await b.runOnce();
    expect(store.objects.containsKey(old), isTrue);
    expect(store.deletes, <String>[]);
    now++;
    await recipes.update('b', (Recipe it) => it.copyWith(photoRef: null, photo: 'https://example.com/x.jpg'));
    now += PhotoBackup.graceMs + 1;
    store.failWith = const PhotoStoreResultTryLater(); // offline
    await b.runOnce();
    expect(store.objects.containsKey(old), isTrue);
    store.failWith = null;
    await b.runOnce();
    expect(store.objects.keys.toSet(), <String>{refOf('a', content: 'a2')});
    final int asked = store.deletes.length;
    await b.runOnce();
    expect(store.deletes.length, asked);
  });

  test('deletedRecipe_losesItsPhotoAfterTheGraceTime_andUndoUploadsAgain', () async {
    await signIn();
    final String photo = file('a');
    await add('a', photo);
    final PhotoBackup b = backup();
    await b.runOnce();
    final Recipe kept = (await recipes.get('a'))!;
    await recipes.delete('a');
    await b.runOnce();
    now += PhotoBackup.graceMs - 1;
    await b.runOnce();
    expect(store.objects.length, 1);
    now += 2;
    await b.runOnce();
    expect(store.objects.length, 0);
    await recipes.save(kept); // undone much later: the file is still on this phone
    await b.runOnce();
    expect(store.objects.keys.toSet(), <String>{refOf('a')});
    expect((b.status.value.done, b.status.value.total), (1, 1));
  });

  test('mergingDuplicates_keepsABackedUpPhotoThatIsNotOnThisPhone', () {
    const Recipe keep = Recipe('k', 'Soup');
    final Recipe other = Recipe('o', 'Soup', photoRef: refOf('o'));
    expect(DuplicateFinder.merge(keep, <Recipe>[other]).photoRef, refOf('o'));
    final Recipe backed = keep.copyWith(photoRef: refOf('k'));
    final Recipe local = other.copyWith(photo: file('o'), photoRef: null);
    final Recipe merged = DuplicateFinder.merge(backed, <Recipe>[local]);
    expect((merged.photoRef, merged.photo), (refOf('k'), null));
    expect(DuplicateFinder.sameContent(keep, backed), isTrue); // backed up during a review is not a change
  });

  test('cookPhotos_areBackedUpWithTheirCook_andComeBackAfterAReinstall', () async {
    await signIn();
    await add('a', null);
    final String photo = fileUri(file('c1', dir: LocalDataWipe.cookPhotosDir));
    await db.cookLogDao().upsert(CookLogEntity('c1', 'a', 77, 4, 'good', photo, ownerUid: 'ann'));
    await db.cookLogDao().upsert(CookLogEntity('c2', 'someone-elses-recipe', 78, null, null,
        file('c2', dir: LocalDataWipe.cookPhotosDir), ownerUid: 'ann'));
    await backup().runOnce();
    final String ref = refOf('c1', kind: PhotoRefsKind.cook);
    expect(store.objects.keys.toSet(), <String>{ref});
    await sync.drainOnce();
    final StampedDoc doc = remote.doc('users/ann/cooks', 'c1')!;
    expect(doc.fields['photoRef'], JsonPrimitive(ref));
    expect(doc.fields.containsKey('photo'), isFalse);

    await db.clearAllTables();
    cookDocs = <RemoteDoc>[
      RemoteDoc('c1', doc),
      RemoteDoc('evil', StampedDoc.stamped(<String, JsonElement>{
        ...doc.fields,
        'photoRef': JsonPrimitive('users/bob/cooks/c9/${'0' * 32}.jpg'),
      }, 1)),
      RemoteDoc('gone', StampedDoc.deleted(5)),
    ];
    await add('a', null);
    await backup().runOnce();
    final CookLogEntity back = (await db.cookLogDao().withPhotos()).single;
    expect(back, CookLogEntity('c1', 'a', 77, 4, 'good', null, photoRef: ref, ownerUid: 'ann'));
    expect(store.puts.length, 1);
  });

  test('cooksOfADeletedRecipeGoWithIt', () async {
    await signIn();
    await add('a');
    await db.cookLogDao().upsert(
        CookLogEntity('c1', 'a', 77, 4, null, file('c1', dir: LocalDataWipe.cookPhotosDir), ownerUid: 'ann'));
    final PhotoBackup b = backup();
    await b.runOnce();
    expect(store.objects.length, 2);
    await sync.drainOnce();
    cookDocs = <RemoteDoc>[RemoteDoc('c1', remote.doc('users/ann/cooks', 'c1')!)];
    now += 10;
    await recipes.delete('a');
    await b.runOnce();
    now += PhotoBackup.graceMs + 1;
    await b.runOnce();
    expect(store.objects.length, 0);
    expect((await db.cookLogDao().withPhotos()).single.photoRef, isNull);
    await sync.drainOnce();
    expect(remote.doc('users/ann/cooks', 'c1')!.isDeleted, isTrue);
  });

  test('pausedForAccountDeletion_waitsForTheRunToStop_andNothingUploadsMeanwhile', () async {
    await signIn();
    for (int i = 0; i < 10; i++) {
      await add('r$i');
    }
    store.beforePut = (int _) => Future<void>.delayed(const Duration(milliseconds: 30));
    final PhotoBackup b = backup();
    final Future<PhotoBackupOutcome> run = b.runOnce();
    while (store.puts.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await b.whilePaused(() async {
      final int n = store.puts.length;
      await b.whilePaused(() => b.runOnce());
      await b.runOnce();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(store.puts.length, n);
    });
    await run;
    expect(store.puts.length < 10, isTrue);
    expect((await recipes.all()).where((Recipe it) => it.photoRef != null).length, store.puts.length);
    await b.runOnce();
    expect(store.objects.length, 10);
    expect(store.puts.length, 10);
  });

  test('groupCopies_carryNoReference', () {
    final Recipe r = Recipe('a', 'Soup', photo: 'https://example.com/a.jpg', photoRef: refOf('a'));
    expect(GroupDocs.forGroup(r).photoRef, isNull);
  });

  test('notesOfAnotherAccountDontCount', () async {
    await signIn();
    await add('a');
    await db.photoNotesDao().put(const PhotoNoteEntity('hold:bob', 'bob', PhotoNoteEntity.hold, longMaxValue));
    await backup().runOnce();
    expect(store.puts.length, 1);
  });

  // ---------------------------------------------------------------- review fixes

  test('anothersCookOfARecipeBothHave_isNeverUploaded', () async {
    final StampedDoc sample = StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Shakshuka')}, 1);
    remote.remoteWrite(path, 'sample-shakshuka', sample);
    remote.remoteWrite('users/bob/recipes', 'sample-shakshuka', sample);
    await signIn();
    await sync.pullAll();
    await cook('signedIn', 'sample-shakshuka');
    auth.setUser(null);
    await sync.onUserChanged(null);
    await cook('signedOut', 'sample-shakshuka'); // of a recipe that is Ann's: hers too
    await signIn(bob);
    await sync.pullAll();
    expect(await recipes.get('sample-shakshuka'), isNotNull);
    await backup().runOnce();
    await sync.drainOnce();
    expect(store.puts, <String>[]);
    expect(remote.docs['users/bob/cooks'] ?? const <String, StampedDoc>{}, isEmpty);
    await cook('bobs', 'sample-shakshuka');
    await backup().runOnce();
    expect(store.objects.keys.toSet(), <String>{refOf('bobs', kind: PhotoRefsKind.cook, uid: 'bob')});
    // Ann is back: hers go to her account, and Bob's stays his.
    await signIn();
    await sync.pullAll();
    await backup().runOnce();
    await sync.drainOnce();
    expect(remote.docs['users/ann/cooks']!.keys.toSet(), <String>{'signedIn', 'signedOut'});
    expect(store.objects.length, 3);
  });

  test('aCookMadeSignedOut_goesToWhoeverSignsInFirst_anOldUnknownOneToNobody', () async {
    await add('a', null);
    await cook('c1', 'a');
    await db.cookLogDao().upsert(CookLogEntity('old', 'a', 5, null, null, cookPhoto('old'), ownerUid: ''));
    await signIn();
    await backup().runOnce();
    expect(store.objects.keys.toSet(), <String>{refOf('c1', kind: PhotoRefsKind.cook)});
  });

  test('deletingARecipe_startsTheClockWithNothingToUpload_andTheJobIsAskedForWhenItIsDue', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    cookDocs = <RemoteDoc>[];
    await b.runOnce();
    expect(await b.refresh(), isFalse);
    await recipes.delete('a');
    expect(await b.refresh(), isFalse); // noted, not due
    now += PhotoBackup.graceMs + 1;
    await settings.setPhotoBackupOn(false); // off changes nothing about this
    await b.setAnyNetwork(false);
    expect(jobs.asked.length, 1); // through the scheduler
    await b.runOnce();
    expect(store.objects.length, 0);
    expect(await b.refresh(), isFalse);
  });

  test('aDeleteFromAnotherPhone_startsTheClockToo', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    await b.runOnce();
    await sync.drainOnce();
    now += 10;
    remote.remoteWrite(path, 'a', StampedDoc.deleted(now));
    await sync.pullAll();
    await b.refresh();
    expect((await db.photoNotesDao().of('ann')).singleWhere((PhotoNoteEntity it) => it.kind == PhotoNoteEntity.delete).at,
        now);
  });

  test('afterAReinstall_theJobIsAskedForJustToBringCooksBack_onceADay', () async {
    await signIn();
    remote.remoteWrite(path, 'a',
        StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Soup'), 'photoRef': JsonPrimitive(refOf('a'))}, 50));
    await sync.pullAll();
    final PhotoBackup b = backup();
    b.start();
    started.add(b);
    while (jobs.asked.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await b.refresh(), isTrue);
    await b.runOnce(); // not readable now
    expect(await b.refresh(), isFalse);
    now += 61 * 60000;
    expect(await b.refresh(), isTrue);
    final String ref = refOf('c1', kind: PhotoRefsKind.cook);
    cookDocs = <RemoteDoc>[
      RemoteDoc('c1', StampedDoc.stamped(<String, JsonElement>{
        'recipeId': JsonPrimitive('a'),
        'cookedAt': JsonPrimitive(7),
        'photoRef': JsonPrimitive(ref),
      }, 8)),
    ];
    await b.runOnce();
    expect((await db.cookLogDao().withPhotos()).single.ownerUid, 'ann');
    expect(await b.refresh(), isFalse);
    now += 25 * 60 * 60000;
    expect(await b.refresh(), isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('undoStopsTheClock_deletingAgainStartsItAnew', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    await b.runOnce();
    final Recipe kept = (await recipes.get('a'))!;
    await recipes.delete('a');
    await b.refresh();
    now += 1000;
    await recipes.save(kept);
    await b.refresh();
    now += PhotoBackup.graceMs - 2000;
    await recipes.delete('a');
    await b.refresh();
    now += 5000;
    await b.runOnce();
    expect(store.objects.length, 1);
  });

  test('nothingIsDeletedBeforeTheServerWasAsked_andWhatItSaysCounts', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    await b.runOnce();
    await sync.drainOnce();
    now += 10;
    await recipes.delete('a');
    await b.refresh();
    await sync.drainOnce();
    now += PhotoBackup.graceMs + 1;
    remote.serverUnreachable = true;
    await b.runOnce();
    expect(store.objects.length, 1);
    // Another phone had brought it back.
    remote.serverUnreachable = false;
    remote.remoteWrite(path, 'a', StampedDoc.stamped(<String, JsonElement>{'isDeleted': JsonPrimitive(false)}, now));
    await b.runOnce();
    expect(store.objects.length, 1);
    expect(store.deletes, <String>[]);
    expect(pulls, 2);
  });

  test('mergingMovesTheCooksDoc_andASecondPhoneNeverDeletesItsPhoto', () async {
    await signIn();
    await add('x', null);
    await add('y', null);
    await cook('c1', 'x');
    await backup().runOnce();
    await sync.drainOnce();
    now += 10;
    await recipes.moveCooks(<String>['c1'], 'x', 'y');
    await recipes.delete('x');
    await sync.drainOnce();
    final StampedDoc doc = remote.doc('users/ann/cooks', 'c1')!;
    expect(doc.fields['recipeId'], JsonPrimitive('y'));
    // The second phone: it still has the cook on x, which is deleted.
    await db.cookLogDao().move(<String>['c1'], 'y', 'x');
    cookDocs = <RemoteDoc>[RemoteDoc('c1', doc)];
    final PhotoBackup b = backup();
    await b.refresh();
    now += PhotoBackup.graceMs + 1;
    await b.runOnce();
    expect(store.objects.length, 1);
    expect((await db.cookLogDao().get('c1'))!.recipeId, 'y');
    // Cook docs not readable: cook photos are left alone.
    await db.cookLogDao().move(<String>['c1'], 'y', 'x');
    cookDocs = null;
    await b.refresh();
    now += PhotoBackup.graceMs + 1;
    await b.runOnce();
    expect(store.objects.length, 1);
  });

  test('aCookMovedWhileItsPhotoGoesUp_isFiledUnderTheRecipeItIsOnNow', () async {
    await signIn();
    await add('x', null);
    await add('y', null);
    await cook('c1', 'x');
    store.beforePut = (int _) => recipes.moveCooks(<String>['c1'], 'x', 'y');
    await backup().runOnce();
    await sync.drainOnce();
    expect(remote.doc('users/ann/cooks', 'c1')!.fields['recipeId'], JsonPrimitive('y'));
  });

  test('aReferenceTheServerKeptRefusing_isSentAgainLater', () async {
    await signIn();
    await add('a');
    await sync.drainOnce();
    await backup().runOnce();
    remote.failDoc['a'] = Denied();
    for (int i = 0; i < FirestoreSyncService.maxAttempts; i++) {
      await sync.drainOnce();
    }
    expect(await db.syncOutboxDao().count(), 0);
    remote.failDoc.clear();
    expect(await backup().refresh(), isTrue);
    await backup().runOnce();
    await sync.drainOnce();
    expect(remote.doc(path, 'a')!.fields['photoRef'], JsonPrimitive(refOf('a')));
    expect(store.objects.length, 1);
  });

  test('undoOfAMerge_takesBackTheOtherRecipesPhoto_withNoPhotoFilesHere', () async {
    await signIn();
    await recipes.save(const Recipe('k', 'Soup'));
    now++;
    await recipes.update('k', (Recipe it) => it.copyWith(photoRef: refOf('l'))); // what the merge wrote
    now++;
    await recipes.updateIf('k', (Recipe it) => it.copyWith(photoRef: null), exactPhotoRef: true);
    expect((await recipes.get('k'))!.photoRef, isNull);
    await sync.drainOnce();
    expect(remote.doc(path, 'k')!.fields['photoRef'], JsonNull.instance);
  });

  test('aRunOnMobileData_isReplacedWhenMobileDataIsTurnedOff', () async {
    await signIn();
    await settings.setPhotoBackupAnyNetwork(true);
    for (int i = 0; i < 3; i++) {
      await add('r$i');
    }
    final PhotoBackup b = backup();
    store.beforePut = (int n) async {
      if (n == 1) await b.setAnyNetwork(false);
    };
    await b.runOnce();
    expect(jobs.asked, <(bool, bool)>[(false, true)]);
  });

  test('anUnreadablePhotoIsTriedAgainAfterAWeek', () async {
    await signIn();
    final String photo = (await add('a', file('a', content: 'bad'))).photo!;
    final PhotoBackup b = backup();
    await b.runOnce();
    File(photo).writeAsStringSync('ok!'); // same length: the read had failed, not the picture
    await b.runOnce();
    expect(encodes, 1);
    now += PhotoBackup.unreadableMs + 1;
    expect(await b.refresh(), isTrue);
    await b.runOnce();
    expect(store.objects.length, 1);
  });

  test('nothingIsUploadedBeforeThePersonWasTold', () async {
    await settings.setPhotoBackupTold(false);
    await signIn();
    await add('a');
    cookDocs = <RemoteDoc>[];
    final PhotoBackup b = backup();
    await b.refresh();
    expect(b.status.value.ask, isTrue);
    await b.runOnce();
    expect(store.puts.length, 0);
    expect(await b.refresh(), isFalse);
    await b.setOn(false);
    expect(b.status.value.ask, isFalse);
    await b.runOnce();
    expect(store.puts.length, 0);
    await b.setOn(true);
    expect(jobs.asked, isNotEmpty);
    await b.runOnce();
    expect(store.puts.length, 1);
    expect(b.status.value.ask, isFalse);
  });

  test('aRowAnnNeverGotToSend_isNotBobs_andComesBackToAnn', () async {
    await signIn();
    await add('a'); // offline: never pushed
    await signIn(bob);
    await backup().runOnce();
    expect(await sync.drainOnce(), isTrue);
    expect(store.puts, <String>[]);
    expect(remote.docs['users/bob/recipes'] ?? const <String, StampedDoc>{}, isEmpty);
    expect(await sync.enqueueUnsynced(), 0);
    expect(await recipes.get('a'), isNotNull); // not lost
    auth.setUser(null);
    await sync.onUserChanged(null);
    await signIn();
    await sync.drainOnce();
    await backup().runOnce();
    expect((remote.doc(path, 'a')!.fields['title']! as JsonPrimitive).content, 'Recipe a');
    expect(store.objects.keys.toSet(), <String>{refOf('a')});
  });

  test('aDeleteAccountThatDidNotAnswer_holdsUploads', () async {
    await signIn();
    await add('a');
    final PhotoBackup b = backup();
    await b.hold();
    expect(await b.refresh(), isFalse);
    await b.runOnce();
    expect(store.puts.length, 0);
  });

  test('aGroupRecipeNeverBringsAReference', () {
    final Map<String, JsonElement> fields = <String, JsonElement>{
      ...SyncMappers.recipeFields(Recipe('g', 'Pie', photoRef: refOf('mine'))),
      GroupDocs.ownerUid: JsonPrimitive('eve'),
    };
    expect(GroupDocs.parseRecipe('g1', 'g', fields, const <String, int>{})!.recipe.photoRef, isNull);
  });
}
