// Port of core/sync/SyncOutboxWriter.kt plus the local half of core/sync/SyncMappers.kt (SyncCollection and the
// field maps the outbox stores), and since Phase 4 the decode half of SyncMappers (decode, normalize, alreadyHere,
// keepPhoto). Pushing the rows to Firestore is lib/services/sync/firestore_sync_service.dart; LocalSyncStore is
// local_sync_store.dart.
//
// fieldsJson is written as kotlinx prints a JsonObject (JsonElement.toString, kotlinx_json.dart), the same text Kotlin
// stored with RecipeJson.encodeToString(JsonObject.serializer(), ...): doubles stay doubles (pantry fraction 1.0, never
// 1), longs have no decimal point, keys keep their order.
import 'package:collection/collection.dart';
import 'package:drift/drift.dart' show QueryRow, Variable;

import '../domain/kotlin_compat.dart';
import '../domain/model/models.dart';
import '../domain/recipe_photos.dart';
import '../domain/sync/field_merge.dart';
import 'database/recipe_database.dart';

/// Kotlin `typealias Clock = () -> Long` (epoch millis).
typedef Clock = int Function();

/// Kotlin `SyncCollection`: the four per-user collections, `users/{uid}/{segment}/{docId}`.
enum SyncCollection {
  recipes('RECIPES', 'recipes', 'recipes'),
  pantry('PANTRY', 'pantry', 'pantry'),
  plan('PLAN', 'plan', 'plan'),
  grocery('GROCERY', 'grocery', 'grocery');

  const SyncCollection(this.wire, this.segment, this.table);

  /// The Kotlin enum name.
  final String wire;
  final String segment;
  final String table;

  String path(String uid) => 'users/$uid/$segment';

  /// Family (2026-11-27): the plan and the grocery list can be a family's, `families/{fid}/{segment}`.
  bool get familyShared => this == plan || this == grocery;

  String familyPath(String familyId) => 'families/$familyId/$segment';

  /// Where [uid]'s writes to this collection go: the family's copy while [familyId] is routed, else their own.
  String pathFor(String uid, String? familyId) => familyId != null && familyShared ? familyPath(familyId) : path(uid);

  /// `users/{uid}/recipes` -> [recipes]; `families/{fid}/plan|grocery` -> [plan] / [grocery]; anything else
  /// (groups, unknown) -> null.
  static SyncCollection? fromPath(String path) {
    final List<String> parts = path.split('/');
    if (parts.length != 3 || parts[1].kotlinIsBlank) return null;
    if (parts[0] != 'users' && parts[0] != 'families') return null;
    for (final SyncCollection c in values) {
      if (c.segment == parts[2]) return parts[0] == 'users' || c.familyShared ? c : null;
    }
    return null;
  }

  /// The family id inside a `families/{fid}/...` path, or null.
  static String? familyOf(String path) {
    final List<String> parts = path.split('/');
    return parts.length >= 2 && parts[0] == 'families' ? parts[1] : null;
  }

  /// The uid inside a `users/{uid}/...` path, or null.
  static String? uidOf(String path) {
    final List<String> parts = path.split('/');
    return parts.length >= 2 && parts[0] == 'users' ? parts[1] : null;
  }

  @override
  String toString() => wire;
}

/// Kotlin `SyncMappers`: domain object <-> synced fields.
abstract final class SyncMappers {
  static const String sortOrder = 'sortOrder';

  /// Only photo backup and an explicit change of photo write this field: never part of a whole-row upload.
  static const String photoRef = 'photoRef';

  static const String _photo = 'photo';

  /// Every serial property, defaults included (FullJson, encodeDefaults = true), without "id".
  static Map<String, JsonElement> _fieldsOf(Map<String, Object?> full) {
    final JsonObject obj = JsonElement.from(full) as JsonObject;
    return <String, JsonElement>{
      for (final MapEntry<String, JsonElement> e in obj.content.entries)
        if (e.key != 'id') e.key: e.value,
    };
  }

  static Map<String, JsonElement> recipeFields(Recipe r) => _fieldsOf(r.toJson(encodeDefaults: true));

