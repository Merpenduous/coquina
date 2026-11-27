// Family (2026-11-27): which plan and grocery list the phone's tables hold. While [active] names a family, the plan
// and grocery tables are THAT family's (synced to families/{fid}/plan|grocery) and the person's own plan and list
// wait in a stash, untouched; leaving puts them back. Recipes and pantry are always personal.
//
// Kept in a small file (files/family_state.json), so a restart knows whose rows the tables hold. Tests keep it in
// memory.
import 'dart:convert';
import 'dart:io';

import '../domain/kotlin_compat.dart';
import '../domain/kotlinx_json.dart';
import 'database/recipe_database.dart';
import 'local_sync_store.dart';
import 'sync_outbox_writer.dart';

/// One saved row of the person's own plan or list.
final class StashedRow {
  const StashedRow(this.id, this.fieldsJson, {required this.deleted, required this.pending, required this.updatedAt});

  final String id;
  final String fieldsJson;
  final bool deleted;
  final bool pending;
  final int updatedAt;

  Map<String, Object?> toJson() =>
      <String, Object?>{'id': id, 'f': fieldsJson, 'd': deleted, 'p': pending, 'u': updatedAt};

  static StashedRow? fromJson(Object? j) {
    if (j is! Map) return null;
    final Object? id = j['id'];
    final Object? f = j['f'];
    if (id is! String || f is! String) return null;
    final Object? u = j['u'];
    return StashedRow(id, f, deleted: j['d'] == true, pending: j['p'] == true, updatedAt: u is int ? u : 0);
  }
}

/// The person's own plan and list, put aside while the tables hold their family's.
final class FamilyStash {
  const FamilyStash({this.plan = const <StashedRow>[], this.grocery = const <StashedRow>[]});

  final List<StashedRow> plan;
  final List<StashedRow> grocery;

  bool get isEmpty => plan.where((StashedRow r) => !r.deleted).isEmpty && grocery.where((StashedRow r) => !r.deleted).isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'plan': <Object?>[for (final StashedRow r in plan) r.toJson()],
        'grocery': <Object?>[for (final StashedRow r in grocery) r.toJson()],
      };

  static FamilyStash fromJson(Object? j) {
    List<StashedRow> rows(Object? v) =>
        v is List ? <StashedRow>[for (final Object? e in v) if (StashedRow.fromJson(e) case final StashedRow r) r] : const <StashedRow>[];
    return j is Map ? FamilyStash(plan: rows(j['plan']), grocery: rows(j['grocery'])) : const FamilyStash();
  }
}

class FamilyRoute {
  FamilyRoute({File? file}) : _file = file; // ignore: prefer_initializing_formals

  /// The state file under [filesDir], or none (memory only).
  factory FamilyRoute.inDir(Directory? filesDir) =>
      FamilyRoute(file: filesDir == null ? null : File('${filesDir.path}${Platform.pathSeparator}family_state.json'));

  final File? _file;
  final MutableStateFlow<String?> _active = MutableStateFlow<String?>(null);

  /// uid -> stash, and whose tables are routed.
  final Map<String, FamilyStash> _stashes = <String, FamilyStash>{};
  String? _uid;
  bool _loaded = false;

  /// The family whose plan and list the tables hold (null = the person's own).
  late final StateFlow<String?> active = _active.asStateFlow();

  /// The account the routing belongs to.
  String? get uid => _uid;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final File? f = _file;
    if (f == null) return;
    try {
      if (!await f.exists()) return;
      final Object? j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      final Object? uid = j['uid'];
      final Object? fid = j['familyId'];
      _uid = uid is String ? uid : null;
      final Object? s = j['stashes'];
      if (s is Map) {
        s.forEach((Object? k, Object? v) {
          if (k is String) _stashes[k] = FamilyStash.fromJson(v);
        });
      }
      _active.value = _uid != null && fid is String && fid.isNotEmpty ? fid : null;
    } on Object {
      // A broken file: nothing routed, nothing stashed (the cloud still has the person's own plan and list).
    }
  }

  Future<void> _save() async {
    final File? f = _file;
    if (f == null) return;
    final String text = jsonEncode(<String, Object?>{
      'uid': _uid,
      'familyId': _active.value,
      'stashes': <String, Object?>{for (final MapEntry<String, FamilyStash> e in _stashes.entries) e.key: e.value.toJson()},
    });
    final File tmp = File('${f.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  FamilyStash? stashOf(String uid) => _stashes[uid];

  Future<void> route(String? uid, String? familyId, {FamilyStash? stash, bool dropStash = false}) async {
    _uid = uid;
    if (uid != null && stash != null) _stashes[uid] = stash;
    if (uid != null && dropStash) _stashes.remove(uid);
    _active.value = uid == null ? null : familyId;
    await _save();
  }
}

/// Moves the plan and grocery tables between the person's own rows and their family's, without queueing anything for
/// sync (the person's own rows are in their cloud already, or wait in the stash with their pending flag).
class FamilyTables {
  FamilyTables(this._db) : _store = LocalSyncStore(_db);

  final RecipeDatabase _db;
  final LocalSyncStore _store;

  static const List<SyncCollection> shared = <SyncCollection>[SyncCollection.plan, SyncCollection.grocery];

  Future<FamilyStash> snapshot() async {
    Future<List<StashedRow>> rows(SyncCollection c) async => <StashedRow>[
          for (final (String id, LocalSyncRow r) in await _store.allRows(c))
            StashedRow(id, JsonObject(r.fields).toString(),
                deleted: r.deleted, pending: r.pendingSync, updatedAt: r.updatedAt),
        ];
    return FamilyStash(plan: await rows(SyncCollection.plan), grocery: await rows(SyncCollection.grocery));
  }

  Future<void> clear() => _db.withTransaction(() async {
        for (final SyncCollection c in shared) {
          await _store.clear(c);
        }
      });

  Future<void> restore(FamilyStash stash) => _db.withTransaction(() async {
        for (final (SyncCollection c, List<StashedRow> rows) in <(SyncCollection, List<StashedRow>)>[
          (SyncCollection.plan, stash.plan),
          (SyncCollection.grocery, stash.grocery),
        ]) {
          for (final StashedRow r in rows) {
            await _store.write(c, r.id, LocalSyncStore.parseFields(r.fieldsJson),
                deleted: r.deleted, updatedAt: r.updatedAt, pendingSync: r.pending);
          }
        }
      });
}
