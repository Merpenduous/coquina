// Kotlin-made recipe.db files, version by version: built exactly as Room 2.8.5 left them (support/kotlin_db.dart), with
// realistic rows (recipe and grocery JSON printed by the real Kotlin models, test/data/fixtures/kotlin_room_json.json),
// written into the WAL and copied while the writer still had it open, the way a phone holds them after the Kotlin
// process is killed for the update. Each is then taken over and opened by the Flutter layer (DataContainer.open:
// KotlinTakeover + RecipeDatabase.open) and read back through the repositories and DAOs.
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/data/database/room_schema.dart';
import 'package:coquina/data/kotlin_takeover.dart';
import 'package:coquina/data/recipe_decoder.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/kotlin_db.dart';
import 'support/kotlin_phone.dart';

void main() {
  late Directory root;
  setUp(() => root = newTemp('kotlin_db'));
  tearDown(() => deleteTemp(root));

  for (int version = 1; version <= 6; version++) {
    test('a Kotlin version-$version recipe.db with WAL content is taken over and reads back', () async {
      final AppPaths paths = kotlinPhone(root, version);
      expect(File('${paths.recipeDb.path}-wal').lengthSync(), greaterThan(0), reason: 'rows live in the WAL');
      final List<int> dbBytes = paths.recipeDb.readAsBytesSync();
      final List<int> walBytes = File('${paths.recipeDb.path}-wal').readAsBytesSync();

      final (DataContainer c, TakeoverReport report) = await DataContainer.open(paths, clock: () => 1700000009999);
      try {
        expect(report.alreadyDone, isFalse);
        expect(report.dbVersionBefore, version);
        expect(report.dbMigrated, version < 6);
        expect(report.dbCreated, isFalse);
        expect(report.backedUp, isTrue);
        expect(report.found, containsAll(<String>['databases/recipe.db', 'databases/recipe.db-wal']));
        expect(report.rowCounts['recipes'], 3);

        // Recipes: decoded from Kotlin's JSON, and the same bytes when encoded again.
        final List<Recipe> recipes = await c.recipes.all();
        expect(recipes.map((Recipe r) => r.id).toList(), <String>['r2', 'r1']);
        expect(RecipeJson.encodeRecipe(recipes[0]), kotlinJson['recipe2']);
        expect(RecipeJson.encodeRecipe(recipes[1]), kotlinJson['recipe1']);
        expect(recipes[0].courses.map((dynamic c) => '$c').toList(), <String>['BREAKFAST', 'LUNCH']);
        expect(recipes[0].boxId, 'group-1');
        expect(await c.recipes.get('r3'), isNull); // soft-deleted
        expect(await c.db.recipesDao().deletedIds(), <String>['r3']);
        expect((await c.recipes.observeBox('group-1').first).single.title, 'Frittata');

        // Pantry: fraction from the file (v4+) or from MIGRATION_3_4's bucket tops.
        final Map<String, PantryItem> pantry = <String, PantryItem>{for (final PantryItem i in await c.pantry.all()) i.id: i};
        expect(pantry.keys.toSet(), <String>{'p1', 'p2', 'p3', 'p4'});
        expect(pantry['p2']!.level, PantryLevel.half);
        expect(pantry['p2']!.note, 'About half');
        expect(pantry['p2']!.usesSinceRestock, 2);
        expect(pantry['p2']!.fraction, version >= 4 ? 0.5 : 0.66);
        expect(pantry['p3']!.fraction, version >= 4 ? 0.25 : 0.33);
        expect(pantry['p4']!.fraction, 0.0);
        expect(pantry['p1']!.category, PantryCategory.spices);
        // ORDER BY category (its stored text: BAKING < FRIDGE < OTHER < SPICES), name COLLATE NOCASE.
        expect((await c.pantry.observe().first).map((PantryItem i) => i.id).toList(), <String>['p2', 'p3', 'p4', 'p1']);

        // Plan: MIGRATION_4_5's fill (v1..4), or the stored course and the read-time default (v5, v6).
        final Map<String, PlanEntry> plan = <String, PlanEntry>{
          for (final PlanEntry e in await c.plan.range(longMinValue, longMaxValue)) e.id: e,
        };
        expect(plan.keys.toList(), <String>['e1', 'e2', 'e3']);
        expect(plan['e1']!.course, MealSlot.dinner);
        expect(plan['e2']!.course, version >= 5 ? MealSlot.snack : MealSlot.breakfast);
        expect(plan['e3']!.course, MealSlot.breakfast);
        expect(plan['e2']!.servings, 6);
        expect(plan['e2']!.note, 'double it');
        expect(plan['e2']!.makesExtra, isTrue);
        expect(plan['e2']!.kind, PlanKind.recipe);
        final List<PlanEntity> raw = await c.db.planDao().range(20000, 20003);
        expect(raw.map((PlanEntity e) => e.course?.wire).toList(),
            version >= 5 ? <String?>[null, 'SNACK', null] : <String?>['DINNER', 'BREAKFAST', 'BREAKFAST']);

        // Grocery: unchecked first, then by sortOrder; the JSON is Kotlin's, byte for byte.
        final List<GroceryItem> grocery = await c.grocery.all();
        expect(grocery.map((GroceryItem g) => g.id).toList(), <String>['g1', 'g2']);
        expect(RecipeJson.encodeGrocery(grocery[0]), kotlinJson['grocery1']);
        expect(RecipeJson.encodeGrocery(grocery[1]), kotlinJson['grocery2']);

        // Cook log, with MIGRATION_5_6's ownerUid rule for the older files.
        expect(await c.recipes.lastCooked(),
            <String, int>{'r2': 1700000000500, 'sample-shakshuka': 1700000000600, 'r1': 1700000000400});
        expect(await c.db.cookLogDao().get('c1'), const CookLogEntity('c1', 'r2', 1700000000500, 5, 'yum', cookPhoto));
        expect((await c.db.cookLogDao().get('c2'))!.ownerUid, '');
        expect(await c.db.cookLogDao().get('c3'),
            version >= 6
                ? const CookLogEntity('c3', 'r1', 1700000000400, null, null, null, photoRef: 'users/$uid/cooks/c3/abc.jpg', ownerUid: uid)
                : const CookLogEntity('c3', 'r1', 1700000000400, null, null, null));

        if (version >= 2) {
          final MealTrain train = (await c.mealTrains.get('t1'))!;
          expect(train.recipientName, 'The Parkers');
          expect(train.address, '12 Elm Street');
          expect(train.dropoffNotes, 'Cooler on the porch');
          expect(train.takeoutOk, isTrue);
          expect(train.start, LocalDate.ofEpochDay(20000));
          final List<MealTrainSlot> slots = await c.mealTrains.slots('t1');
          expect(slots.map((MealTrainSlot s) => s.id).toList(), <String>['s1', 's2']);
          expect(slots[0].claim, const Claim('uid-B', 'Bea', 'Lasagna', recipeId: 'r2', note: 'no nuts'));
          expect(slots[1].claim, isNull);
          expect((await c.db.mealTrainsDao().pendingTrains()).map((MealTrainEntity t) => t.id).toList(), <String>['t1']);

          // The outbox keeps its order, stamps, attempts and writer; new ids continue after the highest ever used.
          expect(await c.db.syncOutboxDao().next(10), <SyncOutboxEntity>[
            const SyncOutboxEntity(
                id: 1, collection: 'users/$uid/recipes', docId: 'r2', fieldsJson: '{"favorite":true}', createdAt: 1700000000001),
            SyncOutboxEntity(
                id: 3,
                collection: 'groups/g42/mealTrains',
                docId: 't1',
                fieldsJson: '{"recipientName":"The Parkers","householdSize":4,"fraction":1.0}',
                createdAt: 11,
                attempts: 2,
                writerUid: version >= 3 ? uid : null),
          ]);
          expect(await c.db.syncOutboxDao().countFor(uid), 2);
          final int next = await c.db.syncOutboxDao().enqueue(
              const SyncOutboxEntity(collection: 'users/$uid/plan', docId: 'e1', fieldsJson: '{}', createdAt: 99));
          expect(next, 4);
        }
        if (version >= 3) {
          expect(await c.db.syncOutboxDao().isOwned('recipes', 'r1'), 1);
          expect(await c.db.syncOutboxDao().isOwned('recipes!', 'r2'), 1);
          expect(await c.db.syncOutboxDao().ownedByOthers('pantry', uid), <String>['p1']);
        }
        if (version >= 6) {
          expect(await c.db.photoNotesDao().of(uid),
              <PhotoNoteEntity>[const PhotoNoteEntity('users/$uid/recipes/r9/old.jpg', uid, 'DELETE', 1700000000700)]);
        }
      } finally {
        await c.close();
      }

      // The untouched copy made before the first open.
      expect(File(p.join(paths.kotlinBackupDir.path, 'recipe.db')).readAsBytesSync(), dbBytes);
      expect(File(p.join(paths.kotlinBackupDir.path, 'recipe.db-wal')).readAsBytesSync(), walBytes);

      // The file is Room's version-6 schema, with Room's own tables as Room leaves them.
      final Database db = sqlite3.open(paths.recipeDb.path);
      try {
        expect(RoomSchema.userVersion(db), 6);
        expect(RoomSchema.validateV6(db), isEmpty);
        final Map<String, TableShape> want = roomShapes(6);
        for (final String t in RoomSchema.tables) {
          expect(TableShape.read(db, t), want[t], reason: t);
        }
        expect(db.select('SELECT id, identity_hash FROM room_master_table').map((Row r) => '${r['id']} ${r['identity_hash']}'),
            <String>['42 ${RoomSchema.identityHash}']);
        expect(db.select('SELECT locale FROM android_metadata').map((Row r) => r['locale']), <String>['en_US']);
        expect(db.select('PRAGMA journal_mode').first.columnAt(0), 'wal');
        if (version >= 2) {
          expect(db.select("SELECT seq FROM sqlite_sequence WHERE name = 'sync_outbox'").first.columnAt(0), 4);
        }
        if (version == 6) {
          // Nothing about the schema was rewritten: sqlite_master is what Room made.
          final Database kotlin = createKotlinDatabase(p.join(root.path, 'fresh-kotlin.db'), 6, wal: false);
          expect(sqliteMaster(db), sqliteMaster(kotlin));
          kotlin.close();
        }
      } finally {
        db.close();
      }
    });
  }

  test('the rows really are in the WAL: the main file alone does not have them', () {
    final AppPaths paths = kotlinPhone(root, 6);
    final String alone = p.join(root.path, 'alone.db');
    paths.recipeDb.copySync(alone);
    final Database db = sqlite3.open(alone);
    try {
      final bool hasRows = db.select("SELECT name FROM sqlite_master WHERE name = 'recipes'").isNotEmpty &&
          count(db, 'recipes') > 0;
      expect(hasRows, isFalse);
    } finally {
      db.close();
    }
  });

  test('a fresh Flutter install creates exactly the schema Room creates', () async {
    final AppPaths paths =
        AppPaths(filesDir: Directory(p.join(root.path, 'files')), cacheDir: Directory(p.join(root.path, 'cache')));
    final TakeoverReport report = await KotlinTakeover(paths).run();
    expect(report.found, isEmpty);
    expect(report.dbCreated, isTrue);
    expect(report.dbVersionBefore, isNull);
    expect(report.backedUp, isFalse);
    final Database flutter = sqlite3.open(paths.recipeDb.path);
    final Database kotlin = createKotlinDatabase(p.join(root.path, 'kotlin.db'), 6);
    try {
      List<String> withoutMetadata(Database d) =>
          sqliteMaster(d).where((String l) => !l.contains('android_metadata')).toList();
      expect(withoutMetadata(flutter), withoutMetadata(kotlin));
      expect(RoomSchema.userVersion(flutter), 6);
      expect(flutter.select('SELECT identity_hash FROM room_master_table WHERE id = 42').first.columnAt(0),
          RoomSchema.identityHash);
      expect(flutter.select('PRAGMA journal_mode').first.columnAt(0), 'wal');
    } finally {
      flutter.close();
      kotlin.close();
    }
  });

  test('the version-6 createSql in room_schema.dart is 6.json exactly', () {
    expect(<String>[...RoomSchema.createV6, RoomSchema.createMasterTable, RoomSchema.insertIdentity(RoomSchema.identityHash)],
        roomCreateStatements(6));
    for (int v = 1; v <= 6; v++) {
      expect(RoomSchema.identityHashes[v], roomSchemaJson(v)['identityHash'], reason: 'v$v');
    }
  });

  test('a recipe.db from a newer app is refused and left exactly as it was', () async {
    final AppPaths paths = kotlinPhone(root, 6);
    final Database db = sqlite3.open(paths.recipeDb.path);
    db.execute('PRAGMA user_version = 7');
    db.close();
    final List<int> before = paths.recipeDb.readAsBytesSync();
    await expectLater(KotlinTakeover(paths).run(), throwsA(isA<DatabaseTooNewException>()));
    expect(paths.recipeDb.readAsBytesSync(), before);
    expect(paths.takeoverMarker.existsSync(), isFalse);
    expect(paths.kotlinBackupDir.existsSync(), isTrue, reason: 'the backup was made before anything was opened');
  });

  test('a version-6 file with another identity hash is refused (Room would not open it)', () async {
    final AppPaths paths = kotlinPhone(root, 6);
    final Database db = sqlite3.open(paths.recipeDb.path);
    db.execute("UPDATE room_master_table SET identity_hash = 'something-else' WHERE id = 42");
    db.close();
    await expectLater(KotlinTakeover(paths).run(), throwsA(isA<RoomIntegrityException>()));
    expect(paths.takeoverMarker.existsSync(), isFalse);
  });

  test('a failed migration rolls back: the file stays at its old version with every row', () async {
    final AppPaths paths = kotlinPhone(root, 4);
    final Database db = sqlite3.open(paths.recipeDb.path);
    // Something Room would also trip over: plan already has a course column, so ALTER TABLE fails half way through.
    db.execute('ALTER TABLE plan ADD COLUMN course TEXT');
    db.close();
    await expectLater(KotlinTakeover(paths).run(), throwsA(isA<SqliteException>()));
    final Database after = sqlite3.open(paths.recipeDb.path);
    try {
      expect(RoomSchema.userVersion(after), 4);
      expect(count(after, 'recipes'), 3);
      expect(count(after, 'pantry'), 5);
      expect(after.select("SELECT name FROM sqlite_master WHERE name = 'photo_notes'"), isEmpty);
    } finally {
      after.close();
    }
  });
}
