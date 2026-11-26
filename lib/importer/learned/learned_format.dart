// Todd's change (1.0.11): "If you decide new one save it so it doesn't use AI each time." A recipe file format the
// built-in readers don't know is worked out once by advanced features as a DECLARATIVE mapping (field names, dot
// paths, column names, regular expressions; never code), checked here against the recipes it found, then kept on the
// phone and shared (importFormats/*), so the next file of that format is read here with no advanced feature used.
//
// Pure Dart: runs off the main isolate, never touches the network.
import 'dart:convert';

import 'package:meta/meta.dart';

/// One recipe a mapping read.
@immutable
final class LearnedRecipe {
  const LearnedRecipe({
    required this.title,
    this.ingredients = const <String>[],
    this.steps = const <String>[],
    this.servings,
    this.totalMinutes,
    this.tags = const <String>[],
    this.photo,
    this.sourceUrl,
  });

  final String title;
  final List<String> ingredients;
  final List<String> steps;
  final int? servings;
  final int? totalMinutes;
  final List<String> tags;
  final String? photo;
  final String? sourceUrl;

  /// As a schema.org Recipe (the built-in reader then does the rest: duplicates, preview, import).
  Map<String, Object?> toSchemaOrg() => <String, Object?>{
        '@type': 'Recipe',
        'name': title,
        'recipeIngredient': ingredients,
        'recipeInstructions': <Object?>[for (final String s in steps) <String, Object?>{'@type': 'HowToStep', 'text': s}],
        if (servings != null) 'recipeYield': '$servings',
        if (totalMinutes != null) 'totalTime': 'PT${totalMinutes}M',
        if (tags.isNotEmpty) 'keywords': tags.join(', '),
        if (photo != null) 'image': photo,
        if (sourceUrl != null) 'url': sourceUrl,
      };
}

const List<String> learnedFields = <String>['title', 'ingredients', 'steps', 'servings', 'totalMinutes', 'tags', 'photo', 'sourceUrl'];

@immutable
final class LearnedFormat {
  const LearnedFormat({
    required this.formatName,
    required this.container,
    this.extensions = const <String>[],
    required this.mustContain,
    this.recordsPath = '',
    this.delimiter = '',
    this.recordStart = '',
    this.ingredientsHeading = '',
    this.stepsHeading = '',
    this.fields = const <String, String>{},
    this.ingredientSplit = '',
    this.stepSplit = '',
    this.id,
  });

  final String formatName;

  /// json | jsonl | csv | text
  final String container;
  final List<String> extensions;
  final List<String> mustContain;
  final String recordsPath;
  final String delimiter;
  final String recordStart;
  final String ingredientsHeading;
  final String stepsHeading;
  final Map<String, String> fields;
  final String ingredientSplit;
  final String stepSplit;

  /// The shared document's id, when it came from importFormats.
  final String? id;

  static const int maxRecipes = 5000;

  static List<String> _strings(Object? v) => <String>[if (v is List) for (final Object? s in v) if (s is String) s];

  /// From the learnformat answer or a stored document; null when it isn't a usable mapping.
  static LearnedFormat? fromJson(Object? j, {String? id}) {
    if (j is! Map) return null;
    final String name = j['formatName'] is String ? (j['formatName'] as String).trim() : '';
    final String container = j['container'] is String ? j['container'] as String : '';
    final List<String> must = _strings(j['mustContain']).where((String s) => s.length >= 2 && s.length <= 60).toList();
    if (name.isEmpty || !<String>['json', 'jsonl', 'csv', 'text'].contains(container) || must.isEmpty) return null;
    final Object? f = j['fields'];
    final Map<String, String> fields = <String, String>{
      for (final String k in learnedFields)
        if (f is Map && f[k] is String && (f[k] as String).isNotEmpty) k: f[k] as String,
    };
    if (fields['title'] == null && container != 'text') return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    final LearnedFormat out = LearnedFormat(
      formatName: name.length > 40 ? name.substring(0, 40) : name,
      container: container,
      extensions: _strings(j['extensions']).map((String e) => e.toLowerCase().replaceAll('.', '')).toList(),
      mustContain: must.take(4).toList(),
      recordsPath: s('recordsPath'),
      delimiter: s('delimiter'),
      recordStart: s('recordStart'),
      ingredientsHeading: s('ingredientsHeading'),
      stepsHeading: s('stepsHeading'),
      fields: fields,
      ingredientSplit: s('ingredientSplit'),
      stepSplit: s('stepSplit'),
      id: id,
    );
    if (container == 'text') {
      for (final String r in <String>[out.recordStart, out.ingredientsHeading, out.stepsHeading, out.fields['title'] ?? '', out.fields['servings'] ?? '']) {
        if (r.isNotEmpty && _regex(r) == null) return null;
      }
      if (out.recordStart.isEmpty || out.ingredientsHeading.isEmpty) return null;
    }
    return out;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'formatName': formatName,
        'container': container,
        'extensions': extensions,
        'mustContain': mustContain,
        'recordsPath': recordsPath,
        'delimiter': delimiter,
        'recordStart': recordStart,
        'ingredientsHeading': ingredientsHeading,
        'stepsHeading': stepsHeading,
        'fields': <String, String>{for (final String k in learnedFields) k: fields[k] ?? ''},
        'ingredientSplit': ingredientSplit,
        'stepSplit': stepSplit,
      };

