// KotlinTakeover beyond the database itself (kotlin_databases_test.dart covers every schema version): the crash
// leftovers, repeat runs, an interrupted backup, the files it must leave alone, Auto Backup restores, and the wipe.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/kotlin_takeover.dart';
import 'package:coquina/data/legacy_auth_prefs.dart';
import 'package:coquina/data/local_data_wipe.dart';
import 'package:coquina/data/tidy_store.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:drift/drift.dart' show QueryRow;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/kotlin_db.dart';
import 'support/kotlin_phone.dart';

const String datastore = 'test/data/fixtures/datastore';

void main() {
  late Directory root;
  setUp(() => root = newTemp('takeover'));
  tearDown(() => deleteTemp(root));

  /// A phone with everything a 0.2.13 install can have.
  AppPaths fullPhone() {
    final AppPaths paths = kotlinPhone(root, 6);
    paths.datastoreDir.createSync(recursive: true);
    File('$datastore/settings.preferences_pb').copySync(paths.settingsFile.path);
    File('$datastore/entitlement.preferences_pb').copySync(paths.entitlementFile.path);
    paths.sharedPrefsDir.createSync(recursive: true);
    paths.authPrefsFile.writeAsStringSync("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n"
        '    <string name="last_sign_in_problem">Couldn&apos;t reach Google (7) &amp; retry</string>\n'
        '    <boolean name="signed_in_before" value="true" />\n</map>\n');
    paths.recipePhotosDir.createSync(recursive: true);
    File(p.join(paths.recipePhotosDir.path, '0b8f6a52-1c1e-4f43-9a37-1f0e4c7d2b11.jpg')).writeAsBytesSync(<int>[1, 2, 3]);
    paths.photoMemoryFile.writeAsStringSync('{"uid-Abc_123/r2":"/data/user/0/x.jpg"}');
    paths.cookPhotosDir.createSync(recursive: true);
    File(p.join(paths.cookPhotosDir.path, 'c1-1700000000500.jpg')).writeAsBytesSync(<int>[4, 5]);
    paths.groupsCacheDir.createSync(recursive: true);
    File(p.join(paths.groupsCacheDir.path, 'uid-Abc_123.json')).writeAsStringSync('{"groups":[]}');
    paths.noBackupDir.createSync(recursive: true);
    paths.crashLogFile.writeAsStringSync('{"at":1,"version":"0.2.13","error":"x","causes":[]}');
    paths.cloudPhotosCache.createSync(recursive: true);
    File(p.join(paths.cloudPhotosCache.path, 'ab-01.jpg')).writeAsBytesSync(<int>[9]);
    return paths;
  }

  test('a full 0.2.13 phone: everything is found, read in place and left where it was', () async {
    final AppPaths paths = fullPhone();
    final TakeoverReport report = await KotlinTakeover(paths, clock: () => 42).run();
    expect(report.found, containsAll(<String>[
      'databases/recipe.db',
      'files/datastore/settings.preferences_pb',
      'files/datastore/entitlement.preferences_pb',
      'shared_prefs/coquina_auth.xml',
      'files/recipe-photos',
      'files/cook-photos',
      'files/groups',
      'no_backup/last_crash.json',
    ]));
    expect(report.settingsKeys, 9);
    expect(report.settingsWereCorrupt, isFalse);
    expect(report.entitlementCached, isTrue);
    expect(report.legacyWorkCancelled, isFalse);
    expect(LegacyAuthPrefs.read(paths.authPrefsFile),
        const LegacyAuthPrefs(signedInBefore: true, lastSignInProblem: "Couldn't reach Google (7) & retry"));
    // Nothing Kotlin wrote outside recipe.db was changed.
    expect(File('$datastore/settings.preferences_pb').readAsBytesSync(), paths.settingsFile.readAsBytesSync());
    expect(paths.photoMemoryFile.readAsStringSync(), '{"uid-Abc_123/r2":"/data/user/0/x.jpg"}');
    expect(File(p.join(paths.cookPhotosDir.path, 'c1-1700000000500.jpg')).readAsBytesSync(), <int>[4, 5]);
    expect(File(p.join(paths.cloudPhotosCache.path, 'ab-01.jpg')).existsSync(), isTrue);
    expect(paths.crashLogFile.existsSync(), isTrue);
    final Map<String, Object?> marker = jsonDecode(paths.takeoverMarker.readAsStringSync()) as Map<String, Object?>;
    expect(marker['version'], 1);
    expect(marker['at'], 42);
    expect(marker['dbVersionBefore'], 6);
  });

  test('a second run does nothing, and the data opens the same', () async {
    final AppPaths paths = fullPhone();
    await KotlinTakeover(paths).run();
    final String marker = paths.takeoverMarker.readAsStringSync();
    final TakeoverReport again = await KotlinTakeover(paths).run();
    expect(again.alreadyDone, isTrue);
    expect(paths.takeoverMarker.readAsStringSync(), marker);
    final (DataContainer c, TakeoverReport r) = await DataContainer.open(paths);
    try {
      expect(r.alreadyDone, isTrue);
      expect((await c.recipes.all()).map((Recipe x) => x.id).toList(), <String>['r2', 'r1']);
      expect(await c.settings.unitSystem.first, UnitSystem.metric);
    } finally {
      await c.close();
    }
  });

  test('legacy WorkManager jobs are cancelled when a canceller is given', () async {
    final AppPaths paths = fullPhone();
    int calls = 0;
    final TakeoverReport r = await KotlinTakeover(paths, cancelLegacyWork: () async => calls++).run();
    expect(calls, 1);
    expect(r.legacyWorkCancelled, isTrue);
    expect(KotlinTakeover.legacyWorkNames, <String>['coquina-sync-outbox', 'coquina-photo-backup']);
  });

  test('a crash between delete and rename: the complete .tmp is put back; a half-written one is ignored', () async {
    final AppPaths paths = fullPhone();
    // tidy-up.json gone, its .tmp complete (TidyStore.update crashed after deleting the target).
    const TidyData tidy = TidyData(notDuplicates: <String>{'r1|r2'});
    File('${paths.tidyFile.path}.tmp').writeAsStringSync(jsonEncode(tidy.toJson()));
    // file-imports.json still there: its .tmp is newer but may be partial, so the target stays.
    paths.fileImportsJournal.writeAsStringSync('{"batches":[]}');
    File('${paths.fileImportsJournal.path}.tmp').writeAsStringSync('{"batches":[{"id":');
    // by-account.json gone, its .tmp cut short: nothing can be recovered, nothing is invented.
    paths.photoMemoryFile.deleteSync();
    File('${paths.photoMemoryFile.path}.tmp').writeAsStringSync('{"uid/r":');

    final TakeoverReport r = await KotlinTakeover(paths).run();
    expect(r.recovered, <String>['files/tidy-up.json']);
    expect(await TidyStore(paths.tidyFile).load(), tidy);
    expect(paths.fileImportsJournal.readAsStringSync(), '{"batches":[]}');
    expect(paths.photoMemoryFile.existsSync(), isFalse);
    expect(File('${paths.photoMemoryFile.path}.tmp').existsSync(), isTrue);
  });

  test('an interrupted backup copy is redone from the untouched originals', () async {
    final AppPaths paths = fullPhone();
    final Directory staging = Directory('${paths.kotlinBackupDir.path}.tmp')..createSync(recursive: true);
    File(p.join(staging.path, 'recipe.db')).writeAsBytesSync(<int>[0, 0]); // half a copy
    final List<int> original = paths.recipeDb.readAsBytesSync();
    final TakeoverReport r = await KotlinTakeover(paths).run();
    expect(r.backedUp, isTrue);
    expect(staging.existsSync(), isFalse);
    expect(File(p.join(paths.kotlinBackupDir.path, 'recipe.db')).readAsBytesSync(), original);
  });

  test('an existing backup is never overwritten', () async {
    final AppPaths paths = fullPhone();
    paths.kotlinBackupDir.createSync(recursive: true);
    File(p.join(paths.kotlinBackupDir.path, 'recipe.db')).writeAsBytesSync(<int>[7, 7, 7]);
    final TakeoverReport r = await KotlinTakeover(paths).run();
    expect(r.backedUp, isFalse);
    expect(File(p.join(paths.kotlinBackupDir.path, 'recipe.db')).readAsBytesSync(), <int>[7, 7, 7]);
  });

  test('an Auto Backup restore (files but no -wal, no marker) is taken over the same way', () async {
    // Auto Backup restores files before the first launch of a fresh install: a database without its WAL (the backup
    // agent copies a checkpointed file), the DataStore files, and no marker.
    final AppPaths restored =
        AppPaths(filesDir: Directory(p.join(root.path, 'files')), cacheDir: Directory(p.join(root.path, 'cache')));
    restored.databasesDir.createSync(recursive: true);
    restored.datastoreDir.createSync(recursive: true);
    final Database db = createKotlinDatabase(restored.recipeDb.path, 3, wal: false);
    seedKotlinRows(db, 3);
    db.close();
    File('$datastore/settings.preferences_pb').copySync(restored.settingsFile.path);

    final (DataContainer c, TakeoverReport r) = await DataContainer.open(restored);
    try {
      expect(r.dbVersionBefore, 3);
      expect(r.dbMigrated, isTrue);
      expect(r.backedUp, isTrue);
      expect((await c.pantry.all()).length, 4);
      expect(await c.settings.storePreference.first, GroceryStorePreference.meijer);
    } finally {
      await c.close();
    }
  });

  test('LocalDataWipe leaves a fresh install: tables, photos, caches, the Kotlin backup and settings all go', () async {
    final AppPaths paths = fullPhone();
    final FakeAuthService auth = FakeAuthService(initialUser: const AuthUser('uid-Abc_123', null, null, null));
    final (DataContainer c, TakeoverReport _) = await DataContainer.open(paths, auth: auth);
    try {
      await c.tidyStore.update((TidyData d) => d.copyWith(notDuplicates: <String>{'a|b'}));
      expect(paths.tidyFile.existsSync(), isTrue);
      await LocalDataWipe.wipe(
        db: c.db,
        settings: c.settings,
        tidyStore: c.tidyStore,
        auth: c.auth,
        entitlementCache: c.entitlementCache,
        paths: paths,
      );
      for (final String t in <String>['recipes', 'pantry', 'plan', 'grocery', 'cook_log', 'sync_outbox']) {
        expect(await c.db.customSelect('SELECT COUNT(*) AS n FROM `$t`').map((QueryRow r) => r.read<int>('n')).getSingle(),
            0, reason: t);
      }
      expect(auth.signedInUser.value, isNull);
      expect(paths.recipePhotosDir.existsSync(), isFalse);
      expect(paths.cookPhotosDir.existsSync(), isFalse);
      expect(paths.groupsCacheDir.existsSync(), isFalse);
      expect(paths.kotlinBackupDir.existsSync(), isFalse);
      expect(paths.cloudPhotosCache.existsSync(), isFalse);
      expect(paths.crashLogFile.existsSync(), isFalse);
      expect(paths.tidyFile.existsSync(), isFalse);
      expect(await c.entitlementCache.read(), isNull);
      expect(paths.authPrefsFile.readAsStringSync(), LegacyAuthPrefs.emptyXml);
      expect(await c.settings.firstRunDone.first, isFalse);
      expect(await c.settings.isSeeded(), isFalse);
      expect(await c.settings.syncOwnerUid(), isNull);
    } finally {
      await c.close();
    }
  });
}
