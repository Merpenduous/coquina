// Port of importer/file/XmlFormats.kt: MasterCook MX2 and Living Cookbook FDX / FDXZ. Both are read flat, because
// neither is reliably well-formed XML.
import '../../domain/kotlin_compat.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'lenient_xml.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safe_zip.dart';

final class _Mx2 {
  _Mx2(this.b, this.label);

  final RecipeBuilder b;
  final String label;
  StringBuffer? ingredient;
  final List<String> directions = <String>[];
  int directionChars = 0;
  final List<double> ratings = <double>[];
  final StringBuffer text = StringBuffer();
  int textLength = 0;
}

final class _Fdx {
  _Fdx(this.b, this.label);

  final RecipeBuilder b;
  final String label;
  final StringBuffer text = StringBuffer();
  int textLength = 0;
  String? cookbook;
  final List<String> images = <String>[];
}

/// Kotlin `XmlFormats`.
abstract final class XmlFormats {
  /// The root element's name, lower case, or null.
  static String? root(TextSource src, Ctx ctx) => useReader(src.reader(), (Reader r) {
        final LenientXml x = LenientXml(r, ctx.limits, null);
        for (int i = 0; i < 50; i++) {
          final XmlEvent? e = x.next();
          if (e == null) return null;
          switch (e) {
            case XmlEventStart():
              return e.name;
            case XmlEventEnd():
              return null;
            case XmlEventText():
              if (e.text.kotlinIsNotBlank) return null;
          }
        }
        return null;
      });

  // ---- MX2 --------------------------------------------------------------------------------------------------

  static const Set<String> _mx2TextTags = <String>{'iprp', 'dirt', 'desc', 'srce', 'note', 'catt', 'srvi', 'rtxt', 'nutr'};

  static bool mx2(TextSource src, Sink sink) => useReader(src.reader(), (Reader r) {
        final LenientXml x = LenientXml(r, sink.ctx.limits, sink.ctx.staging);
        final XmlEventStart? first = _nextStart(x);
        if (first == null || first.name != 'mx2') return false;
        _Mx2? cur;
        String? open;
        void closeText() {
          final _Mx2? c = cur;
          if (c == null) return;
          final String? tag = open;
          if (tag == null) return;
          open = null;
          final String t = c.text.toString();
          c.text.clear();
          c.textLength = 0;
          if (t.kotlinIsBlank) return;
          switch (tag) {
            case 'iprp':
              c.ingredient?.write(', ${t.kotlinTrim()}');
            case 'dirt':
              c.directionChars += t.length;
              if (c.directions.length < sink.ctx.limits.maxSteps * 2 &&
                  c.directionChars <= sink.ctx.limits.maxRecipeChars) {
                c.directions.add(t);
              } else {
                c.b.warn(RecipeBuilder.cutWarning);
              }
            case 'desc':
              c.b.descriptionOf(t);
            case 'srce':
              c.b.source(t);
            case 'note' || 'rtxt':
              c.b.note(t);
            case 'catt':
              c.b.tag(t);
            case 'nutr':
              c.b.fact('Nutrition', t);
            case 'srvi':
              c.b.fact('Serving ideas', t);
          }
        }

        void closeIngredient() {
          final _Mx2? c = cur;
          if (c == null) return;
          final StringBuffer? i = c.ingredient;
          if (i != null) c.b.ingredient(i.toString(), c.b.section);
          c.ingredient = null;
        }

        void finish() {
          closeText();
          closeIngredient();
          final _Mx2? c = cur;
          if (c == null) return;
          cur = null;
          sink.guard(() => c.b.title.isEmpty ? c.label : c.b.title, () {
            if (c.directions.length == 1) {
              c.b.stepBlock(c.directions[0], Headings.colon);
            } else {
              for (final String it in c.directions) {
                c.b.stepBlock(it, Headings.none);
              }
            }
            if (c.ratings.isNotEmpty) {
              final double average = c.ratings.fold(0.0, (double s, double v) => s + v) / c.ratings.length;
              c.b.rating(kotlinDoubleToString(average), 10);
              c.b.warn('Check its stars: MasterCook ratings are read as out of 10.');
            }
            sink.add(c.b.build());
          });
        }

        while (true) {
          sink.ctx.budget.check();
          final XmlEvent? e = x.next();
          if (e == null) break;
          switch (e) {
            case XmlEventText():
              final _Mx2? c = cur;
              if (c != null && open != null && c.textLength < sink.ctx.limits.maxFieldChars) {
                c.text.write(e.text);
                c.textLength += e.text.length;
              }
            case XmlEventEnd():
              if (e.name == open) closeText();
              if (e.name == 'ingr') closeIngredient();
              if (e.name == 'rcpe') finish();
            case XmlEventStart():
              if (e.name == 'rcpe') {
                finish();
                final String label = sink.nextLabel();
                final _Mx2 m = _Mx2(RecipeBuilder(sink.ctx, ImportFormat.mastercookMx2, label), label);
                m.b.titleOf(e.attrs['name']);
                if ((e.attrs['name'] ?? '').contains('<')) m.b.warn('Check this one: its name never ends in the file.');
                m.b.source(e.attrs['author']);
                cur = m;
                continue;
              }
              final _Mx2? c = cur;
              if (c == null) continue;
              if (_mx2TextTags.contains(e.name)) {
                closeText();
                open = e.closed ? null : e.name;
                continue;
              }
              switch (e.name) {
                case 'ingr':
                  closeText();
                  closeIngredient();
                  final String name = (e.attrs['name'] ?? '').kotlinTrim();
                  final String? heading =
                      wrapped(name) ?? ((e.attrs['code']?.equalsIgnoreCase('S') ?? false) ? name : null);
                  if (heading != null && heading.isNotEmpty) {
                    c.b.section = heading;
                  } else {
                    final String line = <String>[Txt.number(e.attrs['qty']), (e.attrs['unit'] ?? '').kotlinTrim(), name]
                        .where((String it) => it.isNotEmpty && it != '0')
                        .join(' ');
                    c.ingredient = StringBuffer(line);
                    if (e.closed) closeIngredient();
                  }
                case 'serv':
                  c.b.servings(e.attrs['qty']);
                case 'prpt' || 'propt':
                  c.b.time(RecipeBuilderTime.prep, e.attrs['elapsed']);
                case 'yield':
                  c.b.yields(<String>[Txt.number(e.attrs['qty']), e.attrs['unit'] ?? '']
                      .where((String it) => it.kotlinIsNotBlank)
                      .join(' '));
                case 'alts':
                  final String what = e.attrs['label'] ?? '';
                  final String? v = e.attrs['source'];
                  if (what.containsIgnoreCase('internet')) {
                    c.b.sourceUrl(v);
                  } else if (what.containsIgnoreCase('cook') && what.containsIgnoreCase('time')) {
                    c.b.time(RecipeBuilderTime.cook, v);
                  } else {
                    final String l = Txt.line(what, 60);
                    c.b.fact(l.isEmpty ? 'Note' : l, v);
                  }
                case 'rate':
                  final String? raw = e.attrs['value'];
                  final double? v = raw == null ? null : kotlinToDoubleOrNull(raw);
                  if (v != null && v > 0 && v.isFinite && c.ratings.length < 100) c.ratings.add(v);
              }
          }
        }
        _cutShort(x, cur?.b, sink);
        finish();
        return true;
      });

