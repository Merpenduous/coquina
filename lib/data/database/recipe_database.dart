// Port of core/data/Database.kt (RecipeDatabase + its DAOs) and the DAOs of core/data/M2Tables.kt, on drift.
//
// The file is Room's recipe.db, opened in place: [RecipeDatabase.open] hands drift a connection that
// [RoomSchema.prepare] has already created, upgraded or checked, so it is at user_version 6 = [schemaVersion] before
// drift looks, and drift's own migrator never runs (it throws if it ever would). Room Flow queries are drift watch
// streams; suspend DAO functions are Futures. Every query's SQL is the Kotlin @Query text (recipe_database.drift).
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';
import 'entities.dart';
import 'room_schema.dart';

export 'entities.dart';

part 'recipe_database.g.dart';

/// The raw-connection set-up drift runs on every open (also in a background isolate, so it is a top-level function).
void roomCompatibleSetup(Database db) {
  RoomSchema.prepare(db);
}

/// The same for an in-memory database (tests, Kotlin's Room.inMemoryDatabaseBuilder): no WAL.
void roomCompatibleMemorySetup(Database db) {
  RoomSchema.prepare(db, wal: false);
}

@DriftDatabase(include: <String>{'recipe_database.drift'})
class RecipeDatabase extends _$RecipeDatabase {
  RecipeDatabase(super.e);

  /// recipe.db at [file] (on Android `<dataDir>/databases/recipe.db`, with its -wal/-shm beside it). Work runs in a
  /// background isolate, as Room's queries ran off the main thread.
  factory RecipeDatabase.open(File file) =>
      RecipeDatabase(NativeDatabase.createInBackground(file, setup: roomCompatibleSetup));

  /// The same file on the calling isolate (takeover checks and tests that open a Kotlin-made file).
  factory RecipeDatabase.openHere(File file) => RecipeDatabase(NativeDatabase(file, setup: roomCompatibleSetup));

  /// Kotlin `Room.inMemoryDatabaseBuilder`: a fresh version-6 database in memory.
  factory RecipeDatabase.inMemory() => RecipeDatabase(NativeDatabase.memory(setup: roomCompatibleMemorySetup));

  @override
  int get schemaVersion => RoomSchema.version;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async =>
            throw StateError('recipe.db must be created by RoomSchema.prepare, never by drift'),
        onUpgrade: (Migrator m, int from, int to) async =>
            throw StateError('recipe.db must be upgraded by RoomSchema.prepare, never by drift ($from -> $to)'),
      );

  late final RecipeDao _recipes = RecipeDao(this);
  late final PantryDao _pantry = PantryDao(this);
  late final PlanDao _plan = PlanDao(this);
  late final GroceryDao _grocery = GroceryDao(this);
  late final CookLogDao _cookLog = CookLogDao(this);
  late final PhotoNoteDao _photoNotes = PhotoNoteDao(this);
  late final MealTrainDao _mealTrains = MealTrainDao(this);
  late final SyncOutboxDao _syncOutbox = SyncOutboxDao(this);

  RecipeDao recipesDao() => _recipes;
  PantryDao pantryDao() => _pantry;
  PlanDao planDao() => _plan;
  GroceryDao groceryDao() => _grocery;
  CookLogDao cookLogDao() => _cookLog;
  PhotoNoteDao photoNotesDao() => _photoNotes;
  MealTrainDao mealTrainsDao() => _mealTrains;
  SyncOutboxDao syncOutboxDao() => _syncOutbox;

  /// Kotlin `db.withTransaction { }`.
  Future<T> withTransaction<T>(Future<T> Function() block) => transaction(block);

  /// Room's clearAllTables (RecipeDatabase_Impl: performClear(false, the ten tables)): every row of every entity
  /// table goes in one transaction; then, outside it, a full WAL checkpoint and VACUUM so nothing deleted lingers in
  /// the file. Room's own tables (room_master_table, sqlite_sequence, android_metadata) are left as they are.
  Future<void> clearAllTables() async {
    await transaction(() async {
      for (final String t in RoomSchema.tables) {
        await customUpdate('DELETE FROM `$t`', updates: <TableInfo<Table, dynamic>>{_tableNamed(t)});
      }
    });
    await customSelect('PRAGMA wal_checkpoint(FULL)').get();
    await customStatement('VACUUM');
  }

  TableInfo<Table, dynamic> _tableNamed(String name) =>
      allTables.firstWhere((TableInfo<Table, dynamic> t) => t.actualTableName == name);
}

