// Port of importer/file/MealieBackup.kt: Mealie's full backup.
import 'dart:collection';

import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'json_formats.dart';
import 'json_pull.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safe_zip.dart';
import 'safety.dart';

/// Kotlin `MealieBackup`: `database.json` is a dump of EVERY table, people and secrets included. Only the tables and
/// columns named here are ever built; everything else is skipped character by character and no other entry is opened
/// (pictures of the recipes excepted). Nothing read here is logged.
abstract final class MealieBackup {
  static const Map<String, Set<String>> _tables = <String, Set<String>>{
    'recipes': <String>{
      'id', 'name', 'slug', 'description', 'recipe_yield', 'recipe_yield_quantity', 'recipe_servings', 'total_time', //
      'prep_time', 'perform_time', 'cook_time', 'rating', 'org_url', 'group_id', 'household_id',
    },
    'recipe_instructions': <String>{'recipe_id', 'position', 'title', 'summary', 'text'},
    'recipes_ingredients': <String>{'recipe_id', 'position', 'title', 'note', 'quantity', 'unit_id', 'food_id', 'original_text'},
    'ingredient_foods': <String>{'id', 'name'},
    'ingredient_units': <String>{'id', 'name'},
    'categories': <String>{'id', 'name'},
    'tags': <String>{'id', 'name'},
    'recipes_to_categories': <String>{'recipe_id', 'category_id'},
    'recipes_to_tags': <String>{'recipe_id', 'tag_id'},
    'notes': <String>{'recipe_id', 'position', 'title', 'text'},
  };

