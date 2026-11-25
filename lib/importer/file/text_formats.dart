// Port of importer/file/TextFormats.kt: Meal-Master, MasterCook MXP and plain text.
import 'dart:collection';

import '../../domain/kotlin_compat.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safety.dart';
import 'xml_formats.dart';

/// Kotlin `TextFormats.Found`.
final class TextFormatsFound {
  const TextFormatsFound(this.mealMaster, this.mxp, this.headerless);

  final bool mealMaster;
  final bool mxp;
  final bool headerless;

  @override
  String toString() => 'Found(mealMaster=$mealMaster, mxp=$mxp, headerless=$headerless)';
}

final class _MmRow {
  _MmRow(this.qty, this.unit, this.text, this.more);

  final String qty;
  final String unit;
  final String text;
  final bool more;
}

final class _MxpRow {
  _MxpRow(this.head, String text) : text = StringBuffer(text);

  final String head;
  final StringBuffer text;
}

bool _allDigits(String s) {
  for (int i = 0; i < s.length; i++) {
    if (!KotlinChar.isDigit(s.codeUnitAt(i))) return false;
  }
  return true;
}

bool _allOf(String s, bool Function(int c) test) {
  for (int i = 0; i < s.length; i++) {
    if (!test(s.codeUnitAt(i))) return false;
  }
  return true;
}

/// Kotlin `TextFormats`: Meal-Master, MasterCook MXP and plain text.
abstract final class TextFormats {
  static String _squeeze(String s) =>
      s.kotlinTrim().take(200).split(RegExp('[ \t]')).where((String it) => it.isNotEmpty).join(' ');

  static bool isMxpHeader(String line) =>
      line.length < 400 && _squeeze(line).containsIgnoreCase('* Exported from MasterCook');

  static bool isMasterCookMac(String line) => _squeeze(line).startsWithIgnoreCase('{ Exported from MasterCook Mac');

  static bool isMmHeader(String line) {
    final String t = line.kotlinTrimStart();
    return line.length < 400 &&
        (t.startsWith('-----') || t.startsWith('MMMMM')) &&
        (t.containsIgnoreCase('meal-master') || t.containsIgnoreCase('mealmaster'));
  }

  static bool _isMmTrailer(String line) {
    final String t = line.kotlinTrim();
    return t == 'MMMMM' || (t.startsWith('-----') && _allOf(t, (int c) => c == 0x2D || c == 0x20));
  }

  static String? _label(String line, String name) {
    final String t = line.kotlinTrimStart();
    return t.startsWithIgnoreCase('$name:') ? t.substring(name.length + 1).kotlinTrim() : null;
  }

  static String? _mmServings(String line) {
    final String? v = _label(line, 'Yield') ?? _label(line, 'Servings') ?? _label(line, 'Serves');
    if (v != null) return v;
    final String t = line.kotlinTrim();
    return (t.isNotEmpty && t.length <= 4 && _allDigits(t)) ? t : null;
  }

  /// Looks through the whole text: collections start with anything.
  static TextFormatsFound scan(TextSource src, Ctx ctx) => useReader(src.reader(), (Reader r) {
        final BoundedLines lines = BoundedLines(r, 1000);
        bool mm = false;
        bool mxp = false;
        bool headerless = false;
        int sinceHeader = intMaxValue;
        int sinceTitle = intMaxValue;
        String two = '';
        String one = '';
        int firstLines = 0;
        while (true) {
          ctx.budget.check();
          final String? l = lines.next();
          if (l == null) break;
          if (isMmHeader(l)) {
            sinceHeader = 0;
          } else if (sinceHeader < 11) {
            sinceHeader++;
          }
          // Prose can quote a header and have a title; the next lines of a recipe say more.
          if (sinceHeader >= 1 && sinceHeader <= 10 && _label(l, 'Title') != null) {
            sinceTitle = 0;
          } else if (sinceTitle < 11) {
            sinceTitle++;
          }
          if (sinceTitle >= 1 &&
              sinceTitle <= 10 &&
              const <String>['Categories', 'Yield', 'Servings', 'Serves'].any((String it) => _label(l, it) != null)) {
            mm = true;
          }
          if (isMxpHeader(l)) mxp = true;
          if (l.kotlinIsNotBlank) {
            firstLines++;
            if (firstLines <= 20 &&
                _label(two, 'Title') != null &&
                _label(one, 'Categories') != null &&
                _mmServings(l) != null) {
              headerless = true;
            }
            two = one;
            one = l;
          }
        }
        return TextFormatsFound(mm, mxp, headerless && !mm);
      });

