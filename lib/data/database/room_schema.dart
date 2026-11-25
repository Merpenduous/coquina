// Room's side of recipe.db, done by hand on the raw SQLite connection before drift sees it:
// - a new file gets Room's exact version-6 createSql (RecipeDatabase_Impl.createAllTables) and room_master_table;
// - an old file (user_version 1..5) is upgraded with core/data/Migrations.kt's statements, verbatim, in one
//   transaction together with the new user_version and identity hash (as Room's RoomOpenHelper.onUpgrade does);
// - a version-6 file is checked against Room's identity hash and opened as it is;
// - anything newer than 6 is refused: there is no downgrade and never a destructive fallback (Database.kt:23).
// drift then opens a database already at user_version 6 = its schemaVersion, so its own migrator never runs.
//
// Room's own tables are kept: room_master_table (its hash is rewritten after an upgrade, exactly as Room does),
// sqlite_sequence (keeps sync_outbox ids rising) and android_metadata (made by Android's SQLiteOpenHelper; never
// touched, never created here). Times and booleans are whatever Kotlin wrote; nothing here rewrites a row except the
// three migration fills Kotlin itself runs (pantry.fraction, plan.course, cook_log.ownerUid).
import 'dart:convert';

import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

import '../../domain/model/meal_slot.dart';

/// recipe.db at a user_version above 6 (written by a newer app). Kotlin would throw "A migration from 7 to 6 was
/// required but not found"; nothing is changed.
class DatabaseTooNewException implements Exception {
  DatabaseTooNewException(this.version);

  final int version;

  @override
  String toString() => 'DatabaseTooNewException: recipe.db is at version $version; this app knows up to '
      '${RoomSchema.version}. Nothing was changed.';
}

/// Room would refuse to open this file (identity hash mismatch, a version-0 file that already has tables, or a
/// schema that does not validate). Nothing is changed.
class RoomIntegrityException implements Exception {
  RoomIntegrityException(this.message);

  final String message;

  @override
  String toString() => 'RoomIntegrityException: $message';
}

/// What [RoomSchema.prepare] did to the file.
final class RoomOpenResult {
  const RoomOpenResult(this.versionBefore, {required this.created, required this.migrated});

  /// PRAGMA user_version when the file was opened (0 = a new file).
  final int versionBefore;

  /// A new file got the version-6 schema.
  final bool created;

  /// An old file was upgraded from [versionBefore] to 6.
  final bool migrated;

  @override
  String toString() => 'RoomOpenResult(versionBefore=$versionBefore, created=$created, migrated=$migrated)';
}

abstract final class RoomSchema {
  /// `@Database(version = 6)`.
  static const int version = 6;

  /// Identity hash per exported schema (line 5 of each core/schemas/...RecipeDatabase/N.json).
  static const Map<int, String> identityHashes = <int, String>{
    1: 'ce40a527b3ab3ae620726b22ab772fd4',
    2: 'ae2bab05427067ddc0bec1401ce40211',
    3: 'dfc8ca87a38dcd04de1f90c4dc53b9dc',
    4: 'fa7f0cd448bcb370d164bc19a23ac4e3',
    5: 'f34594763c7facd0c148fc00e027d3f6',
    6: '30fad46c811f9dd381ca5271ac002e05',
  };

  static String get identityHash => identityHashes[version]!;

  /// RoomMasterTable.CREATE_QUERY.
  static const String createMasterTable =
      'CREATE TABLE IF NOT EXISTS room_master_table (id INTEGER PRIMARY KEY,identity_hash TEXT)';

  /// RoomMasterTable.createInsertQuery(hash).
  static String insertIdentity(String hash) =>
      "INSERT OR REPLACE INTO room_master_table (id,identity_hash) VALUES(42, '$hash')";

  /// The ten entity tables, in RecipeDatabase's entity order (what Room's clearAllTables empties).
  static const List<String> tables = <String>[
    'recipes', 'pantry', 'plan', 'grocery', 'cook_log', 'meal_trains', 'meal_train_slots', 'sync_outbox', 'sync_owned',
    'photo_notes',
  ];

