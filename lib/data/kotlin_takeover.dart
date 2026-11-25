// First launch over the Kotlin app's data (an in-place Play update, or Android Auto Backup restoring Kotlin-era files
// onto a fresh install before the first launch). Everything stays where Kotlin left it; nothing Kotlin wrote is deleted
// or rewritten except what Room itself would have done at its next open (upgrading an old-schema recipe.db).
//
// Steps, in order (each is safe to repeat; the marker is written last, so a crash anywhere means the whole thing runs
// again next launch):
//  1. Inventory: which Kotlin-era files exist (for the report; nothing depends on it).
//  2. Crash leftovers: tidy-up.json, file-imports.json and recipe-photos/by-account.json are written as `<name>.tmp`
//     then renamed (Kotlin deletes the target first if the rename fails). A missing file with a complete, readable
//     `.tmp` beside it is a crash between those two steps, so the `.tmp` is renamed into place. When both exist the
//     target is the last good copy and is kept (the `.tmp` may be half written); it is left for the stores to replace.
//  3. Backup: before the Flutter app opens recipe.db for the first time, recipe.db and its -wal / -shm / -journal are
//     copied, as they are, into databases/kotlin-backup/ (via kotlin-backup.tmp and a directory rename, so a crash never
//     leaves a half copy that looks complete). An existing backup is never overwritten: it is the pristine Kotlin copy.
//  4. Database: recipe.db is opened in place with its WAL, exactly as Room would open it (RoomSchema.prepare): version 6
//     is checked and used as it is; versions 1..5 are upgraded with Migrations.kt's statements in one transaction;
//     anything newer, or a file Room would refuse, stops here with the file untouched and no marker.
//  5. Settings: the DataStore files are read in place (they are this app's settings files from now on), so a
//     corrupt one is found now (PreferencesFile keeps a .corrupt copy before resetting it, as Kotlin's handler resets).
//  6. WorkManager: the Kotlin app's unique jobs "coquina-sync-outbox" and "coquina-photo-backup" name worker classes
//     the Flutter APK does not have. [cancelLegacyWork] cancels them (Phase 4 wires the workmanager plugin); without it
//     the report says they were left.
//  7. Marker: files/flutter-takeover.json, written atomically.
//
// Left alone on purpose: cache/cloud-photos and cache/file-import (safe to drop, but dropping is not needed to open
// anything), groups/<uid>.json (Phase 4's groups cache reads it), no_backup/*.json, shared_prefs/coquina_auth.xml
// (read in place by LegacyAuthPrefs), the photo folders (stored paths point into them), and Firebase's own files.
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'app_paths.dart';
import 'database/room_schema.dart';
import 'legacy_auth_prefs.dart';
import 'settings/entitlement_cache.dart';
import 'settings/preferences_file.dart';

@immutable
final class TakeoverReport {
  const TakeoverReport({
    required this.alreadyDone,
    this.found = const <String>[],
    this.recovered = const <String>[],
    this.backedUp = false,
    this.dbVersionBefore,
    this.dbCreated = false,
    this.dbMigrated = false,
    this.rowCounts = const <String, int>{},
    this.settingsKeys = 0,
    this.settingsWereCorrupt = false,
    this.entitlementCached = false,
    this.legacyWorkCancelled = false,
  });

  /// The marker was already there: nothing was done (recipe.db is still checked by every open).
  final bool alreadyDone;

  /// Kotlin-era files and folders that exist, relative to the data dir.
  final List<String> found;

  /// `.tmp` files renamed into place.
  final List<String> recovered;

  /// This run made databases/kotlin-backup/.
  final bool backedUp;

  /// recipe.db's user_version when the Flutter app first opened it (null = there was no recipe.db).
  final int? dbVersionBefore;
  final bool dbCreated;
  final bool dbMigrated;

  /// Rows per entity table after opening.
  final Map<String, int> rowCounts;
  final int settingsKeys;
  final bool settingsWereCorrupt;
  final bool entitlementCached;
  final bool legacyWorkCancelled;

  bool get foundKotlinData => found.isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'found': found,
        'recovered': recovered,
        'backedUp': backedUp,
        'dbVersionBefore': dbVersionBefore,
        'dbCreated': dbCreated,
        'dbMigrated': dbMigrated,
        'rowCounts': rowCounts,
        'settingsKeys': settingsKeys,
        'settingsWereCorrupt': settingsWereCorrupt,
        'entitlementCached': entitlementCached,
        'legacyWorkCancelled': legacyWorkCancelled,
      };

  @override
  String toString() => 'TakeoverReport(alreadyDone=$alreadyDone, ${toJson()})';
}

class KotlinTakeover {
  KotlinTakeover(this.paths, {this.cancelLegacyWork, int Function()? clock})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppPaths paths;

  /// Cancels WorkManager's "coquina-sync-outbox" and "coquina-photo-backup" (Phase 4).
  final Future<void> Function()? cancelLegacyWork;
  final int Function() _clock;