// ---------------------------------------------------------------------------------------------- rows
// Room's @Upsert writes every column of the entity, nulls included, so each companion names every column (an absent
// Value would leave the old value in place on conflict).

RecipesCompanion _recipeRow(RecipeEntity e) => RecipesCompanion.insert(
      id: e.id, boxId: e.boxId, title: e.title, searchText: e.searchText, favorite: e.favorite, json: e.json,
      createdAt: e.createdAt, updatedAt: e.updatedAt, isDeleted: e.isDeleted, pendingSync: e.pendingSync,
      remoteId: Value<String?>(e.remoteId));

PantryCompanion _pantryRow(PantryEntity e) => PantryCompanion.insert(
      id: e.id, name: e.name, category: e.category, level: e.level, note: Value<String?>(e.note),
      usesSinceRestock: e.usesSinceRestock, updatedAt: e.updatedAt, isDeleted: e.isDeleted, pendingSync: e.pendingSync,
      fraction: Value<double>(e.fraction));

PlanCompanion _planRow(PlanEntity e) => PlanCompanion.insert(
      id: e.id, epochDay: e.epochDay, kind: e.kind, title: e.title, recipeId: Value<String?>(e.recipeId),
      servings: Value<int?>(e.servings), note: Value<String?>(e.note), makesExtra: e.makesExtra, updatedAt: e.updatedAt,
      isDeleted: e.isDeleted, pendingSync: e.pendingSync, course: Value<MealSlot?>(e.course));

GroceryCompanion _groceryRow(GroceryEntity e) => GroceryCompanion.insert(
      id: e.id, checked: e.checked, sortOrder: e.sortOrder, json: e.json, updatedAt: e.updatedAt, isDeleted: e.isDeleted,
      pendingSync: e.pendingSync);

CookLogCompanion _cookLogRow(CookLogEntity e) => CookLogCompanion.insert(
      id: e.id, recipeId: e.recipeId, cookedAt: e.cookedAt, rating: Value<int?>(e.rating), note: Value<String?>(e.note),
      photo: Value<String?>(e.photo), photoRef: Value<String?>(e.photoRef), ownerUid: Value<String?>(e.ownerUid));

PhotoNotesCompanion _photoNoteRow(PhotoNoteEntity e) =>
    PhotoNotesCompanion.insert(key: e.key, uid: e.uid, kind: e.kind, at: e.at);

MealTrainsCompanion _mealTrainRow(MealTrainEntity e) => MealTrainsCompanion.insert(
      id: e.id, groupId: e.groupId, organizerUid: e.organizerUid, recipientName: e.recipientName,
      address: Value<String?>(e.address), dropoffWindow: Value<String?>(e.dropoffWindow),
      householdSize: Value<int?>(e.householdSize), allergies: Value<String?>(e.allergies), notes: Value<String?>(e.notes),
      startEpochDay: e.startEpochDay, endEpochDay: e.endEpochDay, daysNeededMask: e.daysNeededMask,
      giftCardOk: e.giftCardOk, createdAt: e.createdAt, updatedAt: e.updatedAt, isDeleted: e.isDeleted,
      pendingSync: e.pendingSync, remoteId: Value<String?>(e.remoteId));

MealTrainSlotsCompanion _slotRow(MealTrainSlotEntity e) => MealTrainSlotsCompanion.insert(
      id: e.id, trainId: e.trainId, epochDay: e.epochDay, volunteerUid: Value<String?>(e.volunteerUid),
      volunteerName: Value<String?>(e.volunteerName), dishTitle: Value<String?>(e.dishTitle),
      recipeId: Value<String?>(e.recipeId), takeout: e.takeout, note: Value<String?>(e.note), updatedAt: e.updatedAt,
      isDeleted: e.isDeleted, pendingSync: e.pendingSync);

SyncOwnedCompanion _ownedRow(SyncOwnedEntity e) =>
    SyncOwnedCompanion.insert(tableName$: e.tableName, docId: e.docId, uid: e.uid);

// ---------------------------------------------------------------------------------------------- DAOs

/// Kotlin `PhotoNoteDao`.
class PhotoNoteDao {
  PhotoNoteDao(this._db);

