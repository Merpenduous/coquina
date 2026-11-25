// Port of importer/JsonLdExtractor.kt: schema.org Recipe in `<script type="application/ld+json">`, including @graph,
// nested entities and @id references.
import 'dart:collection';

import 'package:html/dom.dart' as dom;
import 'package:meta/meta.dart';

import '../domain/kotlin_compat.dart';
import '../domain/kotlinx_json.dart';
import 'extracted.dart';
import 'jsoup/jsoup.dart';
import 'kotlinx_lenient_json.dart';
import 'text_utils.dart';
import 'work.dart';

/// Kotlin `JsonLdExtractor`.
abstract final class JsonLdExtractor {
  static const int _maxDepth = 10;
  static const Set<String> _sectionChildren = <String>{'itemListElement', 'steps', 'text', 'item'};

  static Extracted? extract(dom.Document doc, String pageUrl, [Work? work]) {
    final List<JsonElement> roots = <JsonElement>[
      for (final dom.Element it in doc.jSelect('script[type]'))
        if (it.jAttr('type').kotlinTrim().kotlinLowercase().startsWith('application/ld+json'))
          if (_parseBlock(it.jData) case final JsonElement e) e,
    ];
    if (roots.isEmpty) return null;
    JsonObject? recipe;
    for (final JsonElement r in roots) {
      recipe = _findRecipe(r);
      if (recipe != null) break;
    }
    if (recipe == null) return null;
    return read(recipe, JsonLdPage(roots, work ?? Work()), pageUrl);
  }

  // ---- parsing ---------------------------------------------------------------------------------

  static JsonElement? _parseBlock(String raw) {
    String s = raw.kotlinTrim();
    s = s.removePrefix('<!--').removeSuffix('-->').kotlinTrim();
    s = s.removePrefix('//<![CDATA[').removePrefix('<![CDATA[').kotlinTrim();
    s = s.removeSuffix('//]]>').removeSuffix(']]>').kotlinTrim();
    if (s.isEmpty) return null;
    try {
      return parseLenientJson(s);
    } on Object {
      // Raw newlines/tabs inside strings are a common breakage; whitespace is legal everywhere else.
      try {
        return parseLenientJson(s.replaceAll(RegExp('[\r\n\t]'), ' '));
      } on Object {
        return null;
      }
    }
  }

  static void _indexIds(JsonElement el, Map<String, JsonObject> out, int depth) {
    if (depth > _maxDepth) return;
    switch (el) {
      case final JsonObject o:
        final String? id = _str(o, '@id');
        if (id != null && o.content.keys.any((String it) => it != '@id')) out.putIfAbsent(id, () => o);
        for (final JsonElement v in o.content.values) {
          _indexIds(v, out, depth + 1);
        }
      case final JsonArray a:
        for (final JsonElement v in a.content) {
          _indexIds(v, out, depth + 1);
        }
      default:
        break;
    }
  }

  static String _normaliseType(String t) => t
      .kotlinTrim()
      .kotlinLowercase()
      .removePrefix('http://schema.org/')
      .removePrefix('https://schema.org/')
      .removePrefix('schema:');

  static List<String> _types(JsonObject o) => switch (o['@type']) {
        final JsonPrimitive t => <String>[_normaliseType(t.content)],
        final JsonArray t => <String>[
            for (final JsonElement it in t.content)
              if (it is JsonPrimitive) _normaliseType(it.content),
          ],
        _ => const <String>[],
      };

  static bool _isType(JsonObject o, String name) => _types(o).contains(name);

  static const List<String> _preferred = <String>['@graph', 'mainEntity', 'mainEntityOfPage', 'about', 'itemListElement', 'item'];

  /// Breadth-first so a top-level Recipe wins over one buried in a list of related recipes.
  static JsonObject? _findRecipe(JsonElement root) {
    final Queue<(JsonElement, int)> queue = Queue<(JsonElement, int)>()..add((root, 0));
    while (queue.isNotEmpty) {
      final (JsonElement el, int depth) = queue.removeFirst();
      if (depth > _maxDepth) continue;
      switch (el) {
        case final JsonObject o:
          if (_isType(o, 'recipe')) return o;
          for (final String k in _preferred) {
            final JsonElement? v = o[k];
            if (v != null) queue.add((v, depth + 1));
          }
          o.content.forEach((String k, JsonElement v) {
            if (!_preferred.contains(k) && (v is JsonObject || v is JsonArray)) queue.add((v, depth + 1));
          });
        case final JsonArray a:
          for (final JsonElement it in a.content) {
            queue.add((it, depth + 1));
          }
        default:
          break;
      }
    }
    return null;
  }

