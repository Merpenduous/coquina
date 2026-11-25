// Port of core/tidy/TidyStore.kt and its @Serializable models: Tidy up's undo list and "Not duplicates" answers,
// files/tidy-up.json beside the database. Same JSON as Kotlin's default Json (encodeDefaults = false,
// ignoreUnknownKeys), so the file a Kotlin phone left reads back here and the other way round.
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../domain/kotlin_compat.dart';
import '../domain/model/models.dart';

enum TidyTool {
  organize('ORGANIZE'),
  cleanUp('CLEAN_UP'),
  duplicates('DUPLICATES'),
  pantry('PANTRY');

  const TidyTool(this.wire);

  final String wire;

  static TidyTool? fromWire(String wire) => values.firstWhereOrNull((TidyTool t) => t.wire == wire);

  static TidyTool decode(Object? v, String path) => KotlinJson.decodeEnum(v, path, fromWire);

  @override
  String toString() => wire;
}

const ListEquality<Object?> _list = ListEquality<Object?>();

List<String> _strings(Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeString);

@immutable
final class RecipeChange {
  const RecipeChange(this.before, this.after);

  factory RecipeChange.fromJson(Map<String, Object?> j) =>
      RecipeChange(KotlinJson.required(j, 'before', Recipe.decode), KotlinJson.required(j, 'after', Recipe.decode));

  static RecipeChange decode(Object? v, String p) => RecipeChange.fromJson(KotlinJson.decodeObject(v, p));

  final Recipe before;
  final Recipe after;

  Map<String, Object?> toJson() => <String, Object?>{'before': before.toJson(), 'after': after.toJson()};

  @override
  bool operator ==(Object other) => other is RecipeChange && other.before == before && other.after == after;

  @override
  int get hashCode => Object.hash(before, after);
}

/// [before] is how the row was; [after] is how it was left, null = removed.
@immutable
final class PantryChange {
  const PantryChange(this.before, {this.after});

  factory PantryChange.fromJson(Map<String, Object?> j) => PantryChange(KotlinJson.required(j, 'before', PantryItem.decode),
      after: KotlinJson.nullable(j, 'after', PantryItem.decode));

  static PantryChange decode(Object? v, String p) => PantryChange.fromJson(KotlinJson.decodeObject(v, p));

  final PantryItem before;
  final PantryItem? after;

  Map<String, Object?> toJson() => <String, Object?>{'before': before.toJson(), if (after != null) 'after': after!.toJson()};

  @override
  bool operator ==(Object other) => other is PantryChange && other.before == before && other.after == after;

  @override
  int get hashCode => Object.hash(before, after);
}

@immutable
final class SourceChange {
  const SourceChange(this.itemId, this.before, this.after);

  factory SourceChange.fromJson(Map<String, Object?> j) => SourceChange(KotlinJson.required(j, 'itemId', KotlinJson.decodeString),
      KotlinJson.required(j, 'before', _strings), KotlinJson.required(j, 'after', _strings));

  static SourceChange decode(Object? v, String p) => SourceChange.fromJson(KotlinJson.decodeObject(v, p));

  final String itemId;
  final List<String> before;
  final List<String> after;

  Map<String, Object?> toJson() => <String, Object?>{'itemId': itemId, 'before': before, 'after': after};

  @override
  bool operator ==(Object other) =>
      other is SourceChange && other.itemId == itemId && _list.equals(other.before, before) && _list.equals(other.after, after);

  @override
  int get hashCode => Object.hash(itemId, _list.hash(before), _list.hash(after));
}

/// Plan entries ([planIds]) and cook history ([cookLogIds]) that moved from a removed copy to the one kept.
@immutable
final class Repointed {
  const Repointed(this.from, this.to, {this.planIds = const <String>[], this.cookLogIds = const <String>[]});

  factory Repointed.fromJson(Map<String, Object?> j) => Repointed(
        KotlinJson.required(j, 'from', KotlinJson.decodeString),
        KotlinJson.required(j, 'to', KotlinJson.decodeString),
        planIds: KotlinJson.optional(j, 'planIds', _strings, () => const <String>[]),
        cookLogIds: KotlinJson.optional(j, 'cookLogIds', _strings, () => const <String>[]),
      );

