// Port of importer/file/HtmlFormats.kt: Recipe Keeper and Copy Me That pages (streamed block by block, see
// html_blocks.dart), and pages with recipe data in them.
import 'dart:collection';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;

import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import '../impl.dart';
import '../jsoup/jsoup.dart';
import '../recipe_importer.dart';
import '../recipekeeper/recipe_keeper_html_parser.dart';
import '../recipekeeper/recipe_keeper_importer.dart';
import '../recipekeeper/recipe_keeper_mapper.dart';
import 'html_blocks.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'json_formats.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safe_zip.dart';
import 'safety.dart';

/// Kotlin `HtmlFormats.Marks`: what the page's markup says, without building it.
final class HtmlFormatsMarks {
  const HtmlFormatsMarks(this.recipeKeeper, this.copyMeThat, this.jsonLd, this.html);

  final bool recipeKeeper;
  final bool copyMeThat;
  final bool jsonLd;
  final bool html;

  @override
  bool operator ==(Object other) =>
      other is HtmlFormatsMarks &&
      other.recipeKeeper == recipeKeeper &&
      other.copyMeThat == copyMeThat &&
      other.jsonLd == jsonLd &&
      other.html == html;

  @override
  int get hashCode => Object.hash(recipeKeeper, copyMeThat, jsonLd, html);

  @override
  String toString() => 'Marks(recipeKeeper=$recipeKeeper, copyMeThat=$copyMeThat, jsonLd=$jsonLd, html=$html)';
}

/// Kotlin `HtmlFormats.GuardReader`: stops a page whose tags or text since the last finished recipe would fill memory.
final class _GuardReader extends Reader {
  _GuardReader(this._in, this._ctx);

  final Reader _in;
  final Ctx _ctx;
  int _tags = 0;
  int _chars = 0;

  void restart() {
    _tags = 0;
    _chars = 0;
  }

  @override
  int read(Uint16List cbuf, int off, int len) {
    _ctx.budget.check();
    final int n = _in.read(cbuf, off, len);
    for (int i = off; i < off + (n < 0 ? 0 : n); i++) {
      if (cbuf[i] == 0x3C) _tags++;
      if (_tags > _ctx.limits.maxHtmlTags || ++_chars > HtmlFormats._maxBlockChars) {
        throw const ImportRefused(RefusalReason.limit, 'page size');
      }
    }
    return n;
  }

  @override
  void close() => _in.close();
}

/// Kotlin `HtmlFormats`.
abstract final class HtmlFormats {
  static const int _maxBlockChars = 10000000;
  static const int _maxLines = 2000;

  static const String _ws = JavaRegex.whitespace;
  static final RegExp _rkRx = RegExp(
      '${JavaRegex.ignoreCase('class')}$_ws{0,3}=$_ws{0,3}["\']?[^"\'<>]{0,100}${JavaRegex.wordBoundary}'
      '${JavaRegex.ignoreCase('recipe-details')}${JavaRegex.wordBoundary}',
      unicode: true);
  static final RegExp _cmtNameRx = RegExp(
      '${JavaRegex.ignoreCase('id')}$_ws{0,3}=$_ws{0,3}["\']?${JavaRegex.ignoreCase('name')}${JavaRegex.wordBoundary}',
      unicode: true);
  static final RegExp _cmtBodyRx = RegExp(
      '${JavaRegex.ignoreCase('id')}$_ws{0,3}=$_ws{0,3}["\']?'
      '${JavaRegex.ignoreCase('recipe')}(?:${JavaRegex.ignoreCase('ingredients')}|${JavaRegex.ignoreCase('instructions')})'
      '${JavaRegex.wordBoundary}',
      unicode: true);
  static final RegExp _htmlRx = RegExp(
      '<(?:!${JavaRegex.ignoreCase('doctype')}$_ws{1,3}${JavaRegex.ignoreCase('html')}|'
      '${<String>['html', 'head', 'body', 'script', 'div', 'p', 'table', 'ul'].map(JavaRegex.ignoreCase).join('|')}|'
      '${JavaRegex.ignoreCase('h')}[1-6])${JavaRegex.wordBoundary}',
      unicode: true);

  static dom.Element? _one(dom.Element el, String css) => el.jSelectFirst(css);

