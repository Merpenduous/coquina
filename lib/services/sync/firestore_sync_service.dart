// Port of core/sync/FirestoreSyncService.kt: offline-first sync of the four per-user collections
// (`users/{uid}/recipes|pantry|plan|grocery/{id}`) to Firestore. Same rules as Kotlin, line for line:
//
// - The database stays the single source of truth. Screens never read Firestore.
// - Writes: repositories queue changed fields in sync_outbox (SyncOutboxWriter); a [SyncScheduler] drains it with
//   [drainOnce] while someone is signed in.
// - Merge: last-write-wins per field (FieldMerge), each document carrying `_ts {field: millis}`.
// - Reads: snapshot listeners while the app is in the foreground ([start]/[stop]) and signed in, applied through the
//   same merge (queued local writes still win where they are newer), 50 documents per local transaction.
// - First sign-in (and any sign-in after signed-out edits) uploads every row with pendingSync = 1 whole.
// - Accounts: every outbox row belongs to one uid and is pushed only while that uid is signed in; sync_owned records
//   who each synced row belongs to; a different account signing in clears the previous account's synced rows.
//   Sign-out keeps the account's queued writes.
// - Phase 6 prep, Fable-pass fix (Kotlin P2 "switching accounts on a shared phone still drops A's unsent rows"):
//   another account's queued `users/{A}/...` writes are PARKED, never deleted: not at sign-out, not when B signs in,
//   not by B's drain (which skips them). They are pushed when A signs in again. An edit made while B is signed in to a
//   row A made but never sent is queued for A (SyncOutboxWriter), never uploaded into B. See HANDOVER.md "Phase 6 prep".
// - Phase 6 prep: [setSyncSucceededHook] runs after a pull or push that reached the server and left nothing queued for
//   the signed-in account (deletes the one-time databases/kotlin-backup copy).
//
// - Delta sync (1.0.36, Todd: "Change sync to reread changes"): pushes stamp `_m` (FirestoreFieldSync) and each
//   listener reads only documents with `_m` past that collection's cursor (SyncCursors), with a full read when there
//   is no cursor, once a day, and on Sync now ([pullAll]). Cursors move only after a server snapshot's documents were
//   all applied, and are forgotten whenever the local synced rows are removed or swapped (another account, a family
//   or pack change, a wipe). See HANDOVER.md "1.0.36".
//
// Dart differences (no behaviour change): Kotlin's coroutine scope is plain futures (listener batches are applied
// with `unawaited`); `withTimeoutOrNull` around the seed pull returns false at the deadline but cannot cancel the
// pull, which then finishes in the background exactly as an un-timed pull would.
import 'dart:async';

import '../../data/database/recipe_database.dart';
import '../../data/local_photo_memory.dart';
import '../../data/local_sync_store.dart';
import '../../data/repositories.dart' show RecipeRepository;
import '../../data/settings/settings_store.dart';
import '../../data/sync_outbox_writer.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/sync/field_merge.dart';
import 'sync_cursors.dart';
import 'sync_remote.dart';
import 'sync_scheduler.dart';

/// Kotlin `FirestoreSyncService.Source`.
enum SyncProblemSource { push, pull, listen }

/// Kotlin `FirestoreSyncService.Problem`.
final class SyncProblem {
  const SyncProblem({required this.transient, required this.message, this.source = SyncProblemSource.push});

  final bool transient;
  final String message;
  final SyncProblemSource source;

  SyncProblem copyWith({bool? transient, String? message, SyncProblemSource? source}) => SyncProblem(
      transient: transient ?? this.transient, message: message ?? this.message, source: source ?? this.source);

  @override
  bool operator ==(Object other) =>
      other is SyncProblem && other.transient == transient && other.message == message && other.source == source;

  @override
  int get hashCode => Object.hash(transient, message, source);

  @override
  String toString() => 'Problem(transient=$transient, message=$message, source=$source)';
}

