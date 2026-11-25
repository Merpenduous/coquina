// Parity with the real Kotlin file importer. fixtures/parity/importer_file_parity.json holds inputs and what Kotlin's
// RecipeFileImporter (JDK 21, recorded by tools/parity/port-harnesses/importer-file/ImporterFileHarness.kt) made of
// them: the outcome, every recipe's words, photos (by SHA-1 of the bytes the session hands out), warnings, skipped
// entries, alternatives, what ImportedRecipeMapper and ImportDuplicates make of them; plus Txt, ImageSniff, the
// Kotlin-built fixture bytes and java.util.Random draws the Dart tests rely on.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/imported_recipe_mapper.dart';
import 'package:coquina/importer/file/photos.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/importer/file/safe_text.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:test/test.dart';

import 'import_fixtures.dart';

typedef F = ImportFixtures;

final Map<String, Object?> parity =
    jsonDecode(File('test/importer/fixtures/parity/importer_file_parity.json').readAsStringSync()) as Map<String, Object?>;

ImportLimits limitsOf(Map<String, Object?> j) => const ImportLimits().copyWith(
      maxInflatedBytes: j['maxInflatedBytes'] as int?,
      maxEntries: j['maxEntries'] as int?,
      maxFileBytes: j['maxFileBytes'] as int?,
      maxRecipes: j['maxRecipes'] as int?,
      maxPaprikaEntryBytes: j['maxPaprikaEntryBytes'] as int?,
      maxEntryBytes: j['maxEntryBytes'] as int?,
      maxPhotoBytes: j['maxPhotoBytes'] as int?,
      maxStagedBytes: j['maxStagedBytes'] as int?,
      maxSeconds: j['maxSeconds'] as int?,
    );

Map<String, Object?> recipeJson(ImportedRecipe r, ImportSession s) {
  final Recipe m = ImportedRecipeMapper.toRecipe(r);
  return <String, Object?>{
    'key': r.key,
    'format': r.format.wire,
    'externalId': r.externalId,
    'title': r.title,
    'description': r.description,
    'ingredients': <Object?>[for (final ImportedLine it in r.ingredients) <Object?>[it.text, it.section]],
    'steps': <Object?>[for (final ImportedLine it in r.steps) <Object?>[it.text, it.section]],
    'servings': r.servings,
    'yieldText': r.yieldText,
    'prepMinutes': r.prepMinutes,
    'cookMinutes': r.cookMinutes,
    'totalMinutes': r.totalMinutes,
    'rating': r.rating,
    'favorite': r.favorite,
    'tags': r.tags,
    'notes': r.notes,
    'sourceName': r.sourceName,
    'sourceUrl': r.sourceUrl,
    'photoLink': r.photoLink,
    'photos': <Object?>[
      for (final ImportedPhoto p in r.photos)
        if (s.photoBytes(p) case final Uint8List b) crypto.sha1.convert(b).toString() else 'none',
    ],
    'photoEntries': <Object?>[for (final ImportedPhoto p in r.photos) p.entry],
    'warnings': r.warnings,
    'needsReview': r.needsReview,
    'recipeKeeperId': r.recipeKeeper?.recipeId,
    'mapped': <String, Object?>{
      'sourceUrl': m.sourceUrl,
      'sourceName': m.sourceName,
      'tags': m.tags,
      'courses': <Object?>[for (final Course c in m.courses) c.wire],
      'notes': m.notes,
      'ingredients': <Object?>[
        for (final Ingredient it in m.ingredients)
          <Object?>[it.raw, it.name, it.amount?.toString(), it.unit?.wire, it.note, it.section],
      ],
    },
  };
}

