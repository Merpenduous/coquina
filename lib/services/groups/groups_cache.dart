// Port of core/groups/GroupsCache.kt: the offline copy of groups, one small JSON file per account
// (`filesDir/groups/<uid>.json`, the SAME file the Kotlin app wrote, so a Kotlin-era cache is read after the update).
//
// JSON shape = kotlinx with Room's RecipeJson rules (encodeDefaults = false: an empty list or map is left out).
// Kotlin wrote it through android.util.AtomicFile (write `<name>.new`, then rename); a damaged file reads as empty.
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';

/// My vote, saved here until the server shows it (the write itself waits in the sync outbox).
@immutable
final class PendingVote {
  const PendingVote(this.groupId, this.recipeId, this.stars, this.at);

  factory PendingVote.fromJson(Map<String, Object?> json) => PendingVote(
        KotlinJson.required(json, 'groupId', KotlinJson.decodeString),
        KotlinJson.required(json, 'recipeId', KotlinJson.decodeString),
        KotlinJson.required(json, 'stars', KotlinJson.decodeInt),
        KotlinJson.required(json, 'at', KotlinJson.decodeLong),
      );

  static PendingVote decode(Object? v, String path) => PendingVote.fromJson(KotlinJson.decodeObject(v, path));

  final String groupId;
  final String recipeId;
  final int stars;
  final int at;

  Map<String, Object?> toJson() =>
      <String, Object?>{'groupId': groupId, 'recipeId': recipeId, 'stars': stars, 'at': at};

  @override
  bool operator ==(Object other) =>
      other is PendingVote && other.groupId == groupId && other.recipeId == recipeId && other.stars == stars && other.at == at;

  @override
  int get hashCode => Object.hash(groupId, recipeId, stars, at);

  @override
  String toString() => 'PendingVote(groupId=$groupId, recipeId=$recipeId, stars=$stars, at=$at)';
}

/// Everything the Groups screens show, for one signed-in person. [pendingShares] / [pendingVotes] are our own writes
/// still waiting in the outbox.
@immutable
final class GroupsSnapshot {
  const GroupsSnapshot({
    this.groups = const <Group>[],
    this.recipes = const <String, List<GroupRecipe>>{},
    this.pendingShares = const <GroupRecipe>[],
    this.pendingVotes = const <PendingVote>[],
  });

  factory GroupsSnapshot.fromJson(Map<String, Object?> json) => GroupsSnapshot(
        groups: KotlinJson.optional(json, 'groups', (Object? v, String p) => KotlinJson.decodeList(v, p, Group.decode),
            () => const <Group>[]),
        recipes: KotlinJson.optional(json, 'recipes', (Object? v, String p) {
          final Map<String, Object?> m = KotlinJson.decodeObject(v, p);
          return <String, List<GroupRecipe>>{
            for (final MapEntry<String, Object?> e in m.entries)
              e.key: KotlinJson.decodeList(e.value, '$p.${e.key}', GroupRecipe.decode),
          };
        }, () => const <String, List<GroupRecipe>>{}),
        pendingShares: KotlinJson.optional(json, 'pendingShares',
            (Object? v, String p) => KotlinJson.decodeList(v, p, GroupRecipe.decode), () => const <GroupRecipe>[]),
        pendingVotes: KotlinJson.optional(json, 'pendingVotes',
            (Object? v, String p) => KotlinJson.decodeList(v, p, PendingVote.decode), () => const <PendingVote>[]),
      );

  final List<Group> groups;
  final Map<String, List<GroupRecipe>> recipes;
  final List<GroupRecipe> pendingShares;
  final List<PendingVote> pendingVotes;

  GroupsSnapshot copyWith({
    List<Group>? groups,
    Map<String, List<GroupRecipe>>? recipes,
    List<GroupRecipe>? pendingShares,
    List<PendingVote>? pendingVotes,
  }) =>
      GroupsSnapshot(
        groups: groups ?? this.groups,
        recipes: recipes ?? this.recipes,
        pendingShares: pendingShares ?? this.pendingShares,
        pendingVotes: pendingVotes ?? this.pendingVotes,
      );