  final RecipeDatabase _db;

  /// @Insert(onConflict = IGNORE).
  Future<void> addIfNew(PhotoNoteEntity note) async {
    await _db.into(_db.photoNotes).insert(_photoNoteRow(note), mode: InsertMode.insertOrIgnore);
  }

  /// @Upsert.
  Future<void> put(PhotoNoteEntity note) async {
    await _db.into(_db.photoNotes).insertOnConflictUpdate(_photoNoteRow(note));
  }

  Future<List<PhotoNoteEntity>> of(String uid) => _db.photoNotesOf(uid).get();

  Future<void> remove(String key) async {
    await _db.photoNotesRemove(key);
  }
}

/// Kotlin `RecipeDao`.
class RecipeDao {
  RecipeDao(this._db);

  final RecipeDatabase _db;

  Stream<List<RecipeEntity>> observeBox(String boxId) => _db.recipesObserveBox(boxId).watch();

  Stream<List<RecipeEntity>> observeAll() => _db.recipesAll().watch();

  Future<List<RecipeEntity>> all() => _db.recipesAll().get();

  Stream<RecipeEntity?> observe(String id) => _db.recipesGet(id).watchSingleOrNull();

  Future<RecipeEntity?> get(String id) => _db.recipesGet(id).getSingleOrNull();

  Future<int> count() => _db.recipesCount().getSingle();

  /// @Upsert.
  Future<void> upsert(RecipeEntity entity) async {
    await _db.into(_db.recipes).insertOnConflictUpdate(_recipeRow(entity));
  }

  /// @Upsert (a list, in one transaction).
  Future<void> upsertAll(List<RecipeEntity> entities) => _db.transaction(() async {
        for (final RecipeEntity e in entities) {
          await upsert(e);
        }
      });

  /// This phone's photo only: no updatedAt, no sync flag (local photo paths are never uploaded).
  Future<void> setJson(String id, String json) async {
    await _db.recipesSetJson(json, id);
  }

  Future<void> softDelete(String id, int now) async {
    await _db.recipesSoftDelete(now, id);
  }

  /// Deleted recipes that still name a backed-up photo.
  Future<List<String>> deletedWithPhotoRef() => _db.recipesDeletedWithPhotoRef().get();

  Future<List<String>> deletedIds() => _db.recipesDeletedIds().get();
}

/// Kotlin `PantryDao`.
class PantryDao {
  PantryDao(this._db);

  final RecipeDatabase _db;

  Stream<List<PantryEntity>> observe() => _db.pantryObserve().watch();

  Future<List<PantryEntity>> all() => _db.pantryAll().get();

  Future<void> upsertAll(List<PantryEntity> items) => _db.transaction(() async {
        for (final PantryEntity e in items) {
          await _db.into(_db.pantry).insertOnConflictUpdate(_pantryRow(e));
        }
      });

  Future<void> softDelete(String id, int now) async {
    await _db.pantrySoftDelete(now, id);
  }
}

/// Kotlin `PlanDao`.
class PlanDao {
  PlanDao(this._db);

  final RecipeDatabase _db;

  Stream<List<PlanEntity>> observeRange(int from, int to) => _db.planRange(from, to).watch();

  Future<List<PlanEntity>> range(int from, int to) => _db.planRange(from, to).get();

  Future<void> upsertAll(List<PlanEntity> items) => _db.transaction(() async {
        for (final PlanEntity e in items) {
          await _db.into(_db.plan).insertOnConflictUpdate(_planRow(e));
        }
      });

  Future<void> softDelete(String id, int now) async {
    await _db.planSoftDelete(now, id);
  }
}

/// Kotlin `GroceryDao`.
class GroceryDao {
  GroceryDao(this._db);

  final RecipeDatabase _db;

  Stream<List<GroceryEntity>> observe() => _db.groceryAll().watch();

  Future<List<GroceryEntity>> all() => _db.groceryAll().get();

  Future<void> upsertAll(List<GroceryEntity> items) => _db.transaction(() async {
        for (final GroceryEntity e in items) {
          await _db.into(_db.grocery).insertOnConflictUpdate(_groceryRow(e));
        }
      });

  Future<void> softDelete(List<String> ids, int now) async {
    await _db.grocerySoftDelete(now, ids);
  }
}