  /// False when this is not a Mealie backup.
  static bool read(SafeZip zip, String entry, Sink sink) {
    final Map<String, List<JsonObject>> rows = <String, List<JsonObject>>{};
    int count = 0;
    int chars = 0;
    bool isMealie = false;
    final bool isObject = useReader(TextSource(() => zip.open(entry)).reader(), (Reader r) {
      final JsonPull json = JsonPull(r, sink.ctx.limits, null);
      if (json.peekChar() != '{') return false;
      json.obj((String table) {
        final Set<String>? columns = _tables[table];
        if (table == 'alembic_version') isMealie = true;
        if (columns == null || json.peekChar() != '[') {
          json.skip();
        } else {
          final List<JsonObject> list = rows.putIfAbsent(table, () => <JsonObject>[]);
          json.array((_) {
            sink.ctx.budget.check();
            if (json.peekChar() != '{') {
              json.skip();
            } else {
              final LinkedHashMap<String, JsonElement> row = LinkedHashMap<String, JsonElement>();
              json.obj((String col) {
                if (columns.contains(col)) {
                  row[col] = json.element();
                } else {
                  json.skip();
                }
              });
              if (++count > sink.ctx.limits.maxTableRows) throw const ImportRefused(RefusalReason.limit, 'rows');
              for (final JsonElement v in row.values) {
                chars += v is JsonPrimitive ? v.content.length : 1000000;
              }
              if (chars > sink.ctx.limits.maxTotalChars) throw const ImportRefused(RefusalReason.limit, 'text');
              list.add(JsonObject(row));
            }
          });
        }
      });
      return true;
    });
    if (!isObject) return false;
    if (!isMealie || !rows.containsKey('recipes') || !rows.containsKey('recipes_ingredients')) return false;

    Map<String, String> names(String table) {
      final Map<String, String> m = <String, String>{};
      for (final JsonObject o in rows[table] ?? const <JsonObject>[]) {
        final String? id = o.text(const <String>['id']);
        final String? name = o.text(const <String>['name']);
        if (id != null && name != null) m[id] = name;
      }
      return m;
    }

    Map<String, List<JsonObject>> byRecipe(String table) {
      final Map<String, List<JsonObject>> grouped = <String, List<JsonObject>>{};
      for (final JsonObject o in rows[table] ?? const <JsonObject>[]) {
        grouped.putIfAbsent(o.text(const <String>['recipe_id']) ?? '', () => <JsonObject>[]).add(o);
      }
      return grouped.map((String k, List<JsonObject> l) => MapEntry<String, List<JsonObject>>(
          k,
          sortedBy<JsonObject>(l, (JsonObject it) {
            final String? p = it.text(const <String>['position']);
            return (p == null ? null : kotlinToDoubleOrNull(p)) ?? 0.0;
          })));
    }

    final Map<String, String> foods = names('ingredient_foods');
    final Map<String, String> units = names('ingredient_units');
    final Map<String, String> categories = names('categories');
    final Map<String, String> tags = names('tags');
    final Map<String, List<JsonObject>> ingredients = byRecipe('recipes_ingredients');
    final Map<String, List<JsonObject>> steps = byRecipe('recipe_instructions');
    final Map<String, List<JsonObject>> notes = byRecipe('notes');
    final Map<String, List<JsonObject>> inCategory = byRecipe('recipes_to_categories');
    final Map<String, List<JsonObject>> inTag = byRecipe('recipes_to_tags');
    final List<JsonObject> recipes = rows['recipes'] ?? const <JsonObject>[];

    for (final JsonObject o in recipes) {
      final String label = sink.nextLabel();
      sink.guard(() => o.text(const <String>['name']) ?? label, () {
        final String id = o.text(const <String>['id']) ?? '';
        final RecipeBuilder b = RecipeBuilder(sink.ctx, ImportFormat.mealie, label);
        b.externalId = id;
        b.titleOf(o.text(const <String>['name']));
        b.descriptionOf(o.text(const <String>['description']));
        for (final JsonObject i in ingredients[id] ?? const <JsonObject>[]) {
          final String? title = i.text(const <String>['title']);
          if (title != null && title.kotlinIsNotBlank) b.section = title;
          b.ingredient(
            JsonFormats.mealieLine(i.text(const <String>['quantity']), units[i.text(const <String>['unit_id'])],
                foods[i.text(const <String>['food_id'])], i.text(const <String>['note']),
                i.text(const <String>['original_text']), b),
            b.section,
          );
        }
        b.section = null;
        for (final JsonObject s in steps[id] ?? const <JsonObject>[]) {
          final String? title = s.text(const <String>['title']);
          if (title != null && title.kotlinIsNotBlank) b.section = title;
          b.step(JsonFormats.joined(s.text(const <String>['summary']), s.text(const <String>['text'])), b.section);
        }
        final String people = Txt.number(o.text(const <String>['recipe_servings']));
        if (people.isNotEmpty && people != '0') b.servings(people);
        final String qn = Txt.number(o.text(const <String>['recipe_yield_quantity']));
        final String q = qn == '0' ? '' : qn;
        b.yields(<String>[q, o.text(const <String>['recipe_yield']) ?? ''].where((String it) => it.kotlinIsNotBlank).join(' '));
        b.time(RecipeBuilderTime.prep, o.text(const <String>['prep_time']));
        b.time(RecipeBuilderTime.cook, o.text(const <String>['perform_time', 'cook_time']));
        b.time(RecipeBuilderTime.total, o.text(const <String>['total_time']));
        for (final JsonObject it in inCategory[id] ?? const <JsonObject>[]) {
          b.tag(categories[it.text(const <String>['category_id'])]);
        }
        for (final JsonObject it in inTag[id] ?? const <JsonObject>[]) {
          b.tag(tags[it.text(const <String>['tag_id'])]);
        }
        b.rating(o.text(const <String>['rating']));
        b.sourceUrl(o.text(const <String>['org_url']));
        for (final JsonObject it in notes[id] ?? const <JsonObject>[]) {
          b.note(JsonFormats.joined(it.text(const <String>['title']), it.text(const <String>['text']), ': '));
        }
        final String? photo = _photoOf(zip, id);
        if (photo != null) b.photoEntry(zip, photo);
        sink.add(b.build());
      });
    }
    Set<String> distinct(String key) => <String>{
          for (final JsonObject it in recipes)
            if (it.text(<String>[key]) case final String v) v,
        };
    if (distinct('group_id').length > 1 || distinct('household_id').length > 1) {
      sink.warn("This backup holds recipes of more than one Mealie group or household. Untick what isn't yours.");
    }
    sink.warn(
        "This is a full Mealie backup. Only the recipes were read, never the accounts in it. Delete the file when you're done.");
    return true;
  }

  static final RegExp _idRx = RegExp(r'^[0-9a-fA-F-]{8,40}$');

  /// Where a backup keeps pictures is not confirmed: `data/recipes/<id>/images/original.*`, id with or without dashes.
  static String? _photoOf(SafeZip zip, String id) {
    if (!id.kotlinMatches(_idRx)) return null;
    final String hex = id.replaceAll('-', '');
    if (hex.length != 32) return null;
    final String dashed = <String>[
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
    for (final String dir in <String>['data/recipes/$dashed/images/', 'data/recipes/$hex/images/', 'recipes/$dashed/images/']) {
      final String? found = JsonFormats.imageIn(zip, dir);
      if (found != null) return found;
    }
    return null;
  }
}
