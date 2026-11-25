// Port of core/data/RecipeDecoder.kt, plus Room's JSON form of the stored models (Repositories.kt `RecipeJson`).
import 'dart:collection';
import 'dart:convert';

import 'package:meta/meta.dart';

import '../domain/kotlin_compat.dart';
import '../domain/model/models.dart';
import 'database/entities.dart';

/// Kotlin `RecipeJson = Json { ignoreUnknownKeys = true; encodeDefaults = false }`: the text stored in the json
/// columns, tidy-up.json and the outbox. Encoding goes through [kotlinJsonEncode] so the bytes match Kotlin's.
abstract final class RecipeJson {
  static String encodeRecipe(Recipe r) => kotlinJsonEncode(r.toJson());

  static Recipe decodeRecipe(String json) => Recipe.fromJson(KotlinJson.decodeObject(jsonDecode(json), r'$'));

  static String encodeGrocery(GroceryItem g) => kotlinJsonEncode(g.toJson());

  static GroceryItem decodeGrocery(String json) => GroceryItem.fromJson(KotlinJson.decodeObject(jsonDecode(json), r'$'));
}

/// Recipe rows -> recipes, and only the rows whose JSON changed since they were last decoded: one favourite tap or one
/// synced row must not re-read a box of 1000 recipes for every screen watching it (0.2.11). Screens share the decoded
/// objects (recipes are immutable). At most [max] are remembered (least recently used goes first).
///
/// Kotlin keeps the memory behind a SoftReference (the JVM may drop it under memory pressure); Dart has no soft
/// references, so the bound [max] is the only limit.
class RecipeDecoder {
  RecipeDecoder({this.max = 4096});

  final int max;
  final Mutex _lock = Mutex();
  final LinkedHashMap<String, (String, Recipe)> _known = LinkedHashMap<String, (String, Recipe)>();

  int _decodes = 0;

  /// Rows really parsed; for tests.
  @visibleForTesting
  int get decodes => _decodes;

  Future<List<Recipe>> decode(List<RecipeEntity> rows) => _lock.withLock(() {
        final List<Recipe> out = <Recipe>[];
        for (final RecipeEntity row in rows) {
          final (String, Recipe)? hit = _known.remove(row.id);
          if (hit != null && hit.$1 == row.json) {
            _known[row.id] = hit; // most recently used
            out.add(hit.$2);
            continue;
          }
          _decodes++;
          final Recipe r = RecipeJson.decodeRecipe(row.json);
          _known[row.id] = (row.json, r);
          while (_known.length > max) {
            _known.remove(_known.keys.first);
          }
          out.add(r);
        }
        return out;
      });
}