/// Kotlin `CookLogDao`.
class CookLogDao {
  CookLogDao(this._db);

  final RecipeDatabase _db;

  Future<List<LastCooked>> lastCooked() async => <LastCooked>[
        for (final CookLogLastCookedResult r in await _db.cookLogLastCooked().get()) LastCooked(r.recipeId, r.cookedAt!),
      ];

  Future<void> upsert(CookLogEntity log) async {
    await _db.into(_db.cookLog).insertOnConflictUpdate(_cookLogRow(log));
  }

  Stream<List<CookLogEntity>> observeFor(String recipeId) => _db.cookLogObserveFor(recipeId).watch();

  Future<List<CookLogEntity>> withPhotos() => _db.cookLogWithPhotos().get();

  Future<CookLogEntity?> get(String id) => _db.cookLogGet(id).getSingleOrNull();

  Future<List<CookLogEntity>> of(List<String> ids, String recipeId) => _db.cookLogOf(recipeId, ids).get();

  Future<void> dropRefWithPhoto(String id, String ref) async {
    await _db.cookLogDropRefWithPhoto(id, ref);
  }

  Future<List<String>> ids() => _db.cookLogIds().get();

  /// Todd's change (1.0.15): every cook, for Export my recipes.
  Future<List<CookLogEntity>> all() => _db.select(_db.cookLog).get();

  Future<void> setPhotoRef(String id, String? ref) async {
    await _db.cookLogSetPhotoRef(ref, id);
  }

  Future<List<String>> idsFor(String recipeId) => _db.cookLogIdsFor(recipeId).get();

  /// Merging duplicates: the cook history follows the copy that stays (and back again on Undo).
  Future<void> move(List<String> ids, String from, String to) async {
    await _db.cookLogMove(to, from, ids);
  }
}

/// Kotlin `MealTrainDao`.
class MealTrainDao {
  MealTrainDao(this._db);

  final RecipeDatabase _db;

  Stream<List<MealTrainEntity>> observeAll() => _db.mealTrainsObserveAll().watch();

  Stream<List<MealTrainEntity>> observeForGroup(String groupId) => _db.mealTrainsObserveForGroup(groupId).watch();

  Stream<MealTrainEntity?> observe(String id) => _db.mealTrainsGet(id).watchSingleOrNull();

  Future<MealTrainEntity?> get(String id) => _db.mealTrainsGet(id).getSingleOrNull();

  Future<void> upsert(MealTrainEntity train) async {
    await _db.into(_db.mealTrains).insertOnConflictUpdate(_mealTrainRow(train));
  }

  Future<void> softDelete(String id, int now) async {
    await _db.mealTrainsSoftDelete(now, id);
  }

  Stream<List<MealTrainSlotEntity>> observeSlots(String trainId) => _db.mealTrainsSlots(trainId).watch();

  Future<List<MealTrainSlotEntity>> slots(String trainId) => _db.mealTrainsSlots(trainId).get();

  Future<void> upsertSlots(List<MealTrainSlotEntity> slots) => _db.transaction(() async {
        for (final MealTrainSlotEntity s in slots) {
          await _db.into(_db.mealTrainSlots).insertOnConflictUpdate(_slotRow(s));
        }
      });

  Future<void> softDeleteSlot(String id, int now) async {
    await _db.mealTrainsSoftDeleteSlot(now, id);
  }

  Future<List<MealTrainEntity>> pendingTrains() => _db.mealTrainsPendingTrains().get();

  Future<MealTrainEntity?> getIncludingDeleted(String id) => _db.mealTrainsGetIncludingDeleted(id).getSingleOrNull();

  Future<List<MealTrainSlotEntity>> pendingSlots() => _db.mealTrainsPendingSlots().get();

  Future<void> markTrainSynced(String id, int upTo) async {
    await _db.mealTrainsMarkTrainSynced(id, upTo);
  }

  Future<void> markSlotSynced(String id, int upTo) async {
    await _db.mealTrainsMarkSlotSynced(id, upTo);
  }
}

/// Kotlin `SyncOutboxDao`.
class SyncOutboxDao {
  SyncOutboxDao(this._db);

  final RecipeDatabase _db;

