// Phase 6 prep (Todd: delete the one-time databases\kotlin-backup copy after the first successful sync; signed-out
// phones keep it until they sync): KotlinBackupCleanup on a temp data dir, and wired to FirestoreSyncService's
// sync-succeeded hook the way CloudServices.open wires it.
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/data/kotlin_backup_cleanup.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../services/sync/sync_test_support.dart';

void main() {
  late Directory root;
  late AppPaths paths;

  setUp(() {
    root = Directory.systemTemp.createTempSync('coquina_kbackup');
    paths = AppPaths(filesDir: Directory(p.join(root.path, 'files'))..createSync(), cacheDir: Directory(p.join(root.path, 'cache')));
  });
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // left for the OS temp cleanup
    }
  });

  void makeBackup(Directory d) {
    d.createSync(recursive: true);
    File(p.join(d.path, 'recipe.db')).writeAsStringSync('kotlin db');
    File(p.join(d.path, 'recipe.db-wal')).writeAsStringSync('wal');
  }

  test('deletesTheBackup_once_andThenDoesNothing', () async {
    makeBackup(paths.kotlinBackupDir);
    final File db = paths.recipeDb..writeAsStringSync('live db');
    final KotlinBackupCleanup c = KotlinBackupCleanup(paths);
    expect(c.done, isFalse);
    expect(await c.afterSuccessfulSync(), isTrue);
    expect(paths.kotlinBackupDir.existsSync(), isFalse);
    expect(paths.kotlinBackupDeletingDir.existsSync(), isFalse);
    expect(db.readAsStringSync(), 'live db', reason: 'the live recipe.db is never touched');
    expect(c.done, isTrue);
    expect(await c.afterSuccessfulSync(), isFalse);
    // A fresh process (the next launch) finds nothing and does nothing.
    expect(await KotlinBackupCleanup(paths).afterSuccessfulSync(), isFalse);
  });

  test('aCrashAfterTheRename_isFinishedByTheNextCall', () async {
    makeBackup(paths.kotlinBackupDeletingDir); // renamed, then the app died before the delete
    expect(await KotlinBackupCleanup(paths).afterSuccessfulSync(), isTrue);
    expect(paths.kotlinBackupDeletingDir.existsSync(), isFalse);
  });

  test('aLeftoverDeletingFolderAndABackup_bothGo', () async {
    makeBackup(paths.kotlinBackupDeletingDir);
    makeBackup(paths.kotlinBackupDir);
    expect(await KotlinBackupCleanup(paths).afterSuccessfulSync(), isTrue);
    expect(paths.kotlinBackupDir.existsSync(), isFalse);
    expect(paths.kotlinBackupDeletingDir.existsSync(), isFalse);
  });

  test('theTakeoversStagingCopy_goesOnlyOnceTheTakeoverFinished', () async {
    final Directory staging = Directory('${paths.kotlinBackupDir.path}.tmp');
    makeBackup(staging);
    expect(await KotlinBackupCleanup(paths).afterSuccessfulSync(), isFalse);
    expect(staging.existsSync(), isTrue, reason: 'no takeover marker: the takeover itself redoes it');
    paths.takeoverMarker.writeAsStringSync('{}');
    expect(await KotlinBackupCleanup(paths).afterSuccessfulSync(), isTrue);
    expect(staging.existsSync(), isFalse);
  });

  group('wired to sync', () {
    late SyncRig rig;
    late KotlinBackupCleanup cleanup;

    setUp(() {
      rig = SyncRig(containerClock: () => 1000, syncClock: () => 1000, scheduler: SyncScheduler.of(() {}));
      cleanup = KotlinBackupCleanup(paths);
      rig.sync.setSyncSucceededHook((String _) async {
        await cleanup.afterSuccessfulSync();
      });
      makeBackup(paths.kotlinBackupDir);
    });
    tearDown(() => rig.close());

    test('aSignedOutPhoneKeepsTheBackup', () async {
      await rig.c.recipes.save(const Recipe('', 'Soup'));
      expect(await rig.sync.drainOnce(), isTrue);
      expect(await rig.sync.pullAll(serverOnly: true), isTrue);
      expect(await rig.sync.syncNow(), isTrue);
      expect(paths.kotlinBackupDir.existsSync(), isTrue);
    });

    test('neverBeforeASyncSucceeds_thenGoneAfterTheFirstSuccessfulSync', () async {
      await rig.c.recipes.save(const Recipe('', 'Soup')); // made signed out: uploaded at sign-in
      rig.fake.failWith = const SocketException('offline');
      await rig.signIn(const AuthUser('ann', null, 'Ann', null));
      expect(await rig.sync.drainOnce(), isFalse);
      expect(await rig.sync.pullAll(serverOnly: true), isFalse);
      expect(paths.kotlinBackupDir.existsSync(), isTrue, reason: 'offline: nothing reached the cloud yet');
      rig.fake.failWith = null;
      expect(await rig.sync.drainOnce(), isTrue);
      expect(paths.kotlinBackupDir.existsSync(), isFalse);
      expect(paths.kotlinBackupDeletingDir.existsSync(), isFalse);
      expect(cleanup.done, isTrue);
    });
  });
}
