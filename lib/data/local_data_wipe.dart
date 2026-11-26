// Port of the local half of core/account/LocalDataWipe.kt: "Delete data on this phone" (and the last step of "Delete
// account"). Afterwards the app is a fresh install: first run, nothing seeded, signed out.
//
// Same order as Kotlin. Stopping sync and pausing photo backup first, and clearing Firestore's offline cache, belong to
// Phase 4's services; they come in through [LocalWipeHooks] (no-ops until then). One addition: the untouched copy of
// the Kotlin database that KotlinTakeover made (databases/kotlin-backup/) holds the same family data, so it goes too.
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/cloud_contracts.dart';
import 'app_paths.dart';
import 'database/recipe_database.dart';
import 'legacy_auth_prefs.dart';
import 'settings/entitlement_cache.dart';
import 'settings/settings_store.dart';
import 'tidy_store.dart';

/// Phase 4's part of the wipe.
class LocalWipeHooks {
  const LocalWipeHooks({
    this.whileSyncStopped,
    this.stopFileImports,
    this.clearFirestoreCache,
    this.clearCloudPhotos,
    this.clearPlusCache,
  });

  /// Kotlin `photoBackup.whilePaused { sync.haltForWipe { ... } }`: runs the wipe with sync and uploads stopped.
  final Future<void> Function(Future<void> Function() wipe)? whileSyncStopped;

  /// FileImports.wipe's in-memory part (stop a running import) before its files go.
  final Future<void> Function()? stopFileImports;

  /// Firestore terminate + clearPersistence, then FirebaseProvider.reset.
  final Future<void> Function()? clearFirestoreCache;

  /// CloudPhotos.clear (its folder and its in-memory waits), Kotlin `container.cloudPhotos.clear()`.
  final Future<void> Function()? clearCloudPhotos;

  /// PlusEntitlementService.clearCache (the cache AND the plan shown), Kotlin `entitlements.clearCache()`. When given it
  /// replaces the plain entitlementCache.clear().
  final Future<void> Function()? clearPlusCache;
}

abstract final class LocalDataWipe {
  /// Where "I made this" photos are kept, under filesDir.
  static const String cookPhotosDir = 'cook-photos';

  /// FileGroupsCache's folder under filesDir.
  static const String groupsCacheDir = 'groups';

  /// FirebaseAuthService.PREFS.
  static const String authPrefs = 'coquina_auth';

  /// 1.0.16: files under filesDir that hold the person's data and are not in the database.
  static const List<String> appFiles = <String>[
    'grocery-stores.json',
    'learned-formats.json',
    'not-interested.json',
    'rate-later.json',
    'agreements.json',
    'tidy-run-cleanup.json',
    'tidy-run-organize.json',
    'tidy-run-cleanup.json.tmp',
    'tidy-run-organize.json.tmp',
  ];

  static Future<void> wipe({
    required RecipeDatabase db,
    required SettingsStore settings,
    required TidyStore tidyStore,
    required AuthService auth,
    EntitlementCache? entitlementCache,
    AppPaths? paths,
    LocalWipeHooks hooks = const LocalWipeHooks(),
  }) async {
    Future<void> body() => _wipeLocked(db, settings, tidyStore, auth, entitlementCache, paths, hooks);
    final Future<void> Function(Future<void> Function())? around = hooks.whileSyncStopped;
    if (around != null) {
      await around(body);
    } else {
      await body();
    }
  }

  static Future<void> _wipeLocked(RecipeDatabase db, SettingsStore settings, TidyStore tidyStore, AuthService auth,
      EntitlementCache? entitlementCache, AppPaths? paths, LocalWipeHooks hooks) async {
    await _quietly(() async {
      await hooks.stopFileImports?.call();
      if (paths != null) {
        await _delete(paths.fileImportsJournal);
        await _delete(paths.fileImportCache);
      }
    });
    await _quietly(auth.signOut);
    await db.clearAllTables();
    if (paths != null) {
      await _delete(paths.cookPhotosDir);
      await _delete(paths.recipePhotosDir);
      await _delete(paths.groupsCacheDir);
      await _delete(paths.kotlinBackupDir);
      await _delete(paths.kotlinBackupDeletingDir);
      await _delete(paths.cloudPhotosCache);
    }
    final Future<void> Function()? cloudPhotos = hooks.clearCloudPhotos;
    if (cloudPhotos != null) await cloudPhotos();
    await tidyStore.clear();
    if (paths != null) await _delete(paths.crashLogFile);
    final Future<void> Function()? firestore = hooks.clearFirestoreCache;
    if (firestore != null) await _quietly(firestore);
    final Future<void> Function()? plus = hooks.clearPlusCache;
    final EntitlementCache? cache = entitlementCache;
    if (plus != null) {
      await _quietly(plus);
    } else if (cache != null) {
      await _quietly(cache.clear);
    }
    if (paths != null) await _quietly(() async => LegacyAuthPrefs.clear(paths.authPrefsFile));
    // 1.0.16: the app's own small files added since the port (stores, learned formats, saved Tidy up runs, "not
    // interested", rate later, the AI consent answer), and everything in the cache folder (shared exports, image and
    // import caches). Afterwards the phone holds nothing of the account.
    if (paths != null) {
      for (final String name in appFiles) {
        await _quietly(() => _delete(File(p.join(paths.filesDir.path, name))));
      }
      await _quietly(() async {
        if (!paths.cacheDir.existsSync()) return;
        for (final FileSystemEntity e in paths.cacheDir.listSync()) {
          await _quietly(() => _delete(e));
        }
      });
    }
    await settings.clearAll();
  }

  static Future<void> _delete(FileSystemEntity e) async {
    if (e.existsSync()) await e.delete(recursive: true);
  }

  /// Kotlin `quietly`: a step that fails is logged and the wipe goes on.
  static Future<void> _quietly(Future<void> Function() block) async {
    try {
      await block();
    } on Exception {
      // Kotlin logs "<what> not cleared" and carries on.
    }
  }
}
