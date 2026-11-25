// Port of core/data/MealTrainRepository.kt: meal trains over the meal_trains / meal_train_slots tables. The database
// is the truth; it works signed out and offline. When someone is signed in AND the train's group is a shared
// (Firestore) group, every write also queues merge writes in sync_outbox (Firestore layout in the Kotlin file's
// header; the rules read it). The local stub groups (ids starting "group-") stay on the phone.
//
// Names: Kotlin's `mealtrain.MealSlot` is [MealTrainSlot] (PORTING.md). fieldsJson is kotlinx's JsonObject text.
import '../domain/cloud_contracts.dart';
import '../domain/kotlin_compat.dart';
import '../domain/kotlinx_json.dart';
import '../domain/mealtrain/meal_train.dart';
import '../domain/misc.dart';
import 'database/recipe_database.dart';
import 'sync_outbox_writer.dart';

class MealTrainRepository {
  MealTrainRepository(this._db, this._clock, this._auth, {bool Function(String groupId)? isSharedGroup})
      : _isSharedGroup = isSharedGroup ?? ((String it) => !it.startsWith(localGroupPrefix));

  final RecipeDatabase _db;
  final Clock _clock;
  final AuthService _auth;
  final bool Function(String groupId) _isSharedGroup;
  final Mutex _writeLock = Mutex();

  MealTrainDao get _dao => _db.mealTrainsDao();

  SyncOutboxDao get _outbox => _db.syncOutboxDao();

  /// The signed-out user.
  static const String localUid = 'local-me';
  static const String localName = 'You';

  /// Local stub groups (BoxRepository) are not in Firestore yet.
  static const String localGroupPrefix = 'group-';
  static const String privateDoc = 'details';

  static String trainCollection(String groupId) => 'groups/$groupId/mealTrains';

  String currentUid() => _auth.signedInUser.value?.uid ?? localUid;

  /// Every uid that means "me" on this phone: the signed-in uid and the signed-out placeholder.
  Set<String> myIds() => <String>{localUid, ?_auth.signedInUser.value?.uid};

  String currentName() {
    final AuthUser? u = _auth.signedInUser.value;
    if (u == null) return localName;
    final String? display = u.displayName;
    if (display != null && display.kotlinIsNotBlank) return display;
    final String? local = u.email?.substringBefore('@');
    if (local != null && local.kotlinIsNotBlank) return local;
    return localName;
  }

  Stream<List<MealTrain>> observeAll() =>
      _dao.observeAll().map((List<MealTrainEntity> l) => l.map(_trainModel).toList());

  Stream<List<MealTrain>> observeForGroup(String groupId) =>
      _dao.observeForGroup(groupId).map((List<MealTrainEntity> l) => l.map(_trainModel).toList());

  Stream<MealTrain?> observe(String id) => _dao.observe(id).map((MealTrainEntity? e) => e == null ? null : _trainModel(e));

  Stream<List<MealTrainSlot>> observeSlots(String trainId) =>
      _dao.observeSlots(trainId).map((List<MealTrainSlotEntity> l) => l.map(_slotModel).toList());

  Future<MealTrain?> get(String id) async {
    final MealTrainEntity? e = await _dao.get(id);
    return e == null ? null : _trainModel(e);
  }

  Future<List<MealTrainSlot>> slots(String trainId) async => (await _dao.slots(trainId)).map(_slotModel).toList();

  /// May the current user see [train]'s address / drop-off details? Mirrors the Firestore rule.
  bool canSeePrivate(MealTrain train, List<MealTrainSlot> slots) =>
      myIds().any((String it) => MealTrainLogic.canSeePrivateDetails(train, slots, it));