  // ---- reading ---------------------------------------------------------------------------------

  /// Every Recipe node, outermost only. The depth cap bounds the walk, the caller bounds the tree.
  static List<JsonObject> allRecipes(JsonElement root) {
    final List<JsonObject> out = <JsonObject>[];
    final Queue<(JsonElement, int)> queue = Queue<(JsonElement, int)>()..add((root, 0));
    while (queue.isNotEmpty) {
      final (JsonElement el, int depth) = queue.removeFirst();
      if (depth > _maxDepth) continue;
      switch (el) {
        case final JsonObject o:
          if (_isType(o, 'recipe')) {
            out.add(o);
          } else {
            for (final JsonElement it in o.content.values) {
              if (it is JsonObject || it is JsonArray) queue.add((it, depth + 1));
            }
          }
        case final JsonArray a:
          for (final JsonElement it in a.content) {
            if (it is JsonObject || it is JsonArray) queue.add((it, depth + 1));
          }
        default:
          break;
      }
    }
    return out;
  }

  static Extracted read(JsonObject r, JsonLdPage page, String pageUrl) {
    final Map<String, JsonObject> ids = page.ids;
    page.work.checkNow();
    final String title = TextUtils.clean(_text(r, 'name') ?? _text(r, 'headline'));

    final List<String> ingredients = <String>[
      for (final String s in _strings(r['recipeIngredient'] ?? r['ingredients']))
        for (final String line in TextUtils.linesOf(s))
          if (line.isNotEmpty) line,
    ];

    final _Walk walk = _Walk(ids, page.work)..read(r['recipeInstructions'], null, 0);

    final TextUtilsYield yieldInfo = _readYield(r['recipeYield'] ?? r['yield']);

    final List<String> tagSources = <String>[
      ..._strings(r['recipeCategory']),
      ..._strings(r['recipeCuisine']),
      ..._strings(r['keywords']),
    ];

    return Extracted(
      title: title,
      description: TextUtils.clean(_text(r, 'description')),
      ingredients: ingredients,
      ingredientSections: List<String?>.filled(ingredients.length, null),
      steps: walk.steps,
      stepSections: walk.sections,
      image: _readImage(r['image'] ?? r['thumbnailUrl'], ids, pageUrl),
      prepMinutes: TextUtils.minutes(_text(r, 'prepTime')),
      cookMinutes: TextUtils.minutes(_text(r, 'cookTime')),
      totalMinutes: TextUtils.minutes(_text(r, 'totalTime')),
      servings: yieldInfo.servings,
      yieldText: yieldInfo.yieldText,
      tags: TextUtils.tags(tagSources, title),
      publisherName: _publisherName(r, page),
    );
  }

  /// Far above any recipe.
  static const int _maxSteps = 2000;
  static const int _maxStepNodes = 20000;

  static String? _readImage(JsonElement? el, Map<String, JsonObject> ids, String pageUrl) {
    final List<(String, int?)> candidates = <(String, int?)>[];
    void collect(JsonElement? e, int depth) {
      if (e == null || depth > 4) return;
      switch (e) {
        case final JsonPrimitive p:
          if (p.isString) candidates.add((p.content, null));
        case final JsonArray a:
          for (final JsonElement it in a.content) {
            collect(it, depth + 1);
          }
        case final JsonObject obj:
          final JsonObject o = _deref(obj, ids);
          final String? url = _text(o, 'url') ?? _text(o, 'contentUrl');
          if (url != null) candidates.add((url, _intOf(o['width'])));
      }
    }

    collect(el, 0);
    final List<(String, int?)> resolved = <(String, int?)>[
      for (final (String url, int? width) in candidates)
        if (TextUtils.resolveUrl(url, pageUrl) case final String u) (u, width),
    ];
    if (resolved.isEmpty) return null;
    final (String, int?)? widest = maxByOrNull<(String, int?)>(
        resolved.where(((String, int?) it) => it.$2 != null).toList(), ((String, int?) it) => it.$2!);
    return widest?.$1 ?? resolved.first.$1;
  }

  static TextUtilsYield _readYield(JsonElement? el) {
    final List<String> values = _strings(el);
    if (values.isEmpty) return const TextUtilsYield(null, null);
    final List<TextUtilsYield> parsed = values.map(TextUtils.yieldOf).toList();
    return TextUtilsYield(
      parsed.map((TextUtilsYield it) => it.servings).nonNulls.firstOrNull,
      parsed.map((TextUtilsYield it) => it.yieldText).nonNulls.firstOrNull,
    );
  }