Map<String, Object?> outcomeJson(ImportOutcome o) {
  switch (o) {
    case ImportOutcomeCancelled():
      return <String, Object?>{'kind': 'Cancelled'};
    case ImportOutcomeRefused():
      return <String, Object?>{'kind': 'Refused', 'reason': o.reason.wire, 'detail': o.detail, 'canTreatAsText': o.canTreatAsText};
    case ImportOutcomeReady():
      final ImportSession s = o.session;
      try {
        final Map<String, ImportDuplicate> d = ImportDuplicates.find(s.recipes, const <Recipe>[]);
        return <String, Object?>{
          'kind': 'Ready',
          'format': s.format.wire,
          'certainty': s.certainty.wire,
          'headline': s.headline,
          'chosen': s.chosen,
          'needsReview': s.needsReview,
          'photoCount': s.photoCount,
          'warnings': s.warnings,
          'skipped': <Object?>[for (final SkippedRecipe it in s.skipped) <Object?>[it.name, it.reason]],
          'alternatives': <Object?>[for (final ImportFormat it in s.alternatives) it.wire],
          'recipes': <Object?>[for (final ImportedRecipe it in s.recipes) recipeJson(it, s)],
          'duplicates': <String, Object?>{
            for (final MapEntry<String, ImportDuplicate> e in d.entries)
              e.key: '${e.value is ImportDuplicateInBox ? 'InBox' : 'InFile'}:${e.value.reason.wire}',
          },
        };
      } finally {
        s.close();
      }
  }
}

/// The first place where [a] and [b] differ, or null.
String? diff(Object? a, Object? b, [String path = r'$']) {
  if (a is Map && b is Map) {
    for (final Object? k in <Object?>{...a.keys, ...b.keys}) {
      final String? d = diff(a[k], b[k], '$path.$k');
      if (d != null) return d;
    }
    return null;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return '$path: length ${a.length} (Dart) vs ${b.length} (Kotlin): $a vs $b';
    for (int i = 0; i < a.length; i++) {
      final String? d = diff(a[i], b[i], '$path[$i]');
      if (d != null) return d;
    }
    return null;
  }
  return a == b ? null : '$path: ${jsonEncode(a)} (Dart) vs ${jsonEncode(b)} (Kotlin)';
}

/// Cases where Dart and Kotlin are allowed to answer differently, with the reason (see lib/importer/file/README
/// notes in PORTING.md's accepted deviations for the file importer).
const Map<String, String> knownDifferences = <String, String>{};

