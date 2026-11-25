// A Kotlin 0.2.x phone's data dir for the takeover tests: recipe.db at a given Room version with realistic rows (recipe
// and grocery JSON printed by the real Kotlin models, fixtures/kotlin_room_json.json), kept in the WAL and copied
// while the writer still had it open, the way a phone holds it after the Kotlin process is killed for the update.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'kotlin_db.dart';

final Map<String, String> kotlinJson = (jsonDecode(File('test/data/fixtures/kotlin_room_json.json').readAsStringSync())
        as Map<String, Object?>)['room']!
    .let((Object? m) => (m! as Map<String, Object?>).map((String k, Object? v) => MapEntry<String, String>(k, v! as String)));

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

const String uid = 'uid-Abc_123';
const String cookPhoto = 'file:///data/user/0/digital.bluegrass.coquina/files/cook-photos/c1-1700000000500.jpg';

/// Rows a Kotlin phone at [version] could hold (only the columns that version has).
void seedKotlinRows(Database db, int version) {
  void recipe(String id, String json, String search, int fav, int created, int updated, int deleted, int pending) =>
      db.execute(
        'INSERT INTO recipes (id, boxId, title, searchText, favorite, json, createdAt, updatedAt, isDeleted, pendingSync, remoteId) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)',
        <Object?>[
          id,
          (jsonDecode(json) as Map<String, Object?>)['boxId'] ?? 'my-box',
          (jsonDecode(json) as Map<String, Object?>)['title'],
          search,
          fav,
          json,
          created,
          updated,
          deleted,
          pending,
        ],
      );
  recipe('r1', kotlinJson['recipe1']!, 'soup ', 0, 0, 0, 0, 0);
  recipe('r2', kotlinJson['recipe2']!, 'frittata eggs breakfast quick ', 1, 1700000000000, 1700000000001, 0, 1);
  recipe('r3', kotlinJson['recipe3']!, 'empty simplified ', 0, 0, 0, 1, 1); // soft-deleted, still waiting to sync

  final bool hasFraction = version >= 4;
  void pantry(String id, String name, String cat, String level, String? note, int uses, int at, int del, double fraction) =>
      db.execute(
        'INSERT INTO pantry (id, name, category, level, note, usesSinceRestock, updatedAt, isDeleted, pendingSync'
        '${hasFraction ? ', fraction' : ''}) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1${hasFraction ? ', ?' : ''})',
        <Object?>[id, name, cat, level, note, uses, at, del, if (hasFraction) fraction],
      );
  pantry('p1', 'Salt', 'SPICES', 'FULL', null, 0, 20, 0, 1.0);
  pantry('p2', 'Flour', 'BAKING', 'HALF', 'About half', 2, 21, 0, 0.5);
  pantry('p3', 'Milk', 'FRIDGE', 'LOW', null, 0, 22, 0, 0.25);
  pantry('p4', 'Oil', 'OTHER', 'OUT', null, 1, 23, 0, 0.0);
  pantry('p5', 'Gone', 'OTHER', 'FULL', null, 0, 24, 1, 1.0);

  final bool hasCourse = version >= 5;
  void plan(String id, int day, String kind, String title, String? recipeId, int? servings, String? note, int extra,
          int at, int del, String? course) =>
      db.execute(
        'INSERT INTO plan (id, epochDay, kind, title, recipeId, servings, note, makesExtra, updatedAt, isDeleted, pendingSync'
        '${hasCourse ? ', course' : ''}) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0${hasCourse ? ', ?' : ''})',
        <Object?>[id, day, kind, title, recipeId, servings, note, extra, at, del, if (hasCourse) course],
      );
  plan('e1', 20000, 'NOTE', 'Pizza night', null, null, null, 0, 5, 0, null);
  plan('e2', 20001, 'RECIPE', 'Frittata', 'r2', 6, 'double it', 1, 6, 0, 'SNACK');
  plan('e3', 20002, 'RECIPE', 'Frittata again', 'r2', null, null, 0, 7, 0, null); // a 0.2.4 phone: no course
  plan('e4', 20003, 'LEFTOVERS', 'Gone', null, null, null, 0, 8, 1, 'DINNER');

  db.execute('INSERT INTO grocery (id, checked, sortOrder, json, updatedAt, isDeleted, pendingSync) VALUES (?, 0, 0, ?, 3, 0, 1)',
      <Object?>['g1', kotlinJson['grocery1']]);
  db.execute('INSERT INTO grocery (id, checked, sortOrder, json, updatedAt, isDeleted, pendingSync) VALUES (?, 1, 1, ?, 4, 0, 0)',
      <Object?>['g2', kotlinJson['grocery2']]);

  final bool v6 = version >= 6;
  void cook(String id, String recipeId, int at, int? rating, String? note, String? photo, String? ref, String? owner) =>
      db.execute(
        'INSERT INTO cook_log (id, recipeId, cookedAt, rating, note, photo${v6 ? ', photoRef, ownerUid' : ''}) '
        'VALUES (?, ?, ?, ?, ?, ?${v6 ? ', ?, ?' : ''})',
        <Object?>[id, recipeId, at, rating, note, photo, if (v6) ref, if (v6) owner],
      );
  cook('c1', 'r2', 1700000000500, 5, 'yum', cookPhoto, null, null);
  cook('c2', 'sample-shakshuka', 1700000000600, null, null, null, null, ''); // Kotlin's MIGRATION_5_6 wrote ''
  cook('c3', 'r1', 1700000000400, null, null, null, 'users/$uid/cooks/c3/abc.jpg', uid);

  if (version >= 2) {
    db.execute(
      'INSERT INTO meal_trains (id, groupId, organizerUid, recipientName, address, dropoffWindow, householdSize, allergies, '
      'notes, startEpochDay, endEpochDay, daysNeededMask, giftCardOk, createdAt, updatedAt, isDeleted, pendingSync, remoteId) '
      "VALUES ('t1', 'g42', '$uid', 'The Parkers', '12 Elm Street', '5-6 pm', 4, 'nuts', 'Cooler on the porch', 20000, "
      '20006, 127, 1, 10, 11, 0, 1, NULL)',
    );
    db.execute(
      'INSERT INTO meal_train_slots (id, trainId, epochDay, volunteerUid, volunteerName, dishTitle, recipeId, takeout, note, '
      "updatedAt, isDeleted, pendingSync) VALUES ('s1', 't1', 20000, 'uid-B', 'Bea', 'Lasagna', 'r2', 0, 'no nuts', 12, 0, 1), "
      "('s2', 't1', 20001, NULL, NULL, NULL, NULL, 0, NULL, 10, 0, 1)",
    );
    final bool writer = version >= 3;
    void outbox(String c, String doc, String fields, int at, int attempts, String? w) => db.execute(
          'INSERT INTO sync_outbox (collection, docId, fieldsJson, createdAt, attempts${writer ? ', writerUid' : ''}) '
          'VALUES (?, ?, ?, ?, ?${writer ? ', ?' : ''})',
          <Object?>[c, doc, fields, at, attempts, if (writer) w],
        );
    outbox('users/$uid/recipes', 'r2', '{"favorite":true}', 1700000000001, 0, null);
    outbox('users/$uid/pantry', 'p1', '{"level":"FULL"}', 20, 0, null);
    outbox('groups/g42/mealTrains', 't1', '{"recipientName":"The Parkers","householdSize":4,"fraction":1.0}', 11, 2, uid);
    db.execute('DELETE FROM sync_outbox WHERE id = 2'); // a sent row: ids keep rising past it (sqlite_sequence)
  }
  if (version >= 3) {
    db.execute("INSERT INTO sync_owned (tableName, docId, uid) VALUES ('recipes', 'r1', '$uid'), ('recipes!', 'r2', '$uid'), "
        "('pantry', 'p1', 'uid-other')");
  }
  if (v6) {
    db.execute("INSERT INTO photo_notes (key, uid, kind, at) VALUES ('users/$uid/recipes/r9/old.jpg', '$uid', 'DELETE', 1700000000700)");
  }
}

/// A phone's data dir with a Kotlin-made recipe.db at [version], copied while its writer still held the WAL.
AppPaths kotlinPhone(Directory root, int version) {
  final AppPaths paths =
      AppPaths(filesDir: Directory(p.join(root.path, 'files')), cacheDir: Directory(p.join(root.path, 'cache')));
  paths.filesDir.createSync(recursive: true);
  paths.databasesDir.createSync(recursive: true);
  final Directory build = Directory(p.join(root.path, 'build'))..createSync();
  final String src = p.join(build.path, 'recipe.db');
  final Database db = createKotlinDatabase(src, version);
  db.execute('PRAGMA wal_autocheckpoint=0'); // keep every row in recipe.db-wal, as an un-checkpointed phone does
  seedKotlinRows(db, version);
  for (final String suffix in <String>['', '-wal', '-shm']) {
    final File f = File('$src$suffix');
    if (f.existsSync()) f.copySync('${paths.recipeDb.path}$suffix');
  }
  db.close();
  return paths;
}