  static Map<String, JsonElement> pantryFields(PantryItem p) => _fieldsOf(p.toJson(encodeDefaults: true));

  static Map<String, JsonElement> planFields(PlanEntry p) => _fieldsOf(p.toJson(encodeDefaults: true));

  static Map<String, JsonElement> groceryFields(GroceryItem g, int order) =>
      <String, JsonElement>{..._fieldsOf(g.toJson(encodeDefaults: true)), sortOrder: JsonPrimitive(order)};

  static String? photoOf(Map<String, JsonElement> fields) {
    final JsonElement? p = fields[_photo];
    return p is JsonPrimitive ? p.contentOrNull : null;
  }

  /// A recipe's photo file lives on one phone, so its path is not uploaded (0.2.11).
  static Map<String, JsonElement> withoutLocalPhoto(String collectionPath, Map<String, JsonElement> fields) =>
      SyncCollection.fromPath(collectionPath) == SyncCollection.recipes && RecipePhotos.isLocal(photoOf(fields))
          ? <String, JsonElement>{
              for (final MapEntry<String, JsonElement> e in fields.entries)
                if (e.key != _photo) e.key: e.value,
            }
          : fields;

  // ------------------------------------------------------------------ decode half (Phase 4)

  /// [overlaid] with the photo this phone should show: see [RecipePhotos.afterSync].
  static Map<String, JsonElement> keepPhoto(Map<String, JsonElement>? local, Map<String, JsonElement> overlaid) {
    final String? here = local == null ? null : photoOf(local);
    if (here == null) return overlaid;
    final String? keep = RecipePhotos.afterSync(here, photoOf(overlaid));
    return keep == here ? <String, JsonElement>{...overlaid, _photo: JsonPrimitive(here)} : overlaid;
  }

  static const String _updatedAt = 'updatedAt';

  static const MapEquality<String, JsonElement> _mapEq = MapEquality<String, JsonElement>();

  /// Is [incoming] already what this phone has? The object's own `updatedAt` alone, when this phone's is the same or
  /// later, is not a difference (up to 0.2.10 a row's time ran a few milliseconds ahead of the echoed field).
  static bool alreadyHere(Map<String, JsonElement> local, Map<String, JsonElement> incoming) {
    if (_mapEq.equals(local, incoming)) return true;
    if (!_mapEq.equals(_without(local, _updatedAt), _without(incoming, _updatedAt))) return false;
    return (longOrNull(local[_updatedAt]) ?? 0) >= (longOrNull(incoming[_updatedAt]) ?? 0);
  }

  static Map<String, JsonElement> _without(Map<String, JsonElement> m, String key) =>
      <String, JsonElement>{for (final MapEntry<String, JsonElement> e in m.entries) if (e.key != key) e.key: e.value};

  /// kotlinx `(element as? JsonPrimitive)?.longOrNull`: an integer literal (quoted or not) that fits 64 bits. kotlinx
  /// also reads an exponent form such as `1e3`; no Coquina writer produces one, so it reads as null here.
  static int? longOrNull(JsonElement? e) {
    if (e is! JsonPrimitive || e is JsonNull) return null;
    final String c = e.content;
    if (!_integer.hasMatch(c)) return null;
    return int.tryParse(c);
  }

  /// kotlinx `intOrNull`: [longOrNull] within 32 bits.
  static int? intOrNull(JsonElement? e) {
    final int? v = longOrNull(e);
    return v != null && v == v.toSigned(32) ? v : null;
  }

  static final RegExp _integer = RegExp(r'^-?[0-9]+$');

  /// Kotlin `decode`: the fields minus `isDeleted`, plus `id`, decoded with Room's RecipeJson rules (strict: unknown
  /// keys ignored, no coercion). Null when they don't decode.
  static T? decode<T>(T Function(Map<String, Object?>) fromJson, String id, Map<String, JsonElement> fields) {
    try {
      final JsonObject obj = JsonObject(<String, JsonElement>{
        for (final MapEntry<String, JsonElement> e in fields.entries)
          if (e.key != FieldMerge.deleted) e.key: e.value,
        'id': JsonPrimitive(id),
      });
      return fromJson(KotlinJson.decodeObject(obj.toDart(), r'$'));
    } on Object {
      // Kotlin runCatching: any failure (missing field, wrong type, unknown enum) means "skip this document".
      return null;
    }
  }

