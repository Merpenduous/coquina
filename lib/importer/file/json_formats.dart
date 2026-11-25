// Port of importer/file/JsonFormats.kt: schema.org / RecipeSage, Paprika, Tandoor and Mealie recipes written as JSON.
import 'dart:collection';
import 'dart:io' show IOException;
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import '../extracted.dart';
import '../json_ld_extractor.dart';
import '../recipekeeper/zip_contents.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'json_pull.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safe_zip.dart';
import 'safety.dart';

/// Kotlin `JsonFormats`.
abstract final class JsonFormats {
  /// What one JSON object is, by its own fields; null when it is no recipe we know.
  static ImportFormat? kindOf(JsonObject o) {
    if (o['@type'] != null) return JsonLdExtractor.allRecipes(o).isNotEmpty ? ImportFormat.schemaOrg : null;
    if (o['steps'] is JsonArray && o.containsKey('working_time')) return ImportFormat.tandoor;
    if (o.text(const <String>['slug']) != null && o.any(const <String>['recipe_ingredient', 'recipeIngredient']) != null) {
      return ImportFormat.mealie;
    }
    if (o.text(const <String>['slug']) != null && o['ingredients'] is JsonArray && o['directions'] is JsonArray) {
      return ImportFormat.mealie;
    }
    if (o.isString('name') && (o.isString('ingredients') || o.isString('directions'))) return ImportFormat.paprika;
    if (o.isString('name') && o['recipeIngredient'] != null) return ImportFormat.schemaOrg;
    if (JsonLdExtractor.allRecipes(o).isNotEmpty) return ImportFormat.schemaOrg;
    return null;
  }

  static const Set<String> _listKeys = <String>{'recipes', 'itemListElement'};

  /// A .json / .jsonld file of any of the shapes. Returns the format of what it found, or null for nothing.
  static ImportFormat? file(TextSource src, Sink sink) => useReader(src.reader(), (Reader r) {
        final JsonPull json = JsonPull(r, sink.ctx.limits, sink.ctx.staging);
        ImportFormat? found;
        void one(JsonElement el, String? trouble, {required bool sage}) {
          final int before = sink.recipes.length;
          final String label = sink.nextLabel();
          sink.guard(() => _titleOf(el) ?? label, () {
            final ImportFormat? format = node(el, sink, label, sage, trouble);
            found ??= format;
          });
          if (trouble != null && sink.recipes.length == before && sink.skipped.lastOrNull?.reason != trouble) {
            sink.skip(_titleOf(el) ?? label, trouble);
          }
        }

        try {
          switch (json.peekChar()) {
            case '[':
              json.array((_) {
                final JsonElement el = json.element();
                one(el, json.trouble, sage: false);
              });
            case '{':
              final LinkedHashMap<String, JsonElement> rest = LinkedHashMap<String, JsonElement>();
              String? trouble;
              json.obj((String key) {
                if (_listKeys.contains(key) && json.peekChar() == '[') {
                  json.array((_) {
                    final JsonElement el = json.element();
                    one(el, json.trouble, sage: key == 'recipes');
                  });
                } else if (rest.length >= 10000) {
                  json.skip();
                } else {
                  rest[key] = json.element(fresh: false);
                  trouble ??= json.trouble;
                }
              });
              if (sink.recipes.isEmpty) one(JsonObject(rest), trouble, sage: false);
            default:
              return null;
          }
        } on JsonDamaged {
          if (sink.recipes.isEmpty) rethrow;
          sink.warn('The file is damaged after recipe ${sink.recipes.length}, so anything later is missing.');
        }
        return found;
      });

  static String? _titleOf(JsonElement el) => el is JsonObject ? el.text(const <String>['name', 'title']) : null;

