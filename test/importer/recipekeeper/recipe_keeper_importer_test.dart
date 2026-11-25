// Port of importer/src/test/.../RecipeKeeperImporterTest.kt: same test names, inputs and expected values.
import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_html_parser.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_importer.dart';
import 'package:coquina/importer/recipekeeper/zip_contents.dart';
import 'package:test/test.dart';

import 'recipe_keeper_fixture.dart';

const String frittataId = RecipeKeeperFixture.frittataId;
const String chiliId = RecipeKeeperFixture.chiliId;
const String lemonId = RecipeKeeperFixture.lemonId;

RecipeKeeperImport importOk([Uint8List? bytes, RecipeKeeperImporter importer = const RecipeKeeperImporter()]) {
  final RecipeKeeperResult result = importer.import(bytes ?? RecipeKeeperFixture.zip());
  expect(result, isA<RecipeKeeperResultSuccess>(), reason: 'expected success, got $result');
  return (result as RecipeKeeperResultSuccess).import;
}

RecipeKeeperResultFailure failure(List<int> bytes, [RecipeKeeperImporter importer = const RecipeKeeperImporter()]) {
  final RecipeKeeperResult result = importer.import(bytes);
  expect(result, isA<RecipeKeeperResultFailure>(), reason: 'expected failure, got $result');
  return result as RecipeKeeperResultFailure;
}