  static void _cutShort(LenientXml x, RecipeBuilder? open, Sink sink) {
    if (!x.cutShort && open == null) return;
    open?.warn('The file ends in the middle of this recipe.');
    sink.warn('The file seems to be cut short, so its last part may be missing.');
  }

  static XmlEventStart? _nextStart(LenientXml x) {
    for (int i = 0; i < 50; i++) {
      final XmlEvent? e = x.next();
      if (e == null) return null;
      if (e is XmlEventStart) return e;
    }
    return null;
  }

  /// "===Sauce===", "***SAUCE***", "--- Sauce ---" -> "Sauce".
  static String? wrapped(String s) {
    final String t = s.kotlinTrim();
    if (t.length < 5 || t.length > 120) return null;
    final String c = t[0];
    if (!'=*-~_#+:'.contains(c) || t[1] != c || t[t.length - 1] != c || t[t.length - 2] != c) return null;
    final String inner = t.trimChars('$c ');
    return inner.isEmpty ? null : inner;
  }

  // ---- FDX --------------------------------------------------------------------------------------------------

  static const Set<String> _fdxText = <String>{'proceduretext', 'recipetip', 'recipeauthornote', 'recipeimage', 'cookbookid'};
  static const int _maxId = 200;
  static const String _file = '\u0001file:';