  /// RecipeDatabase_Impl.createAllTables for version 6, statement for statement (= 6.json createSql with the table
  /// names filled in), without the two room_master_table set-up queries.
  static const List<String> createV6 = <String>[
    'CREATE TABLE IF NOT EXISTS `recipes` (`id` TEXT NOT NULL, `boxId` TEXT NOT NULL, `title` TEXT NOT NULL, '
        '`searchText` TEXT NOT NULL, `favorite` INTEGER NOT NULL, `json` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, '
        '`updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, `pendingSync` INTEGER NOT NULL, `remoteId` TEXT, '
        'PRIMARY KEY(`id`))',
    'CREATE INDEX IF NOT EXISTS `index_recipes_boxId` ON `recipes` (`boxId`)',
    'CREATE INDEX IF NOT EXISTS `index_recipes_updatedAt` ON `recipes` (`updatedAt`)',
    'CREATE TABLE IF NOT EXISTS `pantry` (`id` TEXT NOT NULL, `name` TEXT NOT NULL, `category` TEXT NOT NULL, '
        '`level` TEXT NOT NULL, `note` TEXT, `usesSinceRestock` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, '
        '`isDeleted` INTEGER NOT NULL, `pendingSync` INTEGER NOT NULL, `fraction` REAL NOT NULL DEFAULT 1.0, '
        'PRIMARY KEY(`id`))',
    'CREATE TABLE IF NOT EXISTS `plan` (`id` TEXT NOT NULL, `epochDay` INTEGER NOT NULL, `kind` TEXT NOT NULL, '
        '`title` TEXT NOT NULL, `recipeId` TEXT, `servings` INTEGER, `note` TEXT, `makesExtra` INTEGER NOT NULL, '
        '`updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, `pendingSync` INTEGER NOT NULL, `course` TEXT, '
        'PRIMARY KEY(`id`))',
    'CREATE INDEX IF NOT EXISTS `index_plan_epochDay` ON `plan` (`epochDay`)',
    'CREATE TABLE IF NOT EXISTS `grocery` (`id` TEXT NOT NULL, `checked` INTEGER NOT NULL, `sortOrder` INTEGER NOT NULL, '
        '`json` TEXT NOT NULL, `updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, '
        '`pendingSync` INTEGER NOT NULL, PRIMARY KEY(`id`))',
    'CREATE TABLE IF NOT EXISTS `cook_log` (`id` TEXT NOT NULL, `recipeId` TEXT NOT NULL, `cookedAt` INTEGER NOT NULL, '
        '`rating` INTEGER, `note` TEXT, `photo` TEXT, `photoRef` TEXT, `ownerUid` TEXT, PRIMARY KEY(`id`))',
    'CREATE INDEX IF NOT EXISTS `index_cook_log_recipeId` ON `cook_log` (`recipeId`)',
    'CREATE TABLE IF NOT EXISTS `meal_trains` (`id` TEXT NOT NULL, `groupId` TEXT NOT NULL, '
        '`organizerUid` TEXT NOT NULL, `recipientName` TEXT NOT NULL, `address` TEXT, `dropoffWindow` TEXT, '
        '`householdSize` INTEGER, `allergies` TEXT, `notes` TEXT, `startEpochDay` INTEGER NOT NULL, '
        '`endEpochDay` INTEGER NOT NULL, `daysNeededMask` INTEGER NOT NULL, `giftCardOk` INTEGER NOT NULL, '
        '`createdAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, '
        '`pendingSync` INTEGER NOT NULL, `remoteId` TEXT, PRIMARY KEY(`id`))',
    'CREATE INDEX IF NOT EXISTS `index_meal_trains_groupId` ON `meal_trains` (`groupId`)',
    'CREATE INDEX IF NOT EXISTS `index_meal_trains_updatedAt` ON `meal_trains` (`updatedAt`)',
    'CREATE TABLE IF NOT EXISTS `meal_train_slots` (`id` TEXT NOT NULL, `trainId` TEXT NOT NULL, '
        '`epochDay` INTEGER NOT NULL, `volunteerUid` TEXT, `volunteerName` TEXT, `dishTitle` TEXT, `recipeId` TEXT, '
        '`takeout` INTEGER NOT NULL, `note` TEXT, `updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, '
        '`pendingSync` INTEGER NOT NULL, PRIMARY KEY(`id`))',
    'CREATE INDEX IF NOT EXISTS `index_meal_train_slots_trainId` ON `meal_train_slots` (`trainId`)',
    'CREATE INDEX IF NOT EXISTS `index_meal_train_slots_trainId_epochDay` ON `meal_train_slots` (`trainId`, `epochDay`)',
    'CREATE TABLE IF NOT EXISTS `sync_outbox` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
        '`collection` TEXT NOT NULL, `docId` TEXT NOT NULL, `fieldsJson` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, '
        '`attempts` INTEGER NOT NULL, `writerUid` TEXT)',
    'CREATE INDEX IF NOT EXISTS `index_sync_outbox_collection_docId` ON `sync_outbox` (`collection`, `docId`)',
    'CREATE TABLE IF NOT EXISTS `sync_owned` (`tableName` TEXT NOT NULL, `docId` TEXT NOT NULL, `uid` TEXT NOT NULL, '
        'PRIMARY KEY(`tableName`, `docId`))',
    'CREATE TABLE IF NOT EXISTS `photo_notes` (`key` TEXT NOT NULL, `uid` TEXT NOT NULL, `kind` TEXT NOT NULL, '
        '`at` INTEGER NOT NULL, PRIMARY KEY(`key`))',
  ];

