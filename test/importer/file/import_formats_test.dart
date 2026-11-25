// Port of importer/src/test/.../file/ImportFormatsTest.kt: same test names, inputs and expected values.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/importer/file/import_model.dart';
import 'package:coquina/importer/file/imported_recipe_mapper.dart';
import 'package:coquina/importer/file/recipe_file_importer.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_importer.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_mapper.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_photo_matcher.dart';
import 'package:test/test.dart';

import '../recipekeeper/recipe_keeper_fixture.dart';
import 'import_fixtures.dart';

typedef F = ImportFixtures;

List<(String, String?)> ing(ImportedRecipe r) =>
    r.ingredients.map((ImportedLine it) => (it.text, it.section)).toList();

List<(String, String?)> st(ImportedRecipe r) => r.steps.map((ImportedLine it) => (it.text, it.section)).toList();

void main() {
  late Directory tmp;
  final List<ImportSession> open = <ImportSession>[];

  setUp(() => tmp = Directory.systemTemp.createTempSync('import_formats_'));
  tearDown(() {
    for (final ImportSession it in open) {
      it.close();
    }
    open.clear();
    tmp.deleteSync(recursive: true);
  });

  ImportOutcome outcome(List<int> bytes, {String name = 'export.bin', ImportFormat? treatAs}) =>
      RecipeFileImporter().open(F.file(tmp, bytes, 'in${open.length}.bin'), name, tmp, treatAs: treatAs);

  ImportSession read(List<int> bytes, {String name = 'export.bin', ImportFormat? treatAs}) {
    final ImportOutcome o = outcome(bytes, name: name, treatAs: treatAs);
    expect(o, isA<ImportOutcomeReady>(), reason: '$o');
    final ImportSession s = (o as ImportOutcomeReady).session;
    open.add(s);
    return s;
  }

  ImportSession readText(String text, {String name = 'export.txt'}) => read(utf8.encode(text), name: name);

  test('recipeKeeperMatchesTheOldImporterExactly', () {
    final ImportSession s = read(RecipeKeeperFixture.zip());
    expect(s.format, ImportFormat.recipeKeeper);
    expect(s.headline, 'Looks like Recipe Keeper, 3 recipes');
    final RecipeKeeperImport old =
        (const RecipeKeeperImporter().import(RecipeKeeperFixture.zip()) as RecipeKeeperResultSuccess).import;
    expect(s.recipes.map((ImportedRecipe it) => ImportedRecipeMapper.toRecipe(it)).toList(),
        old.recipes.map((RecipeKeeperRecipe it) => RecipeKeeperMapper.toRecipe(it)).toList());
    expect(s.recipes.map((ImportedRecipe it) => it.recipeKeeper!.photoEntries).toList(),
        old.recipes.map((RecipeKeeperRecipe it) => it.photoEntries).toList());
    expect(s.skipped.length, 1);
    expect(s.photoBytes(s.recipes[0].photos[0]), old.mainPhotoBytes(old.recipes[0]));
    // Restore photos works from the streamed session.
    final List<Recipe> box = <Recipe>[
      for (int i = 0; i < s.recipes.length; i++) ImportedRecipeMapper.toRecipe(s.recipes[i], id: 'r$i'),
    ];
    final PhotoRestorePlan plan =
        RecipeKeeperPhotoMatcher.plan(s.recipes.map((ImportedRecipe it) => it.recipeKeeper!).toList(), box);
    expect(plan.matches.length, 2);
    for (final PhotoRestore it in plan.matches) {
      expect(s.photoBytesOf(it.from), isNotNull);
    }
  });

  test('recipeKeeperBareHtmlHasNoPhotos', () {
    final ImportSession s = read(RecipeKeeperFixture.html, name: 'recipes.html');
    expect(s.format, ImportFormat.recipeKeeper);
    expect(s.recipes.length, 3);
    expect(s.photoCount, 0);
  });

  test('recipeKeeperRawNewlinesOnly', () {
    const String html =
        "<div class='recipe-details'><h2 itemprop='name'>Raw</h2><div itemprop='recipeIngredients'>1 egg\n2 cups milk</div><div itemprop='recipeDirections'>Mix\nCook</div></div>";
    final ImportSession s = readText(html);
    expect(s.recipes[0].ingredients.map((ImportedLine it) => it.text).toList(), <String>['1 egg', '2 cups milk']);
  });

  test('copyMeThatZipIsNotARecipeKeeperImport', () {
    final RecipeKeeperResult r = const RecipeKeeperImporter().import(F.copyMeThat());
    expect((r as RecipeKeeperResultFailure).error, RecipeKeeperError.noRecipes);
    final ImportSession s = read(F.copyMeThat(), name: 'recipekeeper.zip');
    expect(s.format, ImportFormat.copyMeThat);
    expect(s.format.testedNote, ImportFormat.untested);
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Curry', 'Test Rice']);
    final ImportedRecipe c = s.recipes[0];
    expect(ing(c), <(String, String?)>[('2 chilies', 'Paste'), ('1 onion', 'Paste')]);
    expect(st(c), <(String, String?)>[('Blend.', 'Start'), ('Cook.', 'Start')]);
    expect(c.rating, 4);
    expect(c.favorite, isTrue);
    expect(c.tags, <String>['Spicy']);
    expect(c.servings, 4);
    expect(c.notes, 'Freeze it.');
    expect(c.sourceUrl, 'https://example.com/curry');
    expect(c.sourceName, 'Example Site');
    expect(s.photoBytes(c.photos.single), F.jpeg);
  });

  test('paprikaArchiveAndSingle', () {
    final ImportSession s = read(F.paprika(<String>['Test Dish A', 'Test Dish B']));
    expect(s.headline, 'Looks like Paprika, 2 recipes');
    expect(s.alternatives, isEmpty);
    final ImportedRecipe r = s.recipes[0];
    expect(ing(r), <(String, String?)>[('1 1/2 cups ingredient one', null), ('2-3 tbsp ingredient two', 'For the glaze')]);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Mix it.', 'Bake it.']);
    expect(r.servings, 4);
    expect(r.yieldText, '4-6');
    expect(r.prepMinutes, 10);
    expect(r.cookMinutes, 65);
    expect(r.totalMinutes, isNull);
    expect(r.notes, 'Total time: overnight\n\nLine one\nLine two\n\nDifficulty: Easy');
    expect(r.rating, 4);
    expect(r.sourceName, 'Test Notebook');
    expect(r.photoLink, isNull, reason: 'a real photo replaces the link');
    expect(s.photoBytes(r.photos.single), F.jpeg);

    final ImportSession one = read(F.gzip(utf8.encode(F.paprikaJson('Alone'))), name: 'x.paprikarecipe');
    expect(one.format, ImportFormat.paprika);
    expect(one.recipes.single.title, 'Alone');
  });

  test('paprikaMapsToARecipe', () {
    final Recipe r = ImportedRecipeMapper.toRecipe(read(F.paprika(<String>['Test Dish A'])).recipes[0],
        id: 'id', photo: '/photo.jpg');
    expect(r.courses, <Course>[Course.dinner]);
    expect(r.tags, <String>['Test Bakes']);
    expect(r.ingredients[0].raw, '1 1/2 cups ingredient one');
    expect(r.sourceUrl, 'https://example.com/UID-Test-Dish-A#coquina-import=paprika.UID-Test-Dish-A');
    expect(RecipeKeeperMapper.linkOf(r.sourceUrl)!.contains('coquina'), isFalse);
    expect(ImportMarkers.tokenOf(r.sourceUrl), isNotNull);
    expect(r.photo, '/photo.jpg');
  });

  test('recipeSageKeepsHeadingsNotesAndOwnRating', () {
    final ImportSession s = readText(F.recipeSage);
    expect(s.format, ImportFormat.recipeSage);
    final ImportedRecipe r = s.recipes.single;
    expect(ing(r), <(String, String?)>[('1 c flour', 'Base'), ('2 tbsp sugar', 'Top')]);
    expect(st(r), <(String, String?)>[('Mix.', 'Base'), ('Sprinkle.', 'Top')]);
    expect(r.rating, 5);
    expect(r.tags, <String>['One', 'Two', 'Three', 'Four']);
    expect(r.notes.split('\n\n').toSet(), 'Total time: ages\n\nMy note'.split('\n\n').toSet());
    expect(r.sourceName, 'Test Aunt');
    expect(r.sourceUrl, 'https://example.com/src');
    expect(r.photoLink, 'https://example.com/a.jpg');
    expect(r.prepMinutes, 10);
    expect(r.servings, 4);
    final Recipe m = ImportedRecipeMapper.toRecipe(r);
    expect(m.photo, isNull, reason: 'nothing is fetched');
    expect(m.notes.endsWith('Photo: https://example.com/a.jpg'), isTrue);
  });

  test('schemaOrgAllRecipesPublicRatingIgnoredDataImageKept', () {
    final ImportSession s = readText(F.jsonLd);
    expect(s.format, ImportFormat.schemaOrg);
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Soup', 'Test Stew']);
    expect(s.recipes[0].rating, isNull);
    expect(s.recipes[0].steps.map((ImportedLine it) => it.text).toList(), <String>['Chop.', 'Boil.']);
    expect(s.recipes[0].sourceName, 'Test Cook');
    expect(s.photoBytes(s.recipes[0].photos.single), F.jpeg);
    expect(st(s.recipes[1]), <(String, String?)>[('Cook well.', 'Start')]);
  });

  test('htmlWithTwoJsonLdRecipesAndHtmlWithMicrodata', () {
    final ImportSession s =
        readText("<html><head><script type='application/ld+json'>${F.jsonLd}</script></head><body>x</body></html>", name: 'page.html');
    expect(s.recipes.length, 2);
    expect(s.certainty, Certainty.sure);
    final String micro = <int>[1, 2]
        .map((int it) =>
            "<div itemscope itemtype='https://schema.org/Recipe'><h1 itemprop='name'>Micro $it</h1><span itemprop='recipeIngredient'>$it eggs</span><div itemprop='recipeInstructions'><p>Go.</p></div></div>")
        .join();
    final ImportSession m = readText('<!doctype html><html><body>$micro</body></html>');
    expect(m.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Micro 1', 'Micro 2']);
  });

  test('tandoor', () {
    final ImportSession s = read(F.tandoor());
    expect(s.format, ImportFormat.tandoor);
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Bread', 'Test Roll']);
    final ImportedRecipe r = s.recipes[0];
    expect(ing(r), <(String, String?)>[('250.0000 g flour, sifted'.replaceAll('250.0000', '250'), 'Dough'), ('salt', 'Filling')]);
    expect(st(r), <(String, String?)>[('Knead.', 'Dough')]);
    expect(r.prepMinutes, 15);
    expect(r.cookMinutes, 30);
    expect(r.servings, 2);
    expect(s.photoBytes(r.photos.single), F.jpeg);
    expect(s.recipes[1].photos, isEmpty);
    expect(readText(F.tandoorRecipe('Alone')).format, ImportFormat.tandoor);
  });

  test('mealieExportBothKeyStyles', () {
    final ImportSession s = read(F.mealieExport());
    expect(s.format, ImportFormat.mealie);
    final ImportedRecipe r = s.recipes.single;
    expect(ing(r), <(String, String?)>[('2 cups tomato', 'Sauce'), ('1.5 tsp salt, fine', 'Sauce')]);
    expect(st(r), <(String, String?)>[('Stir.', 'Go'), ('Serve.', 'Go')]);
    expect(r.servings, 4);
    expect(r.rating, 3);
    expect(r.notes, 'Tip: Hot.');
    expect(r.photos.length, 1);
    final String camel = F.mealieRecipe
        .replaceAll('recipe_ingredient', 'recipeIngredient')
        .replaceAll('recipe_instructions', 'recipeInstructions')
        .replaceAll('org_url', 'orgURL')
        .replaceAll('prep_time', 'prepTime');
    final ImportedRecipe c = read(F.zip(<(String, List<int>)>[('recipes/a/a.json', utf8.encode(camel))])).recipes.single;
    expect(ing(c), ing(r));
    expect(c.prepMinutes, 15);
  });

  test('mealieBackupReadsRecipesOnly', () {
    final ImportSession s = read(F.mealieBackup());
    expect(s.format, ImportFormat.mealie);
    final ImportedRecipe r = s.recipes[0];
    expect(ing(r), <(String, String?)>[('1 pinch of salt', 'Top'), ('2 cup onion, diced', 'Top')]);
    expect(r.tags, <String>['Cat']);
    expect(r.photos.length, 1);
    expect(s.warnings.any((String it) => it.contains('household')), isTrue);
    expect((s.recipes.toString() + s.warnings.toString() + s.skipped.toString()).contains(F.secret), isFalse);
  });

  test('mealMaster', () {
    final ImportSession s = readText('Some mail header\n\n${F.mealMaster()}${F.mealMaster('Second')}');
    expect(s.format, ImportFormat.mealMaster);
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Pot Pie', 'Second']);
    final ImportedRecipe r = s.recipes[0];
    int byText((String, String?) a, (String, String?) b) => a.$1.compareTo(b.$1);
    expect(
      sortedWith(ing(r), byText),
      sortedWith(<(String, String?)>[
        ('2 cup Flour', null),
        ('1 1/2 tsp Salt', null),
        ('1 lb Something with a long name that goes on', null),
        ('1 tbsp Sugar', null),
        ('2 Eggs', null),
        ('3 Apples', 'FILLING'),
      ], byText),
    );
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Mix the flour and the salt.', 'Bake 40 minutes.']);
    expect(r.servings, 6);
    expect(r.tags, <String>['Test', 'Main dish']);
    expect(s.alternatives.contains(ImportFormat.plainText), isTrue);
  });

  test('mealMasterWithoutItsHeaderAndHyphensAlone', () {
    final String body = F.mealMaster().kotlinLines().skip(2).join('\n');
    expect(readText(body).format, ImportFormat.mealMaster);
    expect(readText('Title: thing\n-----------------\nnothing here').format, ImportFormat.plainText);
  });

  test('mxpAndAMixedFile', () {
    final ImportSession s = readText(F.mxp());
    expect(s.format, ImportFormat.mastercookMxp);
    expect(s.format.testedNote, isNotNull);
    final ImportedRecipe r = s.recipes.single;
    expect(r.title, 'Test Cobbler');
    expect(ing(r), <(String, String?)>[
      ('2 cups peaches, sliced', null),
      ('1/2 teaspoon salt', null),
      ('1 cup oats', 'TOPPING'),
      ('Cinnamon', 'TOPPING'),
    ]);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Mix the fruit.', 'Bake until done.']);
    expect(r.prepMinutes, 30);
    expect(r.cookMinutes, 45);
    expect(r.servings, 6);
    expect(r.tags, <String>['Desserts', 'Test Things']);
    expect(r.notes.contains('Keep it warm.') && r.notes.contains('100 Calories') && !r.notes.contains('Assoc'), isTrue,
        reason: r.notes);
    final ImportSession mixed = readText('${F.mxp()}\n${F.mealMaster()}');
    expect(mixed.recipes.length, 2);
    expect(mixed.warnings.any((String it) => it.contains('mixes')), isTrue);
  });

  test('mx2IsReadThoughItIsNotXml', () {
    final ImportSession s = read(latin1.encode(F.mx2), name: 'x.mx2');
    expect(s.format, ImportFormat.mastercookMx2);
    expect(s.recipes.map((ImportedRecipe it) => it.title).toList(), <String>['Test Pan Cake', 'Second']);
    final ImportedRecipe r = s.recipes[0];
    expect(ing(r), <(String, String?)>[('1/2 cup butter, melted', null), ('1 one 6" pan', null), ('2 cups sugar', 'Icing')]);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Beat it.', 'Bake it.']);
    expect(r.sourceName, 'A & B');
    expect(r.sourceUrl, 'http://example.com/x');
    expect(r.prepMinutes, 20);
    expect(r.rating, 4);
    expect(r.notes, 'Keep.');
    expect(read(F.zip(<(String, List<int>)>[('a.mx2', utf8.encode(F.mx2))]), name: 'x.mz2').format, ImportFormat.mastercookMx2);
  });

  test('livingCookbookXmlAndZip', () {
    final ImportSession s = readText(F.fdx(), name: 'x.fdx');
    expect(s.format, ImportFormat.livingCookbook);
    final ImportedRecipe r = s.recipes.single;
    expect(r.ingredients.map((ImportedLine it) => it.text).toList(), <String>['2 cups flour', 'salt']);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Roll.', 'Bake.']);
    expect(r.tags, <String>['Pies', 'Test', 'My Cookbook']);
    expect(r.notes, 'Good\n\nTip: Chill it.');
    expect(r.servings, 8);
    expect(s.photoBytes(r.photos.single), F.jpeg);
    final ImportSession z = read(F.zip(<(String, List<int>)>[
      ('Data.xml', utf8.encode(F.fdx(image: '', extra: r' FileName="C:\pics\PIE.JPG"'))),
      ('Images/pie.jpg', F.jpeg),
    ]));
    expect(z.recipes.single.photos.length, 1);
    // Final Draft uses .fdx too.
    expect(outcome(utf8.encode("<?xml version='1.0'?><FinalDraft><Content/></FinalDraft>"), name: 'x.fdx'),
        isA<ImportOutcomeRefused>());
  });

  test('planToEat', () {
    final ImportSession s = readText(F.planToEat());
    expect(s.format, ImportFormat.planToEat);
    final ImportedRecipe r = s.recipes[0];
    expect(ing(r), <(String, String?)>[('1 cup beans', null), ('pepper', null), ('2 tbsp "hot" sauce', 'For the sauce')]);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Mix.', 'Wrap.']);
    expect(r.tags, <String>['Lunch', 'Testish', 'Beans', 'a', 'b']);
    expect(r.rating, 4);
    expect(r.photoLink, 'https://example.com/w.jpg');
    expect(r.notes.contains('calories 200'), isTrue);
    expect(s.recipes[1].title, 'Second');
    expect(read(F.zip(<(String, List<int>)>[('out.csv', utf8.encode(F.planToEat()))])).format, ImportFormat.planToEat);
    // Another app's lower-case CSV must not match.
    expect(readText(F.planToEat().replaceAll('Title', 'title')).format, ImportFormat.plainText);
  });

  test('plainTextIsUnsureAndReviewed', () {
    final ImportSession s = readText(F.plain);
    expect(s.certainty, Certainty.unsure);
    expect(s.needsReview, isTrue);
    expect(s.headline.startsWith('Not sure'), isTrue);
    final ImportedRecipe r = s.recipes.single;
    expect(r.title, 'Test Porridge');
    expect(ing(r), <(String, String?)>[('1 cup oats', null), ('2 tbsp honey', 'For the top')]);
    expect(r.steps.map((ImportedLine it) => it.text).toList(), <String>['Boil.', 'Serve.']);
    expect(r.servings, 2);
    expect(r.prepMinutes, 5);
    expect(r.notes, 'Good cold.');
    expect(r.needsReview, isTrue);
  });

  test('plainTextSplitsOnlyOnAClearRule', () {
    expect(readText('${F.plain}\n==========\n${F.plain.replaceAll('Porridge', 'Mush')}').recipes.length, 2);
    expect(readText('${F.plain}\n==========\nA signature').recipes.length, 1);
    final ImportedRecipe words = readText('Just some words\nabout a dinner').recipes.single;
    expect(words.ingredients.isEmpty && words.steps.isEmpty, isTrue);
    expect(words.notes, 'about a dinner');
  });

  test('treatAsPlainText', () {
    final ImportSession s = read(utf8.encode(F.mealMaster()), treatAs: ImportFormat.plainText);
    expect(s.format, ImportFormat.plainText);
    expect(s.recipes.every((ImportedRecipe it) => it.needsReview), isTrue);
  });

  test('zipOfTextFilesAndMacJunkAndFolder', () {
    final ImportSession s = read(F.zip(<(String, List<int>)>[
      ('__MACOSX/._a.txt', Uint8List(9)),
      ('Mine/.DS_Store', Uint8List(9)),
      ('Mine/a.txt', utf8.encode(F.plain)),
      ('Mine/b.txt', utf8.encode(F.plain)),
    ]));
    expect(s.format, ImportFormat.plainText);
    expect(s.recipes.length, 2);
    expect(
      read(F.zip(<(String, List<int>)>[
        ('__MACOSX/._x', Uint8List(3)),
        ('Mine/a.paprikarecipe', F.gzip(utf8.encode(F.paprikaJson('A')))),
      ])).format,
      ImportFormat.paprika,
    );
  });

  test('ambiguousZipOffersTheOther', () {
    final ImportSession s = read(F.zip(<(String, List<int>)>[
      ('a.paprikarecipe', F.gzip(utf8.encode(F.paprikaJson('A')))),
      ('recipes.html', utf8.encode(F.copyMeThatHtml())),
    ]));
    expect(s.format, ImportFormat.paprika);
    expect(s.alternatives.where((ImportFormat it) => it == ImportFormat.copyMeThat).toList(), <ImportFormat>[ImportFormat.copyMeThat]);
  });

  test('duplicatesAgainstTheBoxAndWithinTheFile', () {
    final ImportSession s = read(F.paprika(<String>['Alpha', 'Beta', 'Gamma']));
    final Recipe stored =
        ImportedRecipeMapper.toRecipe(s.recipes[0], id: 'x').copyWith(title: 'Renamed by me', ingredients: const <Ingredient>[]);
    final List<Recipe> box = <Recipe>[stored, const Recipe('y', 'BETA!')];
    final Map<String, ImportDuplicate> d = ImportDuplicates.find(
      <ImportedRecipe>[...s.recipes, s.recipes[2].copyWith(key: 'again', externalId: null, sourceUrl: null)],
      box,
    );
    expect(d[s.recipes[0].key]!.reason, ImportDuplicateReason.sameImport);
    expect(d[s.recipes[1].key]!.reason, ImportDuplicateReason.sameTitle);
    expect(d.containsKey(s.recipes[2].key), isFalse);
    expect(d['again'], isA<ImportDuplicateInFile>());
  });

  test('duplicatesScale', () {
    final List<ImportedRecipe> many = <ImportedRecipe>[
      for (int it = 1; it <= 3000; it++)
        ImportedRecipe(
          key: '$it',
          format: ImportFormat.paprika,
          title: 'Test chicken dish number $it',
          ingredients: <ImportedLine>[ImportedLine('1 thing$it')],
        ),
    ];
    final Stopwatch t = Stopwatch()..start();
    expect(
      ImportDuplicates.find(
        many,
        many.map((ImportedRecipe it) => ImportedRecipeMapper.toRecipe(it, id: it.key).copyWith(title: '${it.title} extra words here now')).toList(),
      ).length <= 3000,
      isTrue,
    );
    expect(t.elapsedMilliseconds < 60000, isTrue, reason: 'took ${t.elapsedMilliseconds} ms');
  });

  test('markersRoundTrip', () {
    const ImportedRecipe r = ImportedRecipe(key: '1', format: ImportFormat.recipeSage, title: 'T', externalId: 'a/b#c');
    final String m = ImportMarkers.sourceUrl(r)!;
    expect(RecipeKeeperMapper.linkOf(m), isNull);
    expect(ImportMarkers.tokenOf(m), m.substringAfter(':'));
    final String linked = ImportMarkers.sourceUrl(r.copyWith(sourceUrl: 'https://example.com/x'))!;
    expect(RecipeKeeperMapper.linkOf(linked), 'https://example.com/x');
    expect(ImportMarkers.tokenOf(linked), ImportMarkers.tokenOf(m));
    expect(RecipeKeeperMapper.linkOf('https://example.com/x#part'), 'https://example.com/x#part');
  });
}