  /// Adds the recipe(s) in [el] to [sink].
  static ImportFormat? node(JsonElement el, Sink sink, String label, bool sage, String? trouble) {
    final JsonObject? o = el is JsonObject ? el : null;
    final ImportFormat? kind = o != null
        ? kindOf(o)
        : (JsonLdExtractor.allRecipes(el).isNotEmpty ? ImportFormat.schemaOrg : null);
    switch (kind) {
      case ImportFormat.tandoor:
        sink.add(tandoor(o!, sink.ctx, label, trouble).build());
      case ImportFormat.mealie:
        sink.add(mealie(o!, sink.ctx, label, trouble).build());
      case ImportFormat.paprika:
        sink.add(paprika(o!, sink.ctx, label, trouble));
      case ImportFormat.schemaOrg:
        final ImportFormat format = (sage && o?['@type'] != null) ? ImportFormat.recipeSage : ImportFormat.schemaOrg;
        schemaOrg(<JsonElement>[el], sink, label, format, trouble);
        return format;
      default:
        break;
    }
    return kind;
  }

  // ---- schema.org, RecipeSage -------------------------------------------------------------------------------

  /// Every recipe in [roots] (one document's blocks: ids may point across them).
  static void schemaOrg(List<JsonElement> roots, Sink sink, String label, ImportFormat format, [String? trouble]) {
    List<JsonObject> all = <JsonObject>[for (final JsonElement r in roots) ...JsonLdExtractor.allRecipes(r)];
    if (all.isEmpty) {
      all = <JsonObject>[
        for (final JsonElement r in roots)
          if (r is JsonObject && r.isString('name') && r['recipeIngredient'] != null && r['slug'] == null) r,
      ];
    }
    final JsonLdPage page = JsonLdPage(roots, sink.ctx.work());
    for (int i = 0; i < all.length; i++) {
      final JsonObject o = all[i];
      sink.ctx.budget.check();
      // Recipes left out count too, or a page of nameless ones would never end.
      if (i >= sink.ctx.limits.maxRecipes) throw StopReading(sink.tooMany());
      final String key = i == 0 ? label : '$label.$i';
      sink.guardKeepingBlobs(() => o.text(const <String>['name']) ?? key, () {
        final RecipeBuilder b = RecipeBuilder(sink.ctx, format, key);
        if (trouble != null) b.warn(trouble);
        _schemaOrgOne(o, page, b, format == ImportFormat.recipeSage);
        if (b.title.isNotEmpty || b.hasBody) {
          sink.add(b.build());
        } else {
          sink.skip(key, 'It has no name.');
        }
      });
    }
  }

  static void _schemaOrgOne(JsonObject o, JsonLdPage page, RecipeBuilder b, bool sage) {
    final Extracted e = JsonLdExtractor.read(o, page, '');
    b.titleOf(e.title);
    b.descriptionOf(e.description);
    b.sectioned(e.ingredients, sage ? Headings.brackets : Headings.colon, null, (String t, String? s) => b.ingredient(t, s));
    for (int i = 0; i < e.steps.length; i++) {
      b.step(e.steps[i], i < e.stepSections.length ? e.stepSections[i] : null);
    }
    b.time(RecipeBuilderTime.prep, o.text(const <String>['prepTime']));
    b.time(RecipeBuilderTime.cook, o.text(const <String>['cookTime']));
    b.time(RecipeBuilderTime.total, o.text(const <String>['totalTime']));
    o.texts(const <String>['recipeYield', 'yield']).forEach(b.yields);
    o.texts(const <String>['recipeCategory']).forEach(b.tagList);
    o.texts(const <String>['recipeCuisine']).forEach(b.tagList);
    o.texts(const <String>['keywords']).forEach(b.tagList);
    _images(o.any(const <String>['image', 'thumbnailUrl']), page.ids, 0).forEach(b.image);
    b.sourceUrl(o.text(const <String>['url']));
    b.sourceUrl(_nameOrUrl(o, 'isBasedOn'));
    if (sage) {
      b.externalId = o.text(const <String>['identifier']);
      b.source(o.text(const <String>['creditText']));
      // In a RecipeSage file this is the owner's own rating; in any other it is the public's and is not theirs.
      final JsonElement? r = o.any(const <String>['aggregateRating']);
      if (r is JsonObject) {
        final String? best = r.text(const <String>['bestRating']);
        final int? outOf = best == null ? null : kotlinToIntOrNull(best);
        b.rating(r.text(const <String>['ratingValue']), (outOf != null && outOf >= 1 && outOf <= 100) ? outOf : 5);
      }
      for (final JsonObject c in o.objects(const <String>['comment'])) {
        if (c.text(const <String>['name']) == 'Author Notes') b.note(c.text(const <String>['text']));
      }
    } else {
      b.externalId = null;
      b.source(e.publisherName);
      final JsonElement? author = o.any(const <String>['author']);
      if (author is JsonArray && author.content.isNotEmpty) {
        final JsonElement it = author.content.first;
        b.source(it is JsonPrimitive ? it.content : (it is JsonObject ? it.text(const <String>['name']) : null));
      }
      b.source(o.nameOf('author'));
      b.note(o.text(const <String>['recipeNotes', 'notes']));
    }
    final JsonElement? n = o.any(const <String>['nutrition']);
    _nutrition(n is JsonObject ? n : null, b);
  }

