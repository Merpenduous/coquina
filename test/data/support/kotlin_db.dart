// Builds recipe.db files exactly as the Kotlin app's Room 2.8.5 would have left them at a given schema version, from
// the exported schemas (copied into test/data/fixtures/room_schemas, checked against the Kotlin tree by
// room_schemas_copy_test.dart):
// - Android's SQLiteOpenHelper first creates android_metadata(locale) with one row;
// - Room's createAllTables runs each entity's createSql, then its indices, in @Database entity order;
// - then the two room_master_table set-up queries (identity hash of that version);
// - SQLiteOpenHelper.setVersion sets PRAGMA user_version;
// - Room's default journal mode is WAL (sqlite_sequence appears once an AUTOINCREMENT table exists).
//
// Also MigrationTestHelper.runMigrationsAndValidate's Dart twin: run the given migrations, validate against the
// target version's schema (Room's TableInfo comparison), update the identity hash (RoomOpenHelper.updateIdentity).
import 'dart:convert';
import 'dart:io';

import 'package:coquina/data/database/room_schema.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/common.dart' show CommonDatabase;
import 'package:sqlite3/sqlite3.dart';

Map<String, Object?> roomSchemaJson(int version) =>
    (jsonDecode(File('test/data/fixtures/room_schemas/$version.json').readAsStringSync()) as Map<String, Object?>)['database']!
        as Map<String, Object?>;

/// Every statement Room's createAllTables ran for [version], then its setup queries.
List<String> roomCreateStatements(int version) {
  final Map<String, Object?> db = roomSchemaJson(version);
  final List<String> out = <String>[];
  for (final Object? e in db['entities']! as List<Object?>) {
    final Map<String, Object?> entity = e! as Map<String, Object?>;
    final String table = entity['tableName']! as String;
    out.add((entity['createSql']! as String).replaceAll(r'${TABLE_NAME}', table));
    for (final Object? i in (entity['indices'] as List<Object?>?) ?? const <Object?>[]) {
      out.add(((i! as Map<String, Object?>)['createSql']! as String).replaceAll(r'${TABLE_NAME}', table));
    }
  }
  out.addAll(<String>[for (final Object? q in db['setupQueries']! as List<Object?>) q! as String]);
  return out;
}

/// MigrationTestHelper.createDatabase(version) on a file at [path] (WAL, android_metadata, user_version).
Database createKotlinDatabase(String path, int version, {bool wal = true}) {
  final Database db = sqlite3.open(path);
  if (wal) db.execute('PRAGMA journal_mode=WAL');
  db.execute('CREATE TABLE IF NOT EXISTS android_metadata (locale TEXT)');
  db.execute("INSERT INTO android_metadata (locale) VALUES ('en_US')");
  db.execute('BEGIN');
  for (final String sql in roomCreateStatements(version)) {
    db.execute(sql);
  }
  db.execute('PRAGMA user_version = $version');
  db.execute('COMMIT');
  return db;
}

/// Room's TableInfo shapes of every entity table of [version] (built in memory from its createSql).
Map<String, TableShape> roomShapes(int version) {
  final Database scratch = sqlite3.openInMemory();
  try {
    for (final String sql in roomCreateStatements(version)) {
      scratch.execute(sql);
    }
    final Map<String, Object?> db = roomSchemaJson(version);
    return <String, TableShape>{
      for (final Object? e in db['entities']! as List<Object?>)
        (e! as Map<String, Object?>)['tableName']! as String:
            TableShape.read(scratch, (e as Map<String, Object?>)['tableName']! as String)!,
    };
  } finally {
    scratch.close();
  }
}

/// MigrationTestHelper.runMigrationsAndValidate(version, migrations): reopens [path], runs [migrations] in one
/// transaction, checks every entity table of [version] (and no table more), updates the identity hash and the
/// user_version, and returns the open connection.
Database runMigrationsAndValidate(String path, int version, List<void Function(CommonDatabase)> migrations) {
  final Database db = sqlite3.open(path);
  db.execute('BEGIN');
  try {
    for (final void Function(CommonDatabase) m in migrations) {
      m(db);
    }
    final Map<String, TableShape> want = roomShapes(version);
    final Set<String> have = <String>{
      for (final Row r in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT IN ('android_metadata', 'room_master_table', 'sqlite_sequence')"))
        r['name'] as String,
    };
    if (!have.containsAll(want.keys) || !want.keys.toSet().containsAll(have)) {
      throw StateError('tables after migration $have, expected ${want.keys}');
    }
    for (final MapEntry<String, TableShape> e in want.entries) {
      final TableShape got = TableShape.read(db, e.key)!;
      if (got != e.value) throw StateError('Migration didn\'t properly handle ${e.key}: expected ${e.value}, found $got');
    }
    db.execute(RoomSchema.createMasterTable);
    db.execute(RoomSchema.insertIdentity(RoomSchema.identityHashes[version]!));
    db.execute('PRAGMA user_version = $version');
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    db.close();
    rethrow;
  }
  return db;
}

/// sqlite_master as (type, name, tbl_name, sql) lines, sorted; SQL whitespace collapsed and `IF NOT EXISTS` dropped
/// (SQLite stores the statement without it).
List<String> sqliteMaster(CommonDatabase db) => <String>[
      for (final Row r in db.select('SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY type, name'))
        '${r['type']} ${r['name']} ${r['tbl_name']} ${_normalise(r['sql'] as String?)}',
    ];

String _normalise(String? sql) =>
    sql == null ? 'null' : sql.replaceAll(RegExp(r'\s+'), ' ').replaceAll('IF NOT EXISTS ', '').trim();

int count(CommonDatabase db, String table) => db.select('SELECT COUNT(*) FROM $table').first.columnAt(0) as int;

/// A fresh directory under the system temp dir, deleted by [deleteTemp].
Directory newTemp(String name) => Directory.systemTemp.createTempSync('coquina_$name');

void deleteTemp(Directory d) {
  try {
    if (d.existsSync()) d.deleteSync(recursive: true);
  } on FileSystemException {
    // Windows can hold a just-closed SQLite file for a moment; the OS temp cleaner takes it later.
  }
}

String dbPath(Directory d) => p.join(d.path, 'recipe.db');