  /// Every migration, in order (Kotlin ALL_MIGRATIONS): index i upgrades version i + 1 to i + 2.
  static const List<void Function(CommonDatabase)> allMigrations = <void Function(CommonDatabase)>[
    migration1To2,
    migration2To3,
    migration3To4,
    migration4To5,
    migration5To6,
  ];

  /// Opens recipe.db the way Room would, on the raw connection: journal mode, then create / upgrade / check. Safe
  /// to call on every open (a version-6 file is only checked). Throws [DatabaseTooNewException] or
  /// [RoomIntegrityException] without changing anything.
  static RoomOpenResult prepare(CommonDatabase db, {bool wal = true}) {
    // Room's default journal mode (AUTOMATIC) is WAL on every phone that is not "low RAM". A WAL file stays WAL (the
    // mode is in the header); a new file gets it here. In-memory databases ignore it.
    if (wal) db.execute('PRAGMA journal_mode=WAL');
    final int before = userVersion(db);
    if (before > version) throw DatabaseTooNewException(before);
    if (before == version) {
      _checkIdentity(db);
      return RoomOpenResult(before, created: false, migrated: false);
    }
    if (before == 0) {
      final List<String> existing = entityTablesIn(db);
      if (existing.isNotEmpty) {
        throw RoomIntegrityException('user_version is 0 but the file already has tables: ${existing.join(', ')}');
      }
      _inTransaction(db, () {
        for (final String sql in createV6) {
          db.execute(sql);
        }
        db.execute(createMasterTable);
        db.execute(insertIdentity(identityHash));
        db.execute('PRAGMA user_version = $version');
      });
      return RoomOpenResult(before, created: true, migrated: false);
    }
    // 1..5: the same file Room would have migrated at its next open.
    _inTransaction(db, () {
      for (int v = before; v < version; v++) {
        allMigrations[v - 1](db);
      }
      // RoomOpenHelper.onUpgrade: validate, then updateIdentity.
      final List<String> problems = validateV6(db);
      if (problems.isNotEmpty) throw RoomIntegrityException('Migration did not produce schema 6: $problems');
      db.execute(createMasterTable);
      db.execute(insertIdentity(identityHash));
      db.execute('PRAGMA user_version = $version');
    });
    return RoomOpenResult(before, created: false, migrated: true);
  }

  static int userVersion(CommonDatabase db) => db.select('PRAGMA user_version').first.values.first! as int;

  /// The entity tables that exist (Room's ten, whatever version).
  static List<String> entityTablesIn(CommonDatabase db) => <String>[
        for (final Row r in db.select("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"))
          if (tables.contains(r['name'])) r['name'] as String,
      ];

  /// RoomOpenHelper.checkIdentity: a file with room_master_table must carry this schema's hash. A file without the
  /// table is accepted when its tables validate (Room's legacy path).
  static void _checkIdentity(CommonDatabase db) {
    final bool hasMaster =
        db.select("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'room_master_table'").isNotEmpty;
    if (hasMaster) {
      final ResultSet rows = db.select('SELECT identity_hash FROM room_master_table WHERE id = 42 LIMIT 1');
      final String? hash = rows.isEmpty ? null : rows.first['identity_hash'] as String?;
      if (hash == identityHash) return;
      throw RoomIntegrityException('identity hash $hash does not match version $version ($identityHash)');
    }
    final List<String> problems = validateV6(db);
    if (problems.isNotEmpty) throw RoomIntegrityException('version-6 file without room_master_table: $problems');
  }