  static Repointed decode(Object? v, String p) => Repointed.fromJson(KotlinJson.decodeObject(v, p));

  final String from;
  final String to;
  final List<String> planIds;
  final List<String> cookLogIds;

  Map<String, Object?> toJson() => <String, Object?>{
        'from': from,
        'to': to,
        if (planIds.isNotEmpty) 'planIds': planIds,
        if (cookLogIds.isNotEmpty) 'cookLogIds': cookLogIds,
      };

  @override
  bool operator ==(Object other) =>
      other is Repointed &&
      other.from == from &&
      other.to == to &&
      _list.equals(other.planIds, planIds) &&
      _list.equals(other.cookLogIds, cookLogIds);

  @override
  int get hashCode => Object.hash(from, to, _list.hash(planIds), _list.hash(cookLogIds));
}

/// Everything one Apply changed, as it was before: what Undo puts back. [uid]: whose data it was (null = signed out).
@immutable
final class UndoBatch {
  const UndoBatch(
    this.id,
    this.tool,
    this.label,
    this.at, {
    this.uid,
    this.recipes = const <RecipeChange>[],
    this.removed = const <Recipe>[],
    this.repointed = const <Repointed>[],
    this.sources = const <SourceChange>[],
    this.pantry = const <PantryChange>[],
  });

  factory UndoBatch.fromJson(Map<String, Object?> j) => UndoBatch(
        KotlinJson.required(j, 'id', KotlinJson.decodeString),
        KotlinJson.required(j, 'tool', TidyTool.decode),
        KotlinJson.required(j, 'label', KotlinJson.decodeString),
        KotlinJson.required(j, 'at', KotlinJson.decodeLong),
        uid: KotlinJson.nullable(j, 'uid', KotlinJson.decodeString),
        recipes: KotlinJson.optional(
            j, 'recipes', (Object? v, String p) => KotlinJson.decodeList(v, p, RecipeChange.decode), () => const <RecipeChange>[]),
        removed: KotlinJson.optional(
            j, 'removed', (Object? v, String p) => KotlinJson.decodeList(v, p, Recipe.decode), () => const <Recipe>[]),
        repointed: KotlinJson.optional(
            j, 'repointed', (Object? v, String p) => KotlinJson.decodeList(v, p, Repointed.decode), () => const <Repointed>[]),
        sources: KotlinJson.optional(
            j, 'sources', (Object? v, String p) => KotlinJson.decodeList(v, p, SourceChange.decode), () => const <SourceChange>[]),
        pantry: KotlinJson.optional(
            j, 'pantry', (Object? v, String p) => KotlinJson.decodeList(v, p, PantryChange.decode), () => const <PantryChange>[]),
      );

  static UndoBatch decode(Object? v, String p) => UndoBatch.fromJson(KotlinJson.decodeObject(v, p));

  final String id;
  final TidyTool tool;
  final String label;
  final int at;
  final String? uid;
  final List<RecipeChange> recipes;
  final List<Recipe> removed;
  final List<Repointed> repointed;
  final List<SourceChange> sources;
  final List<PantryChange> pantry;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'tool': tool.wire,
        'label': label,
        'at': at,
        if (uid != null) 'uid': uid,
        if (recipes.isNotEmpty) 'recipes': <Object?>[for (final RecipeChange c in recipes) c.toJson()],
        if (removed.isNotEmpty) 'removed': <Object?>[for (final Recipe r in removed) r.toJson()],
        if (repointed.isNotEmpty) 'repointed': <Object?>[for (final Repointed r in repointed) r.toJson()],
        if (sources.isNotEmpty) 'sources': <Object?>[for (final SourceChange s in sources) s.toJson()],
        if (pantry.isNotEmpty) 'pantry': <Object?>[for (final PantryChange c in pantry) c.toJson()],
      };

  @override
  bool operator ==(Object other) =>
      other is UndoBatch &&
      other.id == id &&
      other.tool == tool &&
      other.label == label &&
      other.at == at &&
      other.uid == uid &&
      _list.equals(other.recipes, recipes) &&
      _list.equals(other.removed, removed) &&
      _list.equals(other.repointed, repointed) &&
      _list.equals(other.sources, sources) &&
      _list.equals(other.pantry, pantry);

  @override
  int get hashCode => Object.hash(id, tool, label, at, uid, _list.hash(recipes), _list.hash(removed),
      _list.hash(repointed), _list.hash(sources), _list.hash(pantry));
}