void main() {
  test('fixtures are the bytes Kotlin built', () {
    final Map<String, String> inputs = <String, String>{
      for (final Object? c in parity['cases']! as List<Object?>)
        (c! as Map<String, Object?>)['name']! as String: (c as Map<String, Object?>)['input']! as String,
    };
    Uint8List input(String name) => base64.decode(inputs[name]!);
    expect(F.jpeg64, parity['jpeg64']);
    expect(F.gzip(utf8.encode('hello')), base64.decode(parity['gzipHello']! as String));
    // Compared as bytes: Dart's UTF-8 decoder would drop the Plan to Eat file's byte order mark.
    expect(input('sage'), utf8.encode(F.recipeSage));
    expect(input('jsonld'), utf8.encode(F.jsonLd));
    expect(input('tandoor-json'), utf8.encode(F.tandoorRecipe('Alone')));
    expect(input('mxp'), utf8.encode(F.mxp()));
    expect(input('mx2'), latin1.encode(F.mx2));
    expect(input('fdx'), utf8.encode(F.fdx()));
    expect(input('plantoeat'), utf8.encode(F.planToEat()));
    expect(input('cmt-html'), utf8.encode(F.copyMeThatHtml()));
    expect(input('plain'), utf8.encode(F.plain));
    expect(input('mm-as-plain'), utf8.encode(F.mealMaster()));
    expect(input('mm-two'), utf8.encode('Some mail header\n\n${F.mealMaster()}${F.mealMaster('Second')}'));
    // A gzip as GZIPOutputStream wrote it: the same header and trailer, and the same content. The deflated bytes in
    // between may differ (dart:io's zlib is not the JDK's build), which no test depends on.
    final Uint8List kotlinGz = input('paprika-one');
    final Uint8List dartGz = F.gzip(utf8.encode(F.paprikaJson('Alone')));
    expect(dartGz.sublist(0, 10), kotlinGz.sublist(0, 10));
    expect(dartGz.sublist(dartGz.length - 8), kotlinGz.sublist(kotlinGz.length - 8));
    expect(GZipCodec().decode(dartGz), GZipCodec().decode(kotlinGz));
  });

  test('java.util.Random draws', () {
    final Map<String, Object?> j = parity['javaRandom']! as Map<String, Object?>;
    final JavaRandom r = JavaRandom(42);
    expect(<bool>[for (int i = 0; i < 20; i++) r.nextBoolean()], j['booleans']);
    expect(<int>[for (int i = 0; i < 20; i++) r.nextInt(1000 + i * 977)], j['ints']);
    expect(Uint8List(37)..let(r.nextBytes), base64.decode(j['bytes']! as String));
    expect(<int>[for (int i = 0; i < 20; i++) JavaRandom(i).nextInt(26)], j['seeded26']);
    expect(<int>[for (int i = 0; i < 20; i++) r.nextInt(256)], j['int256']);
  });

  test('Txt helpers', () {
    for (final Object? o in parity['txt']! as List<Object?>) {
      final Map<String, Object?> c = o! as Map<String, Object?>;
      final String t = c['input']! as String;
      // The harness wrote its JSON as UTF-8, which turned the lone surrogates of two inputs into '?'; the
      // hiddenCharactersStayGone test covers those.
      if (t.contains('?')) continue;
      expect(Txt.line(t, 100), c['line'], reason: 'line $t');
      expect(Txt.line(t, 5), c['line5'], reason: 'line5 $t');
      expect(Txt.lines(t, 1000), c['lines'], reason: 'lines $t');
      expect(Txt.strip(t), c['strip'], reason: 'strip $t');
      expect(Txt.cut(t, 4), c['cut4'], reason: 'cut4 $t');
    }
    for (final Object? o in parity['links']! as List<Object?>) {
      final Map<String, Object?> c = o! as Map<String, Object?>;
      expect(Txt.link(c['input']! as String), c['link'], reason: '${c['input']}');
    }
    for (final Object? o in parity['numbers']! as List<Object?>) {
      final Map<String, Object?> c = o! as Map<String, Object?>;
      expect(Txt.number(c['input']! as String), c['number'], reason: '${c['input']}');
    }
  });

  test('ImageSniff', () {
    for (final Object? o in parity['images']! as List<Object?>) {
      final Map<String, Object?> c = o! as Map<String, Object?>;
      final Uint8List b = base64.decode(c['input']! as String);
      expect(ImageSniff.isImage(b), c['isImage'], reason: '${c['input']}');
      expect(ImageSniff.acceptable(b, 50000000), c['acceptable'], reason: '${c['input']}');
    }
  });

  test('RecipeFileImporter outcomes match Kotlin', () {
    final Directory tmp = Directory.systemTemp.createTempSync('import_parity_');
    final List<String> mismatches = <String>[];
    int checked = 0;
    try {
      for (final Object? o in parity['cases']! as List<Object?>) {
        final Map<String, Object?> c = o! as Map<String, Object?>;
        final String name = c['name']! as String;
        final File f = F.file(tmp, base64.decode(c['input']! as String), 'in.bin');
        final Directory work = Directory('${tmp.path}${Platform.pathSeparator}w')..createSync(recursive: true);
        final String? treatAs = c['treatAs'] as String?;
        Map<String, Object?> got;
        try {
          got = outcomeJson(RecipeFileImporter(limitsOf(c['limits']! as Map<String, Object?>))
              .open(f, c['display']! as String, work, treatAs: treatAs == null ? null : ImportFormat.fromWire(treatAs)));
        } on Object catch (e) {
          got = <String, Object?>{'kind': 'threw $e'};
        }
        checked++;
        final String? d = diff(got, c['outcome']);
        if (d != null && !knownDifferences.containsKey(name)) mismatches.add('$name: $d');
      }
    } finally {
      tmp.deleteSync(recursive: true);
    }
    expect(checked, greaterThan(300));
    expect(mismatches, isEmpty, reason: mismatches.join('\n'));
  });

}

extension<T> on T {
  void let(void Function(T) f) => f(this);
}