class FirestoreSyncService implements SyncService {
  FirestoreSyncService({
    required RecipeDatabase db,
    required this._settings,
    required this._auth,
    Clock? clock,
    SyncRemote? Function()? remote,
    SyncScheduler? scheduler,
    bool observeAuth = true,
    LocalPhotoMemory? photoMemory,
    StateFlow<String?>? syncUser,
    StateFlow<String?>? family,
    StateFlow<bool>? personal,
  })  : _db = db,
        _family = family,
        _personal = personal,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _remoteOf = remote,
        _scheduler = scheduler ?? const NoSyncScheduler(),
        _photoMemory = photoMemory ?? LocalPhotoMemory(null),
        _store = LocalSyncStore(db) {
    _outboxDao = db.syncOutboxDao();
    _outbox = SyncOutboxWriter(db, () => _uid.value, _clock);
    _subs.add(_uid.stream.listen(_followCount));
    if (observeAuth) {
      String? last;
      bool first = true;
      // Todd's change (1.0.27): with [syncUser] (CloudSyncGate.effectiveUid) sync follows the account allowed to sync,
      // which reads null (= signed out for sync: nothing pulled, pushed or deleted) for an account without a pack.
      final Stream<String?> users = syncUser?.stream ?? _auth.signedInUser.stream.map((AuthUser? u) => u?.uid);
      _subs.add(users.listen((String? u) {
        if (!first && u == last) return;
        first = false;
        last = u;
        unawaited(onUserChanged(u));
      }));
    }
    _observeAuth = observeAuth;
    // Family (2026-11-27): a change of route (joined, left, a pack made the family sync) re-reads the right copies.
    if (family != null) _subs.add(family.stream.skip(1).listen((_) => _routeChanged()));
    if (personal != null) _subs.add(personal.stream.skip(1).listen((_) => _routeChanged()));
  }

  /// Family (2026-11-27): the family whose plan and grocery list the tables hold (FamilyRoute.active), or null.
  final StateFlow<String?>? _family;

  /// Whether the person's OWN collections sync (their pack). False while only their family's plan and list do.
  final StateFlow<bool>? _personal;

  String? get _familyId => _family?.value;
  bool get _personalOn => _personal?.value ?? true;

  /// The collections to sync for [u] and where each lives now.
  List<(SyncCollection, String)> _routes(String u) {
    final String? fid = _familyId;
    return <(SyncCollection, String)>[
      for (final SyncCollection c in SyncCollection.values)
        if (fid != null && c.familyShared) (c, c.familyPath(fid)) else if (_personalOn) (c, c.path(u)),
    ];
  }

  void _routeChanged() {
    _detachListeners();
    _newest.clear();
    // The plan and list tables now hold another copy (or the person's own rows came or went): read them all again.
    _cursors.forgetAllNow();
    if (_uid.value == null) return;
    unawaited(enqueueUnsynced().then((_) {}, onError: (Object _) {}));
    if (_foreground) _attachListeners();
    _scheduler.schedule();
  }

  final RecipeDatabase _db;
  final SettingsStore _settings;
  final AuthService _auth;
  final Clock _clock;
  final SyncRemote? Function()? _remoteOf;
  final SyncScheduler _scheduler;
  final LocalPhotoMemory _photoMemory;
  final LocalSyncStore _store;
  late final SyncOutboxDao _outboxDao;
  late final SyncOutboxWriter _outbox;
  late final bool _observeAuth;

  /// Delta sync (1.0.36): how far each collection has been read into this database.
  late final SyncCursors _cursors = SyncCursors(_settings);

  /// Tests: the cursors.
  SyncCursors get cursors => _cursors;

  /// Bumped at every attach/detach, so a late snapshot of a closed listener never moves a cursor.
  int _listenGen = 0;

  /// Kotlin `by lazy`: created on first use, null when there is no Firebase here.
  late final SyncRemote? _remote = () {
    try {
      return _remoteOf?.call();
    } on Object {
      return null;
    }
  }();

  final MutableStateFlow<String?> _uid = MutableStateFlow<String?>(null);
  bool _syncing = false;
  SyncProblem? _problemValue;
  int _drainable = 0;
  final Mutex _userLock = Mutex();
  final Mutex _drainLock = Mutex();
  final Mutex _applyLock = Mutex();
  final List<ListenHandle> _listeners = <ListenHandle>[];
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  StreamSubscription<int>? _countSub;

  /// "path/doc" -> the latest change of the newest server copy applied; see [_applyInTransaction].
  final Map<String, int> _newest = <String, int>{};
  bool _foreground = false;