  /// One file may hold records of both programs (collected archives do): each goes to its own reader.
  static Set<ImportFormat> records(TextSource src, Sink sink, bool headerless) {
    final LinkedHashSet<ImportFormat> seen = LinkedHashSet<ImportFormat>();
    useReader(src.reader(), (Reader r) {
      final BoundedLines lines = BoundedLines(r, sink.ctx.limits.maxLineChars);
      ImportFormat? mode;
      final List<String> rec = <String>[];
      int chars = 0;
      bool titled = false;
      void flush() {
        final ImportFormat? m = mode;
        if (m != null && rec.any((String it) => it.kotlinIsNotBlank)) {
          final String label = sink.nextLabel();
          sink.guard(() {
            for (final String it in rec) {
              if (it.kotlinIsNotBlank) return _label(it, 'Title') ?? it;
            }
            return label;
          }, () {
            final int before = sink.recipes.length;
            if (chars > _maxRecord) throw const ItemRejected('It is too big.');
            sink.add(m == ImportFormat.mealMaster ? mealMaster(rec, sink.ctx, label) : mxp(rec, sink.ctx, label));
            if (sink.recipes.length > before) seen.add(m);
          });
        }
        rec.clear();
        chars = 0;
        titled = false;
      }

      while (true) {
        sink.ctx.budget.check();
        final String? l = lines.next();
        if (l == null) break;
        if (isMmHeader(l)) {
          flush();
          mode = ImportFormat.mealMaster;
        } else if (isMxpHeader(l)) {
          flush();
          mode = ImportFormat.mastercookMxp;
        } else if (headerless && mode != ImportFormat.mastercookMxp && _label(l, 'Title') != null) {
          flush();
          mode = ImportFormat.mealMaster;
          titled = true;
          rec.add(l);
        } else if (mode == ImportFormat.mealMaster && _isMmTrailer(l) && titled) {
          flush();
          mode = null;
        } else if (mode != null) {
          titled = titled || _label(l, 'Title') != null;
          chars += l.length + 1;
          if (chars <= _maxRecord) rec.add(l);
        }
      }
      flush();
      if (lines.cut) sink.warn('Some lines were too long and were cut.');
    });
    if (seen.length > 1) sink.warn('This file mixes Meal-Master and MasterCook recipes. Both were read.');
    return seen;
  }

  static const int _maxRecord = 500000;

  // ---- Meal-Master ------------------------------------------------------------------------------------------

  /// Upper and lower case differ: T is a tablespoon, t a teaspoon. Words, so the app can scale them; numbers are
  /// untouched.
  static const Map<String, String> _mmUnits = <String, String>{
    't': 'tsp', 'ts': 'tsp', 'T': 'tbsp', 'tb': 'tbsp', 'c': 'cup', 'oz': 'oz', 'lb': 'lb', 'fl': 'fl oz', //
    'pt': 'pint', 'qt': 'quart', 'ga': 'gallon', 'pn': 'pinch', 'ds': 'dash', 'dr': 'drop', 'pk': 'package', //
    'cn': 'can', 'cl': 'clove', 'sl': 'slice', 'bn': 'bunch', 'ct': 'carton', 'ea': '', 'x': '', 'sm': 'small', //
    'md': 'medium', 'lg': 'large', 'g': 'g', 'kg': 'kg', 'ml': 'ml', 'l': 'l', 'cb': 'cb', 'cg': 'cg', 'dl': 'dl', //
    'mg': 'mg', 'cc': 'cc', 'cl.': 'cl',
  };