  static HtmlFormatsMarks marks(TextSource src, Ctx ctx) {
    bool rk = false;
    bool name = false;
    bool body = false;
    bool ld = false;
    bool html = false;
    useReader(src.reader(), (Reader r) {
      final Uint16List buf = Uint16List(32 * 1024);
      String carry = '';
      while (true) {
        ctx.budget.check();
        final int n = r.read(buf, 0, buf.length);
        if (n < 0) break;
        final String s = carry + String.fromCharCodes(buf, 0, n);
        rk = rk || _rkRx.hasMatch(s);
        name = name || _cmtNameRx.hasMatch(s);
        body = body || _cmtBodyRx.hasMatch(s);
        ld = ld || s.containsIgnoreCase('application/ld+json');
        html = html || _htmlRx.hasMatch(s);
        carry = s.takeLast(200);
      }
    });
    return HtmlFormatsMarks(rk, name && body && !rk, ld, html);
  }

  /// Each finished element matching [css], then forgotten: memory is one recipe, not the file.
  static void _blocks(TextSource src, Ctx ctx, String css, void Function(dom.Element) each) {
    useReader(_GuardReader(src.reader(), ctx), (_GuardReader guard) {
      final HtmlBlockStream p = HtmlBlockStream(guard, css);
      while (true) {
        final dom.Element? el = p.next();
        if (el == null) break;
        ctx.budget.check();
        each(el);
        guard.restart();
      }
    });
  }

  // ---- Recipe Keeper ----------------------------------------------------------------------------------------

  /// [zip] and [entry] null for a bare recipes.html (no photos).
  static void recipeKeeper(TextSource src, SafeZip? zip, String? entry, Sink sink) {
    final String baseDir = entry?.substringBeforeLast('/', '') ?? '';
    final List<String> notes = <String>[];
    final RecipeKeeperHtmlParserBlockReader reader = RecipeKeeperHtmlParserBlockReader(
      (String path) => zip == null ? null : RecipeKeeperImporter.resolvePhoto(baseDir, path, zip.resolve),
      notes,
    );
    _blocks(src, sink.ctx, RecipeKeeperHtmlParser.block, (dom.Element el) {
      final String label = sink.nextLabel();
      final RecipeKeeperRecipe? rk = reader.read(el);
      final List<String> own = List<String>.of(notes);
      notes.clear();
      if (rk == null) {
        final dom.Element? n = _one(el, '[itemprop=name]');
        final String? name = n == null ? null : (n.jHasAttr('content') ? n.jAttr('content') : n.jText);
        sink.skip((name != null && name.kotlinIsNotBlank) ? name : label, own.firstOrNull?.take(300) ?? Sink.unreadable);
      } else {
        sink.guard(() => rk.title, () => sink.add(_fromRecipeKeeper(rk, zip, sink.ctx, label, own)));
      }
    });
  }

