// Port of importer/src/test/.../file/ImportReviewTest.kt: same test names, inputs and expected values. What the reviews
// of 0.2.13 found: files that never end, files that lose words, and words that were read wrong.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/imported_recipe_mapper.dart';
import 'package:coquina/importer/file/photos.dart';
import 'package:coquina/importer/file/recipe_builder.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/importer/file/safe_text.dart';
import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_mapper.dart';
import 'package:coquina/importer/recipekeeper/zip_contents.dart';
import 'package:coquina/importer/text_utils.dart';
import 'package:test/test.dart';

import 'import_fixtures.dart';

typedef F = ImportFixtures;

List<(String, String?)> ing(ImportedRecipe r) =>
    r.ingredients.map((ImportedLine it) => (it.text, it.section)).toList();

void main() {
  late Directory tmp;
  final List<ImportSession> open = <ImportSession>[];
  int n = 0;

  setUp(() => tmp = Directory.systemTemp.createTempSync('import_review_'));
  tearDown(() {
    for (final ImportSession it in open) {
      it.close();
    }
    open.clear();
    tmp.deleteSync(recursive: true);
  });

  Directory work() => Directory('${tmp.path}${Platform.pathSeparator}work')..createSync(recursive: true);

  ImportOutcome outcome(List<int> bytes,
      {ImportLimits limits = const ImportLimits(), ImportFormat? treatAs, bool Function()? cancelled}) {
    final ImportOutcome o = RecipeFileImporter(limits)
        .open(F.file(tmp, bytes, 'r${n++}.bin'), 'x.bin', work(), treatAs: treatAs, cancelled: cancelled);
    if (o is ImportOutcomeReady) open.add(o.session);
    return o;
  }

  ImportSession read(List<int> bytes, {ImportLimits limits = const ImportLimits(), ImportFormat? treatAs}) {
    final ImportOutcome o = outcome(bytes, limits: limits, treatAs: treatAs);
    expect(o, isA<ImportOutcomeReady>(), reason: '$o');
    return (o as ImportOutcomeReady).session;
  }

  Uint8List u8(String s) => utf8.encode(s);
  ImportSession readText(String text) => read(u8(text));

  /// Runs to its end, or at least stops soon after a cancel.
  ImportOutcome quick(String name, int seconds, List<int> bytes) {
    final Stopwatch t = Stopwatch()..start();
    final ImportOutcome o = outcome(bytes);
    expect(t.elapsedMilliseconds < seconds * 1000, isTrue, reason: '$name took ${t.elapsedMilliseconds} ms');
    return o;
  }

  void cancels(String name, List<int> bytes) {
    final Stopwatch t = Stopwatch()..start();
    outcome(bytes, cancelled: () => t.elapsedMilliseconds > 300);
    expect(t.elapsedMilliseconds < 8000, isTrue, reason: '$name stopped after ${t.elapsedMilliseconds} ms');
  }

  // ---- files that never ended -------------------------------------------------------------------------------

  final String circle = '[{"@type":"Recipe","name":"Round","recipeIngredient":["1 egg"],"recipeInstructions":{"@id":"#a"}},\n'
      '        {"@id":"#a","@type":"ItemList","itemListElement":[${List<String>.filled(300, '{"@id":"#a"}').join(',')},{"@type":"HowToStep","text":"Stir."}]}]';

  test('idsInACircleEnd', () {
    // As one document: a file's own list is read element by element.
    final String graph = '{"@graph":$circle}';
    final ImportOutcomeReady o = quick('json', 15, u8(graph)) as ImportOutcomeReady;
    expect(o.session.recipes.single.steps.map((ImportedLine it) => it.text).toList(), <String>['Stir.']);
    quick('html', 15, u8("<html><script type='application/ld+json'>$graph</script></html>"));
    expect(const JsoupRecipeParser().parse("<html><script type='application/ld+json'>$graph</script></html>", 'https://example.com/x'),
        isNotNull);
  });

  test('idsThatFanOutStayBounded', () {
    // No circle, but 40 x 40 x 40 x 40 x 40 steps.
    final String levels = <String>[
      for (int l = 0; l < 5; l++)
        '{"@id":"#$l","@type":"ItemList","itemListElement":[${List<String>.filled(40, '{"@id":"#${l + 1}"}').join(',')}]}',
    ].join(',');
    final String g =
        '{"@graph":[{"@type":"Recipe","name":"Wide","recipeIngredient":["1 egg"],"recipeInstructions":{"@id":"#0"}},$levels,{"@id":"#5","@type":"HowToStep","text":"Go."}]}';
    final ImportedRecipe r = (quick('fan', 15, u8(g)) as ImportOutcomeReady).session.recipes.single;
    expect(r.steps.length, 500);
    expect(r.warnings.any((String it) => it.contains('500 steps')), isTrue);
    // Many recipes that all name it.
    final String many = List<String>.filled(4000, '{"@type":"Recipe","recipeInstructions":{"@id":"#0"}}').join(',');
    quick('many', 60, u8('{"@graph":[$many,$levels,{"@id":"#5","@type":"HowToStep","text":" "}]}'));
  });

  test('aPageOfBoldWordsIsQuick', () {
    for (final String tag in <String>['b', 'strong']) {
      quick(tag, 20, u8('<html><body><p>${'<$tag>x</$tag> ' * 60000}</p></body></html>'));
    }
    quick('nested', 20, u8('<html><body>${'<object><p>a' * 20000}</body></html>'));
    cancels('bold', u8('<html><body><p>${'<b>x</b> ' * 130000}'));
  });

  test('nestedMicrodataIsReadOnce', () {
    final String inner = "${"<div itemscope itemtype='https://schema.org/Recipe'>" * 400}${'<span>x</span>' * 100000}";
    quick('micro', 40, u8('<html><body>$inner</body></html>'));
    cancels('micro', u8('<html><body>$inner</body></html>'));
    // Nothing of its own outside, two recipes inside.
    final String two = "<div itemscope itemtype='https://schema.org/Recipe'>${<String>[
      for (int it = 1; it <= 2; it++)
        "<div itemscope itemtype='https://schema.org/Recipe'><h1 itemprop='name'>In $it</h1><span itemprop='recipeIngredient'>1 egg</span></div>",
    ].join()}</div>";
    expect(readText('<html><body>$two</body></html>').recipes.map((ImportedRecipe it) => it.title).toList(), <String>['In 1', 'In 2']);
  });

  test('namelessRecipesAndManyBlocksEnd', () {
    final String block =
        "<script type='application/ld+json'>[${<String>[for (int it = 0; it < 15000; it++) '{"@type":"Recipe"},{"@id":"i$it","a":1}'].join(',')}]</script>";
    quick('blocks', 30,
        u8('<html>${<String>[for (int it = 0; it < 6; it++) block.replaceAll('"i', '"b$it')].join()}</html>'));
  });

  test('mealMasterTrailersWithoutATitleAreQuick', () {
    final Uint8List b = u8(
        'MMMMM----- Recipe via Meal-Master (tm) v8.05\n      Title: A\n Categories: B\n      Yield: 1\n\nMMMMM\nMMMMM----- Meal-Master\n${'\n' * 200000}${'-----\n' * 100000}');
    quick('mm', 15, b);
  });

  test('copyMeThatNotesInsideNotesAreReadOnce', () {
    final String html = F.copyMeThatHtml(
        "<div class='recipe'><div id='name'>Deep</div><div id='recipeNotes'>${"<div><li class='recipeNote'>a <ul>" * 400}${'word ' * 300000}");
    quick('cmt', 20, u8(html));
  });

  test('openingStopsAfterItsTimeLimit', () {
    final ImportOutcome o = outcome(u8(F.jsonLd), limits: const ImportLimits(maxSeconds: -1));
    expect((o as ImportOutcomeRefused).reason, RefusalReason.limit);
  });

  test('manyBracketsInAnIngredientAreQuick', () {
    final Stopwatch t = Stopwatch()..start();
    final ImportedRecipe r = ImportedRecipe(
      key: '1',
      format: ImportFormat.paprika,
      title: 'T',
      ingredients: List<ImportedLine>.generate(400, (_) => ImportedLine('(' * 1000)),
    );
    for (int i = 0; i < 10; i++) {
      ImportedRecipeMapper.toRecipe(r);
    }
    expect(t.elapsedMilliseconds < 4000, isTrue);
    final List<Ingredient> i = ImportedRecipeMapper.toRecipe(r.copyWith(ingredients: const <ImportedLine>[
      ImportedLine('1 can beans (drained) and (rinsed'),
      ImportedLine('2 cups rice (white) (long)'),
    ])).ingredients;
    expect(i[0].note, 'drained');
    expect(i[1].note, 'white, long');
  });

  // ---- memory -----------------------------------------------------------------------------------------------

  test('shortLinesCountTowardsTheTotal', () {
    final String one = '{"@type":"Recipe","name":"R","recipeIngredient":[${List<String>.filled(500, '"a"').join(',')}]}';
    final ImportSession s = read(u8('[${List<String>.filled(1200, one).join(',')}]'));
    expect(s.recipes.length < 700, isTrue, reason: '${s.recipes.length}');
    expect(s.warnings.any((String it) => it.contains('more text than')), isTrue);
  });

  test('blankLinesAndEndlessShortLinesAreBounded', () {
    final ImportSession s = read(u8('Title\nIngredients\n1 egg\n${'\n' * 3000000}Method\nMix.\n'));
    expect(s.recipes.single.steps.map((ImportedLine it) => it.text).toList(), <String>['Mix.']);
    expect((outcome(u8('a\n' * 200000)) as ImportOutcomeRefused).reason, RefusalReason.limit);
  });

  test('blocksInSectionsOfTheirOwnAreForgotten', () {
    final StringBuffer sb = StringBuffer('<html><body>');
    for (int it = 0; it < 400; it++) {
      sb
        ..write("<section><div class='recipe-details'><h2 itemprop='name'>R$it</h2><div itemprop='recipeIngredients'><p>1 egg</p></div></div>")
        ..write('<i>junk</i>' * 900)
        ..write('</section>');
    }
    expect(readText(sb.toString()).recipes.length, 400);
  });

  test('paragraphsInsideParagraphsAreReadOnce', () {
    final String html =
        "<div class='recipe-details'><h2 itemprop='name'>Nest</h2><div itemprop='recipeIngredients'>${'<object><p>1 egg' * 200}${'x' * 200000}</div></div>";
    final ImportOutcomeReady o = quick('rk', 15, u8(html)) as ImportOutcomeReady;
    expect(o.session.recipes.single.ingredients.length <= 200, isTrue);
  });

  test('mx2DirectionsAreBounded', () {
    final ImportSession s =
        readText('<mx2><RcpE name="Long"><DirS>${'<DirT>${'word ' * 2000}</DirT>' * 200}</DirS></RcpE></mx2>');
    expect(s.recipes.single.steps.fold<int>(0, (int sum, ImportedLine it) => sum + it.text.length) <= 200000, isTrue);
    expect(s.recipes.single.warnings.contains(RecipeBuilder.cutWarning), isTrue);
  });

  // ---- one bad file in a good zip ---------------------------------------------------------------------------

  /// The data of entry [name] spoiled (a "stored" CRC would be too): its deflate stream is nonsense.
  Uint8List spoil(Uint8List zip, String name) {
    final String s = latin1.decode(zip);
    final int at = s.indexOf(name) + name.length;
    final Uint8List out = Uint8List.fromList(zip);
    for (int i = at; i < at + 6; i++) {
      out[i] = 0xFF;
    }
    return out;
  }

  Uint8List gz(String name) => F.gzip(u8(F.paprikaJson(name)));

  test('aDamagedSideFileIsNamedAndTheRestIsRead', () {
    for (final String side in <String>['readme.txt', 'index.html', 'x.xml', 'x.csv']) {
      final Uint8List z = spoil(
          F.zip(<(String, List<int>)>[('a.paprikarecipe', gz('Good')), (side, u8('some words that are long enough to be packed'))]),
          side);
      final ImportSession s = read(z);
      expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Good'], reason: side);
      expect(s.skipped.map((SkippedRecipe it) => it.name).toList(), <String>[side], reason: side);
    }
  });

  test('aTooBigOrUnsafeSideFileDoesNotRefuseTheZip', () {
    final ImportSession big = read(
      F.zip(<(String, List<int>)>[
        ('a.paprikarecipe', gz('Good')),
        ('log.txt', Uint8List.fromList(List<int>.generate(300000, (int it) => (it * 7 % 90 + 32) & 0xFF))),
      ]),
      limits: const ImportLimits(maxEntryBytes: 200000),
    );
    final SkippedRecipe one = big.skipped.single;
    expect((one.name, one.reason), ('log.txt', 'It is too big.'));
    final Uint8List laughs = u8('<!DOCTYPE a [<!ENTITY b "c">]><a/>');
    final ImportSession s = read(F.zip(<(String, List<int>)>[('a.paprikarecipe', gz('Good')), ('x.xml', laughs)]));
    expect(s.skipped.single.name, 'x.xml');
    expect((outcome(F.zip(<(String, List<int>)>[('x.xml', laughs)])) as ImportOutcomeRefused).reason, RefusalReason.unsafeXml);
    // Limits of the whole zip still stop.
    expect(
      (outcome(F.zip(<(String, List<int>)>[('a.paprikarecipe', gz('Good')), ('log.txt', Uint8List(40 << 20))])) as ImportOutcomeRefused)
          .reason,
      RefusalReason.limit,
    );
  });

  test('mealMasterZipWithOneDamagedFile', () {
    final ImportSession s = read(spoil(
        F.zip(<(String, List<int>)>[('a.txt', u8(F.mealMaster())), ('b.txt', u8(F.mealMaster('B')))]), 'b.txt'));
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Pot Pie']);
    expect(s.skipped.single.name, 'b.txt');
  });

  test('damagedAndForeignPaprikaEntriesAreNamed', () {
    final ImportSession s = read(spoil(
        F.zip(<(String, List<int>)>[
          ('Good.paprikarecipe', gz('Good')),
          ('Bad.paprikarecipe', gz('Bad')),
          ('Odd.paprikarecipe', u8('not gzip')),
        ]),
        'Bad.paprikarecipe'));
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Good']);
    expect(s.skipped.map((SkippedRecipe it) => it.name).toList(), <String>['Bad', 'Odd']);
    // Any other entry that can't be read is named too.
    final ImportSession z = read(spoil(
        F.zip(<(String, List<int>)>[
          ('Good.paprikarecipe', gz('Good')),
          ('data.bin', u8('some words that are long enough to be packed')),
        ]),
        'data.bin'));
    expect(z.skipped.single.name, 'data.bin');
  });

  test('csvWithOneStrayQuoteSaysSo', () {
    final String header = F.planToEat().kotlinLines().first;
    final String rows = <String>[for (int i = 1; i <= 20; i++) 'Dish $i,,,,,,,,,,,,,1 egg,Boil.,,,,,,'].join('\r\n');
    final ImportSession s = readText('$header\r\n$rows\r\nBad,"never closed\r\n$rows\r\n');
    expect(s.recipes.length, 20);
    expect(s.warnings.any((String it) => it.contains('damaged after recipe 20')), isTrue);
    final ImportSession z = read(F.zip(<(String, List<int>)>[
      ('a.csv', u8('$header\r\n$rows\r\nBad,"never closed\r\n')),
      ('b.csv', u8('$header\r\nLast,,,,,,,,,,,,,1 egg,Boil.,,,,,,\r\n')),
    ]));
    expect(z.recipes.length, 21);
    expect(z.skipped.single.name, 'a.csv');
  });

  test('aColonInANameIsNotADrive', () {
    expect(read(F.zip(<(String, List<int>)>[('B: my soup.paprikarecipe', gz('Soup'))])).recipes.single.title, 'Soup');
    expect(ZipContents.safeName(r'C:\x'), isNull);
    expect(ZipContents.safeName('C:x'), isNull);
  });

  // ---- words ------------------------------------------------------------------------------------------------

  ImportedRecipe paprika({String ingredients = '1 egg', String directions = 'Mix.', String extra = ''}) =>
      read(F.gzip(u8('{"uid":"u","name":"N","ingredients":"$ingredients","directions":"$directions"$extra}'))).recipes.single;

  (int?, String) timeOf(String t) {
    final ImportedRecipe r = paprika(extra: ',"cook_time":"$t"');
    return (r.cookMinutes, r.notes);
  }

  test('timesAreWholeOrKeptAsWords', () {
    for (final (String, int) tm in <(String, int)>[
      ('1/2 hour', 30), ('1 1/2 hours', 90), ('½ hour', 30), ('1½ hrs', 90), ('1 hr 30', 90), ('1h30m', 90), //
      ('1 hour, 15 minutes', 75), ('1 hr and 5 min.', 65), ('0.5 h', 30), ('45', 45), ('45 min', 45), ('PT1H15M', 75), //
      ('1:30', 90), ('¼ hour', 15), ('90 minutes', 90),
    ]) {
      expect(timeOf(tm.$1), (tm.$2, ''), reason: tm.$1);
    }
    for (final String t in <String>[
      '1-2 hours', '30-40 min', '1 day 2 hours', '2 hours plus overnight', 'overnight', '1 hour 1/2', 'about 2 hours', //
      '1/0 hour', 'NaN', '1e3', '2 hours 90', '45 min / 1 hour',
    ]) {
      expect(timeOf(t), (null, 'Cook time: $t'), reason: t);
    }
    expect(TextUtils.minutes('1 1/2 hours'), 90);
    expect(TextUtils.minutes('2 hours plus chilling'), 120, reason: 'as before where words follow');
    expect(TextUtils.minutes('1/2 hour plus chilling'), isNull);
  });

  (int?, String?) servingsOf(String t) {
    final ImportedRecipe r = paprika(extra: ',"servings":"$t"');
    return (r.servings, r.yieldText);
  }

  test('servingsAreTheNumberBesideTheWord', () {
    for (final (String, int?) tw in <(String, int?)>[
      ('Makes 2 loaves (serves 8)', 8), ('1 (9-inch) pie, 8 servings', 8), ('Serves 4 to 6 people', 4), ('4-6', 4), //
      ('4 - 6 servings', 4), ('serves about 10', 10), ('12 large servings', 12), ('Makes 24 cookies', null), //
      ('2 (9-inch) pies', null), ('serves a crowd', null), ('Serving size 1 cup', null), ('Serves 1/2', null),
    ]) {
      expect(servingsOf(tw.$1), (tw.$2, tw.$1), reason: tw.$1);
    }
    expect(servingsOf('Serves 4'), (4, null));
    expect(servingsOf('6'), (6, null));
    expect(TextUtils.yieldOf('Makes 2 loaves (serves 8)').servings, 8);
  });

  test('headingsNeverLoseWords', () {
    expect(ing(paprika(ingredients: r'Cake:\nDry ingredients:\n2 cups flour\nWet:\n1 egg')),
        <(String, String?)>[('2 cups flour', 'Cake: Dry ingredients'), ('1 egg', 'Wet')]);
    expect(ing(paprika(ingredients: r'1 egg\nCake:\nIcing:')), <(String, String?)>[('1 egg', null), ('Cake:', null), ('Icing:', null)]);
    expect(ing(paprika(ingredients: r'2 cups flour\nSALT\nPEPPER\nBBQ SAUCE\n1 egg')),
        <String>['2 cups flour', 'SALT', 'PEPPER', 'BBQ SAUCE', '1 egg'].map((String it) => (it, null)).toList());
    final String long = '${'A' * 50} b:';
    final ImportedRecipe r = paprika(ingredients: '$long\\n$long\\n$long\\n1 egg');
    expect(
      (r.ingredients.map((ImportedLine it) => it.text).join(' ') + (r.ingredients.last.section ?? 'null')).kotlinSplit('A' * 50).length - 1,
      3,
    );
    final ImportedRecipe plain = readText('Dish\nIngredients\n1 cup flour\n2 cups milk\nMSG\n1 egg\nMethod\nMix.\n').recipes.single;
    expect(plain.ingredients.any((ImportedLine it) => it.text == 'MSG'), isTrue);
    const String sage =
        '{"recipes":[{"@type":"Recipe","name":"T","recipeIngredient":["1 c"],"recipeInstructions":[{"@type":"HowToSection","name":"Cake"},{"@type":"HowToSection","name":"Dry"},{"@type":"HowToStep","text":"Mix."}]}]}';
    expect(readText(sage).recipes.single.steps.single.section, 'Cake: Dry');
  });

  test('stepsKeepTheirAmounts', () {
    final ImportedRecipe r = paprika(
        directions: r'10 - 12 minutes at 350\n4 - 5 cups stock\n1. Mix.\n2) Bake.\nStep 3: Rest.\nStep 4 - Eat.\n1.5 hours later');
    expect(r.steps.map((ImportedLine it) => it.text).toList(),
        <String>['10 - 12 minutes at 350', '4 - 5 cups stock', 'Mix.', 'Bake.', 'Rest.', 'Eat.', '1.5 hours later']);
  });

  test('wordsAfterALessThanSignStay', () {
    for (final String t in <String>[
      '1 egg <large or x-large> beaten', 'milk (if <b cups use more) > 2', 'bake until <done> inside', 'cook <i think so', //
      'use <3 eggs> here', 'a <script> b', 'a <!-- b',
    ]) {
      expect(TextUtils.clean(t), t);
    }
    for (final (String, String) tw in <(String, String)>[
      ('1 <b>large</b> egg', '1 large egg'), ('a<br>b', 'a b'), ("<p class='x'>a</p>", 'a'), ('<o:p>a</o:p>', 'a'), //
      ('<wprm-x>a</wprm-x> b', 'a b'), ('<img src=x onerror=y>c', 'c'), ('x<script>alert(1)</script>y', 'x y'), //
      ('a <!-- no --> b', 'a b'), ('<A HREF="x">link</A>', 'link'), ('<td nowrap>a', 'a'),
    ]) {
      expect(TextUtils.clean(tw.$1), tw.$2, reason: tw.$1);
    }
    expect(paprika(ingredients: '1 egg <large or x-large> beaten').ingredients.single.text, '1 egg <large or x-large> beaten');
    final ImportedRecipe x = readText(
            '<mx2><RcpE name="A"><IngR name="egg" unit="" qty="1"/><DirS><DirT>Cook if temp <b and stir. Heat <until x</DirT><DirT>Serve <b>hot</b>.</DirT></DirS></RcpE></mx2>')
        .recipes
        .single;
    expect(x.steps[0].text.contains('Cook if temp <b and stir. Heat <until x'), isTrue, reason: '${x.steps}');
    expect(x.ingredients.length, 1);
  });

  test('hiddenCharactersStayGone_joinersStay_pairsStayWhole', () {
    expect(Txt.line('a&#x202E;cod&#8203;b&#x2066;', 100), 'acodb');
    expect(Txt.line('a\u00ADb', 100), 'ab');
    expect(Txt.lines('a&shy;b', 100).single, 'ab');
    expect(Txt.line('a\u200Cb \uD83D\uDC68\u200D\uD83C\uDF73', 100), 'a\u200Cb \uD83D\uDC68\u200D\uD83C\uDF73');
    expect(Txt.strip('a\uD800b\uDC00'.dropLast(1) + '\uDC00' * 0), 'ab');
    expect(Txt.strip('a\uDC00b\uD800'), 'ab');
    expect(Txt.line('abc\uD83D\uDE00', 4), 'abc');
    expect(Txt.strip('a\uD83D\uDE00'), 'a\uD83D\uDE00');
  });

  test('cutShortXmlSaysSo', () {
    ImportSession mx2(String s) => readText(s);
    final ImportSession half = mx2('${F.mx2.substringBefore('<RcpE name="Second"').substringBefore('Bake it.')}Bake');
    expect(half.warnings.any((String it) => it.contains('cut short')), isTrue);
    expect(half.recipes.single.warnings.any((String it) => it.contains('middle of this recipe')), isTrue);
    final ImportSession comment = mx2(
        '<mx2><RcpE name="A"><DirS><DirT>Go.</DirT></DirS></RcpE><!-- <RcpE name="B"><DirS><DirT>Go.</DirT></DirS></RcpE></mx2>');
    expect(comment.warnings.any((String it) => it.contains('cut short')), isTrue);
    expect(mx2(F.mx2).warnings.any((String it) => it.contains('cut short')), isFalse);
    expect(readText(F.fdx()).warnings.any((String it) => it.contains('cut short')), isFalse);
    expect(readText(F.fdx().substringBefore('Bake.')).warnings.any((String it) => it.contains('cut short')), isTrue);
  });

  test('proseAboutMealMasterIsNotSure', () {
    expect(readText('----- Meal-Master was a program\nI liked it.\nTitle: of my story\nOnce I cooked.\n').certainty, Certainty.unsure);
    expect(readText(F.mealMaster()).format, ImportFormat.mealMaster);
  });

  test('wordsThatStartWithALessThanSign', () {
    expect(readText('<3 Grandma cake\nIngredients\n1 egg\nMethod\nMix.').format, ImportFormat.plainText);
  });

  test('mxpJoinedLinesAreFlagged', () {
    final String text = F
        .mxp()
        .replaceAll('peaches -- sliced', 'a very long name of some peaches here')
        .replaceAll('     1/2  teaspoon      salt', '                        Salt and pepper');
    expect(readText(text).recipes.single.warnings.any((String it) => it.contains('joined')), isTrue);
    expect(readText(F.mxp()).recipes.single.warnings.any((String it) => it.contains('joined')), isFalse);
  });

  test('hugeHeicHeadersAreLeftOut', () {
    Uint8List heic(int w, int h) {
      final Uint8List b = Uint8List(200)
        ..setRange(4, 12, u8('ftypheic'))
        ..setRange(60, 64, u8('ispe'));
      for (int i = 0; i <= 3; i++) {
        b[68 + i] = (w >> (24 - 8 * i)) & 0xFF;
        b[72 + i] = (h >> (24 - 8 * i)) & 0xFF;
      }
      return b;
    }

    expect(ImageSniff.acceptable(heic(4000, 3000), 50000000), isTrue);
    expect(ImageSniff.acceptable(heic(60000, 60000), 50000000), isFalse);
    expect(ImageSniff.acceptable(heic(-1, -1), 50000000), isFalse);
  });

  test('aFullPhoneLosesThePhotoNotTheFile', () {
    // The work folder cannot be written: a file stands where it should be.
    final File blocker = File('${tmp.path}${Platform.pathSeparator}nofolder')..writeAsStringSync('x');
    final String big = base64.encode(<int>[...F.jpeg, ...List<int>.generate(1 << 20, (int it) => it & 0xFF)]);
    final ImportOutcome o = RecipeFileImporter()
        .open(F.file(tmp, F.gzip(u8(F.paprikaJson('Kept', big))), 'full.bin'), 'x', Directory(blocker.path));
    final ImportSession s = (o as ImportOutcomeReady).session;
    open.add(s);
    expect(s.recipes.single.title, 'Kept');
  });

  // ---- duplicates -------------------------------------------------------------------------------------------

  ImportedRecipe r(String key, String title, [String? url, String? id, List<String> ing = const <String>[]]) => ImportedRecipe(
        key: key,
        format: ImportFormat.paprika,
        title: title,
        sourceUrl: url,
        externalId: id,
        ingredients: ing.map((String it) => ImportedLine(it)).toList(),
      );

  test('twoRecipesOfOnePageAreTwo', () {
    const String u = 'https://example.com/pie';
    final List<ImportedRecipe> list = <ImportedRecipe>[
      r('1', 'Pie crust', u, 'a', <String>['2 cups flour', '1 cup butter']),
      r('2', 'Apple filling', u, 'b', <String>['4 apples', '1 cup sugar']),
      r('3', 'Apple Filling', u, null, <String>['4 apples']),
    ];
    final Map<String, ImportDuplicate> d = ImportDuplicates.find(list, const <Recipe>[]);
    expect(d.keys.toSet(), <String>{'3'});
    // Against the box too; a renamed copy is known by its ingredients.
    final List<Recipe> box = <Recipe>[
      const Recipe('x', 'Pie crust', sourceUrl: u),
      ImportedRecipeMapper.toRecipe(list[1], id: 'y').copyWith(title: "Grandma's secret", sourceUrl: u),
    ];
    final Map<String, ImportDuplicate> b = ImportDuplicates.find(list.take(2).toList(), box);
    expect(b['1']!.reason, ImportDuplicateReason.sameLink);
    expect(b['2']!.reason, ImportDuplicateReason.sameLink);
    expect(ImportDuplicates.find(list.sublist(1, 2), box.take(1).toList()), isEmpty);
  });

  test('untitledAndNonLatinTitles', () {
    final Map<String, ImportDuplicate> d = ImportDuplicates.find(
      <ImportedRecipe>[
        r('1', 'Untitled recipe', null, null, <String>['1 egg']),
        r('2', 'Untitled recipe', null, null, <String>['2 apples']),
        r('3', 'Суп 1', null, null, <String>['вода']),
        r('4', 'Плов 1', null, null, <String>['рис']),
        r('5', 'суп 1!'),
      ],
      const <Recipe>[],
    );
    expect(d.keys.toSet(), <String>{'5'});
  });

  test('aChosenFormatSaysSo', () {
    final ImportSession s = read(u8(F.mealMaster()), treatAs: ImportFormat.plainText);
    expect(s.headline, 'Read as plain text, 1 recipe');
    expect(s.needsReview, isTrue);
  });

  test('linksKeepTheirMarkersApart', () {
    expect(RecipeKeeperMapper.linkOf('https://example.com/x#coquina-import=paprika.1&recipekeeper=2'), 'https://example.com/x');
  });
}