@immutable
final class TidyData {
  const TidyData({this.batches = const <UndoBatch>[], this.notDuplicates = const <String>{}});

  factory TidyData.fromJson(Map<String, Object?> j) => TidyData(
        batches: KotlinJson.optional(
            j, 'batches', (Object? v, String p) => KotlinJson.decodeList(v, p, UndoBatch.decode), () => const <UndoBatch>[]),
        notDuplicates: KotlinJson.optional(j, 'notDuplicates', (Object? v, String p) => _strings(v, p).toSet(),
            () => const <String>{}),
      );

  final List<UndoBatch> batches;
  final Set<String> notDuplicates;

  TidyData copyWith({List<UndoBatch>? batches, Set<String>? notDuplicates}) =>
      TidyData(batches: batches ?? this.batches, notDuplicates: notDuplicates ?? this.notDuplicates);

  Map<String, Object?> toJson() => <String, Object?>{
        if (batches.isNotEmpty) 'batches': <Object?>[for (final UndoBatch b in batches) b.toJson()],
        if (notDuplicates.isNotEmpty) 'notDuplicates': notDuplicates.toList(),
      };

  @override
  bool operator ==(Object other) =>
      other is TidyData &&
      _list.equals(other.batches, batches) &&
      const SetEquality<String>().equals(other.notDuplicates, notDuplicates);

  @override
  int get hashCode => Object.hash(_list.hash(batches), const SetEquality<String>().hash(notDuplicates));
}

/// Tidy up's own memory on this phone: the last [maxBatches] applied batches of each tool and account and the "Not
/// duplicates" answers. A JSON file beside the database; null [file] = memory only (tests).
class TidyStore {
  TidyStore(this.file);

  final File? file;
  final Mutex _lock = Mutex();
  final MutableStateFlow<TidyData> _state = MutableStateFlow<TidyData>(const TidyData());
  bool _loaded = false;

  static const int maxBatches = 50;

  /// Empty until [load] has run.
  StateFlow<TidyData> get data => _state.asStateFlow();

  Future<TidyData> load() => _lock.withLock(_loadLocked);

  Future<TidyData> _loadLocked() async {
    if (!_loaded) {
      final File? f = file;
      if (f != null) {
        TidyData? read;
        try {
          read = TidyData.fromJson(KotlinJson.decodeObject(jsonDecode(await f.readAsString()), r'$'));
        } on Object {
          read = null; // runCatching: a missing or unreadable file is an empty undo list
        }
        if (read != null) _state.value = read;
      }
      _loaded = true;
    }
    return _state.value;
  }

  Future<void> update(TidyData Function(TidyData) change) => _lock.withLock(() async {
        final TidyData d = change(await _loadLocked());
        final Map<(String?, TidyTool), int> kept = <(String?, TidyTool), int>{};
        final TidyData next = d.copyWith(batches: <UndoBatch>[
          for (final UndoBatch b in d.batches)
            if ((kept[(b.uid, b.tool)] = (kept[(b.uid, b.tool)] ?? 0) + 1) <= maxBatches) b,
        ]);
        final File? f = file;
        if (f != null) {
          // Written beside and renamed, so a crash half-way never leaves a broken undo list.
          final File tmp = File('${f.path}.tmp');
          await tmp.writeAsString(kotlinJsonEncode(next.toJson()));
          try {
            await tmp.rename(f.path);
          } on FileSystemException {
            if (f.existsSync()) await f.delete();
            await tmp.rename(f.path);
          }
        }
        _state.value = next;
      });

  Future<void> clear() => _lock.withLock(() async {
        final File? f = file;
        if (f != null && f.existsSync()) await f.delete();
        _loaded = true;
        _state.value = const TidyData();
      });
}