  /// Start a train organised by the current user, with one open slot per day in [days] (days outside the range are
  /// dropped). Returns the new train id.
  Future<String> create(MealTrain draft, Iterable<LocalDate> days) => _writeLock.withLock(() async {
        final int now = _clock();
        final String id = draft.id.kotlinIsBlank ? Ids.newId() : draft.id;
        final List<LocalDate> wanted = sortedNatural(<LocalDate>{
          for (final LocalDate it in days)
            if (!it.isBefore(draft.start) && !it.isAfter(draft.end)) it,
        }.toList());
        final MealTrain train = draft.copyWith(
          id: id,
          organizerUid: currentUid(),
          daysNeededMask: wanted.isEmpty ? draft.daysNeededMask : MealTrainLogic.maskOf(wanted),
          createdAt: now,
          updatedAt: now,
        );
        final List<MealTrainSlot> slots = <MealTrainSlot>[
          for (final LocalDate it in wanted) MealTrainSlot('$id-${it.toEpochDay()}', id, it, updatedAt: now),
        ];
        final bool sync = _shouldSync(train.groupId);
        await _dao.upsert(_trainEntity(train, pendingSync: sync));
        await _dao.upsertSlots(<MealTrainSlotEntity>[for (final MealTrainSlot s in slots) _slotEntity(s, pendingSync: sync)]);
        if (sync) {
          await _enqueueTrain(train, now);
          for (final MealTrainSlot s in slots) {
            await _enqueueSlot(train, s, deleted: false);
          }
        }
        return id;
      });

  /// Claim [day] for the current user. The rules are [MealTrainLogic.claim]'s; reading and writing happen under one
  /// lock so two taps can't both win.
  Future<ClaimResult> claim(String trainId, LocalDate day, String dishTitle, ClaimKind kind,
          {String? recipeId, String? note}) =>
      _writeLock.withLock(() async {
        final MealTrainEntity? te = await _dao.get(trainId);
        if (te == null) return const ClaimResultNotNeeded();
        final MealTrain train = _trainModel(te);
        final List<MealTrainSlot> slots = (await _dao.slots(trainId)).map(_slotModel).toList();
        final int now = _clock();
        final Claim volunteer = Claim(currentUid(), currentName(), dishTitle,
            kind: kind, recipeId: recipeId, note: note != null && note.kotlinIsNotBlank ? note : null);
        final LocalDate today = LocalDate.fromDateTime(DateTime.fromMillisecondsSinceEpoch(now));
        final ClaimResult result = MealTrainLogic.claim(train, slots, day, volunteer, now: now, today: today);
        if (result is ClaimResultClaimed) {
          final bool sync = _shouldSync(train.groupId);
          await _dao.upsertSlots(<MealTrainSlotEntity>[_slotEntity(result.slot, pendingSync: sync)]);
          if (sync) {
            await _enqueueSlot(train, result.slot, deleted: false);
            await _enqueueClaimIndex(
                train, <MealTrainSlot>[for (final MealTrainSlot s in slots) if (s.day != day) s, result.slot], now);
          }
        }
        return result;
      });

  /// Give a claimed day back. Only the volunteer or the organiser may. Returns false when not allowed.
  Future<bool> unclaim(String trainId, LocalDate day) => _writeLock.withLock(() async {
        final MealTrainEntity? te = await _dao.get(trainId);
        if (te == null) return false;
        final MealTrain train = _trainModel(te);
        final List<MealTrainSlot> slots = (await _dao.slots(trainId)).map(_slotModel).toList();
        final MealTrainSlot? slot = slots.where((MealTrainSlot it) => it.day == day).firstOrNull;
        if (slot == null) return false;
        if (!myIds().any((String it) => MealTrainLogic.canUnclaim(train, slot, it))) return false;
        final int now = _clock();
        final MealTrainSlot freed = slot.copyWith(claim: null, updatedAt: now);
        final bool sync = _shouldSync(train.groupId);
        await _dao.upsertSlots(<MealTrainSlotEntity>[_slotEntity(freed, pendingSync: sync)]);
        if (sync) {
          await _enqueueSlot(train, freed, deleted: false);
          await _enqueueClaimIndex(
              train, <MealTrainSlot>[for (final MealTrainSlot s in slots) if (s.day != day) s, freed], now,
              uid: slot.claim?.volunteerUid);
        }
        return true;
      });

