// Port of LocalSyncStore (core/sync/SyncMappers.kt): raw access to the synced tables, including soft-deleted rows and
// the sync columns the DAOs hide. Reads are plain SQL (the shared DAOs stay untouched); writes go through the DAOs'
// upserts so the drift watchers (Room's observers in Kotlin) refresh.
//
// drift transactions are zone-bound: called inside `db.withTransaction`, these reads and writes run in that
// transaction, which is what Kotlin's `io()` context switch achieves.
import 'package:drift/drift.dart';

import '../domain/kotlinx_json.dart';
import '../domain/model/meal_slot.dart';
import '../domain/model/models.dart';
import 'database/recipe_database.dart';
import 'recipe_decoder.dart';
import 'repositories.dart' show toRecipeEntity;
import 'sync_outbox_writer.dart';

/// Kotlin `LocalSyncStore.Row`.
final class LocalSyncRow {
  const LocalSyncRow(this.fields, this.deleted, this.pendingSync, this.updatedAt);

  final Map<String, JsonElement> fields;
  final bool deleted;
  final bool pendingSync;
  final int updatedAt;

  @override
  String toString() => 'Row(fields=$fields, deleted=$deleted, pendingSync=$pendingSync, updatedAt=$updatedAt)';
}

class LocalSyncStore {
  LocalSyncStore(this._db);

  final RecipeDatabase _db;

  Future<LocalSyncRow?> row(SyncCollection c, String id) async {
    final List<(String, LocalSyncRow)> rows =
        await _rows(c, 'SELECT * FROM ${_table(c)} WHERE id = ?', <Variable<Object>>[Variable<String>(id)]);
    return rows.isEmpty ? null : rows.first.$2;
  }

  /// Rows changed locally since their last sync (pendingSync = 1), deleted ones included.
  Future<List<(String, LocalSyncRow)>> pendingRows(SyncCollection c) =>
      _rows(c, 'SELECT * FROM ${_table(c)} WHERE pendingSync = 1', const <Variable<Object>>[]);

  /// Every row (kept for tests and repair).
  Future<List<(String, LocalSyncRow)>> allRows(SyncCollection c) =>
      _rows(c, 'SELECT * FROM ${_table(c)}', const <Variable<Object>>[]);

  /// Queued outbox writes for one document, oldest first: (fields, createdAt).
  Future<List<(Map<String, JsonElement>, int)>> outboxFor(String collection, String docId) async {
    final List<QueryRow> rows = await _db.customSelect(
      'SELECT fieldsJson, createdAt FROM sync_outbox WHERE collection = ? AND docId = ? ORDER BY id',
      variables: <Variable<Object>>[Variable<String>(collection), Variable<String>(docId)],
    ).get();
    return <(Map<String, JsonElement>, int)>[
      for (final QueryRow r in rows) (parseFields(r.read<String>('fieldsJson')), r.read<int>('createdAt')),
    ];
  }

  Future<Set<String>> outboxDocIds(String collection) async => (await _db.syncOutboxDao().docIds(collection)).toSet();

  Future<void> markSynced(SyncCollection c, String id) async {
    await _db.customUpdate(
      'UPDATE ${_table(c)} SET pendingSync = 0 WHERE id = ?',
      variables: <Variable<Object>>[Variable<String>(id)],
      updates: <TableInfo<Table, Object?>>{_tableInfo(c)},
      updateKind: UpdateKind.update,
    );
  }

  /// Writes merged fields as the row (through the DAO). False when the fields don't decode (bad remote data).
  Future<bool> write(SyncCollection c, String id, Map<String, JsonElement> fields,
      {required bool deleted, required int updatedAt, required bool pendingSync}) async {
    switch (c) {
      case SyncCollection.recipes:
        final Recipe? r = SyncMappers.decodeRecipe(id, fields);
        if (r == null) return false;
        final Recipe stamped = r.updatedAt > 0 ? r : r.copyWith(updatedAt: updatedAt);
        await _db.recipesDao().upsert(toRecipeEntity(stamped).copyWith(isDeleted: deleted, pendingSync: pendingSync));
      case SyncCollection.pantry:
        final PantryItem? p = SyncMappers.decodePantry(id, fields);
        if (p == null) return false;
        await _db.pantryDao().upsertAll(<PantryEntity>[
          PantryEntity(p.id, p.name, p.category, p.level, p.note, p.usesSinceRestock,
              p.updatedAt > updatedAt ? p.updatedAt : updatedAt,
              isDeleted: deleted, pendingSync: pendingSync, fraction: p.fraction),
        ]);
      case SyncCollection.plan:
        final PlanEntry? e = SyncMappers.decodePlan(id, fields);
        if (e == null) return false;
        // course stays null when the doc has none (a 0.2.4 phone): PlanRepository picks the default on read.
        await _db.planDao().upsertAll(<PlanEntity>[
          PlanEntity(e.id, e.epochDay, e.kind, e.title, e.recipeId, e.servings, e.note, e.makesExtra, updatedAt,
              isDeleted: deleted, pendingSync: pendingSync, course: e.course),
        ]);
      case SyncCollection.grocery:
        final GroceryItem? g = SyncMappers.decodeGrocery(id, fields);
        if (g == null) return false;
        final int order = SyncMappers.intOrNull(fields[SyncMappers.sortOrder]) ?? 0;
        await _db.groceryDao().upsertAll(<GroceryEntity>[
          GroceryEntity(g.id, g.checked, order, RecipeJson.encodeGrocery(g), updatedAt,
              isDeleted: deleted, pendingSync: pendingSync),
        ]);
    }
    return true;
  }