  static RegExp? _regex(String src) {
    if (src.length > 200) return null;
    try {
      return RegExp(src, multiLine: true, caseSensitive: false);
    } on FormatException {
      return null;
    }
  }

  /// This file looks like this format: its extension (when the format names any) and every marker near the start.
  bool matches(String fileName, String head) {
    final String ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    if (extensions.isNotEmpty && !extensions.contains(ext)) return false;
    final String start = head.length > 8192 ? head.substring(0, 8192) : head;
    return mustContain.every(start.contains);
  }

  // ---- reading ------------------------------------------------------------------------------------------------------

  static String _sep(String s) => s.replaceAll(r'\n', '\n').replaceAll(r'\t', '\t');

  static Object? _at(Object? v, String path) {
    if (path.isEmpty) return v;
    Object? cur = v;
    for (final String part in path.split('.')) {
      if (cur is Map) {
        cur = cur[part];
      } else if (cur is List && int.tryParse(part) != null) {
        final int i = int.parse(part);
        cur = i >= 0 && i < cur.length ? cur[i] : null;
      } else {
        return null;
      }
    }
    return cur;
  }

  static String? _text(Object? v) {
    if (v == null) return null;
    if (v is String) return v.trim().isEmpty ? null : v.trim();
    if (v is num || v is bool) return '$v';
    if (v is Map) {
      for (final String k in <String>['text', 'name', 'value', 'title']) {
        if (v[k] is String && (v[k] as String).trim().isNotEmpty) return (v[k] as String).trim();
      }
    }
    return null;
  }

  static List<String> _lines(Object? v, String split) {
    if (v is List) return <String>[for (final Object? e in v) if (_text(e) != null) _text(e)!];
    final String? t = _text(v);
    if (t == null) return const <String>[];
    final String sep = split.isEmpty ? '\n' : _sep(split);
    return t.split(sep).map((String s) => s.trim()).where((String s) => s.isNotEmpty).toList();
  }

  static int? _number(String? s) {
    if (s == null) return null;
    final RegExpMatch? iso = RegExp(r'^P(?:T)?(?:(\d+)H)?(?:(\d+)M)?', caseSensitive: false).firstMatch(s.trim());
    if (iso != null && (iso.group(1) != null || iso.group(2) != null)) {
      return int.parse(iso.group(1) ?? '0') * 60 + int.parse(iso.group(2) ?? '0');
    }
    final RegExpMatch? m = RegExp(r'\d+').firstMatch(s);
    return m == null ? null : int.tryParse(m.group(0)!);
  }

  static String? _url(String? s) => s != null && (s.startsWith('http://') || s.startsWith('https://')) ? s : null;

  LearnedRecipe? _record(Object? Function(String field) get) {
    final String? title = _text(get('title'));
    if (title == null) return null;
    final List<String> ing = fields['ingredients'] == null ? const <String>[] : _lines(get('ingredients'), ingredientSplit);
    final List<String> steps = fields['steps'] == null ? const <String>[] : _lines(get('steps'), stepSplit);
    if (ing.isEmpty && steps.isEmpty) return null;
    final Object? tags = fields['tags'] == null ? null : get('tags');
    return LearnedRecipe(
      title: title.length > 200 ? title.substring(0, 200) : title,
      ingredients: ing,
      steps: steps,
      servings: fields['servings'] == null ? null : _number(_text(get('servings'))),
      totalMinutes: fields['totalMinutes'] == null ? null : _number(_text(get('totalMinutes'))),
      tags: tags is List ? _lines(tags, '') : _lines(tags, ','),
      photo: fields['photo'] == null ? null : _url(_text(get('photo'))),
      sourceUrl: fields['sourceUrl'] == null ? null : _url(_text(get('sourceUrl'))),
    );
  }

  /// Every recipe in [text] this mapping can read (at most [maxRecipes]).
  List<LearnedRecipe> read(String text) {
    try {
      return switch (container) {
        'json' => _json(jsonDecode(text)),
        'jsonl' => _jsonl(text),
        'csv' => _csv(text),
        _ => _plain(text),
      };
    } on Object {
      return const <LearnedRecipe>[];
    }
  }

  List<LearnedRecipe> _fromRecords(Iterable<Object?> records) {
    final List<LearnedRecipe> out = <LearnedRecipe>[];
    for (final Object? r in records) {
      if (out.length >= maxRecipes) break;
      final LearnedRecipe? got = _record((String f) => fields[f] == null ? null : _at(r, fields[f]!));
      if (got != null) out.add(got);
    }
    return out;
  }

  List<LearnedRecipe> _json(Object? doc) {
    final Object? at = _at(doc, recordsPath);
    if (at is List) return _fromRecords(at);
    if (at is Map) return _fromRecords(<Object?>[at]);
    return const <LearnedRecipe>[];
  }