  /// Phase 5e, Fable-pass fix (Kotlin's "Edit details" had no form): the organiser changes the train's details, its
  /// dates and its meal days. The slot rule: a claimed day still in [days] (inside the new range) is kept as it is; an
  /// unclaimed day no longer wanted is removed; a new day gets an open slot. A claimed day that would go is never
  /// removed silently: without [releaseClaimed] nothing is written and the answer lists those days so the screen can
  /// ask; with it they are freed and removed (their volunteers' claim index then points at a removed day, which grants
  /// nothing: the rules check the slot itself). Uses the same outbox writes as create / unclaim / delete: removed
  /// slots first (an update of an existing day, allowed for the organiser), then the train (its new range), then the
  /// new days (created inside that range, as the rules ask).
  Future<EditTrainResult> updateDetails(String trainId, MealTrain edited, Iterable<LocalDate> days,
          {bool releaseClaimed = false}) =>
      _writeLock.withLock(() async {
        final MealTrainEntity? te = await _dao.get(trainId);
        if (te == null) return const EditTrainMissing();
        final MealTrain before = _trainModel(te);
        if (!myIds().contains(before.organizerUid)) return const EditTrainNotAllowed();
        if (edited.recipientName.kotlinIsBlank) return const EditTrainNoName();
        final Set<LocalDate> wanted = <LocalDate>{
          for (final LocalDate d in days)
            if (!d.isBefore(edited.start) && !d.isAfter(edited.end)) d,
        };
        if (wanted.isEmpty || edited.end.isBefore(edited.start)) return const EditTrainNoDays();
        final List<MealTrainSlot> slots = (await _dao.slots(trainId)).map(_slotModel).toList();
        final List<MealTrainSlot> claimedGoing = <MealTrainSlot>[
          for (final MealTrainSlot s in slots)
            if (s.claim != null && !wanted.contains(s.day)) s,
        ];
        if (claimedGoing.isNotEmpty && !releaseClaimed) return EditTrainNeedsConfirm(claimedGoing);
        final int now = _clock();
        final MealTrain train = before.copyWith(
          recipientName: edited.recipientName.kotlinTrim(),
          start: edited.start,
          end: edited.end,
          daysNeededMask: MealTrainLogic.maskOf(wanted),
          takeoutOk: edited.takeoutOk,
          householdSize: edited.householdSize,
          allergies: edited.allergies,
          address: edited.address,
          dropoffWindow: edited.dropoffWindow,
          dropoffNotes: edited.dropoffNotes,
          updatedAt: now,
        );
        final Set<LocalDate> have = <LocalDate>{for (final MealTrainSlot s in slots) s.day};
        final List<MealTrainSlot> removed = <MealTrainSlot>[
          for (final MealTrainSlot s in slots)
            if (!wanted.contains(s.day)) s.copyWith(claim: null, updatedAt: now),
        ];
        final List<MealTrainSlot> added = <MealTrainSlot>[
          for (final LocalDate d in sortedNatural(wanted.toList()))
            if (!have.contains(d)) MealTrainSlot('$trainId-${d.toEpochDay()}', trainId, d, updatedAt: now),
        ];
        final bool sync = _shouldSync(train.groupId);
        if (removed.isNotEmpty) {
          await _dao.upsertSlots(<MealTrainSlotEntity>[for (final MealTrainSlot s in removed) _slotEntity(s, pendingSync: sync)]);
          for (final MealTrainSlot s in removed) {
            await _dao.softDeleteSlot(s.id, now);
          }
        }
        await _dao.upsert(_trainEntity(train, pendingSync: sync));
        await _dao.upsertSlots(<MealTrainSlotEntity>[for (final MealTrainSlot s in added) _slotEntity(s, pendingSync: sync)]);
        if (sync) {
          for (final MealTrainSlot s in removed) {
            await _enqueueSlot(train, s, deleted: true);
          }
          await _enqueueTrain(train, now);
          for (final MealTrainSlot s in added) {
            await _enqueueSlot(train, s, deleted: false);
          }
        }
        return EditTrainSaved(<String>[for (final MealTrainSlot s in removed) s.id]);
      });

