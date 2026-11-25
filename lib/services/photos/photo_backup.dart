// Port of core/photos/PhotoBackup.kt (0.2.12): uploads the person's OWN photos (files this app keeps in `recipe-photos`
// and `cook-photos`) to their private Storage folder and writes the path on the recipe. Website links and the bundled
// samples are not files of ours, so they are never uploaded.
//
// There is no queue to lose: what is left is worked out from the recipes every time (a photo file here, no photoRef),
// so a killed app simply carries on. Paths are content-hashed (first 16 bytes of SHA-256 of the JPEG), so a photo
// uploaded just before a crash is recognised.
//
// Dart differences: Kotlin's coroutine cancellation (a replaced or cancelled WorkManager job) is the `cancelled` callback
// of [runOnce], checked where Kotlin calls ensureActive(); Room's invalidation flow is drift's tableUpdates; the 5 s
// debounce of the settings/auth/table changes is a Timer.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:path/path.dart' as p;

import '../../data/database/recipe_database.dart';
import '../../data/local_data_wipe.dart';
import '../../data/recipe_decoder.dart';
import '../../data/recipe_photo_files.dart';
import '../../data/repositories.dart';
import '../../data/settings/settings_store.dart';
import '../../data/sync_outbox_writer.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/photo_backup.dart';
import '../../domain/recipe_photos.dart';
import '../../domain/sync/field_merge.dart';
import '../sync/sync_remote.dart';
import 'photo_backup_scheduler.dart';
import 'photo_encoder.dart';

/// Kotlin `PhotoBackup.Outcome`.
typedef PhotoBackupOutcome = PhotoRunOutcome;

class _Job {
  _Job(this.kind, this.docId, this.photo, this.file, [this.cook]);

  final PhotoRefsKind kind;
  final String docId;
  final String photo;
  final File file;
  final CookLogEntity? cook;
}

class _Plan {
  _Plan(this.jobs, this.total, this.unreadable);

  final List<_Job> jobs;
  final int total;
  final int unreadable;
}

/// [used] = photos something still shows; [unused] = those of deleted recipes and their cooks ([goneCooks]).
class _Usage {
  _Usage(this.used, this.unused, this.goneCooks);

  final Set<String> used;
  final Set<String> unused;
  final List<CookLogEntity> goneCooks;
}

class PhotoBackup {
  PhotoBackup({
    required this._db,
    required this._recipes,
    required this._settings,
    required this._auth,
    required this._outbox,
    required this._filesDir,
    required this._store,
    required this._clock,
    this._scheduler,
    this._encoder = const IsolatePhotoEncoder(),
    Future<List<RemoteDoc>?> Function(String uid)? cookDocs,
    Future<bool> Function(String uid)? pulled,
  })  : _cookDocs = cookDocs ?? ((String _) async => null),
        _pulled = pulled ?? ((String _) async => true);

  final RecipeDatabase _db;
  final RecipeRepository _recipes;
  final SettingsStore _settings;
  final AuthService _auth;
  final SyncOutboxWriter _outbox;
  final Directory? _filesDir;
  final PhotoStore? Function() _store;
  final Clock _clock;
  PhotoBackupScheduler? _scheduler;
  final PhotoEncoder _encoder;

  /// The account's cook docs (`users/{uid}/cooks`), or null when they can't be read now.
  final Future<List<RemoteDoc>?> Function(String uid) _cookDocs;

  /// Brings in what other phones changed, from the server: required before anything is deleted from Storage.
  final Future<bool> Function(String uid) _pulled;

  /// The runner is made after this object in the app (it calls [runOnce]); attach it once.
  set scheduler(PhotoBackupScheduler? s) => _scheduler = s;

  final MutableStateFlow<PhotoBackupStatus> _status = MutableStateFlow<PhotoBackupStatus>(const PhotoBackupStatus());

  late final StateFlow<PhotoBackupStatus> status = _status.asStateFlow();

  final Mutex _lock = Mutex();
  int _pauses = 0;

  /// After a failed read of the cook docs.
  int _cooksNotBefore = 0;

  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  Timer? _settle;

  String? _uid() => _auth.signedInUser.value?.uid;