  /// Columns 1-7 a number, 9-10 a unit code, 12 on the words.
  static _MmRow? _mmRow(String line) {
    final String s = line.kotlinTrimEnd();
    if (s.length < 12) return null;
    final String qty = s.substring(0, 7);
    if (!_allOf(qty, (int c) => KotlinChar.isDigit(c) || c == 0x20 || c == 0x2E || c == 0x2F || c == 0x2D) ||
        qty.kotlinTrim().startsWith('-')) {
      return null;
    }
    if (s[7] != ' ' || s[10] != ' ') return null;
    final String unit = s.substring(8, 10).kotlinTrim();
    if (unit.isNotEmpty && !_mmUnits.containsKey(unit)) return null;
    if (s[11] == ' ') return null;
    final String text = s.substring(11).kotlinTrim();
    final bool more = text.startsWith('-') && qty.kotlinIsBlank;
    return text.isEmpty
        ? null
        : _MmRow(qty.kotlinTrim(), unit, more ? text.trimStartChars('-').kotlinTrim() : text, more);
  }

  static String? _mmHeading(String line) {
    final String t = line.kotlinTrim();
    if (!(t.startsWith('-----') || t.startsWith('MMMMM')) || t.length < 20) return null;
    final String inner = (t.startsWith('MMMMM') ? t.substring(5) : t).trimChars('- ');
    return (inner.isNotEmpty && inner.length < 60) ? inner : null;
  }