  List<LearnedRecipe> _jsonl(String text) => _fromRecords(<Object?>[
        for (final String line in const LineSplitter().convert(text))
          if (line.trim().startsWith('{')) jsonDecode(line),
      ]);

  /// A small RFC-4180 reader: quotes, doubled quotes, newlines inside quotes.
  static List<List<String>> csvRows(String text, String delimiter) {
    final String d = delimiter.isEmpty ? ',' : _sep(delimiter);
    final List<List<String>> rows = <List<String>>[];
    List<String> row = <String>[];
    final StringBuffer cell = StringBuffer();
    bool quoted = false;
    for (int i = 0; i < text.length; i++) {
      final String c = text[i];
      if (quoted) {
        if (c == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          cell.write(c);
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == d) {
        row.add(cell.toString());
        cell.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(cell.toString());
        cell.clear();
        if (row.any((String s) => s.isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(c);
      }
    }
    row.add(cell.toString());
    if (row.any((String s) => s.isNotEmpty)) rows.add(row);
    return rows;
  }

  List<LearnedRecipe> _csv(String text) {
    final List<List<String>> rows = csvRows(text, delimiter);
    if (rows.length < 2) return const <LearnedRecipe>[];
    final List<String> head = rows.first.map((String s) => s.trim()).toList();
    return _fromRecords(<Object?>[
      for (final List<String> r in rows.skip(1))
        <String, Object?>{for (int i = 0; i < head.length && i < r.length; i++) head[i]: r[i]},
    ]);
  }

  List<LearnedRecipe> _plain(String text) {
    final RegExp start = _regex(recordStart)!;
    final RegExp ingH = _regex(ingredientsHeading)!;
    final RegExp? stepH = stepsHeading.isEmpty ? null : _regex(stepsHeading);
    final RegExp? titleRx = fields['title'] == null ? null : _regex(fields['title']!);
    final RegExp? servRx = fields['servings'] == null ? null : _regex(fields['servings']!);
    final List<String> lines = const LineSplitter().convert(text);
    final List<List<String>> records = <List<String>>[];
    for (final String l in lines) {
      if (start.hasMatch(l)) {
        records.add(<String>[l]);
      } else if (records.isNotEmpty) {
        records.last.add(l);
      }
    }
    final List<LearnedRecipe> out = <LearnedRecipe>[];
    for (final List<String> rec in records.take(maxRecipes)) {
      final String block = rec.join('\n');
      String? title = titleRx?.firstMatch(block)?.group(1)?.trim();
      title ??= rec.first.replaceAll(start, '').trim();
      if (title.isEmpty) continue;
      final List<String> ing = <String>[], steps = <String>[];
      int mode = 0; // 0 header, 1 ingredients, 2 steps
      for (final String l in rec.skip(1)) {
        if (ingH.hasMatch(l)) {
          mode = 1;
          continue;
        }
        if (stepH != null && stepH.hasMatch(l)) {
          mode = 2;
          continue;
        }
        final String t = l.trim();
        if (t.isEmpty) continue;
        if (mode == 1) ing.add(t);
        if (mode == 2) steps.add(t);
      }
      if (ing.isEmpty && steps.isEmpty) continue;
      out.add(LearnedRecipe(
        title: title,
        ingredients: ing,
        steps: steps,
        servings: _number(servRx?.firstMatch(block)?.group(1)),
      ));
    }
    return out;
  }

  // ---- checking -----------------------------------------------------------------------------------------------------

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// The mapping reads the sample the way advanced features did: at least 60% of their recipes are found by title,
  /// and 80% of those have about the same number of ingredients (one either way).
  static bool agrees(List<LearnedRecipe> read, List<LearnedRecipe> expected) {
    final List<LearnedRecipe> want = expected.where((LearnedRecipe r) => _norm(r.title).isNotEmpty).toList();
    if (want.isEmpty || read.isEmpty) return false;
    final Map<String, LearnedRecipe> byTitle = <String, LearnedRecipe>{for (final LearnedRecipe r in read) _norm(r.title): r};
    int found = 0, close = 0;
    for (final LearnedRecipe w in want) {
      final LearnedRecipe? got = byTitle[_norm(w.title)];
      if (got == null) continue;
      found++;
      if ((got.ingredients.length - w.ingredients.length).abs() <= 1) close++;
    }
    return found >= (want.length * 0.6).ceil() && close >= (found * 0.8).ceil();
  }

  /// The sample recipes in a learnformat answer.
  static List<LearnedRecipe> answerRecipes(Object? answer) => <LearnedRecipe>[
        if (answer is Map && answer['recipes'] is List)
          for (final Object? r in answer['recipes'] as List<Object?>)
            if (r is Map && r['title'] is String)
              LearnedRecipe(title: r['title'] as String, ingredients: _strings(r['ingredients']), steps: _strings(r['steps'])),
      ];

  /// [recipes] as one schema.org JSON document.
  static String schemaOrgFile(List<LearnedRecipe> recipes) => jsonEncode(<String, Object?>{
        '@context': 'https://schema.org',
        '@graph': <Object?>[for (final LearnedRecipe r in recipes) r.toSchemaOrg()],
      });
}