  /// The listeners only belong to this uid; a different sign-in re-attaches.
  String? _listeningFor;
  Future<void> Function(String uid)? _signedInHook;
  Future<void> Function(String uid)? _syncSucceededHook;

  final MutableStateFlow<SyncStatus> _status = MutableStateFlow<SyncStatus>(const SyncStatusSignedOut());

  @override
  late final StateFlow<SyncStatus> status = _status.asStateFlow();

  /// The signed-in uid as sync sees it (tests and the photo backup).
  String? get currentUid => _uid.value;

  set _problem(SyncProblem? p) {
    _problemValue = p;
    _publish();
  }

  SyncProblem? get _problem => _problemValue;

  void _publish() => _status.value = statusOf(_uid.value, _drainable, _syncing, _problemValue);

  /// Kotlin `drainableCount`: queued rows the signed-in uid can push, followed per uid (flatMapLatest).
  void _followCount(String? u) {
    unawaited(_countSub?.cancel());
    _countSub = null;
    _drainable = 0;
    _publish();
    if (u == null) return;
    _countSub = _outboxDao.observeCountFor(u).listen((int count) {
      if (_uid.value != u) return;
      _drainable = count;
      _publish();
      if (_observeAuth && count > 0 && _uid.value != null) _scheduler.schedule();
    }, onError: (Object _) {});
  }

  /// Stops following auth and the outbox count (tests' scope.cancel()).
  Future<void> dispose() async {
    _detachListeners();
    for (final StreamSubscription<Object?> s in _subs) {
      await s.cancel();
    }
    await _countSub?.cancel();
  }

  /// Runs after every sign-in, once that account's local data is in place (re-queue meal-train rows still waiting to
  /// sync). Setting it while someone is already signed in runs it at once.
  void setSignedInHook(Future<void> Function(String uid)? hook) {
    _signedInHook = hook;
    final String? u = _uid.value;
    if (u == null || hook == null) return;
    unawaited(_runHook(hook, u));
  }

  /// Phase 6 prep: runs after every pull or push that reached the server while [uid] was signed in and left nothing
  /// queued for [uid] (the first successful sync deletes databases/kotlin-backup). Never runs signed out.
  void setSyncSucceededHook(Future<void> Function(String uid)? hook) => _syncSucceededHook = hook;

  Future<void> _syncSucceeded(String u) async {
    final Future<void> Function(String uid)? hook = _syncSucceededHook;
    if (hook == null || _uid.value != u) return;
    try {
      if (await _outboxDao.countFor(u) > 0) return;
      await hook(u);
    } on Object {
      // A failed hook is tried again after the next successful sync.
    }
  }

  Future<void> _runHook(Future<void> Function(String uid) hook, String u) async {
    try {
      await hook(u);
    } on Exception {
      // Kotlin logs "sign-in hook failed".
    }
  }

  /// Sign-in / sign-out bookkeeping. Public for tests (with observeAuth = false).
  Future<void> onUserChanged(String? newUid) => _userLock.withLock(() async {
        final String? old = _uid.value;
        if (newUid == old) return;
        if (newUid == null || _remote == null) {
          _detachListeners();
          _uid.value = null;
          _problem = null;
          if (old != null) {
            // The account's own queued writes wait for its next sign-in. Untagged group writes were its writes.
            // Phase 6 prep: other accounts' parked writes are kept too (Kotlin deleted them here).
            await _outboxDao.tagUntagged(old);
          }
          return;
        }
        if (old != null) {
          _detachListeners();
          await _outboxDao.tagUntagged(old);
        }
        _newest.clear();
        await _cursors.load();
        await _switchLocalDataTo(newUid);
        _uid.value = newUid;
        _problem = null;
        await enqueueUnsynced();
        final Future<void> Function(String uid)? hook = _signedInHook;
        if (hook != null) await _runHook(hook, newUid);
        if (_foreground) _attachListeners();
        _scheduler.schedule();
      });