  /// [zip] gives the picture files of an FDXZ.
  static bool fdx(TextSource src, SafeZip? zip, Sink sink) {
    // Cookbooks may come after the recipes that name them, so they are collected first.
    final Map<String, String> cookbooks = <String, String>{};
    final bool isFdx = useReader(src.reader(), (Reader r) {
      final LenientXml x = LenientXml(r, sink.ctx.limits, null);
      final String? root = _nextStart(x)?.name;
      if (root != 'fdx' && root != 'fdxz' && root != 'hixz') return false;
      while (true) {
        sink.ctx.budget.check();
        final XmlEvent? e = x.next();
        if (e == null) break;
        if (e is XmlEventStart && e.name == 'cookbook' && cookbooks.length < 1000) {
          final String? id = e.attrs['id'];
          final String? name = e.attrs['name'];
          if (id != null && name != null) cookbooks[id.kotlinTrim().take(_maxId)] = name.take(60);
        }
      }
      return true;
    });
    if (!isFdx) return false;
    // `zip?.names.reversed().associateBy { base }`: of equal bases, the first in the zip wins.
    final Map<String, String> byBase = <String, String>{};
    for (final String n in (zip?.names ?? const <String>[]).reversed) {
      byBase[n.substringAfterLast('/').kotlinLowercase()] = n;
    }
    useReader(src.reader(), (Reader r) {
      final LenientXml x = LenientXml(r, sink.ctx.limits, sink.ctx.staging);
      _Fdx? cur;
      String? open;
      void closeText() {
        final _Fdx? c = cur;
        if (c == null) return;
        final String? tag = open;
        if (tag == null) return;
        open = null;
        final String t = c.text.toString();
        c.text.clear();
        c.textLength = 0;
        if (t.kotlinIsBlank) return;
        switch (tag) {
          case 'proceduretext':
            c.b.stepBlock(t, Headings.colon);
          case 'recipetip':
            c.b.fact('Tip', t);
          case 'recipeauthornote':
            c.b.note(t);
          case 'recipeimage':
            c.images.add(t.kotlinTrim());
          case 'cookbookid':
            c.cookbook = t.kotlinTrim().take(_maxId);
        }
      }

      void finish() {
        closeText();
        final _Fdx? c = cur;
        if (c == null) return;
        cur = null;
        sink.guard(() => c.b.title.isEmpty ? c.label : c.b.title, () {
          for (final String v in c.images) {
            if (v.startsWith(_file)) {
              // Only the last part of the name is used, and only to look up an entry that exists.
              final String base = v.removePrefix(_file).replaceAll('\\', '/').substringAfterLast('/').kotlinLowercase();
              final String? entry = byBase[base];
              if (entry != null) {
                c.b.photoEntry(zip!, entry);
              } else {
                c.b.warn(RecipeBuilder.photoLost);
              }
            } else {
              c.b.photoBase64(v);
            }
          }
          final String? cb = c.cookbook;
          if (cb != null) c.b.tag(cookbooks[cb]);
          sink.add(c.b.build());
        });
      }

      while (true) {
        sink.ctx.budget.check();
        final XmlEvent? e = x.next();
        if (e == null) break;
        switch (e) {
          case XmlEventText():
            final _Fdx? c = cur;
            if (c != null) {
              final int max =
                  open == 'recipeimage' ? sink.ctx.limits.maxStringChars + 1000 : sink.ctx.limits.maxFieldChars;
              if (open != null && c.textLength < max) {
                c.text.write(e.text);
                c.textLength += e.text.length;
              }
            }
          case XmlEventEnd():
            if (e.name == open) closeText();
            if (e.name == 'recipe') finish();
          case XmlEventStart():
            if (e.name == 'recipe' && e.attrs.containsKey('name')) {
              finish();
              final String label = sink.nextLabel();
              final _Fdx f = _Fdx(RecipeBuilder(sink.ctx, ImportFormat.livingCookbook, label), label);
              final Map<String, String> a = e.attrs;
              f.b.titleOf(a['name']);
              f.b.servings(a['servings']);
              f.b.time(RecipeBuilderTime.prep, a['preparationtime']);
              f.b.time(RecipeBuilderTime.cook, a['cookingtime']);
              f.b.time(RecipeBuilderTime.total, a['readyintime']);
              f.b.tagList(a['recipetypes']);
              f.b.note(a['comments']);
              f.b.source(a['source']);
              f.b.sourceUrl(a['webpage']);
              f.cookbook = a['cookbookid']?.kotlinTrim().take(_maxId);
              cur = f;
              continue;
            }
            final _Fdx? c = cur;
            if (c == null) continue;
            if (_fdxText.contains(e.name)) {
              closeText();
              final String? fileName = e.attrs['filename'];
              if (fileName != null && e.name == 'recipeimage' && fileName.kotlinIsNotBlank && c.images.length < 50) {
                c.images.add(_file + fileName);
              }
              open = (e.closed || (e.name == 'recipeimage' && c.images.length >= 50)) ? null : e.name;
            } else if (e.name == 'recipeingredient') {
              c.b.ingredient(<String>[Txt.number(e.attrs['quantity']), e.attrs['unit'] ?? '', e.attrs['ingredient'] ?? '']
                  .map((String it) => it.kotlinTrim())
                  .where((String it) => it.isNotEmpty && it != '0')
                  .join(' '));
            }
        }
      }
      _cutShort(x, cur?.b, sink);
      finish();
    });
    return true;
  }
}