  /// Organiser only: remove the train.
  Future<bool> delete(String trainId) => _writeLock.withLock(() async {
        final MealTrainEntity? te = await _dao.get(trainId);
        if (te == null) return false;
        final MealTrain train = _trainModel(te);
        if (!myIds().contains(train.organizerUid)) return false;
        final int now = _clock();
        await _dao.softDelete(trainId, now);
        if (_shouldSync(train.groupId)) {
          await _outbox.enqueue(SyncOutboxEntity(
              collection: trainCollection(train.groupId),
              docId: trainId,
              fieldsJson: _obj(<String, JsonElement>{'isDeleted': JsonPrimitive(true), 'updatedAt': JsonPrimitive(now)}),
              createdAt: now,
              writerUid: _auth.signedInUser.value?.uid));
        }
        return true;
      });

  /// After [uid] signs in: queues again every meal-train row still waiting to sync that this account wrote and that
  /// has nothing queued, stamped with the row's own updatedAt. Returns the count.
  Future<int> requeuePending(String uid) => _writeLock.withLock(() async {
        if (_auth.signedInUser.value?.uid != uid) return 0;
        int n = 0;
        for (final MealTrainEntity e in await _dao.pendingTrains()) {
          if (!_isSharedGroup(e.groupId) || _remoteUid(e.organizerUid) != uid) continue;
          final String path = trainCollection(e.groupId);
          if (await _outbox.countForDoc(path, e.id) > 0) continue;
          if (e.isDeleted) {
            await _outbox.enqueue(SyncOutboxEntity(
                collection: path,
                docId: e.id,
                fieldsJson:
                    _obj(<String, JsonElement>{'isDeleted': JsonPrimitive(true), 'updatedAt': JsonPrimitive(e.updatedAt)}),
                createdAt: e.updatedAt,
                writerUid: uid));
          } else {
            await _enqueueTrain(_trainModel(e), e.updatedAt);
          }
          n++;
        }
        final Map<String, MealTrain> claimedIn = <String, MealTrain>{};
        for (final MealTrainSlotEntity s in await _dao.pendingSlots()) {
          final MealTrainEntity? te = await _dao.getIncludingDeleted(s.trainId);
          if (te == null) continue;
          if (!_isSharedGroup(te.groupId)) continue;
          final bool mineAsOrganizer = _remoteUid(te.organizerUid) == uid;
          final bool mineAsVolunteer = s.volunteerUid != null && _remoteUid(s.volunteerUid) == uid;
          if (!mineAsOrganizer && !mineAsVolunteer) continue;
          final MealTrain train = _trainModel(te);
          if (await _outbox.countForDoc('${trainCollection(train.groupId)}/${train.id}/slots', s.id) > 0) continue;
          await _enqueueSlot(train, _slotModel(s), deleted: s.isDeleted);
          if (mineAsVolunteer && !s.isDeleted) claimedIn[train.id] = train;
          n++;
        }
        for (final MealTrain train in claimedIn.values) {
          final List<MealTrainSlot> slots = (await _dao.slots(train.id)).map(_slotModel).toList();
          final int at = slots.isEmpty
              ? _clock()
              : slots.map((MealTrainSlot it) => it.updatedAt).reduce((int a, int b) => a > b ? a : b);
          await _enqueueClaimIndex(train, slots, at);
        }
        return n;
      });

  // ---- sync ----

  bool _shouldSync(String groupId) => _auth.signedInUser.value != null && _isSharedGroup(groupId);

  String? _remoteUid(String? uid) => uid == localUid ? (_auth.signedInUser.value?.uid ?? uid) : uid;