void main() {
  late final RecipeKeeperImport parsed = importOk();
  RecipeKeeperRecipe recipe(String id) => parsed.recipes.where((RecipeKeeperRecipe it) => it.recipeId == id).single;

  test('findsThreeRecipesAndSkipsTheBrokenOneWithAWarning', () {
    expect(parsed.recipes.map((RecipeKeeperRecipe it) => it.recipeId).toList(), <String>[frittataId, chiliId, lemonId]);
    expect(parsed.recipes.map((RecipeKeeperRecipe it) => it.title).toList(),
        <String>['Test Garden Frittata', 'Test Weeknight Chili', 'Test Lemon Squares']);
    expect(parsed.warnings.any((String it) => it.contains('no name')), isTrue, reason: '${parsed.warnings}');
  });

  test('inputStreamGivesTheSameResult', () async {
    final RecipeKeeperResult result =
        await const RecipeKeeperImporter().importStream(Stream<List<int>>.value(RecipeKeeperFixture.zip()));
    expect((result as RecipeKeeperResultSuccess).import.recipes.length, 3);
  });

  test('frittataFields', () {
    final RecipeKeeperRecipe r = recipe(frittataId);
    expect(r.favourite, isTrue);
    expect(r.rating, 4);
    expect(r.course, 'Breakfast');
    expect(r.categories, <String>['Vegetarian', 'quick eats', 'BREAKFAST']);
    expect(r.source, 'Test Kitchen Notebook');
    expect(r.draft.sourceName, 'Test Kitchen Notebook');
    expect(r.draft.servings, 4);
    expect(r.draft.yieldText, isNull);
    expect(r.draft.prepMinutes, 10);
    expect(r.draft.cookMinutes, 20);
    expect(r.notes, 'Leftovers keep two days.');
    expect(r.nutrition.isEmpty, isTrue);
  });

  test('ingredientSectionHeaderEndingInColonLabelsTheLinesAfterIt', () {
    final RecipeKeeperRecipe r = recipe(frittataId);
    expect(r.draft.ingredients,
        <String>['8 large eggs', '1/4 cup milk', '1 tbsp olive oil', '1/2 cup grated parmesan', '2 tbsp chopped chives']);
    expect(r.ingredientSections, <String?>[null, null, null, 'For the topping', 'For the topping']);
  });

  test('allCapsShortLinesAreSectionHeaders', () {
    final RecipeKeeperRecipe r = recipe(lemonId);
    expect(r.draft.ingredients.length, 5);
    expect(r.ingredientSections, <String?>['CRUST', 'CRUST', 'FILLING', 'FILLING', 'FILLING']);
    expect(r.draft.ingredients.contains('CRUST'), isFalse);
  });

  test('blankParagraphsAreSkipped', () {
    final RecipeKeeperRecipe r = recipe(chiliId);
    expect(r.draft.ingredients, <String>[
      '2 lb ground beef',
      '1 onion, diced',
      '2 (15 oz) cans kidney beans, drained',
      '1 ½ tbsp chili powder',
      'Salt & pepper to taste',
    ]);
    expect(r.draft.steps.length, 4);
  });

  test('stepNumberingIsStripped', () {
    expect(recipe(chiliId).draft.steps, <String>[
      'Brown the ground beef and onion in a large pot.',
      'Stir in the kidney beans and chili powder.',
      'Simmer 1 hour, stirring now and then.',
      'Season with salt & pepper.',
    ]);
  });

  test('chiliYieldRatingTimesNutrition', () {
    final RecipeKeeperRecipe r = recipe(chiliId);
    expect(r.favourite, isFalse);
    expect(r.rating, 5);
    expect(r.draft.servings, 6);
    expect(r.draft.yieldText, 'Serves 6-8');
    expect(r.draft.prepMinutes, 15);
    expect(r.draft.cookMinutes, 60);
    expect(r.course, 'Main Dish');
    expect(r.categories, <String>['comfort food']);
    expect(r.source, 'https://example.com/test-weeknight-chili');
    expect(r.notes, '');
    expect(r.nutrition.keys.toList(), <String>[
      'ServingSize',
      'Calories',
      'TotalFat',
      'SaturatedFat',
      'Cholesterol',
      'Sodium',
      'TotalCarbohydrate',
      'DietaryFiber',
      'Sugars',
      'Protein',
    ]);
    expect(r.nutrition['Calories'], '410');
    expect(r.nutrition['ServingSize'], '1 bowl');
    expect(r.nutrition['Protein'], '32g');
  });

  test('lemonSquaresNoPhotoNoRatingLongCookAndEntities', () {
    final RecipeKeeperRecipe r = recipe(lemonId);
    expect(r.rating, 0);
    expect(r.photoEntries.isEmpty, isTrue);
    expect(r.source, isNull);
    expect(r.draft.servings, isNull);
    expect(r.draft.yieldText, 'Makes 24');
    expect(r.draft.prepMinutes, 20);
    expect(r.draft.cookMinutes, 90);
    expect(r.course, 'dessert');
    expect(r.draft.steps[0], 'Heat the oven to 350°F and grease a 9×13 pan.');
    expect(r.draft.steps[1], 'Press the crust into the pan – bake 20 minutes.');
    expect(r.draft.steps[2].contains('sugar & lemon juice'), isTrue);
    expect(r.draft.ingredients.takeLast(3), <String>['4 eggs', '1 ½ cups sugar', '⅓ cup lemon juice']);
    expect(r.notes, 'Dust with powdered sugar.\nCut when fully cool.');
    expect(recipe(frittataId).draft.steps[0], 'Heat the oven to 375°F.');
  });

  test('photosAreFoundMainFirstAndBytesReadable', () {
    final RecipeKeeperRecipe f = recipe(frittataId);
    expect(f.photoEntries, <String>['images/${frittataId}_0.jpg', 'images/${frittataId}_1.jpg']);
    expect(parsed.mainPhotoBytes(f), RecipeKeeperFixture.photos['images/${frittataId}_0.jpg']);
    expect(parsed.photoBytes(f.photoEntries[1]), RecipeKeeperFixture.photos['images/${frittataId}_1.jpg']);
    expect(recipe(chiliId).photoEntries, <String>['images/${chiliId}_0.jpg']);
    expect(parsed.mainPhotoBytes(recipe(lemonId)), isNull);
  });

  test('aPhotoMissingFromTheZipIsDroppedWithAWarning', () {
    final Map<String, Uint8List> files = RecipeKeeperFixture.files()..remove('images/${chiliId}_0.jpg');
    final RecipeKeeperImport imp = importOk(RecipeKeeperFixture.zip(files));
    expect(imp.recipes.where((RecipeKeeperRecipe it) => it.recipeId == chiliId).single.photoEntries.isEmpty, isTrue);
    expect(imp.warnings.any((String it) => it.contains('Test Weeknight Chili') && it.contains('not in the zip')), isTrue);
  });

  test('exportInsideAFolderStillResolvesPhotos', () {
    final Map<String, Uint8List> files = <String, Uint8List>{
      for (final MapEntry<String, Uint8List> e in RecipeKeeperFixture.files().entries) 'RecipeKeeper Export/${e.key}': e.value,
    };
    final RecipeKeeperImport imp = importOk(RecipeKeeperFixture.zip(files));
    expect(imp.recipes.length, 3);
    final String main = imp.recipes.first.photoEntries.first;
    expect(main, 'RecipeKeeper Export/images/${frittataId}_0.jpg');
    expect(imp.photoBytes(main)!.isNotEmpty, isTrue);
  });

  test('pathTraversalEntryRejectsTheWholeZip', () {
    for (final String bad in <String>['../evil.txt', 'images/../../evil.txt', '/etc/passwd', 'C:\\Windows\\evil.dll', '..\\evil.txt']) {
      final Map<String, List<int>> files = <String, List<int>>{...RecipeKeeperFixture.files(), bad: utf8.encode('x')};
      expect(failure(RecipeKeeperFixture.zip(files)).error, RecipeKeeperError.unsafe, reason: bad);
    }
  });

  test('safeNameNormalises', () {
    expect(ZipContents.safeName('images\\a.jpg'), 'images/a.jpg');
    expect(ZipContents.safeName('./images//a.jpg'), 'images/a.jpg');
    expect(ZipContents.safeName('a/../../b'), isNull);
    expect(ZipContents.safeName(''), isNull);
  });

  test('oversizedZipIsRejected', () {
    // ~2 MB of zeros compresses to a few KB: the cap must count inflated bytes, not the file size.
    final Map<String, List<int>> bomb = <String, List<int>>{
      ...RecipeKeeperFixture.files(),
      'images/big.jpg': Uint8List(2 * 1024 * 1024),
    };
    final Uint8List bytes = RecipeKeeperFixture.zip(bomb);
    expect(bytes.length < 100000, isTrue);
    expect(failure(bytes, const RecipeKeeperImporter(maxTotalBytes: 1024 * 1024)).error, RecipeKeeperError.tooLarge);
    // Under the default 50 MB cap the same zip is fine.
    expect(importOk(bytes).recipes.length, 3);
  });

  test('tooManyEntriesIsRejected', () {
    expect(failure(RecipeKeeperFixture.zip(), const RecipeKeeperImporter(maxEntries: 2)).error, RecipeKeeperError.tooLarge);
  });

  test('garbageHtmlIsRefusedAsHoldingNoRecipes', () {
    final RecipeKeeperResultFailure f = failure(RecipeKeeperFixture.zip(<String, List<int>>{
      'recipes.html': utf8.encode('<<<not really html &&& \u0000 lorem'),
    }));
    expect(f.error, RecipeKeeperError.noRecipes);
  });

  test('notAZipAndNoRecipesFile', () {
    expect(failure(utf8.encode('definitely not a zip')).error, RecipeKeeperError.notAZip);
    expect(failure(Uint8List(0)).error, RecipeKeeperError.notAZip);
    expect(failure(RecipeKeeperFixture.zip(RecipeKeeperFixture.photos)).error, RecipeKeeperError.noRecipesFile);
  });

  test('oneBadRecipeNeverStopsTheRest', () {
    final String html = utf8.decode(RecipeKeeperFixture.html).replaceAll(
          '<h2 itemprop="name">Test Weeknight Chili</h2>',
          '<h2 itemprop="name"></h2>',
        );
    final RecipeKeeperImport imp = importOk(
        RecipeKeeperFixture.zip(<String, List<int>>{...RecipeKeeperFixture.files(), 'recipes.html': utf8.encode(html)}));
    expect(imp.recipes.map((RecipeKeeperRecipe it) => it.recipeId).toList(), <String>[frittataId, lemonId]);
    expect(imp.warnings.length >= 2, isTrue);
  });

  test('yieldParsing', () {
    expect(RecipeKeeperHtmlParser.yieldOf('4'), (4, null));
    expect(RecipeKeeperHtmlParser.yieldOf('Serves 4'), (4, null));
    expect(RecipeKeeperHtmlParser.yieldOf('Serves 6-8'), (6, 'Serves 6-8'));
    expect(RecipeKeeperHtmlParser.yieldOf('Makes 24'), (null, 'Makes 24'));
    expect(RecipeKeeperHtmlParser.yieldOf(''), (null, null));
  });

  test('headingRule', () {
    expect(RecipeKeeperHtmlParser.isHeading('For the glaze:'), isTrue);
    expect(RecipeKeeperHtmlParser.isHeading('TOPPING'), isTrue);
    expect(RecipeKeeperHtmlParser.isHeading('2 CUPS FLOUR'), isFalse);
    expect(RecipeKeeperHtmlParser.isHeading('Salt'), isFalse);
    expect(RecipeKeeperHtmlParser.isHeading('OK'), isFalse);
    expect(RecipeKeeperHtmlParser.isHeading(':'), isFalse);
  });

  // Not a Kotlin test: the photo bytes compare as lists, as assertArrayEquals does.
  test('fixturePhotosAreRealJpegs', () {
    for (final Uint8List b in RecipeKeeperFixture.photos.values) {
      expect(const ListEquality<int>().equals(b.sublist(0, 2), <int>[0xFF, 0xD8]), isTrue);
    }
  });
}
