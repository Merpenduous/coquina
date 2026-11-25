// Port of core/src/test/.../data/MigrationTest.kt (8 tests): real schema migrations against the exported schemas.
// MigrationTestHelper.createDatabase / runMigrationsAndValidate are support/kotlin_db.dart; Room.databaseBuilder with
// ALL_MIGRATIONS is RecipeDatabase.openHere (RoomSchema.prepare runs every migration the file needs).
import 'dart:io';

import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/data/database/room_schema.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:sqlite3/common.dart' show CommonDatabase;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/kotlin_db.dart';

void main() {
  late Directory dir;
  late String dbFile;

  setUp(() {
    dir = newTemp('migration');
    dbFile = dbPath(dir);
  });
  tearDown(() => deleteTemp(dir));

  void insertRecipe(Database db, String id, String json) => db.execute(
        'INSERT INTO recipes (id, boxId, title, searchText, favorite, json, createdAt, updatedAt, isDeleted, pendingSync, remoteId) '
        "VALUES ('$id', 'my-box', '$id', '$id', 0, '$json', 1, 2, 0, 0, NULL)",
      );

  void insertPlan(Database db, String id, String? recipeId, {String kind = 'RECIPE'}) => db.execute(
        'INSERT INTO plan (id, epochDay, kind, title, recipeId, servings, note, makesExtra, updatedAt, isDeleted, pendingSync) '
        "VALUES ('$id', 20000, '$kind', '$id', ${recipeId == null ? 'NULL' : "'$recipeId'"}, NULL, NULL, 0, 7, 0, 0)",
      );

  test('migrate1To2KeepsRecipesAndAddsNewTables', () {
    createKotlinDatabase(dbFile, 1)
      ..execute(
        'INSERT INTO recipes (id, boxId, title, searchText, favorite, json, createdAt, updatedAt, isDeleted, pendingSync, remoteId) '
        "VALUES ('r1', 'mine', 'Tomato soup', 'tomato soup', 1, '{}', 1, 2, 0, 1, NULL)",
      )
      ..execute(
        'INSERT INTO pantry (id, name, category, level, note, usesSinceRestock, updatedAt, isDeleted, pendingSync) '
        "VALUES ('p1', 'Salt', 'SPICES', 'FULL', NULL, 0, 3, 0, 1)",
      )
      ..close();

    final Database db = runMigrationsAndValidate(dbFile, 2, <void Function(CommonDatabase)>[RoomSchema.migration1To2]);
    final ResultSet r = db.select("SELECT title, favorite FROM recipes WHERE id = 'r1'");
    expect(r, hasLength(1));
    expect(r.first.columnAt(0), 'Tomato soup');
    expect(r.first.columnAt(1), 1);
    expect(count(db, 'pantry'), 1);
    db.execute(
        "INSERT INTO sync_outbox (collection, docId, fieldsJson, createdAt, attempts) VALUES ('users/u/recipes', 'r1', '{}', 5, 0)");
    expect(count(db, 'sync_outbox'), 1);
    expect(count(db, 'meal_trains'), 0);
    expect(count(db, 'meal_train_slots'), 0);
    db.close();
  });

  test('migrate2To3KeepsTheOutboxAndAddsWriterAndOwnership', () {
    createKotlinDatabase(dbFile, 2)
      ..execute(
          "INSERT INTO sync_outbox (collection, docId, fieldsJson, createdAt, attempts) VALUES ('groups/g/mealTrains', 't1', '{}', 5, 2)")
      ..close();
    final Database db = runMigrationsAndValidate(dbFile, 3, <void Function(CommonDatabase)>[RoomSchema.migration2To3]);
    final ResultSet r = db.select('SELECT docId, attempts, writerUid FROM sync_outbox');
    expect(r, hasLength(1));
    expect(r.first.columnAt(0), 't1');
    expect(r.first.columnAt(1), 2);
    expect(r.first.columnAt(2), isNull);
    db.execute("INSERT INTO sync_owned (tableName, docId, uid) VALUES ('recipes', 'r1', 'u1')");
    expect(count(db, 'sync_owned'), 1);
    db.close();
  });

  test('migrate3To4TurnsPantryLevelsIntoFractions', () {
    final Database before = createKotlinDatabase(dbFile, 3);
    final List<String> levels = <String>['FULL', 'HALF', 'LOW', 'OUT', 'BOGUS'];
    for (int i = 0; i < levels.length; i++) {
      before.execute(
        'INSERT INTO pantry (id, name, category, level, note, usesSinceRestock, updatedAt, isDeleted, pendingSync) '
        "VALUES ('p$i', 'Item $i', 'SPICES', '${levels[i]}', NULL, $i, 7, 0, 0)",
      );
    }
    before.close();
    final Database db = runMigrationsAndValidate(dbFile, 4, <void Function(CommonDatabase)>[RoomSchema.migration3To4]);
    final List<(String, double)> got = <(String, double)>[];
    for (final Row r in db.select('SELECT level, fraction, usesSinceRestock, pendingSync FROM pantry ORDER BY id')) {
      got.add((r.columnAt(0) as String, (r.columnAt(1) as num).toDouble()));
      expect(r.columnAt(3), 0); // a migration is not a user edit: nothing to upload
    }
    expect(got, <(String, double)>[('FULL', 1.0), ('HALF', 0.66), ('LOW', 0.33), ('OUT', 0.0), ('BOGUS', 1.0)]);
    db.close();
  });

  test('migrate4To5GivesEveryPlanEntryACourse', () {
    final Database before = createKotlinDatabase(dbFile, 4);
    insertRecipe(before, 'r-lunch', '{"id":"r-lunch","title":"Frittata","courses":["LUNCH","DINNER"]}');
    insertRecipe(before, 'r-snack', '{"id":"r-snack","title":"Popcorn","courses":["snacks"]}');
    insertRecipe(before, 'r-dessert', '{"id":"r-dessert","title":"Pie","courses":["DESSERT","LUNCH"]}');
    insertRecipe(before, 'r-none', '{"id":"r-none","title":"Rice"}');
    insertRecipe(before, 'r-bad', 'not json');
    insertPlan(before, 'p-lunch', 'r-lunch');
    insertPlan(before, 'p-snack', 'r-snack');
    insertPlan(before, 'p-dessert', 'r-dessert');
    insertPlan(before, 'p-none', 'r-none');
    insertPlan(before, 'p-bad', 'r-bad');
    insertPlan(before, 'p-missing', 'r-gone');
    insertPlan(before, 'p-note', null, kind: 'NOTE');
    before.close();
    final Database db = runMigrationsAndValidate(dbFile, 5, <void Function(CommonDatabase)>[RoomSchema.migration4To5]);
    final Map<String, String?> got = <String, String?>{};
    for (final Row r in db.select('SELECT id, course, pendingSync, updatedAt FROM plan')) {
      got[r.columnAt(0) as String] = r.columnAt(1) as String?;
      expect(r.columnAt(2), 0); // a migration is not a user edit: nothing to upload
      expect(r.columnAt(3), 7);
    }
    expect(got, <String, String?>{
      'p-lunch': 'LUNCH',
      'p-snack': 'SNACK',
      'p-dessert': 'DINNER',
      'p-none': 'DINNER',
      'p-bad': 'DINNER',
      'p-missing': 'DINNER',
      'p-note': 'DINNER',
    });
    db.close();
  });

  test('migrate5To6AddsPhotoBackupAndKeepsCooks', () async {
    createKotlinDatabase(dbFile, 5)
      ..execute(
          "INSERT INTO cook_log (id, recipeId, cookedAt, rating, note, photo) VALUES ('c1', 'r1', 9, 5, 'yum', 'file:///x.jpg')")
      ..execute(
          "INSERT INTO cook_log (id, recipeId, cookedAt) VALUES ('c2', 'sample-shakshuka', 9), ('c3', 'ct_g_s', 9), ('c4', 'r_ct_', 9)")
      ..close();
    runMigrationsAndValidate(dbFile, 6, <void Function(CommonDatabase)>[RoomSchema.migration5To6]).close();
    final RecipeDatabase db = RecipeDatabase.openHere(File(dbFile));
    try {
      expect(await db.cookLogDao().withPhotos(),
          <CookLogEntity>[const CookLogEntity('c1', 'r1', 9, 5, 'yum', 'file:///x.jpg', photoRef: null)]);
      final List<String?> owners = <String?>[];
      for (final String id in <String>['c1', 'c2', 'c3', 'c4']) {
        owners.add((await db.cookLogDao().get(id))!.ownerUid);
      }
      expect(owners, <String?>[null, '', '', null]);
      const PhotoNoteEntity note = PhotoNoteEntity('k', 'u', PhotoNoteEntity.delete, 1);
      await db.photoNotesDao().addIfNew(note);
      await db.photoNotesDao().addIfNew(note.copyWith(at: 2));
      expect(await db.photoNotesDao().of('u'), <PhotoNoteEntity>[note]);
    } finally {
      await db.close();
    }
  });

  test('roomReadsMigratedPlanCourses', () async {
    final Database before = createKotlinDatabase(dbFile, 4);
    insertRecipe(before, 'r-oats', '{"id":"r-oats","title":"Oats","courses":["BREAKFAST"]}');
    insertPlan(before, 'p1', 'r-oats');
    before.close();
    final RecipeDatabase db = RecipeDatabase.openHere(File(dbFile));
    try {
      final List<PlanEntity> rows = await db.planDao().range(longMinValue, longMaxValue);
      expect(rows, hasLength(1));
      expect(rows.single.course, MealSlot.breakfast);
    } finally {
      await db.close();
    }
  });

  test('roomReadsMigratedFractionsBackInTheirBuckets', () async {
    createKotlinDatabase(dbFile, 3)
      ..execute(
        'INSERT INTO pantry (id, name, category, level, note, usesSinceRestock, updatedAt, isDeleted, pendingSync) '
        "VALUES ('p1', 'Cumin', 'SPICES', 'LOW', NULL, 2, 7, 0, 0)",
      )
      ..close();
    final RecipeDatabase db = RecipeDatabase.openHere(File(dbFile));
    try {
      final PantryEntity row = (await db.pantryDao().all()).single;
      expect(row.level, PantryLevel.low);
      expect(row.fraction, closeTo(0.33, 1e-9));
    } finally {
      await db.close();
    }
  });

  test('roomOpensAMigratedDatabaseAndTheNewDaosWork', () async {
    createKotlinDatabase(dbFile, 1).close();
    final RecipeDatabase db = RecipeDatabase.openHere(File(dbFile));
    try {
      const MealTrainEntity train = MealTrainEntity(
        't1', 'g1', 'u1', 'The Parkers', null, '5-6 pm', 4, 'nuts', null, 20000, 20013, 21, true, 1, 1, // 0b0010101
      );
      await db.mealTrainsDao().upsert(train);
      await db.mealTrainsDao().upsertSlots(const <MealTrainSlotEntity>[
        MealTrainSlotEntity('s2', 't1', 20002, null, null, null, null, false, null, 1),
        MealTrainSlotEntity('s1', 't1', 20000, 'u2', 'Sam', 'Lasagna', null, false, null, 1),
      ]);
      expect((await db.mealTrainsDao().observeForGroup('g1').first).map((MealTrainEntity it) => it.id).toList(),
          <String>['t1']);
      expect((await db.mealTrainsDao().slots('t1')).map((MealTrainSlotEntity it) => it.id).toList(), <String>['s1', 's2']);
      await db.mealTrainsDao().softDeleteSlot('s2', 9);
      expect((await db.mealTrainsDao().observeSlots('t1').first).map((MealTrainSlotEntity it) => it.id).toList(),
          <String>['s1']);

      final SyncOutboxDao out = db.syncOutboxDao();
      final int a = await out.enqueue(
          const SyncOutboxEntity(collection: 'users/u1/recipes', docId: 'r1', fieldsJson: '{}', createdAt: 1));
      await out.enqueue(const SyncOutboxEntity(collection: 'users/u1/recipes', docId: 'r2', fieldsJson: '{}', createdAt: 2));
      expect(await out.observeCount().first, 2);
      await out.markAttempt(a);
      expect((await out.next(1)).single.attempts, 1);
      await out.delete(<int>[a]);
      expect((await out.next(10)).map((SyncOutboxEntity it) => it.docId).toList(), <String>['r2']);
      await out.clear();
      expect(await out.count(), 0);
    } finally {
      await db.close();
    }
  });
}