  static const int markerVersion = 1;

  /// Kotlin WorkManager unique work names (SyncWorker.kt:43, PhotoBackupWorker.kt:49).
  static const List<String> legacyWorkNames = <String>['coquina-sync-outbox', 'coquina-photo-backup'];

  /// The files written as `.tmp` + rename by Kotlin.
  List<File> get _atomicJsonFiles => <File>[paths.tidyFile, paths.fileImportsJournal, paths.photoMemoryFile];

  Future<TakeoverReport> run() async {
    if (paths.takeoverMarker.existsSync()) return const TakeoverReport(alreadyDone: true);

    // 1. Inventory.
    final List<String> found = <String>[
      for (final FileSystemEntity e in <FileSystemEntity>[
        paths.recipeDb,
        File('${paths.recipeDb.path}-wal'),
        File('${paths.recipeDb.path}-shm'),
        paths.settingsFile,
        paths.entitlementFile,
        paths.authPrefsFile,
        paths.recipePhotosDir,
        paths.cookPhotosDir,
        paths.groupsCacheDir,
        paths.tidyFile,
        paths.fileImportsJournal,
        paths.crashLogFile,
        paths.signInDiagnosticsFile,
      ])
        if (e.existsSync()) p.relative(e.path, from: paths.dataDir.path).replaceAll(r'\', '/'),
    ];

    // 2. Crash leftovers.
    final List<String> recovered = <String>[];
    for (final File f in _atomicJsonFiles) {
      final File tmp = File('${f.path}.tmp');
      if (f.existsSync() || !tmp.existsSync()) continue;
      try {
        jsonDecode(await tmp.readAsString()); // complete and readable, or it stays where it is
      } on Object {
        continue;
      }
      await tmp.rename(f.path);
      recovered.add(p.relative(f.path, from: paths.dataDir.path).replaceAll(r'\', '/'));
    }

    // 3. Backup.
    final bool backedUp = await _backupDatabase();

    // 4. Database (in place, with its WAL).
    int? versionBefore;
    bool created = false;
    bool migrated = false;
    final Map<String, int> counts = <String, int>{};
    final bool hadDb = paths.recipeDb.existsSync();
    paths.databasesDir.createSync(recursive: true);
    final Database raw = sqlite3.open(paths.recipeDb.path);
    try {
      final RoomOpenResult r = RoomSchema.prepare(raw);
      versionBefore = hadDb ? r.versionBefore : null;
      created = r.created;
      migrated = r.migrated;
      for (final String t in RoomSchema.tables) {
        counts[t] = raw.select('SELECT COUNT(*) FROM `$t`').first.columnAt(0) as int;
      }
    } finally {
      raw.close();
    }

    // 5. Settings, read in place.
    final PreferencesFile settings = PreferencesFile(paths.settingsFile);
    final int settingsKeys = (await settings.current()).length;
    final bool cached = await DataStoreEntitlementCache(PreferencesFile(paths.entitlementFile)).read() != null;
    LegacyAuthPrefs.read(paths.authPrefsFile); // proves it parses; Phase 4's auth service reads it again

    // 6. WorkManager.
    bool cancelled = false;
    final Future<void> Function()? cancel = cancelLegacyWork;
    if (cancel != null) {
      await cancel();
      cancelled = true;
    }

    final TakeoverReport report = TakeoverReport(
      alreadyDone: false,
      found: found,
      recovered: recovered,
      backedUp: backedUp,
      dbVersionBefore: versionBefore,
      dbCreated: created,
      dbMigrated: migrated,
      rowCounts: counts,
      settingsKeys: settingsKeys,
      settingsWereCorrupt: settings.replacedCorruptFile,
      entitlementCached: cached,
      legacyWorkCancelled: cancelled,
    );

    // 7. Marker, last.
    final File marker = paths.takeoverMarker;
    marker.parent.createSync(recursive: true);
    final File tmp = File('${marker.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'version': markerVersion,
        'at': _clock(),
        ...report.toJson(),
      }),
      flush: true,
    );
    await tmp.rename(marker.path);
    return report;
  }

  /// Copies recipe.db and its side files into databases/kotlin-backup/ once, before the first Flutter open.
  Future<bool> _backupDatabase() async {
    final File db = paths.recipeDb;
    final Directory backup = paths.kotlinBackupDir;
    if (!db.existsSync() || backup.existsSync()) return false;
    final Directory staging = Directory('${backup.path}.tmp');
    if (staging.existsSync()) await staging.delete(recursive: true); // an interrupted earlier copy
    await staging.create(recursive: true);
    for (final String suffix in <String>['', '-wal', '-shm', '-journal']) {
      final File f = File('${db.path}$suffix');
      if (f.existsSync()) await f.copy(p.join(staging.path, '${p.basename(db.path)}$suffix'));
    }
    await staging.rename(backup.path);
    return true;
  }
}