  static String? _nameOrUrl(JsonObject o, String key) {
    final JsonElement? v = o.any(<String>[key]);
    if (v is JsonPrimitive) return v.content;
    if (v is JsonObject) return v.text(const <String>['url', '@id']);
    return null;
  }

  static final RegExp _camel = RegExp('([A-Z])');

  static void _nutrition(JsonObject? n, RecipeBuilder b) {
    final List<String> parts = <String>[];
    if (n != null) {
      for (final MapEntry<String, JsonElement> e in n.content.entries) {
        final String k = e.key;
        if (k.startsWith('@') || k == 'id' || k == 'recipe_id') continue;
        final JsonElement v = e.value;
        if (v is JsonPrimitive && v is! JsonNull && v.content.kotlinIsNotBlank && v.content.length < 80) {
          parts.add('${k.removeSuffix('Content').replaceAll('_', ' ').kotlinReplace(_camel, r' $1').kotlinLowercase()} '
              '${v.content}');
        }
      }
    }
    if (parts.isNotEmpty) b.fact('Nutrition', parts.take(20).join(' · '));
  }

  static List<String> _images(JsonElement? el, Map<String, JsonObject> ids, int depth) {
    if (depth > 4) return const <String>[];
    if (el is JsonPrimitive && el.isString) return <String>[el.content];
    if (el is JsonArray) return <String>[for (final JsonElement it in el.content) ..._images(it, ids, depth + 1)];
    if (el is JsonObject) {
      final String? id = el.text(const <String>['@id']);
      final JsonObject target = (id == null ? null : ids[id]) ?? el;
      final String? url = target.text(const <String>['url', 'contentUrl']);
      return url == null ? const <String>[] : <String>[url];
    }
    return const <String>[];
  }

  // ---- Paprika ----------------------------------------------------------------------------------------------

