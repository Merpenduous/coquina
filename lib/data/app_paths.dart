// Where the Kotlin app kept its data, and so where the Flutter app keeps it: the same package data dir
// (digital.bluegrass.coquina; .dev for debug and profile builds).
//
// On Android, path_provider's getApplicationSupportDirectory() is Context.getFilesDir() (`<dataDir>/files`) and
// getTemporaryDirectory() is Context.getCacheDir(); the databases, shared_prefs and no_backup folders are siblings of
// files/ (Context.getDatabasePath, getNoBackupFilesDir), so they are derived from it. Stored photo paths are absolute
// paths or file:// URIs under the REAL filesDir, so nothing here may relocate it.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'recipe_photo_files.dart';

final class AppPaths {
  AppPaths({required this.filesDir, required this.cacheDir});

  /// `<dataDir>/files`.
  final Directory filesDir;

  /// `<dataDir>/cache`.
  final Directory cacheDir;

  /// On a phone: from path_provider. iOS has no Kotlin data; the same layout under Application Support is used.
  static Future<AppPaths> resolve() async =>
      AppPaths(filesDir: await getApplicationSupportDirectory(), cacheDir: await getTemporaryDirectory());

  /// `<dataDir>`.
  Directory get dataDir => filesDir.parent;

  Directory get databasesDir => Directory(p.join(dataDir.path, 'databases'));

  /// Room's file: `databases/recipe.db` (+ `-wal`, `-shm`).
  File get recipeDb => File(p.join(databasesDir.path, 'recipe.db'));

  Directory get datastoreDir => Directory(p.join(filesDir.path, 'datastore'));

  /// DataStore "settings".
  File get settingsFile => File(p.join(datastoreDir.path, 'settings.preferences_pb'));

  /// DataStore "entitlement".
  File get entitlementFile => File(p.join(datastoreDir.path, 'entitlement.preferences_pb'));

  Directory get sharedPrefsDir => Directory(p.join(dataDir.path, 'shared_prefs'));

  /// SharedPreferences "coquina_auth".
  File get authPrefsFile => File(p.join(sharedPrefsDir.path, 'coquina_auth.xml'));

  /// Context.getNoBackupFilesDir().
  Directory get noBackupDir => Directory(p.join(dataDir.path, 'no_backup'));

  File get crashLogFile => File(p.join(noBackupDir.path, 'last_crash.json'));

  File get signInDiagnosticsFile => File(p.join(noBackupDir.path, 'sign_in_diagnostics.json'));

  Directory get recipePhotosDir => Directory(p.join(filesDir.path, RecipePhotoFiles.dir));

  /// `recipe-photos/by-account.json` (LocalPhotoMemory): skip it when scanning photos, wipe it with the folder.
  File get photoMemoryFile => File(p.join(recipePhotosDir.path, 'by-account.json'));

  Directory get cookPhotosDir => Directory(p.join(filesDir.path, 'cook-photos'));

  Directory get groupsCacheDir => Directory(p.join(filesDir.path, 'groups'));

  File get tidyFile => File(p.join(filesDir.path, 'tidy-up.json'));

  File get fileImportsJournal => File(p.join(filesDir.path, 'file-imports.json'));

  Directory get cloudPhotosCache => Directory(p.join(cacheDir.path, 'cloud-photos'));

  Directory get fileImportCache => Directory(p.join(cacheDir.path, 'file-import'));

  /// Written by the Flutter app once Kotlin-era data has been taken over (KotlinTakeover).
  File get takeoverMarker => File(p.join(filesDir.path, 'flutter-takeover.json'));

  /// The untouched copy of recipe.db (+ -wal/-shm) made before the Flutter app first opened it.
  Directory get kotlinBackupDir => Directory(p.join(databasesDir.path, 'kotlin-backup'));

  /// Phase 6 prep: [kotlinBackupDir] renamed here first, then deleted (KotlinBackupCleanup), so a crash part-way never
  /// leaves a half-deleted copy under the real name. KotlinTakeover's staging copy is `kotlin-backup.tmp`.
  Directory get kotlinBackupDeletingDir => Directory(p.join(databasesDir.path, 'kotlin-backup.deleting'));
}