  static String? _publisherName(JsonObject r, JsonLdPage page) {
    final Map<String, JsonObject> ids = page.ids;
    final JsonElement? pub = r['publisher'] ?? r['sourceOrganization'];
    final String? fromPublisher = switch (pub) {
      final JsonObject o => _text(_deref(o, ids), 'name'),
      final JsonArray a => a.content.whereType<JsonObject>().map((JsonObject o) => _text(_deref(o, ids), 'name')).nonNulls.firstOrNull,
      final JsonPrimitive p => p.isString ? (ids[p.content] == null ? null : _text(ids[p.content]!, 'name')) : null,
      _ => null,
    };
    if (fromPublisher != null && fromPublisher.kotlinIsNotBlank) return TextUtils.clean(fromPublisher);
    return page.site;
  }

  // ---- JSON helpers ------------------------------------------------------------------------------

  /// `{"@id": "#primaryimage"}` -> the full node, when the page defines it elsewhere.
  static JsonObject _deref(JsonObject o, Map<String, JsonObject> ids) {
    if (o.content.keys.every((String it) => it == '@id')) {
      final String? id = _str(o, '@id');
      if (id != null) {
        final JsonObject? found = ids[id];
        if (found != null) return found;
      }
    }
    return o;
  }

  static String? _str(JsonObject o, String key) {
    final JsonElement? v = o[key];
    return v is JsonPrimitive && v.isString ? v.content : null;
  }

  /// A string value, or the first string in an array, or a number as text.
  static String? _text(JsonObject o, String key) {
    final JsonElement? v = o[key];
    switch (v) {
      case JsonNull():
        return null;
      case final JsonPrimitive p:
        return p.content.kotlinIsNotBlank ? p.content : null;
      case final JsonArray a:
        for (final JsonElement it in a.content) {
          if (it is JsonPrimitive && it is! JsonNull && it.content.kotlinIsNotBlank) return it.content;
        }
        return null;
      case final JsonObject obj:
        return _text(obj, '@value') ?? _text(obj, 'name');
      default:
        return null;
    }
  }

  /// Every string under [el], flattening arrays; numbers become text; objects contribute their name/text.
  static List<String> _strings(JsonElement? el) => switch (el) {
        null || JsonNull() => const <String>[],
        final JsonPrimitive p => p.content.kotlinIsNotBlank ? <String>[p.content] : const <String>[],
        final JsonArray a => <String>[for (final JsonElement it in a.content) ..._strings(it)],
        final JsonObject o => <String>[if (_text(o, 'text') ?? _text(o, 'name') case final String s) s],
      };

  static int? _intOf(JsonElement? el) {
    switch (el) {
      case final JsonPrimitive p:
        final String digits = String.fromCharCodes(
            p.content.codeUnits.where((int c) => KotlinChar.isDigit(c) || c == 0x2E));
        final double? d = kotlinToDoubleOrNull(digits);
        return d == null ? null : kotlinDoubleToInt(d);
      case final JsonObject o:
        return _intOf(o['value']);
      default:
        return null;
    }
  }
}

/// Kotlin `JsonLdExtractor.Page`: one document's blocks; ids may point across them.
final class JsonLdPage {
  JsonLdPage(this.roots, [Work? work]) : work = work ?? Work() {
    for (final JsonElement r in roots) {
      JsonLdExtractor._indexIds(r, ids, 0);
    }
  }

  final List<JsonElement> roots;
  final Work work;

  /// Kotlin keeps this in a `HashMap`; [site] walks it in Java's HashMap order ([javaHashMapOrder]).
  final Map<String, JsonObject> ids = <String, JsonObject>{};

  bool _siteRead = false;
  String? _site;

  /// Yoast-style graphs name the site in a WebSite node. Looked for once, however many recipes there are.
  String? get site {
    if (_siteRead) return _site;
    _siteRead = true;
    JsonObject? o;
    for (final String k in javaHashMapOrder(ids.keys.toList())) {
      if (JsonLdExtractor._isType(ids[k]!, 'website')) {
        o = ids[k];
        break;
      }
    }
    if (o == null) {
      for (final JsonElement r in roots) {
        if (r is JsonObject && JsonLdExtractor._isType(r, 'website')) {
          o = r;
          break;
        }
      }
    }
    final String? name = o == null ? null : JsonLdExtractor._text(o, 'name');
    final String? cleaned = name == null ? null : TextUtils.clean(name);
    return _site = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
  }
}