  static ImportedRecipe paprika(JsonObject o, Ctx ctx, String label, String? trouble) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.paprika, label);
    if (trouble != null) b.warn(trouble);
    b.externalId = o.text(const <String>['uid']);
    b.titleOf(o.text(const <String>['name']));
    b.descriptionOf(o.text(const <String>['description']));
    b.ingredientBlock(o.text(const <String>['ingredients']), Headings.colon);
    b.stepBlock(o.text(const <String>['directions']), Headings.colonOrCaps);
    b.servings(o.text(const <String>['servings']));
    b.time(RecipeBuilderTime.prep, o.text(const <String>['prep_time']));
    b.time(RecipeBuilderTime.cook, o.text(const <String>['cook_time']));
    b.time(RecipeBuilderTime.total, o.text(const <String>['total_time']));
    b.rating(o.text(const <String>['rating']));
    b.favorite = o.flag('on_favorites');
    o.texts(const <String>['categories']).forEach(b.tag);
    b.note(o.text(const <String>['notes']));
    b.fact('Difficulty', o.text(const <String>['difficulty']));
    b.fact('Nutrition', o.text(const <String>['nutritional_info']));
    b.source(o.text(const <String>['source']));
    b.sourceUrl(o.text(const <String>['source_url']));
    final List<String> many = <String>[
      for (final JsonObject it in o.objects(const <String>['photos']))
        if (it.text(const <String>['data']) case final String d) d,
    ];
    if (many.isNotEmpty) {
      many.forEach(b.photoBase64);
    } else {
      b.photoBase64(o.text(const <String>['photo_data']));
    }
    b.image(o.text(const <String>['image_url']));
    return b.build();
  }

  /// One gzip layer, then one JSON object.
  static void paprikaGzip(InputStream Function() open, Sink sink, String name) {
    final String label = sink.nextLabel();
    final String shown = name.substringAfterLast('/').substringBeforeLast('.paprikarecipe');
    sink.guard(() => shown.isEmpty ? label : shown, () {
      final ImportLimits lim = sink.ctx.limits;
      final TextSource src = TextSource(() {
        final CountingStream counted = CountingStream(open());
        return BudgetStream(GZIPInputStream(counted), sink.ctx.budget, lim, lim.maxPaprikaEntryBytes, () => counted.count);
      });
      useReader(src.reader(), (Reader r) {
        final JsonPull json = JsonPull(r, lim, sink.ctx.staging);
        if (json.peekChar() != '{') throw const ItemRejected('It is not a Paprika recipe.');
        final JsonObject o = json.element() as JsonObject;
        if (!o.isString('name') || !(o.containsKey('ingredients') || o.containsKey('directions'))) {
          throw const ItemRejected('It is not a Paprika recipe.');
        }
        sink.add(paprika(o, sink.ctx, label, json.trouble));
      });
    });
  }

  // ---- Tandoor ----------------------------------------------------------------------------------------------

  static double _order(JsonObject o) {
    final String? t = o.text(const <String>['order']);
    return (t == null ? null : kotlinToDoubleOrNull(t)) ?? 0.0;
  }

  static RecipeBuilder tandoor(JsonObject o, Ctx ctx, String label, String? trouble) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.tandoor, label);
    if (trouble != null) b.warn(trouble);
    b.titleOf(o.text(const <String>['name']));
    b.descriptionOf(o.text(const <String>['description']));
    o.texts(const <String>['keywords']).forEach(b.tag);
    b.minutes(RecipeBuilderTime.prep, _whole(o.text(const <String>['working_time'])));
    b.minutes(RecipeBuilderTime.cook, _whole(o.text(const <String>['waiting_time'])));
    final String unit = o.text(const <String>['servings_text']) ?? '';
    final String n = Txt.number(o.text(const <String>['servings']));
    b.servings(unit.kotlinIsBlank ? n : '$n $unit');
    b.sourceUrl(o.text(const <String>['source_url']));
    for (final JsonObject s in sortedBy<JsonObject>(o.objects(const <String>['steps']), _order)) {
      final String? section = s.text(const <String>['name']);
      String? sub = section;
      for (final JsonObject i in sortedBy<JsonObject>(s.objects(const <String>['ingredients']), _order)) {
        if (i.flag('is_header')) {
          sub = i.text(const <String>['note']);
          continue;
        }
        final String number = Txt.number(i.text(const <String>['amount']));
        final String amount = i.flag('no_amount') ? '' : (number == '0' ? '' : number);
        final String unitName = i.flag('no_amount') ? '' : (i.nameOf('unit') ?? '');
        final String note = (i.text(const <String>['note']) ?? '').kotlinTrim();
        final String line =
            <String>[amount, unitName, i.nameOf('food') ?? ''].where((String it) => it.kotlinIsNotBlank).join(' ');
        b.ingredient(line.isEmpty ? note : (note.isEmpty ? line : '$line, $note'), sub);
      }
      b.stepBlock(s.text(const <String>['instruction']), Headings.none, section);
    }
    final JsonElement? nu = o.any(const <String>['nutrition']);
    _nutrition(nu is JsonObject ? nu : null, b);
    return b;
  }

  static int? _whole(String? s) {
    final double? v = s == null ? null : kotlinToDoubleOrNull(s);
    return (v != null && v >= 1.0 && v <= 1e6) ? kotlinDoubleToInt(v) : null;
  }

  /// Outer zip of one zip per recipe, or the recipe's own zip.
  static void tandoorZip(SafeZip zip, List<String> inner, Sink sink) {
    for (final String name in zip.names.where((String it) => it.substringAfterLast('/') == 'recipe.json')) {
      final String label = sink.nextLabel();
      sink.guard(() => label, () {
        final (JsonObject, String?) read = readObject(TextSource(() => zip.open(name)), sink);
        if (kindOf(read.$1) != ImportFormat.tandoor) throw const ItemRejected('It is not a Tandoor recipe.');
        final RecipeBuilder b = tandoor(read.$1, sink.ctx, label, read.$2);
        final String dir = name.substringBeforeLast('/', '');
        for (final String it in zip.names) {
          if (it.substringBeforeLast('/', '') == dir && _isImageName(it)) {
            b.photoEntry(zip, it);
            break;
          }
        }
        sink.add(b.build());
      });
    }
    for (final String name in inner) {
      final String label = sink.nextLabel();
      sink.guard(() => name.substringAfterLast('/'), () => _tandoorInner(zip, name, sink, label));
    }
  }

  /// Kotlin walks the inner zip with ZipInputStream as it streams out of the outer one. Here the inner zip's bytes are
  /// read first (through the same budget and the outer entry's own limit, [ImportLimits.maxEntryBytes]), then walked
  /// entry by entry the way ZipInputStream walks them ([ZipLocalReader]); every inflated byte still goes through the
  /// budget, the entry limit and the ratio check as it comes out.
  static void _tandoorInner(SafeZip zip, String name, Sink sink, String label) {
    final ImportLimits lim = sink.ctx.limits;
    final Uint8List bytes = useStream(zip.open(name, lim.maxEntryBytes), (InputStream it) => SafeZip.readUpTo(it, 1 << 62));
    (JsonObject, String?)? json;
    ImportedPhoto? photo;
    bool photoSeen = false;
    final ZipLocalReader z = ZipLocalReader(bytes);
    try {
      while (true) {
        final ZipLocalEntry? e = z.nextEntry();
        if (e == null) break;
        sink.ctx.budget.entry();
        final String? entryName = ZipContents.safeName(e.name);
        if (entryName == null) throw const ItemRejected("Its zip has files in places it shouldn't.");
        // Even a skipped entry is unpacked to get past it, so every byte goes through the budget.
        final _InnerBudget count = _InnerBudget(sink, lim, lim.maxEntryBytes);
        final Uint8List data = z.readData(e, count.count);
        if (e.isDirectory) {
          // nothing
        } else if (entryName.substringAfterLast('/') == 'recipe.json' && json == null) {
          if (data.length > _maxTandoorJson) throw const ItemRejected('It is too big.');
          json = readObject(TextSource(() => ByteArrayInputStream(data)), sink);
        } else if (_isImageName(entryName) && !photoSeen) {
          photoSeen = true;
          photo = sink.ctx.staging.store(ByteArrayInputStream(data));
        }
      }
    } on ZipFormatException catch (e) {
      throw ZipException(e.message);
    }
    final (JsonObject, String?)? found = json;
    if (found == null) throw const ItemRejected('It has no recipe.json.');
    if (kindOf(found.$1) != ImportFormat.tandoor) throw const ItemRejected('It is not a Tandoor recipe.');
    final RecipeBuilder b = tandoor(found.$1, sink.ctx, label, found.$2);
    if (photoSeen) b.photoStored(photo);
    sink.add(b.build());
  }

  static const int _maxTandoorJson = 4 << 20;

  static bool _isImageName(String name) {
    final String base = name.substringAfterLast('/').kotlinLowercase();
    return base.startsWith('image.') && !base.endsWith('.json');
  }

  static (JsonObject, String?) readObject(TextSource src, Sink sink) => useReader(src.reader(), (Reader r) {
        final JsonPull json = JsonPull(r, sink.ctx.limits, sink.ctx.staging);
        if (json.peekChar() != '{') throw const ItemRejected(Sink.unreadable);
        try {
          return (json.element() as JsonObject, json.trouble);
        } on JsonDamaged {
          throw const ItemRejected('It is damaged.');
        }
      });

  // ---- Mealie recipe export ---------------------------------------------------------------------------------

  static RecipeBuilder mealie(JsonObject o, Ctx ctx, String label, String? trouble) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.mealie, label);
    if (trouble != null) b.warn(trouble);
    b.externalId = o.text(const <String>['id', '_id']);
    b.titleOf(o.text(const <String>['name', 'title']));
    b.descriptionOf(o.text(const <String>['description']));
    for (final JsonElement i in o.items(const <String>['recipe_ingredient', 'recipeIngredient', 'ingredients'])) {
      if (i is JsonPrimitive) {
        if (i is! JsonNull) b.ingredient(i.content);
        continue;
      }
      if (i is! JsonObject) continue;
      final String? title = i.text(const <String>['title']);
      if (title != null && title.kotlinIsNotBlank) b.section = title;
      final String? display = i.text(const <String>['display']);
      b.ingredient(
        (display != null && display.kotlinIsNotBlank)
            ? display
            : mealieLine(i.text(const <String>['quantity']), i.nameOf('unit'), i.nameOf('food'),
                i.text(const <String>['note']), i.text(const <String>['original_text', 'originalText']), b),
        b.section,
      );
    }
    b.section = null;
    for (final JsonElement s in o.items(const <String>['recipe_instructions', 'recipeInstructions', 'directions'])) {
      if (s is JsonPrimitive) {
        if (s is! JsonNull) b.stepBlock(s.content, Headings.none);
        continue;
      }
      if (s is! JsonObject) continue;
      final String? title = s.text(const <String>['title']);
      if (title != null && title.kotlinIsNotBlank) b.section = title;
      b.step(joined(s.text(const <String>['summary']), s.text(const <String>['text'])), b.section);
    }
    final String people = Txt.number(o.text(const <String>['recipe_servings', 'recipeServings']));
    if (people.isNotEmpty && people != '0') b.servings(people);
    final String qn = Txt.number(o.text(const <String>['recipe_yield_quantity', 'recipeYieldQuantity']));
    final String q = qn == '0' ? '' : qn;
    b.yields(<String>[q, o.text(const <String>['recipe_yield', 'recipeYield']) ?? '']
        .where((String it) => it.kotlinIsNotBlank)
        .join(' '));
    b.time(RecipeBuilderTime.prep, o.text(const <String>['prep_time', 'prepTime']));
    b.time(RecipeBuilderTime.cook, o.text(const <String>['perform_time', 'performTime', 'cook_time', 'cookTime']));
    b.time(RecipeBuilderTime.total, o.text(const <String>['total_time', 'totalTime']));
    o.texts(const <String>['recipe_category', 'recipeCategory']).forEach(b.tag);
    o.texts(const <String>['tags']).forEach(b.tag);
    b.rating(o.text(const <String>['rating']));
    b.sourceUrl(o.text(const <String>['org_url', 'orgURL', 'orgUrl']));
    for (final JsonObject n in o.objects(const <String>['notes'])) {
      b.note(joined(n.text(const <String>['title']), n.text(const <String>['text']), ': '));
    }
    final JsonElement? nu = o.any(const <String>['nutrition']);
    _nutrition(nu is JsonObject ? nu : null, b);
    return b;
  }

  static String joined(String? a, String? c, [String sep = ' ']) {
    final String x = (a ?? '').kotlinTrim();
    final String y = (c ?? '').kotlinTrim();
    if (x.isEmpty || x == y) return y;
    if (y.isEmpty) return x;
    return x + sep + y;
  }

  static String mealieLine(String? quantity, String? unit, String? food, String? note, String? original, RecipeBuilder b) {
    final String qn = Txt.number(quantity);
    final String q = qn == '0' ? '' : qn;
    final String n = (note ?? '').kotlinTrim();
    if ((unit == null || unit.kotlinIsBlank) && (food == null || food.kotlinIsBlank)) {
      // Not split up in Mealie: the whole line is the note, and its quantity may only be a default.
      final String? o = original?.kotlinTrim();
      if (o != null && o.isNotEmpty && (n.isEmpty || o.contains(n))) return o;
      if (q.isEmpty || (n.isNotEmpty && KotlinChar.isDigit(n.codeUnitAt(0)))) return n;
      b.warn('Check the amounts: some had no food beside them.');
      return q == '1' ? n : '$q $n';
    }
    final String line = <String>[q, unit ?? '', food ?? ''].where((String it) => it.kotlinIsNotBlank).join(' ');
    return n.isEmpty ? line : '$line, $n';
  }

  static final RegExp _mealiePath = RegExp(r'^(?:[^/]{1,200}/)?recipes/([^/]{1,300})/([^/]{1,300})\.json$');

  static List<String> mealieEntries(SafeZip zip) => zip.names.where((String it) => it.kotlinMatches(_mealiePath)).toList();

  static void mealieZip(SafeZip zip, List<String> names, Sink sink) {
    for (final String name in names) {
      final String label = sink.nextLabel();
      sink.guard(() => name.substringAfterLast('/').removeSuffix('.json'), () {
        final (JsonObject, String?) read = readObject(TextSource(() => zip.open(name)), sink);
        if (kindOf(read.$1) != ImportFormat.mealie) throw const ItemRejected('It is not a Mealie recipe.');
        final RecipeBuilder b = mealie(read.$1, sink.ctx, label, read.$2);
        final String dir = '${name.substringBeforeLast('/')}/images/';
        final String? image = imageIn(zip, dir);
        if (image != null) b.photoEntry(zip, image);
        sink.add(b.build());
      });
    }
  }

  /// original.* first, then the smaller copies.
  static String? imageIn(SafeZip zip, String dir) {
    final List<String> found = zip.names
        .where((String it) => it.startsWithIgnoreCase(dir) && !it.substring(dir.length).contains('/'))
        .where((String it) {
      final String n = it.substringAfterLast('/').kotlinLowercase();
      return n.startsWith('original.') || n.startsWith('min-original.');
    }).toList();
    return sortedBy<String>(found, (String it) => it.substringAfterLast('/').length).firstOrNull;
  }
}

/// Kotlin's BudgetStream on one entry of an inner zip, fed as the entry inflates: [count] gets each piece's length and
/// the compressed bytes taken so far.
final class _InnerBudget {
  _InnerBudget(this._sink, this._limits, this._max);

  final Sink _sink;
  final ImportLimits _limits;
  final int _max;
  int _total = 0;

  void count(int n, int packed) {
    if (n <= 0) return;
    _sink.ctx.budget.check();
    _total += n;
    _sink.ctx.budget.spend(n);
    if (_total > _max) throw const ItemRejected('It is too big.');
    if (_total > _limits.ratioFloorBytes && _total ~/ (packed < 1 ? 1 : packed) > _limits.maxRatio) {
      throw const ImportRefused(RefusalReason.limit, 'compression ratio');
    }
  }
}

/// Kotlin `readTree`: a whole JSON document as one tree, or null when it is damaged.
JsonElement? readTree(String text, Ctx ctx) {
  try {
    return JsonPull(StringReader(text), ctx.limits, ctx.staging).element();
  } on IOException {
    return null;
  }
}