  static ImportedRecipe _fromRecipeKeeper(RecipeKeeperRecipe rk, SafeZip? zip, Ctx ctx, String label, List<String> own) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.recipeKeeper, label);
    for (final String it in own) {
      if (zip != null || !it.contains('not in the zip')) b.warn(it.take(300));
    }
    b.externalId = rk.recipeId;
    b.titleOf(rk.title);
    for (int i = 0; i < rk.draft.ingredients.length; i++) {
      b.ingredient(rk.draft.ingredients[i], i < rk.ingredientSections.length ? rk.ingredientSections[i] : null);
    }
    for (int i = 0; i < rk.draft.steps.length; i++) {
      b.step(rk.draft.steps[i], i < rk.stepSections.length ? rk.stepSections[i] : null);
    }
    b.minutes(RecipeBuilderTime.prep, rk.draft.prepMinutes);
    b.minutes(RecipeBuilderTime.cook, rk.draft.cookMinutes);
    b.minutes(RecipeBuilderTime.total, rk.draft.totalMinutes);
    b.rating('${rk.rating}');
    b.favorite = rk.favourite;
    if (rk.course != null) b.tag(rk.course);
    b.tags(rk.categories);
    b.note(RecipeKeeperMapper.notesOf(rk));
    b.source(rk.source);
    for (final String it in rk.photoEntries) {
      b.photoEntry(zip!, it);
    }
    final ImportedRecipe r = b.build();
    // The mapper works from this copy, so it must be inside the limits too.
    final RecipeKeeperRecipe safe = rk.copyWith(
      recipeId: rk.recipeId.take(200),
      draft: rk.draft.copyWith(
        title: r.title,
        ingredients: r.ingredients.map((ImportedLine it) => it.text).toList(),
        steps: r.steps.map((ImportedLine it) => it.text).toList(),
        yieldText: rk.draft.yieldText?.take(80),
        prepMinutes: r.prepMinutes,
        cookMinutes: r.cookMinutes,
        totalMinutes: r.totalMinutes,
        sourceName: rk.draft.sourceName?.take(300),
        tags: r.tags,
      ),
      ingredientSections: r.ingredients.map((ImportedLine it) => it.section).toList(),
      stepSections: r.steps.map((ImportedLine it) => it.section).toList(),
      course: rk.course?.take(60),
      categories: rk.categories.take(ctx.limits.maxTags).map((String it) => it.take(60)).toList(),
      source: rk.source?.take(2000),
      notes: r.notes,
      nutrition: const <String, String>{}, // already in the notes
      photoEntries: <String>[
        for (final ImportedPhoto p in r.photos)
          if (p.entry case final String e) e,
      ],
    );
    return r.copyWith(servings: rk.draft.servings, yieldText: safe.draft.yieldText, recipeKeeper: safe);
  }

  // ---- Copy Me That -----------------------------------------------------------------------------------------

  static void copyMeThat(TextSource src, SafeZip? zip, String? entry, Sink sink) {
    final String baseDir = entry?.substringBeforeLast('/', '') ?? '';
    _blocks(src, sink.ctx, 'div.recipe', (dom.Element el) {
      // Ids repeat in every recipe, so always look inside the block.
      if (_one(el, '[id=name]') == null || el.jHasClass('recipe-details')) return;
      final String label = sink.nextLabel();
      sink.guard(() {
        final String? t = _one(el, '[id=name]')?.jText;
        return (t != null && t.kotlinIsNotBlank) ? t : label;
      }, () {
        final RecipeBuilder b = RecipeBuilder(sink.ctx, ImportFormat.copyMeThat, label);
        _copyMeThatOne(el, b, sink.ctx.budget, (String path) {
          if (zip == null) return null;
          final String? found = RecipeKeeperImporter.resolvePhoto(baseDir, path, zip.resolve);
          return found == null ? null : (zip, found);
        });
        sink.add(b.build());
      });
    });
  }

  /// [css] under [root], outermost only: the text of an element already holds the text of those inside it. [open] = a
  /// class that may hold others.
  static List<dom.Element> _outermost(dom.Element root, String css, Budget budget, [String? open]) {
    final List<dom.Element> out = <dom.Element>[];
    dom.Element? last;
    final List<dom.Element> all = root.jSelect(css);
    for (int i = 0; i < all.length; i++) {
      final dom.Element e = all[i];
      if (i & 0xFF == 0) budget.check();
      dom.Element? p = e.parent;
      while (p != null && !identical(p, last) && !identical(p, root)) {
        p = p.parent;
      }
      if (last != null && identical(p, last)) continue;
      out.add(e);
      if (open == null || !e.jHasClass(open)) last = e;
      if (out.length >= _maxLines) break;
    }
    return out;
  }

  static String _headingText(dom.Element el) =>
      _one(el, '.recipeIngredient, .recipeIngredient_note, .instruction, div, li') == null ? el.jText : _ownText(el);

  /// jsoup `Element.ownText()`.
  static String _ownText(dom.Element el) {
    final StringBuffer accum = StringBuffer();
    bool lastIsSpace() {
      final String s = accum.toString();
      return s.isNotEmpty && s.endsWith(' ');
    }

    bool preserve(dom.Element? start) {
      dom.Element? e = start;
      int i = 0;
      do {
        if (e == null) return false;
        if (JsoupTag.has(e, JsoupTag.preserveWhitespace)) return true;
        e = e.parent;
        i++;
      } while (i < 6 && e != null);
      return false;
    }

    for (final dom.Node child in el.nodes) {
      if (child is dom.Text && JsoupNode.isTextNode(child)) {
        if (preserve(el)) {
          accum.write(child.data);
        } else {
          JsoupNode.appendNormalisedWhitespace(accum, child.data, lastIsSpace());
        }
      } else if (child is dom.Element && child.jNormalName == 'br' && !lastIsSpace()) {
        accum.write(' ');
      }
    }
    return JsoupNode.javaTrim(accum.toString());
  }

  static void _copyMeThatOne(dom.Element el, RecipeBuilder b, Budget budget, (SafeZip, String)? Function(String) photo) {
    String? text(String id) => _one(el, '[id=$id]')?.jText;
    b.titleOf(text('name'));
    b.descriptionOf(text('description'));
    final dom.Element? a = _one(el, 'a[id=original_link]');
    if (a != null) {
      b.sourceUrl(a.jAttr('href'));
      b.source(a.jText);
    }
    b.servings(text('recipeYield') ?? text('servings'));
    String? section;
    final dom.Element? ingredients = _one(el, '[id=recipeIngredients]');
    if (ingredients != null) {
      for (final dom.Element li in _outermost(ingredients,
          '.recipeIngredient, .recipeIngredient_subheader, .recipeIngredient_note', budget, 'recipeIngredient_subheader')) {
        if (li.jHasClass('recipeIngredient_subheader')) {
          section = _headingText(li);
        } else {
          b.ingredient(li.jText, section);
        }
      }
    }
    section = null;
    final dom.Element? instructions = _one(el, '[id=recipeInstructions]');
    if (instructions != null) {
      for (final dom.Element li in _outermost(instructions, '.instruction, .instruction_subheader', budget, 'instruction_subheader')) {
        if (li.jHasClass('instruction_subheader')) {
          section = _headingText(li);
        } else {
          b.step(li.jText, section);
        }
      }
    }
    final dom.Element? n = _one(el, '[id=recipeNotes]');
    if (n != null) {
      final List<dom.Element> items = _outermost(n, 'li.recipeNote', budget);
      if (items.isEmpty) {
        b.note(n.jWholeText);
      } else {
        for (final dom.Element it in items) {
          b.note(it.jText);
        }
      }
    }
    for (final dom.Element it in _outermost(el, 'span.recipeCategory', budget)) {
      b.tag(it.jText);
    }
    b.rating(text('ratingValue'));
    b.favorite = _one(el, '[id=starred]') != null;
    final LinkedHashSet<String> paths = LinkedHashSet<String>.of(<String>[
      for (final dom.Element img in el.jSelect('img.recipeImage'))
        if (img.jAttr('src').kotlinTrim() case final String p when p.isNotEmpty) p,
    ]);
    for (final String path in paths) {
      final (SafeZip, String)? found = photo(path);
      if (found != null) {
        b.photoEntry(found.$1, found.$2);
      } else if (Txt.link(path) != null || path.startsWithIgnoreCase('data:')) {
        b.image(path);
      } else {
        b.warn(RecipeBuilder.photoLost);
      }
    }
  }

  // ---- any page ---------------------------------------------------------------------------------------------

  /// Every JSON-LD recipe; else every microdata recipe; else (when [guess]) one guess, for review.
  static ImportFormat? page(TextSource src, Sink sink, {required bool guess}) {
    final dom.Document doc = _document(src, sink.ctx);
    final List<JsonElement> roots = <JsonElement>[];
    int values = 0;
    for (final dom.Element s in doc.jSelect('script[type]')) {
      sink.ctx.budget.check();
      if (!s.jAttr('type').kotlinTrim().kotlinLowercase().startsWith('application/ld+json')) continue;
      final JsonElement? block = _readBlock(s.jData, sink.ctx);
      if (block == null) continue;
      // The limit is for the page, not for each block of it.
      values += _size(block);
      if (values > sink.ctx.limits.maxJsonNodes) {
        sink.warn('This page holds more data than we can read at once. Some of it was left out.');
        break;
      }
      roots.add(block);
    }
    JsonFormats.schemaOrg(roots, sink, sink.nextLabel(), ImportFormat.schemaOrg);
    sink.ctx.staging.dropBlobs();
    if (sink.recipes.isNotEmpty) return ImportFormat.schemaOrg;

    const JsoupRecipeParser parser = JsoupRecipeParser();
    final List<dom.Element> scopes = doc.jSelect('[itemscope][itemtype]').where((dom.Element it) {
      return it.jAttr('itemtype').kotlinLowercase().split(' ').any((String t) => t.trimEndChars('/').endsWith('schema.org/recipe'));
    }).toList();
    bool read(dom.Element scope) {
      final int before = sink.recipes.length;
      final String label = sink.nextLabel();
      sink.ctx.budget.check();
      sink.guard(() => label, () {
        final dom.Document one = dom.Document();
        final dom.Element html = dom.Element.tag('html');
        final dom.Element body = dom.Element.tag('body');
        one.append(html);
        html.append(body);
        body.append(scope.clone(true));
        final ParsedRecipe? p = parser.parseDocument(one, '', sink.ctx.work());
        if (p != null && p.method == ParseMethod.microdata) {
          final RecipeBuilder b = _builder(p, sink.ctx, ImportFormat.schemaOrg, label);
          final dom.Element? img = _one(scope, 'img[itemprop=image]');
          if (img != null) b.image(img.jAttr('src'));
          sink.add(b.build());
        }
      });
      return sink.recipes.length > before;
    }

    // Recipes inside recipes are one recipe. Only when the outer one gives nothing are the innermost looked at, so
    // every part of the page is read at most twice.
    final Set<dom.Element> isScope = HashSet<dom.Element>.identity()..addAll(scopes);
    final LinkedHashMap<dom.Element, List<dom.Element>> outer = LinkedHashMap<dom.Element, List<dom.Element>>.identity();
    final Set<dom.Element> holdsOthers = HashSet<dom.Element>.identity();
    for (final dom.Element scope in scopes) {
      dom.Element top = scope;
      dom.Element? p = scope.parent;
      while (p != null) {
        if (isScope.contains(p)) {
          top = p;
          holdsOthers.add(p);
        }
        p = p.parent;
      }
      outer.putIfAbsent(top, () => <dom.Element>[]).add(scope);
    }
    for (final MapEntry<dom.Element, List<dom.Element>> e in outer.entries.take(sink.ctx.limits.maxRecipes)) {
      if (!read(e.key)) {
        for (final dom.Element it in e.value) {
          if (!identical(it, e.key) && !holdsOthers.contains(it)) read(it);
        }
      }
    }
    if (sink.recipes.isNotEmpty) return ImportFormat.schemaOrg;
    if (!guess) return null;

    final String label = sink.nextLabel();
    sink.guard(() => label, () {
      final ParsedRecipe? p = parser.parseDocument(doc, '', sink.ctx.work());
      if (p != null) sink.add((_builder(p, sink.ctx, ImportFormat.webPage, label)..needsReview = true).build());
    });
    return sink.recipes.isNotEmpty ? ImportFormat.webPage : null;
  }

  static RecipeBuilder _builder(ParsedRecipe p, Ctx ctx, ImportFormat format, String label) {
    final RecipeBuilder b = RecipeBuilder(ctx, format, label);
    final d = p.draft;
    b.titleOf(d.title);
    b.descriptionOf(d.description);
    for (int i = 0; i < d.ingredients.length; i++) {
      b.ingredient(d.ingredients[i], i < p.ingredientSections.length ? p.ingredientSections[i] : null);
    }
    for (int i = 0; i < d.steps.length; i++) {
      b.step(d.steps[i], i < p.stepSections.length ? p.stepSections[i] : null);
    }
    if (d.servings != null) b.servings('${d.servings}');
    b.yields(d.yieldText);
    b.minutes(RecipeBuilderTime.prep, d.prepMinutes);
    b.minutes(RecipeBuilderTime.cook, d.cookMinutes);
    b.minutes(RecipeBuilderTime.total, d.totalMinutes);
    b.tags(d.tags);
    b.source(d.sourceName);
    b.image(d.photo);
    return b;
  }

  static dom.Document _document(TextSource src, Ctx ctx) {
    final StringBuffer sb = StringBuffer();
    int length = 0;
    useReader(_GuardReader(src.reader(), ctx), (_GuardReader r) {
      final Uint16List buf = Uint16List(32 * 1024);
      while (true) {
        final int n = r.read(buf, 0, buf.length);
        if (n < 0) break;
        sb.write(String.fromCharCodes(buf, 0, n));
        length += n;
        if (length > ctx.limits.maxHtmlPageBytes) throw const ImportRefused(RefusalReason.limit, 'page size');
      }
    });
    return Jsoup.parse(sb.toString(), '');
  }

  static int _size(JsonElement el) {
    int n = 1;
    if (el is JsonObject) {
      for (final JsonElement v in el.content.values) {
        n += _size(v);
      }
    } else if (el is JsonArray) {
      for (final JsonElement v in el.content) {
        n += _size(v);
      }
    }
    return n;
  }

  static JsonElement? _readBlock(String raw, Ctx ctx) {
    String s = raw.kotlinTrim().removePrefix('<!--').removeSuffix('-->').kotlinTrim();
    s = s.removePrefix('//<![CDATA[').removePrefix('<![CDATA[').kotlinTrim();
    s = s.removeSuffix('//]]>').removeSuffix(']]>').kotlinTrim();
    return s.isEmpty ? null : readTree(s, ctx);
  }
}