  static Recipe? decodeRecipe(String id, Map<String, JsonElement> fields) => decode(Recipe.fromJson, id, fields);

  static PlanEntry? decodePlan(String id, Map<String, JsonElement> fields) => decode(PlanEntry.fromJson, id, fields);

  static GroceryItem? decodeGrocery(String id, Map<String, JsonElement> fields) =>
      decode(GroceryItem.fromJson, id, fields);

  /// A pantry doc, sync-compatible both ways (0.2.4): see PantryItem.reconciled.
  static PantryItem? decodePantry(String id, Map<String, JsonElement> fields) =>
      decode(PantryItem.fromJson, id, fields)?.reconciled();

  /// Re-encodes so two field maps that mean the same object compare equal (full field set). Null = undecodable.
  static Map<String, JsonElement>? normalize(SyncCollection c, String id, Map<String, JsonElement> fields) {
    switch (c) {
      case SyncCollection.recipes:
        final Recipe? r = decodeRecipe(id, fields);
        return r == null ? null : recipeFields(r);
      case SyncCollection.pantry:
        final PantryItem? p = decodePantry(id, fields);
        return p == null ? null : pantryFields(p);
      case SyncCollection.plan:
        final PlanEntry? e = decodePlan(id, fields);
        return e == null ? null : planFields(e);
      case SyncCollection.grocery:
        final GroceryItem? g = decodeGrocery(id, fields);
        return g == null ? null : groceryFields(g, intOrNull(fields[sortOrder]) ?? 0);
    }
  }
}

/// Kotlin `SyncOutboxWriter`: the repositories' hook into sync. After a local save they hand over the object before
/// and after; only the fields that changed are queued in sync_outbox, stamped with the write's time. Does nothing
/// while nobody is signed in: rows keep `pendingSync = 1` and are uploaded whole at the next sign-in.
class SyncOutboxWriter {
  SyncOutboxWriter(this._db, this._uid, this._clock, {String? Function()? familyId})
      : _familyId = familyId; // ignore: prefer_initializing_formals

  /// Kotlin `SyncOutboxWriter.none(db)`: never records (tests, or a container without sync).
  factory SyncOutboxWriter.none(RecipeDatabase db) => SyncOutboxWriter(db, () => null, () => 0);

  final RecipeDatabase _db;
  final String? Function() _uid;
  final Clock _clock;

  /// Family (2026-11-27): the family whose plan and list the tables hold (FamilyRoute.active), or null.
  final String? Function()? _familyId;

  /// True while someone is signed in, i.e. when computing a "before" copy is worth the read.
  bool get active => _uid() != null;

  /// Who is signed in, or null.
  String? get owner => _uid();

  /// [at] = the write's last-write-wins stamp (the seeded samples pass their fixed, very old time).
  Future<void> recipe(Recipe? before, Recipe after, {int? at}) => _record(SyncCollection.recipes, after.id,
      before == null ? null : SyncMappers.recipeFields(before), SyncMappers.recipeFields(after), at ?? _clock());

  Future<void> pantry(PantryItem? before, PantryItem after, {int? at}) => _record(SyncCollection.pantry, after.id,
      before == null ? null : SyncMappers.pantryFields(before), SyncMappers.pantryFields(after), at ?? _clock());

  Future<void> plan(PlanEntry? before, PlanEntry after, {int? at}) => _record(SyncCollection.plan, after.id,
      before == null ? null : SyncMappers.planFields(before), SyncMappers.planFields(after), at ?? _clock());

  Future<void> grocery((GroceryItem, int)? before, GroceryItem after, int sortOrder, {int? at}) => _record(
        SyncCollection.grocery,
        after.id,
        before == null ? null : SyncMappers.groceryFields(before.$1, before.$2),
        SyncMappers.groceryFields(after, sortOrder),
        at ?? _clock(),
      );

