// Port of importer/file/PlanToEat.kt: a bounded CSV reader and Plan to Eat's CSV export.
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safety.dart';

/// Kotlin `CsvReader`: quoted, multi-line CSV with every size bounded. A quote that never closes fails the file instead
/// of swallowing it.
final class CsvReader {
  CsvReader(this._reader, String delimiter, this._maxCell) : _delimiter = delimiter.codeUnitAt(0);

  final Reader _reader;
  final int _delimiter;
  final int _maxCell;
  final Uint16List _buf = Uint16List(8192);
  int _pos = 0;
  int _end = 0;

  static const int _maxRecord = 1000000;

  int _peek() {
    if (_pos >= _end) {
      final int r = _reader.read(_buf, 0, _buf.length);
      _end = r < 0 ? 0 : r;
      _pos = 0;
      if (_end == 0) return -1;
    }
    return _buf[_pos];
  }

  int _next() {
    final int c = _peek();
    if (c >= 0) _pos++;
    return c;
  }

  /// The next record, or null at the end.
  List<String>? record() {
    if (_peek() < 0) return null;
    final List<String> out = <String>[];
    final StringBuffer sb = StringBuffer();
    int sbLength = 0;
    bool sbBlank = true; // StringBuilder.isBlank(), kept as it grows
    bool quoted = false;
    int total = 0;
    void append(int c) {
      sb.writeCharCode(c);
      sbLength++;
      if (sbBlank && !KotlinChar.isWhitespace(c)) sbBlank = false;
    }

    void reset() {
      sb.clear();
      sbLength = 0;
      sbBlank = true;
    }

    while (true) {
      final int c = _next();
      if (c < 0) {
        if (quoted) throw const ImportRefused(RefusalReason.damaged, 'unclosed quote');
        out.add(sb.toString());
        return out;
      }
      if (++total > _maxRecord) {
        if (quoted) throw const ImportRefused(RefusalReason.damaged, 'unclosed quote');
        throw const ImportRefused(RefusalReason.limit, 'row size');
      }
      if (quoted) {
        if (c == 0x22) {
          if (_peek() == 0x22) {
            _next();
            if (sbLength < _maxCell) append(0x22);
          } else {
            quoted = false;
          }
        } else if (sbLength < _maxCell) {
          append(c);
        }
        continue;
      }
      if (c == 0x22 && sbBlank) {
        reset();
        quoted = true;
      } else if (c == _delimiter) {
        out.add(sb.toString());
        reset();
        if (out.length > 300) throw const ImportRefused(RefusalReason.limit, 'columns');
      } else if (c == 0x0A || c == 0x0D) {
        if (c == 0x0D && _peek() == 0x0A) _next();
        out.add(sb.toString());
        return out;
      } else if (sbLength < _maxCell) {
        append(c);
      }
    }
  }
}

/// Kotlin `PlanToEat`: Plan to Eat's CSV export. Columns are found by name; their order does not matter.
abstract final class PlanToEat {
  static const Set<String> _must = <String>{'title', 'ingredients', 'directions'};
  static const Set<String> _oneOf = <String>{'main ingredient', 'url host', 'public url', 'photo url'};

  /// The delimiter when [head] starts with a Plan to Eat header, else null.
  static String? delimiter(String head) {
    for (final String d in const <String>[',', ';', '\t']) {
      List<String>? first;
      try {
        first = CsvReader(StringReader(head), d, 200).record();
      } on ImportRefused {
        first = null;
      }
      final Set<String> cells = (first ?? const <String>[]).map((String it) => it.kotlinTrim().kotlinLowercase()).toSet();
      // Lower-case headers belong to other apps' files.
      if (cells.containsAll(_must) &&
          cells.where(_oneOf.contains).length >= 2 &&
          first!.any((String it) => it.kotlinTrim() == 'Title')) {
        return d;
      }
    }
    return null;
  }

  static bool read(TextSource src, Sink sink) {
    final String? delimiter = PlanToEat.delimiter(src.head());
    if (delimiter == null) return false;
    useReader(src.reader(), (Reader r) {
      final CsvReader csv = CsvReader(r, delimiter, sink.ctx.limits.maxFieldChars);
      final List<String> header =
          (csv.record() ?? const <String>[]).map((String it) => it.kotlinTrim().kotlinLowercase()).toList();
      while (true) {
        sink.ctx.budget.check();
        final List<String>? row = csv.record();
        if (row == null) break;
        if (row.every((String it) => it.kotlinIsBlank)) continue;
        final String label = sink.nextLabel();
        String? cell(String name) {
          final int at = header.indexOf(name);
          if (at < 0 || at >= row.length) return null;
          final String v = row[at];
          return v.kotlinIsNotBlank ? v : null;
        }

        sink.guard(() => cell('title') ?? label, () {
          final RecipeBuilder b = RecipeBuilder(sink.ctx, ImportFormat.planToEat, label);
          b.titleOf(cell('title'));
          b.descriptionOf(cell('description'));
          // A blank amount leaves a leading ", " on the line.
          b.ingredientBlock(
            cell('ingredients')
                ?.kotlinLines()
                .map((String it) => it.kotlinTrim().removePrefix(',').kotlinTrim())
                .join('\n'),
            Headings.colon,
          );
          b.stepBlock(cell('directions'), Headings.colon);
          b.servings(cell('servings'));
          b.yields(cell('yield'));
          b.time(RecipeBuilderTime.prep, cell('prep time'));
          b.time(RecipeBuilderTime.cook, cell('cook time'));
          b.time(RecipeBuilderTime.total, cell('total time'));
          for (final String it in const <String>['course', 'cuisine', 'main ingredient', 'tags']) {
            b.tagList(cell(it));
          }
          b.rating(cell('rating'));
          b.source(cell('source'));
          b.sourceUrl(cell('url'));
          b.image(cell('photo url'));
          final List<String> nutrition = <String>[
            for (final String n in const <String>[
              'calories', 'fat', 'saturated fat', 'cholesterol', 'sodium', 'sugar', 'carbohydrate', 'fiber', 'protein', //
            ])
              if (cell(n)?.kotlinTrim() case final String v when v != '0' && v.length < 40) '$n $v',
          ];
          if (nutrition.isNotEmpty) b.fact('Nutrition', nutrition.join(' · '));
          sink.add(b.build());
        });
      }
    });
    return true;
  }
}
