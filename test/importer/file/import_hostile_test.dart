// Port of importer/src/test/.../file/ImportHostileTest.kt: same test names, inputs and expected values.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/imported_recipe_mapper.dart';
import 'package:coquina/importer/file/java_io.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/importer/file/safe_text.dart';
import 'package:coquina/importer/file/safety.dart';
import 'package:coquina/importer/text_utils.dart';
import 'package:test/test.dart';

import 'import_fixtures.dart';

typedef F = ImportFixtures;

Uint8List utf16le(String s) {
  final BytesBuilder b = BytesBuilder();
  for (final int c in s.codeUnits) {
    b.add(<int>[c & 0xFF, c >> 8]);
  }
  return b.takeBytes();
}

Uint8List utf16be(String s) {
  final BytesBuilder b = BytesBuilder();
  for (final int c in s.codeUnits) {
    b.add(<int>[c >> 8, c & 0xFF]);
  }
  return b.takeBytes();
}

Uint8List bytesOf(int n, int Function(int i) f) => Uint8List.fromList(List<int>.generate(n, (int i) => f(i) & 0xFF));

List<String> chunked(String s, int n) => <String>[for (int i = 0; i < s.length; i += n) s.substring(i, i + n > s.length ? s.length : i + n)];

void main() {
  late Directory tmp;
  final List<ImportSession> open = <ImportSession>[];
  int n = 0;

  setUp(() => tmp = Directory.systemTemp.createTempSync('import_hostile_'));
  tearDown(() {
    for (final ImportSession it in open) {
      it.close();
    }
    open.clear();
    tmp.deleteSync(recursive: true);
  });

  Directory work() => Directory('${tmp.path}${Platform.pathSeparator}work')..createSync(recursive: true);

  ImportOutcome outcome(List<int> bytes, {String name = 'x.bin', ImportLimits limits = const ImportLimits(), bool Function()? cancelled}) =>
      RecipeFileImporter(limits).open(F.file(tmp, bytes, 'in${n++}.bin'), name, work(), cancelled: cancelled);

  ImportSession read(List<int> bytes, [ImportLimits limits = const ImportLimits()]) {
    final ImportOutcome o = outcome(bytes, limits: limits);
    expect(o, isA<ImportOutcomeReady>(), reason: '$o');
    final ImportSession s = (o as ImportOutcomeReady).session;
    open.add(s);
    return s;
  }

  RefusalReason refused(List<int> bytes, {String name = 'x.bin', ImportLimits limits = const ImportLimits()}) {
    final ImportOutcome o = outcome(bytes, name: name, limits: limits);
    expect(o, isA<ImportOutcomeRefused>(), reason: '$o');
    expect(work().listSync(), isEmpty, reason: 'nothing left behind');
    return (o as ImportOutcomeRefused).reason;
  }

  void quick(void Function() block, [int seconds = 20]) {
    final Stopwatch t = Stopwatch()..start();
    block();
    expect(t.elapsedMilliseconds < seconds * 1000, isTrue, reason: 'took ${t.elapsedMilliseconds} ms');
  }

  Uint8List gz(String name) => F.gzip(utf8.encode(F.paprikaJson(name)));
  Uint8List u8(String s) => utf8.encode(s);

  // ---- refusals with a reason -------------------------------------------------------------------------------

  test('politeRefusals', () {
    expect(refused(Uint8List(0)), RefusalReason.empty);
    expect(refused(u8('  \n ')), RefusalReason.empty);
    expect(refused(F.jpeg), RefusalReason.notRecipes);
    expect(refused(u8('%PDF-1.7 hello')), RefusalReason.notRecipes);
    expect(refused(u8('SQLite format 3\u0000 etc')), RefusalReason.database);
    expect(refused(F.zip(<(String, List<int>)>[('[Content_Types].xml', u8('<x/>')), ('word/document.xml', u8('<x/>'))])),
        RefusalReason.notRecipes);
    expect(refused(F.zip(<(String, List<int>)>[('data.mdb', Uint8List(50))]), name: 'x.lcb'), RefusalReason.livingCookbookBackup);
    expect(refused(bytesOf(500, (int it) => it * 7), name: 'x.mz2'), RefusalReason.mz2);
    expect(refused(F.zip(<(String, List<int>)>[('a.bin', Uint8List(50))]), name: 'x.mz2'), RefusalReason.mz2);
    expect(refused(bytesOf(500, (int it) => it * 7), name: 'x.crb'), RefusalReason.bigOven);
    expect(refused(u8('{ Exported from MasterCook Mac }\n\nThing\n')), RefusalReason.mastercookMac);
    expect(refused(bytesOf(5000, (int it) => it * 31)), RefusalReason.unknown);
    expect(refused(u8('{"hello":1}')), RefusalReason.noRecipes);
    expect(refused(u8('[]')), RefusalReason.noRecipes);
    for (final RefusalReason r in RefusalReason.values) {
      expect(RegExp('class|teacher|student', caseSensitive: false).hasMatch(r.message), isFalse, reason: r.message);
    }
  });

  test('screenplayMarkupOnlyPageIsNotAnImport', () {
    final ImportOutcome o = outcome(u8('<html><body><p>Nothing to eat</p></body></html>'));
    expect(o, isA<ImportOutcomeRefused>(), reason: '$o');
  });

  test('zeroRecipesTriesTheNextCandidate', () {
    // Looks like Mealie's backup and like Paprika, but only the text file holds anything.
    final ImportSession s = read(F.zip(<(String, List<int>)>[
      ('database.json', u8('{"a":1}')),
      ('x.paprikarecipe', F.gzip(u8('{}'))),
      ('Data.xml', u8('<fdx/>')),
      ('a.txt', u8(F.mealMaster())),
    ]));
    expect(s.format, ImportFormat.mealMaster);
  });

  // ---- zips -------------------------------------------------------------------------------------------------

  test('zipSlipIsRefused', () {
    for (final String bad in <String>['../evil.txt', 'a/../../evil', '/etc/x', r'C:\x.txt', r'..\x']) {
      expect(refused(F.zip(<(String, List<int>)>[('a.paprikarecipe', gz('A')), (bad, Uint8List(3))])), RefusalReason.unsafe,
          reason: bad);
    }
    expect(File('${tmp.parent.path}${Platform.pathSeparator}evil.txt').existsSync(), isFalse);
  });

  test('zipSlipInsideAnInnerZipSkipsThatRecipeOnly', () {
    final ImportSession s = read(F.zip(<(String, List<int>)>[
      ('1.zip', F.zip(<(String, List<int>)>[('../x', Uint8List(2)), ('recipe.json', u8(F.tandoorRecipe('Bad')))])),
      ('2.zip', F.zip(<(String, List<int>)>[('recipe.json', u8(F.tandoorRecipe('Good')))])),
    ]));
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Good']);
    expect(s.skipped.single.name, '1.zip');
  });

  test('dotFolderAndCaseCollisionsAreFine', () {
    final ImportSession s =
        read(F.zip(<(String, List<int>)>[('./', Uint8List(0)), ('A.paprikarecipe', gz('A')), ('a.paprikarecipe', gz('B'))]));
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['A', 'B']);
  });

  test('bombsAreRefused', () {
    final Uint8List zeros = Uint8List(40 << 20);
    expect(refused(F.zip(<(String, List<int>)>[('a.json', zeros)])), RefusalReason.limit);
    expect(refused(F.gzip(<int>[...u8('{"name":"'), ...Uint8List(40 << 20)..fillRange(0, 40 << 20, 0x61)])), RefusalReason.limit);
    expect(
      refused(F.zip(<(String, List<int>)>[
        ('1.zip', F.zip(<(String, List<int>)>[('recipe.json', u8(F.tandoorRecipe('A'))), ('pad', zeros)])),
      ])),
      RefusalReason.limit,
      reason: 'nested',
    );
    expect(refused(F.zip(<(String, List<int>)>[('a.paprikarecipe', F.gzip(zeros))])), RefusalReason.limit, reason: 'gzip in zip');
    expect(refused(F.gzip(F.gzip(zeros))), RefusalReason.unknown, reason: 'double gzip');
    expect(refused(F.paprika(<String>['A', 'B', 'C']), limits: const ImportLimits(maxInflatedBytes: 2500)), RefusalReason.limit,
        reason: 'total');
    expect(refused(F.paprika(<String>['A', 'B', 'C']), limits: const ImportLimits(maxEntries: 2)), RefusalReason.limit,
        reason: 'entries');
    expect(refused(F.tandoor(), limits: const ImportLimits(maxEntries: 3)), RefusalReason.limit, reason: 'nested entries');
    expect(refused(bytesOf(100, (_) => 65), limits: const ImportLimits(maxFileBytes: 50)), RefusalReason.tooBig);
  });

  test('manyEntriesAreRefusedBeforeTheDirectoryIsLoaded', () {
    final Uint8List zip = F.zip(<(String, List<int>)>[for (int it = 0; it < 10500; it++) ('e$it', const <int>[])]);
    expect(refused(zip), RefusalReason.limit);
  });

  test('damagedAndEncryptedZips', () {
    final Uint8List z = F.paprika(<String>['A', 'B']);
    expect(refused(Uint8List.sublistView(z, 0, z.length - 30)), RefusalReason.damaged);
    final Uint8List enc = Uint8List.fromList(z)..[6] = z[6] | 1;
    expect(refused(enc), RefusalReason.encrypted);
    expect(refused(<int>[0x1F, 0x8B, 8, 0, 1, 2]), RefusalReason.damaged);
  });

  test('oneBadRecipeIsSkippedAndNamed', () {
    final ImportSession s = read(F.zip(<(String, List<int>)>[
      ('a.paprikarecipe', gz('Good')),
      ('Broken Pie.paprikarecipe', F.gzip(u8('{"name":"x","directions":'))),
      ('c.paprikarecipe', F.gzip(F.gzip(Uint8List(5)))),
    ]));
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Good']);
    expect(s.skipped.map((SkippedRecipe it) => it.name).toList(), <String>['Broken Pie', 'c']);
    expect(s.photoCount, 1);
  });

  test('oneOversizedPaprikaRecipeIsSkipped', () {
    final String filler =
        String.fromCharCodes(List<int>.generate(400000, (int it) => 0x61 + JavaRandom(it).nextInt(26)));
    final String big = F.paprikaJson('Big').replaceAll('Made up.', filler);
    final ImportSession s = read(
      F.zip(<(String, List<int>)>[('Big.paprikarecipe', F.gzip(u8(big))), ('b.paprikarecipe', gz('Small'))]),
      const ImportLimits(maxPaprikaEntryBytes: 100000),
    );
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Small']);
    expect(s.skipped.single.name, 'Big');
  });

  // ---- XML --------------------------------------------------------------------------------------------------

  test('declaredEntitiesAreRefused', () {
    const String laughs = '<!DOCTYPE fdx [<!ENTITY a "ha"><!ENTITY b "&a;&a;">]><fdx><Recipe Name="&b;"/></fdx>';
    expect(refused(u8(laughs)), RefusalReason.unsafeXml);
    const String xxe =
        '<?xml version=\'1.0\'?><!DOCTYPE mx2 [<!ENTITY x SYSTEM "file:///etc/passwd">]><mx2><RcpE name="&x;"><DirS><DirT>a</DirT></DirS></RcpE></mx2>';
    expect(refused(u8(xxe)), RefusalReason.unsafeXml);
    expect(refused(F.zip(<(String, List<int>)>[('Data.xml', u8(laughs))])), RefusalReason.unsafeXml);
  });

  test('undeclaredEntityStaysText', () {
    final ImportSession s = read(u8('<fdx><Recipe Name="a &x; b"><RecipeIngredient Ingredient="salt"/></Recipe></fdx>'));
    expect(s.recipes.single.title, 'a &x; b');
  });

  test('deepAndWideXml', () => quick(() {
        final String deep = '<fdx>${'<a>' * 200000}<Recipe Name="Deep"><RecipeIngredient Ingredient="x"/></Recipe>';
        expect(read(u8(deep)).recipes.single.title, 'Deep');
        final String wide =
            '<fdx><Recipe Name="Wide" ${<String>[for (int it = 1; it <= 5000; it++) 'a$it="1"'].join(' ')}><RecipeIngredient Ingredient="x"/></Recipe></fdx>';
        expect(read(u8(wide)).recipes.single.title, 'Wide');
        read(u8('<mx2><RcpE name="${'" ' * 100000}"><DirS><DirT>a</DirT></DirS></RcpE></mx2>'));
        outcome(u8('<fdx><Recipe Name="never closed ${'x' * 2000000}'));
      }));

  test('xmlFileNamesNeverLeaveTheZip', () {
    final ImportSession s =
        read(F.zip(<(String, List<int>)>[('Data.xml', u8(F.fdx(image: '', extra: ' FileName="../../secret.jpg"')))]));
    expect(s.recipes.single.photos, isEmpty);
    expect(s.recipes.single.warnings, isNotEmpty);
  });

  // ---- JSON -------------------------------------------------------------------------------------------------

  test('deepJsonIsSkippedNotRecursed', () => quick(() {
        final String deep = '${'[' * 100000}${']' * 100000}';
        expect(refused(u8(deep)), RefusalReason.noRecipes);
        final String mixed =
            '[{"@type":"Recipe","name":"Deep","recipeIngredient":${'[' * 50000}${']' * 50000}},{"@type":"Recipe","name":"Ok","recipeIngredient":["1 egg"]}]';
        final ImportSession s = read(u8(mixed));
        expect(s.recipes.any((ImportedRecipe it) => it.title == 'Ok'), isTrue);
        expect(s.recipes.firstWhere((ImportedRecipe it) => it.title == 'Deep').warnings.any((String it) => it.contains('nested')),
            isTrue);
        final String html = "<script type='application/ld+json'>$deep</script>";
        outcome(u8(html));
      }));

  test('hugeJsonIsBounded', () => quick(() {
        expect(outcome(u8('[${'1,' * 2000000}1]')), isA<ImportOutcomeRefused>());
        final String nodes = '{"@type":"Recipe","name":"Wide","recipeIngredient":[${'"a",' * 400000}"b"]}';
        final ImportedRecipe r = read(u8(nodes)).recipes.single;
        expect(r.ingredients.length, 500);
        expect(r.warnings.any((String it) => it.contains('500 ingredients')), isTrue);
      }));

  test('truncatedJsonKeepsWhatCameBefore', () {
    final ImportSession s = read(u8(
        '[${<String>[for (int it = 1; it <= 3; it++) '{"@type":"Recipe","name":"R$it","recipeIngredient":["1 egg"]}'].join(',')},{"@type":"Rec'));
    expect(s.recipes.length, 3);
    expect(s.warnings.any((String it) => it.contains('damaged after recipe 3')), isTrue);
  });

  test('recipeCountStopsWithAMessage', () {
    final String many =
        '{"recipes":[${<String>[for (int it = 1; it <= 60; it++) '{"@type":"Recipe","name":"R$it","recipeIngredient":["1 egg"]}'].join(',')}]}';
    final ImportSession s = read(u8(many), const ImportLimits(maxRecipes: 50));
    expect(s.format, ImportFormat.recipeSage);
    expect(s.recipes.length, 50);
    expect(s.warnings.any((String it) => it.contains('more than 50')), isTrue);
  });

  test('aForgedBlobTokenMeansNothing', () {
    final ImportSession s = read(u8('[{"@type":"Recipe","name":"T","image":"\uE000abc:0","recipeIngredient":["1 egg"]}]'));
    expect(s.recipes.single.photos, isEmpty);
  });

  // ---- text -------------------------------------------------------------------------------------------------

  test('encodings', () {
    final String text = F.plain.replaceAll('honey', 'cr\u00E8me ½');
    String honey(List<int> b) => read(b).recipes.single.ingredients.last.text;
    const List<int> bom8 = <int>[0xEF, 0xBB, 0xBF];
    expect(honey(u8(text)), '2 tbsp crème ½');
    expect(honey(<int>[...bom8, ...u8(text)]), '2 tbsp crème ½');
    expect(honey(<int>[0xFF, 0xFE, ...utf16le(text)]), '2 tbsp crème ½');
    expect(honey(<int>[0xFE, 0xFF, ...utf16be(text)]), '2 tbsp crème ½');
    expect(honey(utf16le(text)), '2 tbsp crème ½');
    final Uint8List cp = latin1.encode(text); // the same bytes as windows-1252 for this text
    expect(honey(cp), '2 tbsp crème ½');
    expect(honey(<int>[...bom8, ...cp]), '2 tbsp crème ½', reason: 'UTF-8 mark in front of cp1252');
    expect(read(cp).warnings.any((String it) => it.contains('encoding')), isTrue);
    // One bad byte near the end decides for the whole file, not from there on.
    expect(honey(<int>[...cp, ...u8('x' * 100000)]), '2 tbsp crème ½');
  });

  test('scriptsTagsAndHiddenCharactersBecomePlainText', () {
    final ImportSession s = read(u8(
        '[{"@type":"Recipe","name":"<script>alert(1)</script>Pie\u202E\u200B\\u0007 &lt;img src=x onerror=y&gt;","recipeIngredient":["1 <b>egg</b>"],"url":"javascript:alert(1)","isBasedOn":"content://x/y","image":"file:///sdcard/x.jpg"}]'));
    final ImportedRecipe r = s.recipes.single;
    expect(r.title.kotlinTrim(), 'Pie');
    expect(r.ingredients.single.text, '1 egg');
    expect(r.sourceUrl, isNull);
    expect(r.photoLink, isNull);
    expect(ImportedRecipeMapper.toRecipe(r).photo, null);
  });

  test('linksAreHttpOnly', () {
    expect(Txt.link('https://example.com/a'), 'https://example.com/a');
    for (final String bad in <String>[
      'file:///x', 'content://x/y', 'intent://x', 'javascript:x', 'ftp://x/y', 'https://user:pw@evil/', //
      'data:image/png;base64,xx', 'https://', 'http://a b',
    ]) {
      expect(Txt.link(bad), isNull, reason: bad);
    }
  });

  test('endlessLinesAndNastyPatternsAreQuick', () => quick(() {
        for (final String nasty in <String>[
          '<a' * 50000 + '>',
          '1' * 300000,
          '1 ' * 150000,
          '(' * 300000,
          '<b>' * 60000,
          '-' * 300000,
          '${'=' * 300000}x',
          '&amp;' * 60000,
          '${' ' * 300000}x',
          '\t' * 200000,
        ]) {
          outcome(u8('Title\nIngredients\n$nasty\nMethod\n$nasty\n'));
          outcome(u8(F.mealMaster() + nasty));
          outcome(u8(F.mxp() + nasty));
          final String q = nasty.replaceAll('\t', r'\t');
          outcome(u8(
              '[{"@type":"Recipe","name":"x","prepTime":"$q","recipeYield":"$q","recipeIngredient":["$q"],"recipeInstructions":"$q"}]'));
          final ImportOutcome o =
              outcome(F.gzip(u8(F.paprikaJson('N').replaceAll('Made up.', q).replaceAll('Mix it.', q))));
          if (o is ImportOutcomeReady) {
            try {
              for (final ImportedRecipe it in o.session.recipes) {
                ImportedRecipeMapper.toRecipe(it);
              }
            } finally {
              o.session.close();
            }
          }
        }
      }, 40));

  test('sharedTextHelpersStayLinear', () => quick(() {
        TextUtils.clean('<a' * 100000);
        TextUtils.clean('>${'<a' * 100000}');
        expect(TextUtils.minutes('1' * 200000), isNull);
        TextUtils.linesOf('</p${' ' * 100000}');
        expect(TextUtils.clean('<p>a</p> b'), 'a b');
        expect(TextUtils.clean('1 < 2'), '1 < 2');
      }, 5));

  test('csvUnclosedQuoteAndWideRows', () {
    final String header = F.planToEat().kotlinLines().first;
    expect(refused(u8('$header\nA,"never closed ${'x\n' * 1000}')), RefusalReason.damaged);
    expect(refused(u8('$header\n${',' * 5000}\n')), RefusalReason.limit);
  });

  test('hugeHtmlIsRefusedNotLoaded', () => quick(() {
        expect(refused(u8("<html><body><script type='application/ld+json'>{}</script>${'<b>' * 500000}")), RefusalReason.limit);
        expect(refused(u8('<div class="recipe-details">${'<p>x' * 500000}')), RefusalReason.limit);
      }, 40));

  test('manyHtmlBlocksAreStreamed', () => quick(() {
        final StringBuffer sb = StringBuffer('<html><body>');
        for (int it = 0; it < 3000; it++) {
          sb
            ..write("<hr><div class='recipe-details'><h2 itemprop='name'>R$it</h2><div itemprop='recipeIngredients'>")
            ..write('<p>1 egg</p>' * 60)
            ..write('</div></div>');
        }
        final ImportSession s = read(u8(sb.toString()));
        expect(s.recipes.length, 3000);
        expect(s.recipes.last.ingredients.length, 60);
      }, 60));

  // ---- photos -----------------------------------------------------------------------------------------------

  test('onlyRealPicturesAreKept', () {
    (ImportSession, ImportedRecipe) one(String photo) {
      final ImportSession s = read(F.gzip(u8(F.paprikaJson('P', photo))));
      return (s, s.recipes.single);
    }

    expect(one(chunked(F.jpeg64, 40).join(r'\n')).$2.photos.length, 1);
    for (final String bad in <String>[
      '!!!!',
      base64.encode(u8("<svg xmlns='x'/>")),
      base64.encode(Uint8List(50)),
      'data:image/svg+xml;utf8,<svg/>',
    ]) {
      final ImportedRecipe r = one(bad).$2;
      expect(r.photos, isEmpty);
      expect(r.warnings.any((String it) => it.contains('photo')), isTrue);
    }
    // A picture whose header claims 100,000 x 100,000.
    final Uint8List png = Uint8List(40)
      ..setRange(0, 8, latin1.encode('\u0089PNG\r\n\u001A\n'))
      ..[17] = 1
      ..[18] = 0x86
      ..[21] = 1
      ..[22] = 0x86;
    final (ImportSession, ImportedRecipe) p = one(base64.encode(png));
    expect(p.$1.photoBytes(p.$2.photos.single), isNull);
  });

  test('hugeBase64GoesToDiskAndIsCapped', () {
    final Uint8List fine = Uint8List.fromList(<int>[...F.jpeg, ...bytesOf(2 << 20, (int it) => it * 31)]);
    final String b64 = base64.encode(fine);
    final ImportSession s = read(F.gzip(u8(F.paprikaJson('Big photo', b64))));
    expect(s.photoBytes(s.recipes.single.photos.single)!.length, fine.length);
    final ImportSession f = read(u8(F.fdx(image: b64)));
    expect(f.photoBytes(f.recipes.single.photos.single)!.length, fine.length);
    final ImportSession j =
        read(u8('[{"@type":"Recipe","name":"J","recipeIngredient":["1 egg"],"image":"data:image/jpeg;base64,$b64"}]'));
    expect(j.photoCount, 1);
    final ImportSession small = read(F.gzip(u8(F.paprikaJson('Too big', b64))), const ImportLimits(maxPhotoBytes: 1 << 20));
    expect(small.photoCount, 0);
    expect(small.recipes.single.warnings, isNotEmpty);
    final ImportSession full = read(
      F.zip(<(String, List<int>)>[for (int it = 1; it <= 4; it++) ('$it.paprikarecipe', F.gzip(u8(F.paprikaJson('R$it', b64))))]),
      const ImportLimits(maxStagedBytes: 5 << 20),
    );
    expect(full.recipes.length, 4);
    expect(full.photoCount >= 1 && full.photoCount <= 3, isTrue, reason: '${full.photoCount}');
  });

  test('sessionCloseDeletesTheWorkFolder', () {
    final ImportSession s = read(F.paprika(<String>['A']));
    expect(work().listSync(), isNotEmpty);
    final ImportedPhoto p = s.recipes[0].photos[0];
    expect(s.photoBytes(p), isNotNull);
    s.close();
    expect(work().listSync(), isEmpty);
    expect(s.photoBytes(p), isNull);
  });

  test('cancelStopsAndLeavesNothing', () {
    int calls = 0;
    final ImportOutcome o =
        outcome(F.paprika(<String>[for (int it = 1; it <= 200; it++) 'R$it']), cancelled: () => ++calls > 100);
    expect(o, const ImportOutcomeCancelled());
    expect(work().listSync(), isEmpty);
    final File c = File('${tmp.path}${Platform.pathSeparator}c');
    expect(ImportCopy.copy(ByteArrayInputStream(Uint8List(10)), c, cancelled: () => true), ImportCopyResult.cancelled);
    expect(ImportCopy.copy(ByteArrayInputStream(Uint8List(100)), c, maxBytes: 50), ImportCopyResult.tooBig);
    expect(c.existsSync(), isFalse);
    expect(ImportCopy.copy(ByteArrayInputStream(Uint8List(100)), c), ImportCopyResult.ok);
  });

  /// 873 recipes with a photo each, over 50 MB: what stays in memory is the words.
  test('aBigBoxStaysSmallInMemory', () {
    final JavaRandom rnd = JavaRandom(1);
    final File f = File('${tmp.path}${Platform.pathSeparator}big.paprikarecipes');
    f.writeAsBytesSync(F.zip(<(String, List<int>)>[
      for (int i = 0; i < 873; i++)
        (
          'R$i.paprikarecipe',
          F.gzip(u8(F.paprikaJson('Recipe $i', base64.encode(<int>[...F.jpeg, ...(Uint8List(62000)..let(rnd.nextBytes))])))),
        ),
    ]));
    expect(f.lengthSync() > 50 << 20, isTrue, reason: '${f.lengthSync()}');
    final int before = ProcessInfo.currentRss;
    final ImportOutcome o = RecipeFileImporter().open(f, 'big.paprikarecipes', work());
    final ImportSession s = (o as ImportOutcomeReady).session;
    open.add(s);
    expect(s.recipes.length, 873);
    expect(s.photoCount, 873);
    final int grew = ProcessInfo.currentRss - before;
    // Kotlin forces a GC and measures the heap; Dart cannot, so this is the process's resident size, a looser bound
    // (garbage not yet collected counts too).
    expect(grew < 30 << 20, isTrue, reason: 'grew ${grew >> 20} MB');
    expect(s.photoBytes(s.recipes[872].photos[0]), isNotNull);
  });

  /// The same size as a Recipe Keeper zip, which the old reader (50 MB in memory) cannot open.
  test('aBigRecipeKeeperZipIsReadFromDisk', () {
    final JavaRandom rnd = JavaRandom(2);
    final File f = File('${tmp.path}${Platform.pathSeparator}rk.zip');
    f.writeAsBytesSync(F.zip(<(String, List<int>)>[
      for (int i = 0; i < 873; i++) ('images/p$i.jpg', <int>[...F.jpeg, ...(Uint8List(62000)..let(rnd.nextBytes))]),
      (
        'recipes.html',
        u8('<html><body>${<String>[
          for (int it = 0; it < 873; it++)
            "<div class='recipe-details'><meta itemprop='recipeId' content='id$it'><h2 itemprop='name'>R$it</h2><img class='recipe-photo' src='images/p$it.jpg'><div itemprop='recipeIngredients'><p>1 egg</p></div></div>",
        ].join()}</body></html>'),
      ),
    ]));
    final ImportSession s = (RecipeFileImporter().open(f, 'rk.zip', work()) as ImportOutcomeReady).session;
    open.add(s);
    expect(s.photoCount, 873);
    expect(s.photoBytes(s.recipes[500].photos[0]), isNotNull);
    expect(s.recipes[500].recipeKeeper!.recipeId, 'id500');
  });

  /// Cut, flipped and shuffled copies of every fixture: any answer is fine, an exception is not.
  test('nothingCrashesOnMangledFiles', () => quick(() {
        final JavaRandom rnd = JavaRandom(42);
        final List<Uint8List> all = <Uint8List>[
          F.paprika(<String>['A', 'B']), u8(F.recipeSage), u8(F.jsonLd), F.tandoor(), F.mealieExport(), F.mealieBackup(), //
          u8(F.mealMaster()), u8(F.mxp()), u8(F.mx2), u8(F.fdx()), u8(F.planToEat()), F.copyMeThat(), u8(F.copyMeThatHtml()),
          u8(F.plain), F.gzip(u8(F.paprikaJson('x'))),
        ];
        for (final Uint8List good in all) {
          for (int k = 0; k < 60; k++) {
            final Uint8List b = rnd.nextBoolean()
                ? Uint8List.fromList(Uint8List.sublistView(good, 0, 1 + rnd.nextInt(good.length)))
                : Uint8List.fromList(good);
            final int flips = rnd.nextInt(8);
            for (int i = 0; i < flips; i++) {
              b[rnd.nextInt(b.length)] = rnd.nextInt(256);
            }
            final ImportOutcome o = outcome(b);
            if (o is ImportOutcomeReady) {
              try {
                for (final ImportedRecipe r in o.session.recipes) {
                  ImportedRecipeMapper.toRecipe(r);
                  for (final ImportedPhoto p in r.photos) {
                    o.session.photoBytes(p);
                  }
                }
              } finally {
                o.session.close();
              }
            }
          }
        }
      }, 120));
}

extension<T> on T {
  /// Kotlin `also`: runs [f] with this value.
  void let(void Function(T) f) => f(this);
}