  /// RecipeJson (encodeDefaults = false).
  Map<String, Object?> toJson() => <String, Object?>{
        if (groups.isNotEmpty) 'groups': <Object?>[for (final Group g in groups) g.toJson()],
        if (recipes.isNotEmpty)
          'recipes': <String, Object?>{
            for (final MapEntry<String, List<GroupRecipe>> e in recipes.entries)
              e.key: <Object?>[for (final GroupRecipe r in e.value) r.toJson()],
          },
        if (pendingShares.isNotEmpty) 'pendingShares': <Object?>[for (final GroupRecipe r in pendingShares) r.toJson()],
        if (pendingVotes.isNotEmpty) 'pendingVotes': <Object?>[for (final PendingVote v in pendingVotes) v.toJson()],
      };

  static const DeepCollectionEquality _eq = DeepCollectionEquality();

  @override
  bool operator ==(Object other) =>
      other is GroupsSnapshot &&
      _eq.equals(other.groups, groups) &&
      _eq.equals(other.recipes, recipes) &&
      _eq.equals(other.pendingShares, pendingShares) &&
      _eq.equals(other.pendingVotes, pendingVotes);

  @override
  int get hashCode => Object.hash(_eq.hash(groups), _eq.hash(recipes), _eq.hash(pendingShares), _eq.hash(pendingVotes));
}

abstract interface class GroupsCache {
  Future<GroupsSnapshot?> load(String uid);

  Future<void> save(String uid, GroupsSnapshot snapshot);

  Future<void> clear(String uid);
}

class InMemoryGroupsCache implements GroupsCache {
  final Map<String, GroupsSnapshot> _map = <String, GroupsSnapshot>{};

  @override
  Future<GroupsSnapshot?> load(String uid) async => _map[uid];

  @override
  Future<void> save(String uid, GroupsSnapshot snapshot) async => _map[uid] = snapshot;

  @override
  Future<void> clear(String uid) async => _map.remove(uid);
}

/// `filesDir/groups/<uid>.json`, written atomically. A damaged file reads as empty (the listeners refill it).
class FileGroupsCache implements GroupsCache {
  FileGroupsCache(Directory filesDir) : _dir = Directory(p.join(filesDir.path, 'groups'));

  final Directory _dir;
  final Mutex _lock = Mutex();

  @visibleForTesting
  File fileFor(String uid) {
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < uid.length; i++) {
      final int c = uid.codeUnitAt(i);
      if (KotlinChar.isLetterOrDigit(c) || c == 0x5F || c == 0x2D) sb.writeCharCode(c);
    }
    final String safe = sb.isEmpty ? 'user' : sb.toString();
    return File(p.join(_dir.path, '$safe.json'));
  }

  @override
  Future<GroupsSnapshot?> load(String uid) => _lock.withLock(() async {
        try {
          final File f = fileFor(uid);
          if (!f.existsSync()) return null;
          final Object? json = jsonDecode(utf8.decode(await f.readAsBytes()));
          return GroupsSnapshot.fromJson(KotlinJson.decodeObject(json, r'$'));
        } on Object {
          return null;
        }
      });

  @override
  Future<void> save(String uid, GroupsSnapshot snapshot) => _lock.withLock(() async {
        File? tmp;
        try {
          _dir.createSync(recursive: true);
          final File f = fileFor(uid);
          tmp = File('${f.path}.new');
          await tmp.writeAsBytes(utf8.encode(kotlinJsonEncode(snapshot.toJson())), flush: true);
          await tmp.rename(f.path);
        } on Object {
          // Kotlin AtomicFile.failWrite: the old file stays.
          try {
            if (tmp != null && tmp.existsSync()) tmp.deleteSync();
          } on Object {
            // nothing more to do
          }
        }
      });

  @override
  Future<void> clear(String uid) => _lock.withLock(() async {
        final File f = fileFor(uid);
        if (f.existsSync()) await f.delete();
      });
}
