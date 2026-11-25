// Phase 6 prep (Todd, 2026-11-24: "delete after the first successful sync; signed-out phones keep it until then"):
// removes the one-time copy of the Kotlin app's recipe.db that KotlinTakeover made in databases/kotlin-backup/.
//
// When: FirestoreSyncService's sync-succeeded hook calls [KotlinBackupCleanup.afterSuccessfulSync], which happens only
// after a push or a server read (or a server snapshot) succeeded for the signed-in account with nothing left queued for
// it. Nothing here ever runs signed out, so a phone that never signs in keeps the copy (LocalDataWipe still deletes it).
//
// Crash-safe and idempotent: the folder is first renamed to kotlin-backup.deleting (one atomic rename, so a crash never
// leaves a half-deleted folder under the real name), then deleted. Any later call finishes a leftover .deleting, and
// once nothing is left it does nothing. KotlinTakeover's own staging folder (kotlin-backup.tmp) is a half copy left by
// a crash during the takeover's copy; it is removed too, but only once the takeover marker says the takeover finished
// (before that, the takeover itself replaces it).
import 'dart:io';

import 'app_paths.dart';

class KotlinBackupCleanup {
  KotlinBackupCleanup(this._paths);

  final AppPaths _paths;
  bool _done = false;

  /// True once a call has found nothing left to delete (later calls return at once).
  bool get done => _done;

  /// Deletes databases/kotlin-backup (and its leftovers). True when something was deleted. A failure (a file held
  /// open, say) is swallowed and the next successful sync tries again.
  Future<bool> afterSuccessfulSync() async {
    if (_done) return false;
    try {
      bool deleted = false;
      final Directory backup = _paths.kotlinBackupDir;
      final Directory deleting = _paths.kotlinBackupDeletingDir;
      if (backup.existsSync()) {
        if (deleting.existsSync()) await deleting.delete(recursive: true);
        await backup.rename(deleting.path);
      }
      if (deleting.existsSync()) {
        await deleting.delete(recursive: true);
        deleted = true;
      }
      final Directory staging = Directory('${backup.path}.tmp');
      if (_paths.takeoverMarker.existsSync() && staging.existsSync()) {
        await staging.delete(recursive: true);
        deleted = true;
      }
      _done = true;
      return deleted;
    } on FileSystemException {
      return false;
    }
  }
}