  /// Makes the phone's synced data [newUid]'s (Kotlin `switchLocalDataTo`).
  Future<void> _switchLocalDataTo(String newUid) async {
    final List<SyncOwnedEntity> neverSent = <SyncOwnedEntity>[];
    for (final OutboxDoc q in await _outboxDao.othersQueued(newUid)) {
      final SyncCollection? c = SyncCollection.fromPath(q.collection);
      final String? u = SyncCollection.uidOf(q.collection);
      if (c == null || u == null || await _outboxDao.isOwned(c.table, q.docId) > 0) continue;
      neverSent.add(SyncOwnedEntity(c.table + SyncOwnedEntity.neverSent, q.docId, u));
    }
    await _outboxDao.markOwned(neverSent);
    // Phase 6 prep, Fable-pass fix: other accounts' queued writes stay parked for them (Kotlin deleted them here,
    // losing A's unsent edits when B signed in). They are addressed to users/{A}/..., so nothing can send them into B.
    String? owner;
    try {
      owner = await _settings.syncOwnerUid();
    } on Exception {
      owner = null;
    }
    await _applyLock.withLock(() async {
      // Photo files stay on this phone and are not in the cloud: remember whose they are before the rows go.
      final List<(String, String, String?)> photos = <(String, String, String?)>[];
      for (final SyncOwnedEntity o in await _outboxDao.othersRows(SyncCollection.recipes.table, newUid)) {
        final LocalSyncRow? row = await _store.row(SyncCollection.recipes, o.docId);
        photos.add((o.uid, o.docId, row == null || row.deleted ? null : SyncMappers.photoOf(row.fields)));
      }
      _photoMemory.remember(photos);
      await _outboxDao.leaveCooksToOthers(newUid);
      await _outboxDao.deleteRecipesOwnedByOthers(newUid);
      await _outboxDao.deletePantryOwnedByOthers(newUid);
      await _outboxDao.deletePlanOwnedByOthers(newUid);
      await _outboxDao.deleteGroceryOwnedByOthers(newUid);
      await _outboxDao.forgetOwnersExcept(newUid);
      await _outboxDao.forgetNeverSent(newUid);
      await _outboxDao.claimCooks(newUid);
    });
    if (owner != newUid) {
      // Delta sync: the database no longer holds what the cursors describe (another account's rows just went).
      await _cursors.forgetAll();
      try {
        await _settings.setSyncOwnerUid(newUid);
      } on Exception {
        // Kotlin runCatching.
      }
    }
  }

  /// Uploads local rows changed while nobody was signed in: every row with pendingSync = 1 that has nothing queued
  /// yet, whole (every field, defaults included, minus photoRef, plus isDeleted), stamped with its own updatedAt.
  Future<int> enqueueUnsynced() async {
    final String? u = _uid.value;
    if (u == null) return 0;
    int n = 0;
    for (final (SyncCollection c, String path) in _routes(u)) {
      final Set<String> queued = await _store.outboxDocIds(path);
      final Set<String> foreign = <String>{
        ...await _outboxDao.ownedByOthers(c.table, u),
        ...await _outboxDao.ownedByOthers(c.table + SyncOwnedEntity.neverSent, u),
      };
      for (final (String id, LocalSyncRow row) in await _store.pendingRows(c)) {
        if (queued.contains(id) || foreign.contains(id)) continue;
        final Map<String, JsonElement> fields = <String, JsonElement>{
          for (final MapEntry<String, JsonElement> e in row.fields.entries)
            if (e.key != SyncMappers.photoRef) e.key: e.value,
          FieldMerge.deleted: JsonPrimitive(row.deleted),
        };
        await _outbox.enqueue(path, id, fields, row.updatedAt);
        n++;
      }
    }
    return n;
  }

  @override
  void start() {
    _foreground = true;
    if (_uid.value != null) _attachListeners();
  }

  @override
  void stop() {
    _foreground = false;
    _detachListeners();
  }

  /// Settings "Sync now": re-offers rows whose writes were given up on, pushes, pulls, and re-attaches listeners.
  @override
  Future<bool> syncNow() async {
    await enqueueUnsynced();
    final bool pushed = await drainOnce();
    final bool pulled = await pullAll();
    if (pulled && _foreground) _attachListeners();
    return pulled && pushed;
  }