  /// @Insert: returns the new row id. An [SyncOutboxEntity.id] of 0 means "not set", so SQLite picks the next
  /// AUTOINCREMENT id, as Room binds it.
  Future<int> enqueue(SyncOutboxEntity item) => _db.into(_db.syncOutbox).insert(
        SyncOutboxCompanion.insert(
          id: item.id == 0 ? const Value<int>.absent() : Value<int>(item.id),
          collection: item.collection,
          docId: item.docId,
          fieldsJson: item.fieldsJson,
          createdAt: item.createdAt,
          attempts: item.attempts,
          writerUid: Value<String?>(item.writerUid),
        ),
      );

  /// Oldest first.
  Future<List<SyncOutboxEntity>> next(int limit) => _db.outboxNext(limit).get();

  Stream<int> observeCount() => _db.outboxCount().watchSingle();

  Future<int> count() => _db.outboxCount().getSingle();

  Future<void> delete(List<int> ids) async {
    await _db.outboxDelete(ids);
  }

  Future<void> markAttempt(int id) async {
    await _db.outboxMarkAttempt(id);
  }

  /// Everything (local data wipe).
  Future<void> clear() async {
    await _db.outboxClear();
  }

  /// Rows [uid] may push now: its own `users/{uid}/...` paths and other paths it wrote (or untagged).
  Stream<int> observeCountFor(String uid) => _db.outboxCountFor(uid).watchSingle();

  Future<int> countFor(String uid) => _db.outboxCountFor(uid).getSingle();

  /// Oldest first, after [afterId].
  Future<List<SyncOutboxEntity>> nextAfter(int afterId, int limit) => _db.outboxNextAfter(afterId, limit).get();

  /// Sign-out: untagged non-`users/` writes belonged to the account that was signed in.
  Future<void> tagUntagged(String uid) async {
    await _db.outboxTagUntagged(uid);
  }

  /// Drops queued `users/{x}/...` writes for every x except [uid].
  Future<void> deleteUserPathsExcept(String uid) async {
    await _db.outboxDeleteUserPathsExcept(uid);
  }

  Future<int> countForDoc(String collection, String docId) => _db.outboxCountForDoc(collection, docId).getSingle();

  Future<List<String>> docIds(String collection) => _db.outboxDocIds(collection).get();

  /// @Upsert.
  Future<void> markOwned(List<SyncOwnedEntity> rows) => _db.transaction(() async {
        for (final SyncOwnedEntity r in rows) {
          await _db.into(_db.syncOwned).insertOnConflictUpdate(_ownedRow(r));
        }
      });

  Future<List<String>> ownedByOthers(String table, String uid) => _db.outboxOwnedByOthers(table, uid).get();

  Future<List<SyncOwnedEntity>> othersRows(String table, String uid) => _db.outboxOthersRows(table, uid).get();

  Future<List<OutboxDoc>> othersQueued(String uid) async => <OutboxDoc>[
        for (final OutboxOthersQueuedResult r in await _db.outboxOthersQueued(uid).get()) OutboxDoc(r.collection, r.docId),
      ];

  Future<int> isOwned(String table, String docId) => _db.outboxIsOwned(table, docId).getSingle();

  /// Its never-sent rows are offered again now.
  Future<void> forgetNeverSent(String uid) async {
    await _db.outboxForgetNeverSent(uid);
  }

  /// Cooks nobody has claimed, of a recipe that is another account's: that account's.
  Future<void> leaveCooksToOthers(String uid) async {
    await _db.outboxLeaveCooksToOthers(uid);
  }

  /// Cooks made signed out, of a recipe that is here: [uid]'s from now on.
  Future<void> claimCooks(String uid) async {
    await _db.outboxClaimCooks(uid);
  }

  Future<void> forgetOwnersExcept(String uid) async {
    await _db.outboxForgetOwnersExcept(uid);
  }

  Future<void> deleteRecipesOwnedByOthers(String uid) async {
    await _db.outboxDeleteRecipesOwnedByOthers(uid);
  }

  Future<void> deletePantryOwnedByOthers(String uid) async {
    await _db.outboxDeletePantryOwnedByOthers(uid);
  }

  Future<void> deletePlanOwnedByOthers(String uid) async {
    await _db.outboxDeletePlanOwnedByOthers(uid);
  }

  Future<void> deleteGroceryOwnedByOthers(String uid) async {
    await _db.outboxDeleteGroceryOwnedByOthers(uid);
  }
}