  static ImportedRecipe mealMaster(List<String> rec, Ctx ctx, String label) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.mealMaster, label);
    final List<(_MmRow, String?)> rows = <(_MmRow, String?)>[];
    final List<(StringBuffer, String?)> paragraphs = <(StringBuffer, String?)>[];
    final List<_MmRow> left = <_MmRow>[];
    final List<_MmRow> right = <_MmRow>[];
    String? section;
    bool newParagraph = true;
    bool titled = false;
    bool headerDone = false;
    void columns() {
      for (final _MmRow it in <_MmRow>[...left, ...right]) {
        rows.add((it, section));
      }
      left.clear();
      right.clear();
    }

    for (final String raw in rec) {
      final String line = raw.replaceAll('\t', '        ').kotlinTrimEnd();
      if (!titled) {
        final String? t = _label(line, 'Title');
        if (t != null) {
          b.titleOf(t);
          titled = true;
        }
        continue;
      }
      if (!headerDone) {
        final String? cats = _label(line, 'Categories');
        if (cats != null) {
          b.tagList(cats);
          continue;
        }
        final String? people = _mmServings(line);
        if (people != null) {
          b.servings(people);
          headerDone = true;
          continue;
        }
        if (line.kotlinIsBlank) continue;
        headerDone = true;
      }
      if (line.kotlinIsBlank) {
        newParagraph = true;
        continue;
      }
      final String? h = _mmHeading(line);
      if (h != null) {
        columns();
        section = h;
        newParagraph = true;
        continue;
      }
      final _MmRow? whole = _mmRow(line);
      if (whole != null) {
        // Two columns only when both halves read as ingredients.
        final _MmRow? first = line.length > 41 ? _mmRow(line.substring(0, 41)) : null;
        final _MmRow? second = first != null ? _mmRow(line.substring(41)) : null;
        if (first != null && second != null) {
          left.add(first);
          right.add(second);
        } else {
          left.add(whole);
        }
        newParagraph = true;
        continue;
      }
      columns();
      final String t = line.kotlinTrim();
      final (StringBuffer, String?)? p = paragraphs.lastOrNull;
      if (newParagraph || p == null || _startsNumbered(t)) {
        paragraphs.add((StringBuffer(t), section));
      } else {
        p.$1
          ..write(' ')
          ..write(t);
      }
      newParagraph = false;
    }
    columns();
    final List<(_MmRow, StringBuffer, String?)> joined = <(_MmRow, StringBuffer, String?)>[];
    for (final (_MmRow, String?) rs in rows) {
      final _MmRow row = rs.$1;
      if (row.more && joined.isNotEmpty) {
        joined.last.$2
          ..write(' ')
          ..write(row.text);
      } else {
        joined.add((row, StringBuffer(row.text), rs.$2));
      }
    }
    for (final (_MmRow, StringBuffer, String?) j in joined) {
      final _MmRow row = j.$1;
      b.ingredient(
        <String>[row.qty, _mmUnits[row.unit] ?? row.unit, j.$2.toString()].where((String it) => it.isNotEmpty).join(' '),
        j.$3,
      );
    }
    if (paragraphs.length == 1) {
      b.stepBlock(paragraphs[0].$1.toString(), Headings.none, paragraphs[0].$2);
    } else {
      for (final (StringBuffer, String?) p in paragraphs) {
        b.step(p.$1.toString(), p.$2);
      }
    }
    if (!titled && b.isEmpty) throw const ItemRejected('It has no name.');
    return b.build();
  }

  static bool _startsNumbered(String t) {
    int n = 0;
    while (n < t.length && KotlinChar.isDigit(t.codeUnitAt(n))) {
      n++;
    }
    return n >= 1 && n <= 2 && t.length > n + 1 && (t[n] == '.' || t[n] == ')') && t[n + 1] == ' ';
  }

  // ---- MasterCook MXP ---------------------------------------------------------------------------------------

  static bool _isRuler(String line) =>
      line.startsWith('---') &&
      '-'.allMatches(line).length > 20 &&
      _allOf(line, (int c) => c == 0x2D || c == 0x20) &&
      line.contains('  ');

  static bool _isEndMark(String line) {
    final String t = line.kotlinTrim();
    return t.startsWith('- - - -') && _allOf(t, (int c) => c == 0x2D || c == 0x20);
  }

  static List<String> _splitWide(String s) => s
      .replaceAll('\t', '  ')
      .kotlinSplit('  ')
      .map((String it) => it.kotlinTrim())
      .where((String it) => it.isNotEmpty)
      .toList();

  /// "Serving Size  : 6    Preparation Time :0:30" -> the text after [name]'s colon, up to the next wide gap.
  static String? _mxpField(String line, String name) {
    final int at = line.indexOfIgnoreCase(name);
    if (at < 0) return null;
    final String rest = line.substring(at + name.length).kotlinTrimStart();
    if (!rest.startsWith(':')) return null;
    return _splitWide(rest.substring(1)).firstOrNull ?? '';
  }

  static ImportedRecipe mxp(List<String> rec, Ctx ctx, String label) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.mastercookMxp, label);
    final List<String> lines = rec.map((String it) => it.kotlinTrimEnd()).toList();
    int i = 0;
    while (i < lines.length && lines[i].kotlinIsBlank) {
      i++;
    }
    if (i < lines.length) b.titleOf(lines[i++].kotlinTrim());
    bool inCategories = false;
    int ruler = -1;
    while (i < lines.length) {
      final String l = lines[i];
      if (_isRuler(l)) {
        ruler = i++;
        break;
      }
      if (_isEndMark(l)) break;
      final String? by = _mxpField(l, 'Recipe By');
      if (by != null) b.source(by);
      final String? size = _mxpField(l, 'Serving Size');
      if (size != null) b.servings(size);
      final String? prep = _mxpField(l, 'Preparation Time');
      if (prep != null) b.time(RecipeBuilderTime.prep, prep);
      if (l.kotlinTrimStart().startsWithIgnoreCase('Categories') && l.contains(':')) {
        inCategories = true;
        for (final String c in _splitWide(l.substringAfter(':'))) {
          c.kotlinSplit(',').forEach(b.tag);
        }
      } else if (inCategories && l.startsWith(' ') && l.kotlinIsNotBlank) {
        for (final String c in _splitWide(l)) {
          c.kotlinSplit(',').forEach(b.tag);
        }
      } else {
        inCategories = false;
      }
      i++;
    }
    if (ruler >= 0) {
      // Columns come from the ruler: some files are off by one.
      final String r = lines[ruler];
      final List<int> starts = <int>[
        for (int k = 0; k < r.length; k++)
          if (r[k] == '-' && (k == 0 || r[k - 1] == ' ')) k,
      ];
      final int measureAt = starts.length > 1 ? starts[1] : 8;
      final int nameAt = starts.length > 2 ? starts[2] : measureAt;
      final List<_MxpRow> rows = <_MxpRow>[];
      void put(_MxpRow row) => b.ingredient(
            <String>[
              row.head,
              row.text
                  .toString()
                  .kotlinSplit('--')
                  .map((String it) => it.kotlinTrim())
                  .where((String it) => it.isNotEmpty)
                  .join(', '),
            ].where((String it) => it.isNotEmpty).join(' '),
            b.section,
          );
      while (i < lines.length && lines[i].kotlinIsNotBlank && !_isEndMark(lines[i])) {
        final String l = lines[i++].replaceAll('\t', ' ');
        final String amount = l.take(measureAt < l.length ? measureAt : l.length).kotlinTrim();
        final String measure =
            l.length > measureAt ? l.substring(measureAt, nameAt < l.length ? nameAt : l.length).kotlinTrim() : '';
        final String text = l.length > nameAt ? l.substring(nameAt).kotlinTrim() : '';
        if (amount.isEmpty && measure.isEmpty) {
          final String? heading = XmlFormats.wrapped(text);
          if (heading != null) {
            rows.forEach(put);
            rows.clear();
            b.section = heading;
            continue;
          }
          final _MxpRow? last = rows.lastOrNull;
          final String lt = last?.text.toString() ?? '';
          final bool open = lt.endsWith('--') || lt.endsWith(',');
          if (last != null && (open || lt.length >= 28)) {
            // Nobody has confirmed how long lines go on, so this is a guess.
            if (!open) b.warn('Check its ingredients: a line was joined to the one before it.');
            last.text
              ..write(' ')
              ..write(text);
            continue;
          }
        }
        rows.add(_MxpRow(<String>[amount, measure].where((String it) => it.isNotEmpty).join(' '), text));
      }
      rows.forEach(put);
    }
    final List<StringBuffer> steps = <StringBuffer>[];
    bool gap = true;
    String? waiting; // a "Source:" label whose quoted value is on the next line
    while (i < lines.length && !_isEndMark(lines[i])) {
      final String l = lines[i++].kotlinTrim();
      if (l.isEmpty) {
        gap = true;
        waiting = (waiting != null && waiting.isNotEmpty) ? waiting : null;
        continue;
      }
      String? known;
      for (final String it in _quoted) {
        if (l.startsWithIgnoreCase('$it:')) {
          known = it;
          break;
        }
      }
      if (known != null) {
        final String rest = l.substring(known.length + 1).kotlinTrim();
        if (rest.isEmpty) {
          waiting = known;
        } else {
          _mxpFact(b, known, rest);
        }
      } else if (waiting != null) {
        _mxpFact(b, waiting, l);
        waiting = null;
      } else if (gap || _startsNumbered(l)) {
        steps.add(StringBuffer(l));
        gap = false;
      } else {
        steps.last
          ..write(' ')
          ..write(l);
      }
      if (known != null) gap = true;
    }
    if (steps.length == 1) {
      b.stepBlock(steps[0].toString(), Headings.none);
    } else {
      for (final StringBuffer it in steps) {
        b.step(it.toString());
      }
    }
    i++;
    final List<StringBuffer> tail = <StringBuffer>[];
    while (i < lines.length) {
      final String l = lines[i++].kotlinTrim();
      if (l.isEmpty || _isEndMark(l)) {
        tail.add(StringBuffer());
      } else if (tail.isEmpty || _startsTrailer(l)) {
        tail.add(StringBuffer(l));
      } else {
        tail.last
          ..write(tail.last.isEmpty ? '' : ' ')
          ..write(l);
      }
    }
    for (final String t in tail.map((StringBuffer it) => it.toString()).where((String it) => it.isNotEmpty)) {
      if (t.startsWithIgnoreCase('Nutr. Assoc')) {
        // left out
      } else if (t.startsWithIgnoreCase('NOTES') && t.take(12).contains(':')) {
        b.note(t.substringAfter(':'));
      } else if (t.startsWithIgnoreCase('Per serving')) {
        b.fact('Nutrition', t);
      } else {
        b.note(t);
      }
    }
    return b.build();
  }

  static const List<String> _quoted = <String>[
    'Source', 'Description', 'Yield', 'Cuisine', 'S(Internet Address)', 'S(Internet address)', 'T(Cook Time)', //
    'Copyright', 'Start to Finish Time',
  ];
  static const List<String> _trailers = <String>[
    'Per serving', 'NOTES', 'Serving Ideas', 'Suggested Wine', 'Nutr. Assoc', 'Food Exchanges', 'Exchanges',
  ];

  static bool _startsTrailer(String l) => _trailers.any((String it) => l.startsWithIgnoreCase(it));

  static void _mxpFact(RecipeBuilder b, String name, String value) {
    final String v = value.kotlinTrim().trimChars('"').kotlinTrim();
    switch (name.kotlinLowercase()) {
      case 'source':
        b.source(v);
      case 'description':
        b.descriptionOf(v);
      case 'yield':
        b.yields(v);
      case 'cuisine':
        b.tag(v);
      case 's(internet address)':
        b.sourceUrl(v);
      case 't(cook time)':
        b.time(RecipeBuilderTime.cook, v);
      case 'start to finish time':
        b.time(RecipeBuilderTime.total, v);
      default:
        b.fact(name, v);
    }
  }

  // ---- plain text -------------------------------------------------------------------------------------------

  static const Set<String> _ingredientHeads = <String>{
    'ingredients', 'ingredient list', 'you will need', "you'll need", 'what you need', //
  };
  static const Set<String> _stepHeads = <String>{'directions', 'instructions', 'method', 'steps', 'preparation', 'procedure'};
  static const Set<String> _noteHeads = <String>{'notes', 'note', 'tips', "cook's notes"};

  static String _key(String line) =>
      line.kotlinTrim().trimChars('#*_ ').trimEndChars(':').kotlinTrim().kotlinLowercase();

  static bool _isSeparator(String line) {
    final String t = line.kotlinTrim();
    return t.length >= 5 && '=-*_~#'.contains(t[0]) && _allOf(t, (int c) => c == t.codeUnitAt(0));
  }

  /// Never saved without a look: every recipe it makes needs review.
  static void plain(TextSource src, Sink sink, String name) {
    final List<String> lines = <String>[];
    int chars = 0;
    useReader(src.reader(), (Reader r) {
      final BoundedLines bl = BoundedLines(r, sink.ctx.limits.maxLineChars);
      while (true) {
        sink.ctx.budget.check();
        final String? l = bl.next();
        if (l == null) break;
        chars += l.length + 1;
        if (chars > sink.ctx.limits.maxPlainTextBytes) throw const ImportRefused(RefusalReason.limit, 'text size');
        // A run of blank lines says no more than one, and each line costs memory.
        if (l.kotlinIsBlank && !l.startsWith('\u000C')) {
          if (lines.lastOrNull != '') lines.add('');
        } else {
          lines.add(Txt.strip(l));
        }
        if (lines.length > sink.ctx.limits.maxPlainTextLines) throw const ImportRefused(RefusalReason.limit, 'text size');
      }
      if (bl.cut) sink.warn('Some lines were too long and were cut.');
    });
    if (lines.every((String it) => it.kotlinIsBlank)) return;
    // Split only where a ruled line stands between parts that each have their own ingredients heading.
    final List<List<String>> parts = <List<String>>[<String>[]];
    for (final String it in lines) {
      if (_isSeparator(it) || it.startsWith('\u000C')) {
        parts.add(<String>[]);
      } else {
        parts.last.add(it);
      }
    }
    final List<List<String>> real = parts.where((List<String> p) => p.any((String it) => it.kotlinIsNotBlank)).toList();
    final bool split =
        real.length > 1 && real.every((List<String> p) => p.any((String it) => _ingredientHeads.contains(_key(it))));
    for (final List<String> part in split ? real : <List<String>>[lines]) {
      final String label = sink.nextLabel();
      sink.guard(() => part.firstWhere((String it) => it.kotlinIsNotBlank, orElse: () => label),
          () => sink.add(_plainOne(part, sink.ctx, label, name)));
    }
  }

  static ImportedRecipe _plainOne(List<String> lines, Ctx ctx, String label, String name) {
    final RecipeBuilder b = RecipeBuilder(ctx, ImportFormat.plainText, label)..needsReview = true;
    final int first = lines.indexWhere((String it) => it.kotlinIsNotBlank);
    final String trimmed = lines[first].kotlinTrim().trimChars('#*_ ');
    final String head = trimmed.isEmpty ? lines[first].kotlinTrim() : trimmed;
    b.titleOf(_label(head, 'Title') ?? head);
    if (b.title.isEmpty) b.titleOf(name.substringBeforeLast('.'));
    final List<String> rest = lines.sublist(first + 1);
    if (!rest.any((String it) => _ingredientHeads.contains(_key(it)) || _stepHeads.contains(_key(it)))) {
      // No headings to go by: keep the words, guess nothing.
      if (b.title.length >= 100) b.note(lines[first]);
      b.note(rest.join('\n'));
      return b.build();
    }
    int mode = 0;
    final List<List<String>> blocks = List<List<String>>.generate(4, (_) => <String>[]); // top, ingredients, steps, notes
    for (final String l in rest) {
      final String k = _key(l);
      if (_ingredientHeads.contains(k)) {
        mode = 1;
      } else if (_stepHeads.contains(k)) {
        mode = 2;
      } else if (_noteHeads.contains(k)) {
        mode = 3;
      } else if (mode != 2 && mode != 1 && _plainFact(b, l)) {
        // a fact
      } else {
        blocks[mode].add(l.kotlinTrim().trimStartChars('•●▪·*-–').kotlinTrim());
      }
    }
    b.descriptionOf(blocks[0].join('\n'));
    b.ingredientBlock(blocks[1].join('\n'), Headings.colon);
    b.stepBlock(blocks[2].join('\n'), Headings.colon);
    b.note(blocks[3].join('\n'));
    return b.build();
  }

  static bool _plainFact(RecipeBuilder b, String line) {
    final int at = line.indexOf(':');
    if (at < 2 || at > 20) {
      if (line.length < 60 && line.kotlinTrim().startsWithIgnoreCase('serves ')) {
        b.servings(line);
        return true;
      }
      return false;
    }
    final String v = line.substring(at + 1).kotlinTrim();
    if (v.isEmpty) return false;
    switch (line.substring(0, at).kotlinTrim().kotlinLowercase()) {
      case 'serves' || 'servings' || 'serving size':
        b.servings(v);
      case 'yield' || 'yields' || 'makes':
        b.yields(v);
      case 'prep' || 'prep time' || 'preparation time':
        b.time(RecipeBuilderTime.prep, v);
      case 'cook' || 'cook time' || 'cooking time':
        b.time(RecipeBuilderTime.cook, v);
      case 'total' || 'total time':
        b.time(RecipeBuilderTime.total, v);
      case 'source' || 'from':
        b.source(v);
      case 'url' || 'link':
        b.sourceUrl(v);
      case 'tags' || 'categories' || 'category' || 'course' || 'cuisine':
        b.tagList(v);
      case 'rating':
        b.rating(v);
      default:
        return false;
    }
    return true;
  }
}