  /// Pushes everything this account has queued, oldest first, each document in its own per-field LWW transaction,
  /// then applies the merged result locally. True when nothing is left for this account (or nobody is signed in).
  Future<bool> drainOnce() async {
    String? pushedFor;
    final bool ok = await _drainLock.withLock(() async {
        final String? u = _uid.value;
        if (u == null) return true;
        final SyncRemote? r = _remote;
        if (r == null) return false;
        if (await _outboxDao.countFor(u) == 0) {
          _clearProblem(SyncProblemSource.push);
          return true;
        }
        _syncing = true;
        _publish();
        bool parkedAny = false;
        try {
          final Set<(String, String)> parked = <(String, String)>{};
          int after = 0;
          while (true) {
            final List<SyncOutboxEntity> rows = await _outboxDao.nextAfter(after, _batch);
            if (rows.isEmpty) break;
            after = rows.last.id;
            final Map<(String, String), List<SyncOutboxEntity>> groups = <(String, String), List<SyncOutboxEntity>>{};
            for (final SyncOutboxEntity row in rows) {
              (groups[(row.collection, row.docId)] ??= <SyncOutboxEntity>[]).add(row);
            }
            for (final MapEntry<(String, String), List<SyncOutboxEntity>> g in groups.entries) {
              final (String collection, String docId) = g.key;
              final List<SyncOutboxEntity> group = g.value;
              final String? owner = SyncCollection.uidOf(collection);
              // Phase 6 prep: another account's writes are parked until it signs in again (Kotlin deleted them).
              if (owner != null && owner != u) continue;
              // Family (2026-11-27): only the family's plan and list sync for someone without a pack of their own;
              // their own writes wait in the outbox (sent once they have one, exactly as without a family).
              if (owner != null && !_personalOn) {
                parked.add(g.key);
                continue;
              }
              // Family (2026-11-27): writes for a family this phone no longer routes (left it) can't go anywhere.
              final String? fam = SyncCollection.familyOf(collection);
              if (fam != null && fam != _familyId) {
                await _outboxDao.delete(<int>[for (final SyncOutboxEntity e in group) if (e.writerUid == null || e.writerUid == u) e.id]);
                continue;
              }
              final List<SyncOutboxEntity> mine = owner != null
                  ? group
                  : <SyncOutboxEntity>[
                      for (final SyncOutboxEntity e in group)
                        if (e.writerUid == null || e.writerUid == u) e,
                    ];
              if (mine.isEmpty || parked.contains(g.key)) continue;
              // Writes queued by 0.2.10 or older may still carry a photo path of this phone.
              final StampedDoc local = FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[
                for (final SyncOutboxEntity e in mine)
                  (SyncMappers.withoutLocalPhoto(collection, LocalSyncStore.parseFields(e.fieldsJson)), e.createdAt),
              ]);
              final List<int> ids = <int>[for (final SyncOutboxEntity e in mine) e.id];
              if (local.isEmpty) {
                await _outboxDao.delete(ids);
                continue;
              }
              final StampedDoc merged;
              try {
                merged = await r.push(collection, docId, local);
              } on Object catch (e) {
                _problem = _problemFor(r, e, SyncProblemSource.push);
                if (!r.isNonTransient(e)) return false; // will retry
                parked.add(g.key);
                parkedAny = true;
                await _park(mine);
                continue;
              }
              await _outboxDao.delete(ids);
              await applyRemote(collection, docId, merged);
              await _settleMealTrainRow(collection, docId, mine);
            }
          }
          if (!parkedAny) {
            _problem = null;
            await _settings.setLastSyncAt(_clock());
          }
          if (!parkedAny) pushedFor = u;
          return !parkedAny;
        } finally {
          _syncing = false;
          _publish();
        }
      });
    final String? done = pushedFor;
    if (done != null) await _syncSucceeded(done);
    return ok;
  }

  Future<void> _park(List<SyncOutboxEntity> rows) async {
    final List<SyncOutboxEntity> drop = <SyncOutboxEntity>[
      for (final SyncOutboxEntity e in rows)
        if (e.attempts + 1 >= maxAttempts) e,
    ];
    for (final SyncOutboxEntity e in rows) {
      if (e.attempts + 1 < maxAttempts) await _outboxDao.markAttempt(e.id);
    }
    if (drop.isEmpty) return;
    await _outboxDao.delete(<int>[for (final SyncOutboxEntity e in drop) e.id]);
    // The row is offered again whole, but never with its photoRef: photo backup has to send that one again.
    for (final SyncOutboxEntity row in drop) {
      final JsonElement? refEl = LocalSyncStore.parseFields(row.fieldsJson)[SyncMappers.photoRef];
      final String? ref = refEl is JsonPrimitive ? refEl.contentOrNull : null;
      if (ref == null) continue;
      if (SyncCollection.fromPath(row.collection) == SyncCollection.recipes) {
        await RecipeRepository(_db, _clock).photoRefNotSent(row.docId, ref);
      } else if (row.collection.endsWith('/cooks')) {
        await _db.cookLogDao().dropRefWithPhoto(row.docId, ref);
      }
    }
  }

  /// A pushed meal train / slot with nothing else queued is synced: it is not re-queued at the next sign-in.
  Future<void> _settleMealTrainRow(String collection, String docId, List<SyncOutboxEntity> pushed) async {
    final List<String> parts = collection.split('/');
    if (parts.length < 3 || parts[0] != 'groups' || parts[2] != 'mealTrains') return;
    if (await _outboxDao.countForDoc(collection, docId) > 0) return;
    int upTo = pushed.first.createdAt;
    for (final SyncOutboxEntity e in pushed) {
      if (e.createdAt > upTo) upTo = e.createdAt;
    }
    if (parts.length == 3) {
      await _db.mealTrainsDao().markTrainSynced(docId, upTo);
    } else if (parts.length == 5 && parts[4] == 'slots') {
      await _db.mealTrainsDao().markSlotSynced(docId, upTo);
    }
  }

  /// One full read of the user's collections. [serverOnly] = fail when offline instead of answering from the cache.
  Future<bool> pullAll({bool serverOnly = false}) async {
    final String? u = _uid.value;
    if (u == null) return true;
    final SyncRemote? r = _remote;
    if (r == null) return false;
    try {
      for (final (SyncCollection _, String path) in _routes(u)) {
        final List<RemoteDoc> docs = serverOnly ? await r.fetchFromServer(path) : await r.fetch(path);
        final Object? failed = await _applyAll(path, docs);
        if (failed != null) throw failed;
      }
      _clearProblem(SyncProblemSource.pull);
      // Only a server read proves the account reached the cloud (a plain fetch may answer from the cache offline).
      if (serverOnly) await _syncSucceeded(u);
      return true;
    } on Object catch (e) {
      _problem = _problemFor(r, e, SyncProblemSource.pull);
      return false;
    }
  }

  /// Brings in the account's data as the server has it now, for [forUid] only; false = couldn't (offline, switched).
  Future<bool> pullFresh(String forUid) async =>
      _uid.value == forUid && _remote != null && await pullAll(serverOnly: true) && _uid.value == forUid;

  /// Another of the account's own collections (photo backup's cook docs); null = not readable now.
  Future<List<RemoteDoc>?> fetchOwn(String forUid, String segment) async {
    final SyncRemote? r = _remote;
    if (r == null || _uid.value != forUid) return null;
    try {
      return await r.fetchFromServer('users/$forUid/$segment');
    } on Object {
      return null;
    }
  }

  /// First run while signed in: makes [forUid] the synced account and reads its data from the server. False = couldn't
  /// tell (offline, refused, timed out, Firebase unavailable).
  Future<bool> pullBeforeSeeding(String forUid, {int timeoutMs = seedPullTimeoutMs}) async {
    if (_remote == null) return false;
    await onUserChanged(forUid);
    if (_uid.value != forUid) return false;
    try {
      return await pullAll(serverOnly: true).timeout(Duration(milliseconds: timeoutMs));
    } on TimeoutException {
      return false;
    }
  }

  /// Merges a server document into the database: per field the newer of the server value and anything still queued
  /// locally. Only the four `users/{uid}/...` collections are applied.
  Future<void> applyRemote(String collectionPath, String docId, StampedDoc remoteDoc) =>
      _applyLock.withLock(() => _db.withTransaction(() => _applyInTransaction(collectionPath, docId, remoteDoc)));

  /// [applyRemote] for a whole snapshot, [_applyBatch] documents to a transaction. A batch that fails is applied one
  /// document at a time; the first failure is returned.
  Future<Object?> _applyAll(String collectionPath, List<RemoteDoc> docs) async {
    Object? failed;
    for (int i = 0; i < docs.length; i += _applyBatch) {
      final List<RemoteDoc> batch = docs.sublist(i, i + _applyBatch > docs.length ? docs.length : i + _applyBatch);
      try {
        await _applyLock.withLock(() => _db.withTransaction(() async {
              for (final RemoteDoc d in batch) {
                await _applyInTransaction(collectionPath, d.id, d.doc);
              }
            }));
      } on Object {
        for (final RemoteDoc d in batch) {
          try {
            await applyRemote(collectionPath, d.id, d.doc);
          } on Object catch (e) {
            failed ??= e;
          }
        }
      }
    }
    return failed;
  }

  /// Read, merge and write as one step: a local edit can't land between the read and the write and be overwritten.
  Future<void> _applyInTransaction(String collectionPath, String docId, StampedDoc remoteDoc) async {
    final SyncCollection? c = SyncCollection.fromPath(collectionPath);
    if (c == null) return;
    String? owner = SyncCollection.uidOf(collectionPath);
    // Family (2026-11-27): the tables hold ONE copy of the plan and the list: the routed family's, or the person's own.
    final String? fam = SyncCollection.familyOf(collectionPath);
    if (fam != null) {
      if (fam != _familyId) return;
      owner = _uid.value;
    } else if (c.familyShared && _familyId != null) {
      return; // the person's own copy, waiting in the stash while the tables hold the family's
    }
    if (owner == null) return;
    // A copy read earlier can come up after a newer one: a document's latest change only ever moves forward.
    final int change = remoteDoc.lastChange;
    final String key = '$collectionPath/$docId';
    if (change < (_newest[key] ?? 0)) return;
    _newest[key] = change;
    final List<(Map<String, JsonElement>, int)> pending = await _store.outboxFor(collectionPath, docId);
    final StampedDoc merged = FieldMerge.merge(remoteDoc, FieldMerge.coalesce(pending));
    final LocalSyncRow? local = await _store.row(c, docId);
    final Map<String, JsonElement> plain = <String, JsonElement>{
      for (final MapEntry<String, JsonElement> e
          in FieldMerge.applyTo(local?.fields ?? const <String, JsonElement>{}, merged).content.entries)
        if (e.key != FieldMerge.deleted) e.key: e.value,
    };
    final Map<String, JsonElement> overlaid;
    if (c == SyncCollection.recipes) {
      Map<String, JsonElement>? here;
      if (local == null) {
        final String? remembered = _photoMemory.recall(owner, docId);
        here = remembered == null ? null : <String, JsonElement>{'photo': JsonPrimitive(remembered)};
      } else {
        here = local.fields;
      }
      overlaid = SyncMappers.keepPhoto(here, plain);
    } else {
      overlaid = plain;
    }
    final Map<String, JsonElement>? normalized = SyncMappers.normalize(c, docId, overlaid);
    if (normalized == null) return; // incomplete / foreign data
    final bool deleted = merged.isDeleted;
    if (local != null && local.deleted == deleted && SyncMappers.alreadyHere(local.fields, normalized)) {
      if (pending.isEmpty && local.pendingSync) await _store.markSynced(c, docId);
      await _markOwned(c, docId, owner);
      return;
    }
    if (local == null && deleted) return; // never seen here and already deleted: nothing to show
    final int localAt = local?.updatedAt ?? 0;
    final int updatedAt = localAt > merged.lastChange ? localAt : merged.lastChange;
    if (await _store.write(c, docId, normalized,
        deleted: deleted, updatedAt: updatedAt, pendingSync: pending.isNotEmpty)) {
      await _markOwned(c, docId, owner);
    }
  }

  Future<void> _markOwned(SyncCollection c, String docId, String owner) =>
      _outboxDao.markOwned(<SyncOwnedEntity>[SyncOwnedEntity(c.table, docId, owner)]);

  void _attachListeners() {
    final String? u = _uid.value;
    if (u == null) return;
    final SyncRemote? r = _remote;
    if (r == null) return;
    final String key = '$u|${_familyId ?? ''}|$_personalOn';
    if (_listeningFor == key && _listeners.isNotEmpty) return;
    _closeAll();
    _listeningFor = key;
    final int gen = _listenGen;
    for (final (SyncCollection _, String path) in _routes(u)) {
      final SyncReadPlan plan = _cursors.plan(path, _clock());
      final int startedAt = _clock();
      // The applies this listener started; a cursor moves only once all of them succeeded.
      final List<Future<Object?>> applying = <Future<Object?>>[];
      bool fullApplied = false;
      // One failed apply stops this listener moving the cursor at all (a later success must not skip past it).
      bool failedOnce = false;
      _listeners.add(r.listen(
        path,
        sinceMicros: plan.sinceMicros,
        onDocs: (List<RemoteDoc> docs) {
          final Future<Object?> f = _applyAll(path, docs).then((Object? failed) => failed, onError: (Object e) => e);
          applying.add(f);
          unawaited(f);
        },
        onServerSnapshot: (int? maxModified) {
          final List<Future<Object?>> waitFor = List<Future<Object?>>.of(applying);
          applying.clear();
          unawaited(Future.wait(waitFor).then((List<Object?> results) async {
            if (results.any((Object? f) => f != null)) failedOnce = true;
            if (failedOnce || gen != _listenGen || _uid.value != u) return;
            // The first server snapshot of a full read holds every document: the daily check is done.
            final bool markFull = plan.isFull && !fullApplied;
            fullApplied = true;
            await _cursors.advance(path, maxModified, fullAtMillis: markFull ? startedAt : null);
          }, onError: (Object _) {}));
        },
        onError: (Object e) {
          _problem = _problemFor(r, e, SyncProblemSource.listen);
          // A listener that reported an error is dead: drop them all so the next start()/syncNow re-attaches.
          _detachListeners();
        },
        onReady: () {
          _clearProblem(SyncProblemSource.listen);
          // A snapshot from the server (not the cache alone) is a successful sync too.
          unawaited(_syncSucceeded(u));
        },
      ));
    }
  }

  void _closeAll() {
    _listenGen++;
    for (final ListenHandle l in List<ListenHandle>.of(_listeners)) {
      try {
        l.close();
      } on Object {
        // Kotlin runCatching.
      }
    }
    _listeners.clear();
  }

  void _detachListeners() {
    _closeAll();
    _listeningFor = null;
  }

  /// Clears the current problem when a later success of [by] proves it stale (reads never clear a push refusal).
  void _clearProblem(SyncProblemSource by) {
    final SyncProblem? p = _problem;
    if (p == null) return;
    final bool stale = by == SyncProblemSource.push || p.source != SyncProblemSource.push;
    if (stale) _problem = null;
  }

  /// Local data wipe: stops listeners and the scheduled drain, then runs [block] holding the drain and apply locks,
  /// so no push or remote apply can write into the database while it is being cleared.
  Future<T> haltForWipe<T>(Future<T> Function() block) {
    _foreground = false;
    _detachListeners();
    _scheduler.cancel();
    _cursors.forgetAllNow();
    return _drainLock.withLock(() => _applyLock.withLock(() {
          _newest.clear();
          return block();
        }));
  }

  /// Until firestore.rules allow it every read/write is PERMISSION_DENIED: say so calmly instead of "error".
  SyncProblem _problemFor(SyncRemote r, Object e, SyncProblemSource source) => r.isPermissionDenied(e)
      ? SyncProblem(transient: false, message: waitingForRules, source: source)
      : SyncProblem(transient: r.isTransient(e), message: "Couldn't sync yet", source: source);

  static const int _batch = 200;

  /// Small enough that a tap never waits long for its turn to write.
  static const int _applyBatch = 50;

  /// Refusals of one queued document before its writes are dropped.
  static const int maxAttempts = 5;
  static const int seedPullTimeoutMs = 8000;

  /// Shown in Settings while the server refuses sync. Changes stay queued on the phone.
  static const String waitingForRules = 'Waiting for server rules. Your changes are saved on this phone and will sync.';

  /// A push problem is stale once nothing is left to push.
  static SyncStatus statusOf(String? uid, int pending, bool syncing, SyncProblem? problem) {
    final SyncProblem? p = problem != null && problem.source == SyncProblemSource.push && pending == 0 ? null : problem;
    if (uid == null) return const SyncStatusSignedOut();
    if (syncing) return const SyncStatusSyncing();
    if (p != null && p.transient) return const SyncStatusOffline();
    if (p != null) return SyncStatusError(p.message);
    if (pending > 0) return SyncStatusPending(pending);
    return const SyncStatusIdle();
  }
}