/// The order a `java.util.HashMap<String, V>` built by inserting [keys] (in this order, no removals) iterates them:
/// bucket by bucket (`(h ^ (h >>> 16)) & (capacity - 1)` with `h` = `String.hashCode`), insertion order inside a
/// bucket. Capacity starts at 16 and doubles past a 0.75 load. (A bucket of 8+ colliding keys would be treeified or
/// force a resize; not modelled.)
@visibleForTesting
List<String> javaHashMapOrder(List<String> keys) {
  int capacity = 16;
  while (keys.length > capacity * 3 ~/ 4) {
    capacity *= 2;
  }
  int bucket(String k) {
    final int h = javaStringHash(k) & 0xFFFFFFFF;
    return (h ^ (h >> 16)) & (capacity - 1);
  }

  final List<int> buckets = keys.map(bucket).toList();
  final List<int> order = List<int>.generate(keys.length, (int i) => i);
  final List<int> sorted = sortedWith<int>(order, (int a, int b) => buckets[a].compareTo(buckets[b]));
  return <String>[for (final int i in sorted) keys[i]];
}

/// The instructions of one recipe. An id may name the list it is in, so the way down and the total are both bounded.
final class _Walk {
  _Walk(this._ids, this._work);

  final Map<String, JsonObject> _ids;
  final Work _work;
  final List<String> steps = <String>[];
  final List<String?> sections = <String?>[];
  final List<JsonObject> _path = <JsonObject>[];
  int _seen = 0;

  void read(JsonElement? el, String? section, int depth) {
    if (el == null ||
        el is JsonNull ||
        depth > JsonLdExtractor._maxDepth ||
        ++_seen > JsonLdExtractor._maxStepNodes ||
        steps.length >= JsonLdExtractor._maxSteps) {
      return;
    }
    _work.spend();
    void add(String text) {
      if (text.isNotEmpty && steps.length < JsonLdExtractor._maxSteps) {
        steps.add(text);
        sections.add(section);
      }
    }

    switch (el) {
      case final JsonPrimitive p:
        if (p.isString) {
          _work.spend(p.content.length);
          TextUtils.splitInstructions(p.content).forEach(add);
        }
      case final JsonArray a:
        String? current = section;
        String? open; // a heading nothing has followed yet
        for (final JsonElement item in a.content) {
          // RecipeSage writes a heading as a HowToSection with nothing in it; it labels the steps after it.
          final JsonObject? heading = item is JsonObject &&
                  JsonLdExtractor._isType(item, 'howtosection') &&
                  !item.content.keys.any(JsonLdExtractor._sectionChildren.contains)
              ? item
              : null;
          if (heading != null) {
            final String name = TextUtils.clean(JsonLdExtractor._text(heading, 'name')).trimEndChars(':');
            final String joined = <String>[?open, if (name.isNotEmpty) name].join(': ').take(300);
            current = joined.isEmpty ? section : joined;
            open = name.isNotEmpty ? current : null;
          } else {
            open = null;
            read(item, current, depth + 1);
            if (_seen > JsonLdExtractor._maxStepNodes || steps.length >= JsonLdExtractor._maxSteps) break;
          }
        }
      case final JsonObject obj:
        final JsonObject o = JsonLdExtractor._deref(obj, _ids);
        if (_path.any((JsonObject it) => identical(it, o))) return;
        _path.add(o);
        _inside(o, section, depth, add);
        _path.removeLast();
    }
  }

  void _inside(JsonObject o, String? section, int depth, void Function(String) add) {
    if (JsonLdExtractor._isType(o, 'howtosection')) {
      final String name = TextUtils.clean(JsonLdExtractor._text(o, 'name')).trimEndChars(':');
      read(o['itemListElement'] ?? o['steps'], name.isEmpty ? section : name, depth + 1);
    } else if (JsonLdExtractor._isType(o, 'itemlist')) {
      read(o['itemListElement'], section, depth + 1);
    } else {
      final String? text =
          JsonLdExtractor._text(o, 'text') ?? JsonLdExtractor._text(o, 'name') ?? JsonLdExtractor._text(o, 'description');
      if (text != null) {
        _work.spend(text.length);
        TextUtils.linesOf(text).map(TextUtils.stripStepNumber).forEach(add);
      } else {
        read(o['itemListElement'] ?? o['item'], section, depth + 1);
      }
    }
  }
}