  Future<void> _enqueueTrain(MealTrain train, int now) async {
    final String public = _obj(<String, JsonElement>{
      'groupId': JsonPrimitive(train.groupId),
      'organizerUid': JsonPrimitive(_remoteUid(train.organizerUid)),
      'recipientName': JsonPrimitive(train.recipientName),
      'householdSize': JsonPrimitive(train.householdSize),
      'allergies': JsonPrimitive(train.allergies),
      'startEpochDay': JsonPrimitive(train.start.toEpochDay()),
      'endEpochDay': JsonPrimitive(train.end.toEpochDay()),
      'daysNeededMask': JsonPrimitive(train.daysNeededMask),
      'takeoutOk': JsonPrimitive(train.takeoutOk),
      'createdAt': JsonPrimitive(train.createdAt),
      'updatedAt': JsonPrimitive(train.updatedAt),
      'isDeleted': JsonPrimitive(false),
    });
    await _outbox.enqueue(SyncOutboxEntity(
        collection: trainCollection(train.groupId),
        docId: train.id,
        fieldsJson: public,
        createdAt: now,
        writerUid: _auth.signedInUser.value?.uid));
    final String private = _obj(<String, JsonElement>{
      'address': JsonPrimitive(train.address),
      'dropoffWindow': JsonPrimitive(train.dropoffWindow),
      'dropoffNotes': JsonPrimitive(train.dropoffNotes),
      'updatedAt': JsonPrimitive(train.updatedAt),
    });
    await _outbox.enqueue(SyncOutboxEntity(
        collection: '${trainCollection(train.groupId)}/${train.id}/private',
        docId: privateDoc,
        fieldsJson: private,
        createdAt: now,
        writerUid: _auth.signedInUser.value?.uid));
  }

  Future<void> _enqueueSlot(MealTrain train, MealTrainSlot slot, {required bool deleted}) async {
    final Claim? c = slot.claim;
    final String fields = _obj(<String, JsonElement>{
      'trainId': JsonPrimitive(train.id),
      'epochDay': JsonPrimitive(slot.day.toEpochDay()),
      'volunteerUid': JsonPrimitive(_remoteUid(c?.volunteerUid)),
      'volunteerName': JsonPrimitive(c?.volunteerName),
      'dishTitle': JsonPrimitive(c?.dishTitle),
      'recipeId': JsonPrimitive(c?.recipeId),
      'takeout': JsonPrimitive(c?.kind == ClaimKind.takeout),
      'note': JsonPrimitive(c?.note),
      'updatedAt': JsonPrimitive(slot.updatedAt),
      'isDeleted': JsonPrimitive(deleted),
    });
    await _outbox.enqueue(SyncOutboxEntity(
        collection: '${trainCollection(train.groupId)}/${train.id}/slots',
        docId: slot.id,
        fieldsJson: fields,
        createdAt: slot.updatedAt,
        writerUid: _auth.signedInUser.value?.uid));
  }

  /// claims/{uid} = `{slotId, updatedAt}`: points at one slot [uid] holds right now. When they hold none any more
  /// nothing is written. Only the volunteer writes it.
  Future<void> _enqueueClaimIndex(MealTrain train, List<MealTrainSlot> slots, int now, {Object? uid = _current}) async {
    final String? remote = _remoteUid(identical(uid, _current) ? currentUid() : uid as String?);
    if (remote == null) return;
    if (remote != _remoteUid(currentUid())) return;
    final MealTrainSlot? held = minByOrNull(
        <MealTrainSlot>[for (final MealTrainSlot s in slots) if (_remoteUid(s.claim?.volunteerUid) == remote) s],
        (MealTrainSlot it) => it.day);
    if (held == null) return;
    final String fields = _obj(<String, JsonElement>{'slotId': JsonPrimitive(held.id), 'updatedAt': JsonPrimitive(now)});
    await _outbox.enqueue(SyncOutboxEntity(
        collection: '${trainCollection(train.groupId)}/${train.id}/claims',
        docId: remote,
        fieldsJson: fields,
        createdAt: now,
        writerUid: _auth.signedInUser.value?.uid));
  }