  /// Family (2026-11-27): empties a table WITHOUT queueing anything (FamilyTables moves the rows aside first).
  Future<void> clear(SyncCollection c) async {
    await _db.customUpdate(
      'DELETE FROM ${_table(c)}',
      updates: <TableInfo<Table, Object?>>{_tableInfo(c)},
      updateKind: UpdateKind.delete,
    );
  }

  static String _table(SyncCollection c) => c == SyncCollection.plan ? '"plan"' : c.table;

  TableInfo<Table, Object?> _tableInfo(SyncCollection c) => switch (c) {
        SyncCollection.recipes => _db.recipes,
        SyncCollection.pantry => _db.pantry,
        SyncCollection.plan => _db.plan,
        SyncCollection.grocery => _db.grocery,
      };

  Future<List<(String, LocalSyncRow)>> _rows(SyncCollection c, String sql, List<Variable<Object>> args) async {
    final List<QueryRow> rows = await _db.customSelect(sql, variables: args).get();
    final List<(String, LocalSyncRow)> out = <(String, LocalSyncRow)>[];
    for (final QueryRow r in rows) {
      try {
        out.add(_readRow(c, r));
      } on Object {
        // Kotlin runCatching per row: an unreadable row is left out.
      }
    }
    return out;
  }

  (String, LocalSyncRow) _readRow(SyncCollection c, QueryRow cur) {
    final Map<String, Object?> d = cur.data;
    String str(String col) => d[col]! as String;
    String? strOrNull(String col) => d[col] as String?;
    int long(String col) => d[col]! as int;
    int? intOrNull(String col) => d[col] as int?;
    final String id = str('id');
    final Map<String, JsonElement> fields = switch (c) {
      SyncCollection.recipes => SyncMappers.recipeFields(RecipeJson.decodeRecipe(str('json'))),
      SyncCollection.pantry => SyncMappers.pantryFields(PantryItem(
          id,
          str('name'),
          category: PantryCategory.fromWire(str('category')) ?? PantryCategory.other,
          level: PantryLevel.fromWire(str('level')) ?? PantryLevel.full,
          note: strOrNull('note'),
          usesSinceRestock: long('usesSinceRestock').toSigned(32),
          updatedAt: long('updatedAt'),
          fraction: (d['fraction']! as num).toDouble(),
        ).reconciled()),
      SyncCollection.plan => SyncMappers.planFields(PlanEntry(
          id,
          long('epochDay'),
          PlanKind.fromWire(str('kind')) ?? PlanKind.note,
          str('title'),
          recipeId: strOrNull('recipeId'),
          servings: intOrNull('servings')?.toSigned(32),
          note: strOrNull('note'),
          makesExtra: long('makesExtra') != 0,
          course: MealSlot.fromName(strOrNull('course')),
        )),
      SyncCollection.grocery =>
        SyncMappers.groceryFields(RecipeJson.decodeGrocery(str('json')), long('sortOrder').toSigned(32)),
    };
    return (id, LocalSyncRow(fields, long('isDeleted') != 0, long('pendingSync') != 0, long('updatedAt')));
  }

  /// Kotlin `LocalSyncStore.parseFields`: a JSON object's fields, or empty when the text is not one.
  static Map<String, JsonElement> parseFields(String json) {
    try {
      final JsonElement e = parseToJsonElement(json);
      return e is JsonObject ? e.content : const <String, JsonElement>{};
    } on Object {
      return const <String, JsonElement>{};
    }
  }
}