  static void _inTransaction(CommonDatabase db, void Function() body) {
    db.execute('BEGIN EXCLUSIVE');
    try {
      body();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ------------------------------------------------------------------------------------------ Migrations.kt

  /// MIGRATION_1_2: meal trains, their slots, and the sync outbox. Existing tables are untouched.
  static void migration1To2(CommonDatabase db) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS `meal_trains` (`id` TEXT NOT NULL, `groupId` TEXT NOT NULL, '
      '`organizerUid` TEXT NOT NULL, `recipientName` TEXT NOT NULL, `address` TEXT, `dropoffWindow` TEXT, '
      '`householdSize` INTEGER, `allergies` TEXT, `notes` TEXT, `startEpochDay` INTEGER NOT NULL, '
      '`endEpochDay` INTEGER NOT NULL, `daysNeededMask` INTEGER NOT NULL, `giftCardOk` INTEGER NOT NULL, '
      '`createdAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, `isDeleted` INTEGER NOT NULL, '
      '`pendingSync` INTEGER NOT NULL, `remoteId` TEXT, PRIMARY KEY(`id`))',
    );
    db.execute('CREATE INDEX IF NOT EXISTS `index_meal_trains_groupId` ON `meal_trains` (`groupId`)');
    db.execute('CREATE INDEX IF NOT EXISTS `index_meal_trains_updatedAt` ON `meal_trains` (`updatedAt`)');

    db.execute(
      'CREATE TABLE IF NOT EXISTS `meal_train_slots` (`id` TEXT NOT NULL, `trainId` TEXT NOT NULL, '
      '`epochDay` INTEGER NOT NULL, `volunteerUid` TEXT, `volunteerName` TEXT, `dishTitle` TEXT, '
      '`recipeId` TEXT, `takeout` INTEGER NOT NULL, `note` TEXT, `updatedAt` INTEGER NOT NULL, '
      '`isDeleted` INTEGER NOT NULL, `pendingSync` INTEGER NOT NULL, PRIMARY KEY(`id`))',
    );
    db.execute('CREATE INDEX IF NOT EXISTS `index_meal_train_slots_trainId` ON `meal_train_slots` (`trainId`)');
    db.execute(
      'CREATE INDEX IF NOT EXISTS `index_meal_train_slots_trainId_epochDay` ON `meal_train_slots` (`trainId`, `epochDay`)',
    );

    db.execute(
      'CREATE TABLE IF NOT EXISTS `sync_outbox` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      '`collection` TEXT NOT NULL, `docId` TEXT NOT NULL, `fieldsJson` TEXT NOT NULL, '
      '`createdAt` INTEGER NOT NULL, `attempts` INTEGER NOT NULL)',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS `index_sync_outbox_collection_docId` ON `sync_outbox` (`collection`, `docId`)',
    );
  }

  /// MIGRATION_2_3: who queued each outbox write (`writerUid`) and which account each synced row belongs to.
  static void migration2To3(CommonDatabase db) {
    db.execute('ALTER TABLE `sync_outbox` ADD COLUMN `writerUid` TEXT');
    db.execute(
      'CREATE TABLE IF NOT EXISTS `sync_owned` (`tableName` TEXT NOT NULL, `docId` TEXT NOT NULL, '
      '`uid` TEXT NOT NULL, PRIMARY KEY(`tableName`, `docId`))',
    );
  }

  /// MIGRATION_3_4 (0.2.4): levels map to the top of their bucket: FULL 1.0, HALF 0.66, LOW 0.33, OUT 0.0.
  static void migration3To4(CommonDatabase db) {
    db.execute('ALTER TABLE `pantry` ADD COLUMN `fraction` REAL NOT NULL DEFAULT 1.0');
    db.execute(
      "UPDATE `pantry` SET `fraction` = CASE `level` WHEN 'FULL' THEN 1.0 WHEN 'HALF' THEN 0.66 "
      "WHEN 'LOW' THEN 0.33 WHEN 'OUT' THEN 0.0 ELSE 1.0 END",
    );
  }

  /// MIGRATION_4_5 (0.2.5): adds `plan.course` and fills every existing entry from its recipe's FIRST saved course
  /// when that is a slot, otherwise Dinner. `pendingSync` is left alone.
  static void migration4To5(CommonDatabase db) {
    db.execute('ALTER TABLE `plan` ADD COLUMN `course` TEXT');
    final List<(String, MealSlot)> slots = <(String, MealSlot)>[
      for (final Row r in db.select('SELECT p.`id`, r.`json` FROM `plan` p LEFT JOIN `recipes` r ON r.`id` = p.`recipeId`'))
        (r.columnAt(0) as String, planSlotFromRecipeJson(r.columnAt(1) as String?)),
    ];
    final CommonPreparedStatement update = db.prepare('UPDATE `plan` SET `course` = ? WHERE `id` = ?');
    try {
      for (final (String id, MealSlot slot) in slots) {
        update.execute(<Object?>[slot.wire, id]);
      }
    } finally {
      update.close();
    }
  }

  /// MIGRATION_5_6 (0.2.12): photo backup. `cook_log.photoRef`/`ownerUid` and the `photo_notes` table.
  static void migration5To6(CommonDatabase db) {
    db.execute('ALTER TABLE `cook_log` ADD COLUMN `photoRef` TEXT');
    db.execute('ALTER TABLE `cook_log` ADD COLUMN `ownerUid` TEXT');
    // Recipes with the same id in many accounts (starter samples, Cook Together copies): an old cook of one of them
    // could be anybody's who used this phone.
    db.execute(
      "UPDATE `cook_log` SET `ownerUid` = '' WHERE substr(`recipeId`, 1, 7) = 'sample-' OR substr(`recipeId`, 1, 3) = 'ct_'",
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS `photo_notes` (`key` TEXT NOT NULL, `uid` TEXT NOT NULL, `kind` TEXT NOT NULL, '
      '`at` INTEGER NOT NULL, PRIMARY KEY(`key`))',
    );
  }

  /// Kotlin `planSlotFromRecipeJson`: the default slot from a stored recipe's raw JSON (its `courses` names as
  /// written, unknown ones included). Unreadable JSON, no `courses`, or a non-array reads as no courses.
  static MealSlot planSlotFromRecipeJson(String? json) {
    if (json == null) return MealSlot.defaultSlot;
    List<String> names = const <String>[];
    try {
      final Object? root = jsonDecode(json);
      if (root is Map<String, Object?>) {
        final Object? courses = root['courses'];
        if (courses is List<Object?>) names = <String>[for (final Object? c in courses) if (c is String) c];
      }
    } on FormatException {
      names = const <String>[];
    }
    return PlanCourses.defaultSlotOfNames(names);
  }

  // ------------------------------------------------------------------------------------------ validation

  /// Room's onValidateSchema for version 6, as a structural comparison: for each entity table its columns (name, type,
  /// NOT NULL, primary-key position, default) and its indices (name, unique, columns). Empty = valid. Column ORDER is
  /// not compared, as Room does not (an ALTER TABLE column lands after the primary key clause).
  static List<String> validateV6(CommonDatabase db) {
    final List<String> problems = <String>[];
    final Map<String, TableShape> want = expectedV6;
    for (final MapEntry<String, TableShape> e in want.entries) {
      final TableShape? got = TableShape.read(db, e.key);
      if (got == null) {
        problems.add('missing table ${e.key}');
      } else if (got != e.value) {
        problems.add('table ${e.key}: expected ${e.value}, found $got');
      }
    }
    return problems;
  }

  static Map<String, TableShape>? _expectedV6;

  /// The version-6 shapes, read once from an in-memory database built with [createV6].
  static Map<String, TableShape> get expectedV6 => _expectedV6 ??= () {
        final Database scratch = sqlite3.openInMemory();
        try {
          for (final String sql in createV6) {
            scratch.execute(sql);
          }
          return <String, TableShape>{for (final String t in tables) t: TableShape.read(scratch, t)!};
        } finally {
          scratch.close();
        }
      }();
}

/// One table as Room's TableInfo sees it.
final class TableShape {
  TableShape(this.columns, this.indices);

  /// "name type notnull pk default", sorted by name.
  final List<String> columns;

  /// "name unique (col, col)", sorted by name.
  final List<String> indices;

  static TableShape? read(CommonDatabase db, String table) {
    final ResultSet info = db.select('PRAGMA table_info(`$table`)');
    if (info.isEmpty) return null;
    final List<String> cols = <String>[
      for (final Row r in info)
        '${r['name']} ${(r['type'] as String).toUpperCase()} notnull=${r['notnull']} pk=${r['pk']} '
            'default=${r['dflt_value']}',
    ]..sort();
    final List<String> idx = <String>[];
    for (final Row r in db.select('PRAGMA index_list(`$table`)')) {
      final String name = r['name'] as String;
      if (name.startsWith('sqlite_autoindex_')) continue; // the primary key's own index (Room ignores it too)
      final List<String> on = <String>[
        for (final Row c in db.select('PRAGMA index_info(`$name`)')) c['name'] as String,
      ];
      idx.add('$name unique=${r['unique']} (${on.join(', ')})');
    }
    idx.sort();
    return TableShape(cols, idx);
  }

  @override
  bool operator ==(Object other) =>
      other is TableShape && other.columns.join('|') == columns.join('|') && other.indices.join('|') == indices.join('|');

  @override
  int get hashCode => Object.hash(columns.join('|'), indices.join('|'));

  @override
  String toString() => '{columns: $columns, indices: $indices}';
}