  static const Object _current = Object();

  String _obj(Map<String, JsonElement> pairs) => JsonObject(pairs).toString();

  // ---- mapping ----

  MealTrain _trainModel(MealTrainEntity e) => MealTrain(
        e.id,
        e.groupId,
        e.organizerUid,
        e.recipientName,
        LocalDate.ofEpochDay(e.startEpochDay),
        LocalDate.ofEpochDay(e.endEpochDay),
        daysNeededMask: e.daysNeededMask,
        takeoutOk: e.giftCardOk,
        householdSize: e.householdSize,
        allergies: e.allergies,
        address: e.address,
        dropoffWindow: e.dropoffWindow,
        dropoffNotes: e.notes,
        createdAt: e.createdAt,
        updatedAt: e.updatedAt,
      );

  static String? _trimmedOrNull(String? s) {
    if (s == null) return null;
    final String t = s.kotlinTrim();
    return t.isEmpty ? null : t;
  }

  MealTrainEntity _trainEntity(MealTrain t, {required bool pendingSync}) => MealTrainEntity(
        t.id,
        t.groupId,
        t.organizerUid,
        t.recipientName.kotlinTrim(),
        _trimmedOrNull(t.address),
        _trimmedOrNull(t.dropoffWindow),
        t.householdSize,
        _trimmedOrNull(t.allergies),
        _trimmedOrNull(t.dropoffNotes),
        t.start.toEpochDay(),
        t.end.toEpochDay(),
        t.daysNeededMask,
        t.takeoutOk,
        t.createdAt,
        t.updatedAt,
        pendingSync: pendingSync,
      );

  MealTrainSlot _slotModel(MealTrainSlotEntity e) => MealTrainSlot(
        e.id,
        e.trainId,
        LocalDate.ofEpochDay(e.epochDay),
        updatedAt: e.updatedAt,
        claim: e.volunteerUid == null
            ? null
            : Claim(e.volunteerUid!, e.volunteerName ?? 'A neighbour', e.dishTitle ?? '',
                kind: e.takeout ? ClaimKind.takeout : ClaimKind.meal, recipeId: e.recipeId, note: e.note),
      );

  MealTrainSlotEntity _slotEntity(MealTrainSlot s, {required bool pendingSync}) => MealTrainSlotEntity(
        s.id,
        s.trainId,
        s.day.toEpochDay(),
        s.claim?.volunteerUid,
        s.claim?.volunteerName,
        s.claim?.dishTitle,
        s.claim?.recipeId,
        s.claim?.kind == ClaimKind.takeout,
        s.claim?.note,
        s.updatedAt,
        pendingSync: pendingSync,
      );
}

/// Phase 5e: what [MealTrainRepository.updateDetails] did.
sealed class EditTrainResult {
  const EditTrainResult();
}

/// Saved. [removedSlotIds] = the days taken out (their reminders are cancelled by the screen).
final class EditTrainSaved extends EditTrainResult {
  const EditTrainSaved(this.removedSlotIds);

  final List<String> removedSlotIds;
}

/// Nothing written: these claimed days would be removed. Ask, then call again with releaseClaimed.
final class EditTrainNeedsConfirm extends EditTrainResult {
  const EditTrainNeedsConfirm(this.claimed);

  final List<MealTrainSlot> claimed;
}

final class EditTrainNotAllowed extends EditTrainResult {
  const EditTrainNotAllowed();
}

final class EditTrainMissing extends EditTrainResult {
  const EditTrainMissing();
}

final class EditTrainNoName extends EditTrainResult {
  const EditTrainNoName();
}

final class EditTrainNoDays extends EditTrainResult {
  const EditTrainNoDays();
}