  /// Photo backup: where the recipe's photo is kept, stamped just after the recipe's own last edit.
  Future<void> photoRef(String owner, Recipe recipe, String ref) => enqueue(SyncCollection.recipes.path(owner),
      recipe.id, <String, JsonElement>{SyncMappers.photoRef: JsonPrimitive(ref)}, recipe.updatedAt + 1);

  /// A soft delete: an `isDeleted = true` tombstone with its own timestamp.
  Future<void> deleted(SyncCollection c, String docId, {int? at}) async {
    final String? u = _uid();
    if (u == null) return;
    final String to = await _neverSentOwner(c, docId, u) ?? u;
    await enqueue(c.pathFor(to, _familyId?.call()), docId, <String, JsonElement>{FieldMerge.deleted: JsonPrimitive(true)},
        at ?? _clock(),
        writerUid: to);
  }

  /// Phase 6 prep, Fable-pass fix (Kotlin P2, shared phone): the account that made [docId] while signed in but never
  /// got to send it (sync_owned `<table>!`), when that is not [signedIn]. Such a row stays on the phone for its account
  /// after another one signs in; a change to it is queued for that account and waits for it, so it is never uploaded
  /// into the account now signed in (Kotlin 0.2.12 sent it there).
  Future<String?> _neverSentOwner(SyncCollection c, String docId, String signedIn) async {
    final List<QueryRow> rows = await _db.customSelect(
      'SELECT uid FROM sync_owned WHERE "tableName" = ? AND docId = ? AND uid != ? LIMIT 1',
      variables: <Variable<Object>>[
        Variable<String>(c.table + SyncOwnedEntity.neverSent),
        Variable<String>(docId),
        Variable<String>(signedIn),
      ],
    ).get();
    return rows.isEmpty ? null : rows.first.read<String>('uid');
  }

  /// [before] null = a new object: every field is queued, defaults included, except photoRef.
  Future<void> _record(
    SyncCollection c,
    String docId,
    Map<String, JsonElement>? before,
    Map<String, JsonElement> after,
    int at,
  ) async {
    final String? u = _uid();
    if (u == null) return;
    Map<String, JsonElement> changed = FieldMerge.diff(before, after);
    if (before == null) {
      changed = <String, JsonElement>{
        for (final MapEntry<String, JsonElement> e in changed.entries)
          if (e.key != SyncMappers.photoRef) e.key: e.value,
      };
    }
    if (changed.isEmpty) return;
    final String to = await _neverSentOwner(c, docId, u) ?? u;
    await enqueue(c.pathFor(to, _familyId?.call()), docId, changed, at, writerUid: to);
  }

  /// Queues [fields] for `collectionPath/docId`, stamped [at], tagged with the signed-in uid ([writerUid] overrides).
  /// Todd's change (1.0.3): drops every queued write to [collectionPath]/[docId], e.g. a not-yet-sent group vote
  /// that is being taken back (so it cannot recreate the doc after the delete). Returns how many rows went.
  Future<int> dropQueued(String collectionPath, String docId) async {
    final List<int> ids = <int>[];
    int after = 0;
    while (true) {
      final List<SyncOutboxEntity> page = await _db.syncOutboxDao().nextAfter(after, 200);
      if (page.isEmpty) break;
      for (final SyncOutboxEntity e in page) {
        if (e.collection == collectionPath && e.docId == docId) ids.add(e.id);
      }
      after = page.last.id;
    }
    if (ids.isNotEmpty) await _db.syncOutboxDao().delete(ids);
    return ids.length;
  }

  Future<void> enqueue(String collectionPath, String docId, Map<String, JsonElement> fields, int at,
      {Object? writerUid = _signedIn}) async {
    final Map<String, JsonElement> sent = SyncMappers.withoutLocalPhoto(collectionPath, fields);
    if (sent.isEmpty) return;
    await _db.syncOutboxDao().enqueue(SyncOutboxEntity(
          collection: collectionPath,
          docId: docId,
          fieldsJson: JsonObject(sent).toString(),
          createdAt: at,
          writerUid: identical(writerUid, _signedIn) ? _uid() : writerUid as String?,
        ));
  }

  static const Object _signedIn = Object();
}