  /// Keeps the Settings line current and asks for a job whenever there is something to upload.
  void start() {
    void changed() {
      _settle?.cancel();
      _settle = Timer(const Duration(milliseconds: _settleMs), () async {
        try {
          final bool any = await _settings.photoBackupAnyNetwork.first;
          if (await refresh()) _scheduler?.schedule(any, replace: false);
        } on Object {
          // Kotlin runCatching.
        }
      });
    }

    _subs
      ..add(_auth.signedInUser.stream.listen((_) => changed()))
      ..add(_settings.photoBackupOn.listen((_) => changed()))
      ..add(_settings.photoBackupAnyNetwork.listen((_) => changed()))
      ..add(_settings.photoBackupTold.listen((_) => changed()))
      ..add(_db
          .tableUpdates(TableUpdateQuery.allOf(<TableUpdateQuery>[
            TableUpdateQuery.onTable(_db.recipes),
            TableUpdateQuery.onTable(_db.cookLog),
          ]))
          .listen((_) => changed()));
  }

  /// Stops watching (tests, and before the database closes).
  Future<void> stop() async {
    _settle?.cancel();
    for (final StreamSubscription<Object?> s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }

  /// Works out [status] again. True when there is something to do now.
  Future<bool> refresh() async {
    if (_lock.isLocked) return false; // a run keeps the status itself
    final String? u = _uid();
    final bool on = await _settings.photoBackupOn.first;
    if (u == null) {
      _status.value = const PhotoBackupStatus(state: PhotoBackupState.signedOut);
      return false;
    }
    if (_store() == null) {
      _status.value = const PhotoBackupStatus(state: PhotoBackupState.notAvailable);
      return false;
    }
    // Here, not only in a run: the 30 days start when a recipe is deleted, whether or not there is anything to upload.
    await _noteUnused(u, await _usage(u));
    final List<PhotoNoteEntity> notes = await _db.photoNotesDao().of(u);
    final _Plan plan = await _plan(u, notes);
    final bool held = _held(notes);
    final PhotoBackupState state = !on
        ? PhotoBackupState.off
        : held
            ? PhotoBackupState.notAvailable
            : plan.jobs.isEmpty
                ? PhotoBackupState.done
                : PhotoBackupState.waiting;
    final bool told = await _settings.photoBackupTold.first;
    _status.value = _statusOf(state, plan).copyWith(ask: state == PhotoBackupState.waiting && !told);
    return !held &&
        ((on && told && plan.jobs.isNotEmpty) ||
            _cooksDue(u, notes) ||
            notes.any((PhotoNoteEntity it) => it.kind == PhotoNoteEntity.delete && it.at + graceMs <= _clock()));
  }

  PhotoBackupStatus _statusOf(PhotoBackupState state, _Plan plan, [int uploaded = 0]) => PhotoBackupStatus(
        state: state,
        done: plan.total - plan.jobs.length - plan.unreadable + uploaded,
        total: plan.total,
        unreadable: plan.unreadable,
      );

  bool _held(List<PhotoNoteEntity> notes) =>
      notes.any((PhotoNoteEntity it) => it.kind == PhotoNoteEntity.hold && it.at > _clock());

  Future<void> setOn(bool on) async {
    await _settings.setPhotoBackupOn(on);
    await _settings.setPhotoBackupTold(true); // what it does is written right by the switch
    if (on) {
      final String? u = _uid();
      if (u != null) await _db.photoNotesDao().remove(_holdKey(u)); // asking again is worth one try
    } else {
      _scheduler?.cancel();
    }
    await _refreshAndSchedule();
  }

  Future<void> setAnyNetwork(bool any) async {
    await _settings.setPhotoBackupAnyNetwork(any);
    // A run already going has to stop, and wait for a network it may use now.
    final bool running = _lock.isLocked;
    if (await refresh() || running) _scheduler?.schedule(any, replace: true);
  }

  /// Phase 7 (iPhone): background work does not run on iOS (deferred by Todd), so a backup that is due is asked for
  /// again whenever the app comes back to the front. KEEP: a job already waiting or running is left alone.
  Future<void> kickOnResume() async {
    try {
      final bool any = await _settings.photoBackupAnyNetwork.first;
      if (await refresh()) _scheduler?.schedule(any, replace: false);
    } on Object {
      // as start()
    }
  }

  Future<void> _refreshAndSchedule() async {
    if (await refresh()) _scheduler?.schedule(await _settings.photoBackupAnyNetwork.first, replace: true);
  }

  /// Only files the app itself put in its photo folders: a synced document can never name another file to upload.
  File? _ownFile(String? photo) {
    final Directory? root = _filesDir;
    if (root == null) return null;
    final File? file = RecipePhotos.fileOf(photo);
    if (file == null) return null;
    try {
      if (!file.existsSync()) return null;
      final File real = File(file.resolveSymbolicLinksSync());
      final String parent = real.parent.path;
      final bool inOurs = <String>[RecipePhotoFiles.dir, LocalDataWipe.cookPhotosDir].any((String d) {
        final Directory dir = Directory(p.join(root.path, d));
        final String canonical = dir.existsSync() ? dir.resolveSymbolicLinksSync() : p.normalize(dir.absolute.path);
        return p.equals(parent, canonical);
      });
      return (inOurs && real.statSync().type == FileSystemEntityType.file && real.lengthSync() > 0) ? real : null;
    } on Object {
      return null;
    }
  }

  Future<_Plan> _plan(String uid, List<PhotoNoteEntity> notes) async {
    final Set<String> gone = <String>{
      for (final PhotoNoteEntity n in notes)
        if (n.kind == PhotoNoteEntity.gone) n.key,
    };
    // Tried again now and then: a failed read (low memory, too many open files) looks just like a broken picture.
    final Set<String> unreadable = <String>{
      for (final PhotoNoteEntity n in notes)
        if (n.kind == PhotoNoteEntity.unreadable && n.at + unreadableMs > _clock()) n.key,
    };
    final Set<String> neverSentByOthers =
        (await _db.syncOutboxDao().ownedByOthers('recipes${SyncOwnedEntity.neverSent}', uid)).toSet();
    final List<_Job> jobs = <_Job>[];
    int total = 0;
    int bad = 0;
    void consider(PhotoRefsKind kind, String id, String? photo, String? ref, [CookLogEntity? cook]) {
      if (PhotoRefs.isOwn(ref, uid) && !gone.contains(ref)) {
        total++;
        return;
      }
      final File? file = _ownFile(photo);
      if (file == null) return;
      total++;
      if (unreadable.contains(_unreadableKey(file)) || PhotoRefs.of(uid, kind, id, '0' * 32) == null) {
        bad++;
        return;
      }
      jobs.add(_Job(kind, id, photo!, file, cook));
    }

    final List<Recipe> box = (await _recipes.all()).where((Recipe it) => !neverSentByOthers.contains(it.id)).toList();
    final Set<String> here = box.map((Recipe it) => it.id).toSet();
    for (final Recipe it in box) {
      consider(PhotoRefsKind.recipe, it.id, it.photo, it.photoRef);
    }
    // Its owner's only: recipe ids are not unique to one account (samples, Cook Together copies).
    for (final CookLogEntity it in await _db.cookLogDao().withPhotos()) {
      if (it.ownerUid == uid && here.contains(it.recipeId)) consider(PhotoRefsKind.cook, it.id, it.photo, it.photoRef, it);
    }
    return _Plan(jobs, total, bad);
  }

  /// One pass: uploads until done, [until] or trouble. Nothing is retried inside a pass except that one bad photo does
  /// not stop the others; RETRY = the job comes back later with backoff. [cancelled] stands for Kotlin's coroutine
  /// cancellation (a replaced or cancelled job): checked before each photo; what is uploaded is still recorded.
  Future<PhotoBackupOutcome> runOnce({int until = longMaxValue, bool Function()? cancelled}) async {
    final PhotoBackupOutcome outcome = await _lock.withLock(() async {
      final String? u = _uid();
      if (u == null) return PhotoRunOutcome.done;
      final PhotoStore? s = _store();
      if (s == null) return PhotoRunOutcome.done;
      if (_pauses > 0) return PhotoRunOutcome.done;
      // After a switch of accounts the rows on this phone are the old account's until sync has cleared them.
      if (await _settings.syncOwnerUid() != u) return PhotoRunOutcome.retry;
      final List<PhotoNoteEntity> notes = await _db.photoNotesDao().of(u);
      if (_held(notes)) return PhotoRunOutcome.done;
      final PhotoBackupOutcome outcome = (await _settings.photoBackupOn.first && await _settings.photoBackupTold.first)
          ? await _upload(u, s, notes, until, cancelled ?? () => false)
          : PhotoRunOutcome.done;
      if (outcome == PhotoRunOutcome.done &&
          _uid() == u &&
          _pauses == 0 &&
          !(cancelled?.call() ?? false) &&
          !_held(await _db.photoNotesDao().of(u))) {
        if (_cooksDue(u, notes)) await _readCooks(u);
        await _sweep(u, s);
      }
      return outcome;
    });
    await refresh();
    return outcome;
  }

  Future<PhotoBackupOutcome> _upload(
      String u, PhotoStore s, List<PhotoNoteEntity> notes, int until, bool Function() cancelled) async {
    final _Plan plan = await _plan(u, notes);
    if (plan.jobs.isEmpty) return PhotoRunOutcome.done;
    final Map<_Job, String> waiting = <_Job, String>{};
    int uploaded = 0;
    int failedInRow = 0;
    bool failed = false;
    _status.value = _statusOf(PhotoBackupState.running, plan);
    try {
      for (final _Job job in plan.jobs) {
        if (cancelled()) return PhotoRunOutcome.done; // Kotlin ensureActive(): the job was replaced or cancelled
        if (_uid() != u || _pauses > 0 || !await _settings.photoBackupOn.first) return PhotoRunOutcome.done;
        if (_clock() >= until) return PhotoRunOutcome.more;
        Uint8List? jpeg;
        try {
          jpeg = await _encoder.encode(job.file);
        } on OutOfMemoryError {
          failed = true;
          continue;
        }
        final String? ref = jpeg == null ? null : PhotoRefs.of(u, job.kind, job.docId, hashOf(jpeg));
        if (jpeg == null || ref == null) {
          // A file removed meanwhile is not unreadable, just gone.
          if (job.file.existsSync()) {
            await _db.photoNotesDao().put(PhotoNoteEntity(_unreadableKey(job.file), u, PhotoNoteEntity.unreadable, _clock()));
          }
          continue;
        }
        final PhotoStoreResult<void> r = await s.put(ref, jpeg);
        switch (r) {
          case PhotoStoreResultOk<void>():
            failedInRow = 0;
            uploaded++;
            waiting[job] = ref;
            if (waiting.length >= writeBatch) await _record(u, waiting);
            _status.value = _statusOf(PhotoBackupState.running, plan, uploaded);
          case PhotoStoreResultNotFound():
          case PhotoStoreResultNotAvailable():
            // Refused because someone else just signed in: not a reason to hold.
            if (_uid() == u) {
              await _db.photoNotesDao().put(PhotoNoteEntity(_holdKey(u), u, PhotoNoteEntity.hold, _clock() + holdMs));
            }
            return PhotoRunOutcome.done;
          case PhotoStoreResultTryLater():
            failed = true;
            if (++failedInRow >= _giveUpAfter) return PhotoRunOutcome.retry;
        }
      }
      return failed ? PhotoRunOutcome.retry : PhotoRunOutcome.done;
    } finally {
      await _record(u, waiting);
    }
  }

  /// Many references per write: every write to the recipes makes every open screen read them again.
  Future<void> _record(String u, Map<_Job, String> uploaded) async {
    if (uploaded.isEmpty) return;
    // The outbox files a write under whoever is signed in: never another account's photos under this one.
    if (_uid() == u) {
      for (final String ref in uploaded.values) {
        await _db.photoNotesDao().remove(ref); // no longer GONE, or waiting to be deleted
      }
      await _recipes.setPhotoRefs(u, <String, (String, String)>{
        for (final MapEntry<_Job, String> e in uploaded.entries)
          if (e.key.kind == PhotoRefsKind.recipe) e.key.docId: (e.key.photo, e.value),
      });
      for (final MapEntry<_Job, String> e in uploaded.entries) {
        final _Job job = e.key;
        final String ref = e.value;
        // As it is now: duplicates may have been merged (the cook moved) while its photo went up.
        final CookLogEntity? original = job.cook;
        if (original == null) continue;
        final CookLogEntity? c = await _db.cookLogDao().get(original.id);
        if (c == null || c.ownerUid != u || c.photo != job.photo) continue;
        await _db.cookLogDao().setPhotoRef(c.id, ref);
        await _outbox.enqueue(
          _cooksPath(u),
          c.id,
          cookDocFields(c, ref),
          c.cookedAt + 1,
        );
      }
    }
    uploaded.clear();
  }

  /// The fields of `users/{uid}/cooks/{id}` written for a backed-up cook photo (Kotlin's literal map, in its order).
  static Map<String, JsonElement> cookDocFields(CookLogEntity c, String ref) => <String, JsonElement>{
        'recipeId': JsonPrimitive(c.recipeId),
        'cookedAt': JsonPrimitive(c.cookedAt),
        'rating': c.rating != null ? JsonPrimitive(c.rating) : JsonNull.instance,
        'note': c.note != null ? JsonPrimitive(c.note) : JsonNull.instance,
        'photoRef': JsonPrimitive(ref),
      };

  String _cooksKey(String u) => 'cooks:$u';

  bool _cooksDue(String u, List<PhotoNoteEntity> notes) =>
      _clock() >= _cooksNotBefore &&
      !notes.any((PhotoNoteEntity it) => it.key == _cooksKey(u) && it.at + _cooksEveryMs > _clock());

  /// After a reinstall: the cooks that had a photo come back (at most once a day). Ones missing here are added; one
  /// whose recipe another phone merged away follows it to the merged copy. False = could not be read now.
  Future<bool> _readCooks(String u) async {
    final List<RemoteDoc>? docs = await _cookDocs(u);
    if (docs == null || _uid() != u) {
      _cooksNotBefore = _clock() + _cooksRetryMs;
      return false;
    }
    final Set<String> box = (await _recipes.all()).map((Recipe it) => it.id).toSet();
    final Set<String> here = (await _db.cookLogDao().ids()).toSet();
    for (final RemoteDoc d in docs) {
      if (d.doc.isDeleted) continue;
      JsonPrimitive? field(String name) {
        final JsonElement? e = d.doc.fields[name];
        return e is JsonPrimitive ? e : null;
      }

      final String? ref = field('photoRef')?.contentOrNull;
      final String? recipeId = field('recipeId')?.contentOrNull;
      final int? at = SyncMappers.longOrNull(field('cookedAt'));
      if (recipeId == null || at == null || !PhotoRefs.isOwn(ref, u)) continue;
      if (!here.contains(d.id)) {
        await _db.cookLogDao().upsert(CookLogEntity(d.id, recipeId, at, SyncMappers.intOrNull(field('rating')),
            field('note')?.contentOrNull, null,
            photoRef: ref, ownerUid: u));
        continue;
      }
      final CookLogEntity? mine = await _db.cookLogDao().get(d.id);
      if (mine == null) continue;
      if (mine.ownerUid == u &&
          !box.contains(mine.recipeId) &&
          box.contains(recipeId) &&
          await _db.syncOutboxDao().countForDoc(_cooksPath(u), d.id) == 0) {
        await _db.cookLogDao().move(<String>[d.id], mine.recipeId, recipeId);
      }
    }
    await _db.photoNotesDao().put(PhotoNoteEntity(_cooksKey(u), u, PhotoNoteEntity.cooksRead, _clock()));
    return true;
  }

  Future<_Usage> _usage(String u) async {
    final List<Recipe> box = await _recipes.all();
    final Set<String> here = box.map((Recipe it) => it.id).toSet();
    final List<CookLogEntity> cooks =
        (await _db.cookLogDao().withPhotos()).where((CookLogEntity it) => it.ownerUid == u).toList();
    final Set<String> used = <String>{
      for (final Recipe r in box)
        if (r.photoRef != null) r.photoRef!,
      for (final CookLogEntity c in cooks)
        if (here.contains(c.recipeId) && c.photoRef != null) c.photoRef!,
    };
    final List<Recipe> deleted = <Recipe>[];
    for (final String json in await _db.recipesDao().deletedWithPhotoRef()) {
      try {
        deleted.add(RecipeJson.decodeRecipe(json));
      } on Object {
        // Kotlin runCatching: an unreadable row is skipped.
      }
    }
    final Set<String> deletedIds = (await _db.recipesDao().deletedIds()).toSet();
    // Cooks of a deleted recipe go with it. (A recipe that is merely not here, say before sync, is not deleted.)
    final List<CookLogEntity> goneCooks =
        cooks.where((CookLogEntity it) => deletedIds.contains(it.recipeId) && it.photoRef != null).toList();
    final Set<String> unused = <String>{
      for (final String ref in <String>[
        for (final Recipe r in deleted)
          if (r.photoRef != null) r.photoRef!,
        for (final CookLogEntity c in goneCooks)
          if (c.photoRef != null) c.photoRef!,
      ])
        if (PhotoRefs.isOwn(ref, u) && !used.contains(ref)) ref,
    };
    return _Usage(used, unused, goneCooks);
  }

  /// Starts the clock for photos nothing shows any more, and stops it for those in use again (Undo).
  Future<void> _noteUnused(String u, _Usage usage) async {
    final List<PhotoNoteEntity> notes = await _db.photoNotesDao().of(u);
    final Set<String> known = notes.map((PhotoNoteEntity it) => it.key).toSet();
    for (final String it in usage.unused) {
      if (!known.contains(it)) await _db.photoNotesDao().addIfNew(PhotoNoteEntity(it, u, PhotoNoteEntity.delete, _clock()));
    }
    for (final PhotoNoteEntity it in notes) {
      if (it.kind == PhotoNoteEntity.delete && usage.used.contains(it.key)) await _db.photoNotesDao().remove(it.key);
    }
  }

  /// Deletes photos nothing points at, after [graceMs], and only after asking the server for the latest.
  Future<void> _sweep(String u, PhotoStore s) async {
    await _noteUnused(u, await _usage(u));
    final List<PhotoNoteEntity> due = (await _db.photoNotesDao().of(u))
        .where((PhotoNoteEntity it) => it.kind == PhotoNoteEntity.delete && it.at + graceMs <= _clock())
        .toList();
    if (due.isEmpty || !await _pulled(u)) return;
    final bool cooksKnown =
        !due.any((PhotoNoteEntity it) => PhotoRefs.parse(it.key)?.kind == PhotoRefsKind.cook) || await _readCooks(u);
    final _Usage now = await _usage(u);
    await _noteUnused(u, now);
    int asked = 0;
    for (final PhotoNoteEntity note in due) {
      if (_uid() != u || asked >= _sweepMax || _pauses > 0) return;
      if (now.used.contains(note.key)) continue;
      if (!PhotoRefs.isOwn(note.key, u)) {
        await _db.photoNotesDao().remove(note.key);
        continue;
      }
      if (!cooksKnown && PhotoRefs.parse(note.key)?.kind == PhotoRefsKind.cook) continue;
      asked++;
      final PhotoStoreResult<void> r = await s.delete(note.key);
      switch (r) {
        case PhotoStoreResultOk<void>():
        case PhotoStoreResultNotFound():
          await _db.photoNotesDao().put(note.copyWith(kind: PhotoNoteEntity.gone, at: _clock()));
          for (final CookLogEntity c in now.goneCooks.where((CookLogEntity it) => it.photoRef == note.key)) {
            await _db.cookLogDao().setPhotoRef(c.id, null);
            await _outbox.enqueue(_cooksPath(u), c.id,
                <String, JsonElement>{'photoRef': JsonNull.instance, FieldMerge.deleted: JsonPrimitive(true)}, _clock());
          }
        case PhotoStoreResultNotAvailable():
          if (_uid() == u) {
            await _db.photoNotesDao().put(PhotoNoteEntity(_holdKey(u), u, PhotoNoteEntity.hold, _clock() + holdMs));
          }
          return;
        case PhotoStoreResultTryLater():
          return;
      }
    }
  }

  /// Deleting the account did not answer "done": the server may still be at it, so nothing uploads for a while.
  Future<void> hold() async {
    final String? u = _uid();
    if (u == null) return;
    await _db.photoNotesDao().put(PhotoNoteEntity(_holdKey(u), u, PhotoNoteEntity.hold, _clock() + holdMs));
  }

  /// Nothing is uploaded or deleted while [block] runs (deleting the account, wiping the phone). Waits for a running
  /// pass to stop. May nest.
  Future<T> whilePaused<T>(Future<T> Function() block) async {
    _pauses++;
    try {
      _scheduler?.cancel();
      await _lock.withLock(() {});
      return await block();
    } finally {
      _pauses--;
    }
  }

  String _holdKey(String u) => 'hold:$u';

  String _unreadableKey(File f) => 'file:${p.basename(f.path)}:${f.existsSync() ? f.lengthSync() : 0}';

  String _cooksPath(String u) => 'users/$u/cooks';

  static const int writeBatch = 20;
  static const int _giveUpAfter = 3;
  static const int _sweepMax = 50;
  static const int holdMs = 6 * 60 * 60 * 1000;
  static const int graceMs = 30 * 24 * 60 * 60 * 1000;
  static const int _cooksEveryMs = 24 * 60 * 60 * 1000;
  static const int _cooksRetryMs = 60 * 60 * 1000;
  static const int unreadableMs = 7 * 24 * 60 * 60 * 1000;
  static const int _settleMs = 5000;

  /// The first 16 bytes of the SHA-256 of [bytes], as 32 lowercase hex digits (the Storage file name).
  static String hashOf(Uint8List bytes) =>
      sha256.convert(bytes).bytes.take(16).map((int b) => b.toRadixString(16).padLeft(2, '0')).join();
}
