// Port of importer/src/test/.../JsoupRecipeParserTest.kt: same test names, inputs and expected values.
import 'dart:io';

import 'package:coquina/domain/contracts.dart';
import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/jsoup/jsoup.dart';
import 'package:coquina/importer/recipe_importer.dart';
import 'package:coquina/importer/text_utils.dart';
import 'package:test/test.dart';

const JsoupRecipeParser parser = JsoupRecipeParser();

/// The fixtures are byte-exact copies of the Kotlin test resources, read as UTF-8.
String fixture(String name) {
  final File f = File('test/importer/fixtures/$name');
  if (!f.existsSync()) throw StateError('missing fixture $name');
  return f.readAsStringSync();
}

ParsedRecipe parse(String name, [String url = 'https://example.test/recipe/']) {
  final ParsedRecipe? p = parser.parse(fixture(name), url);
  if (p == null) throw StateError('expected a recipe in $name');
  return p;
}

void main() {
  test('yoastGraph_readsRecipeNodeAndResolvesImageReference', () {
    final ParsedRecipe p = parse('yoast-graph.html', 'https://pepperandpan.test/lemon-chicken/');
    final RecipeDraft d = p.draft;
    expect(p.method, ParseMethod.jsonLd);
    expect(d.title, 'Weeknight Lemon Chicken');
    expect(d.description, 'Bright, quick chicken thighs with lemon & garlic.');
    expect(d.ingredients.length, 4);
    expect(d.ingredients[1], '2 lemons, juiced');
    expect(d.steps, <String>[
      'Season the chicken with salt and pepper.',
      'Brown the chicken in the oil for 6 minutes per side.',
      'Add the garlic and lemon juice and simmer for 10 minutes.',
    ]);
    expect(d.photo, 'https://pepperandpan.test/wp-content/uploads/lemon-chicken-1200.jpg');
    expect(d.prepMinutes, 10);
    expect(d.cookMinutes, 25);
    expect(d.totalMinutes, 35);
    expect(d.servings, 4);
    expect(d.yieldText, isNull);
    expect(d.sourceName, 'Pepper & Pan');
    expect(d.tags, <String>['Dinner', 'Mediterranean', 'Lemon Chicken']);
    expect(d.sourceUrl, 'https://pepperandpan.test/lemon-chicken/');
    expect(p.missing.isEmpty, isTrue);
    expect(p.ingredientSections.length, 4);
    expect(p.stepSections, <String?>[null, null, null]);
  });

  test('typeArray_recipeAlongsideNewsArticle', () {
    final RecipeDraft d = parse('type-array.html', 'https://www.dailyladle.test/pea-soup').draft;
    expect(d.title, 'Spring Pea Soup');
    expect(d.ingredients.length, 3);
    expect(d.steps.last, 'Blend until smooth.');
    expect(d.servings, 6);
    expect(d.totalMinutes, 40);
    expect(d.sourceName, 'The Daily Ladle');
    expect(d.tags, <String>['Soup', 'Vegetarian', 'Spring']);
  });

  test('howToSections_giveStepSections', () {
    final ParsedRecipe p = parse('howto-sections.html');
    expect(p.draft.steps.length, 5);
    expect(p.draft.steps[3], 'Stir the powdered sugar and lemon juice until smooth.');
    expect(p.stepSections, <String?>['For the loaf', 'For the loaf', 'For the loaf', 'For the glaze', 'For the glaze']);
    expect(p.draft.photo, 'https://bakebook.test/loaf-small.jpg');
    expect(p.draft.servings, isNull);
    expect(p.draft.yieldText, 'Makes 1 loaf');
    expect(p.draft.prepMinutes, 20);
    expect(p.draft.cookMinutes, 55);
  });

  test('plainStringInstructions_splitOnNumbering_andFirstRecipeWins', () {
    final ParsedRecipe p = parse('plain-string-instructions.html');
    expect(p.draft.title, 'Overnight Oats');
    expect(p.draft.steps, <String>[
      'Stir the oats, milk and honey together in a jar.',
      'Cover and chill overnight.',
      'Top with fruit and serve.',
    ]);
    expect(p.draft.servings, 2);
    expect(p.missing, <RecipePart>{RecipePart.photo, RecipePart.times});
  });

  test('newlineStrings_splitIntoLines', () {
    final RecipeDraft d = parse('newline-instructions.html').draft;
    expect(d.ingredients, <String>['4 tomatoes, diced', '1 small onion', '1 jalapeno']);
    expect(d.steps, <String>['Dice everything.', 'Mix with lime juice and salt.', 'Rest for 10 minutes before serving.']);
    expect(d.servings, isNull);
    expect(d.yieldText, 'Makes 3 cups');
  });

  test('imageObjectList_picksWidest', () {
    final RecipeDraft d = parse('image-objects.html', 'https://eggs.test/frittata').draft;
    expect(d.photo, 'https://eggs.test/media/frittata-16x9.jpg');
  });

  test('webPageMainEntity_withCommentWrapperAndTrailingCommas', () {
    final RecipeDraft d = parse('webpage-mainentity.html', 'https://tacotown.test/tacos').draft;
    expect(d.title, 'Black Bean Tacos');
    expect(d.ingredients, <String>['1 can black beans', '8 corn tortillas', '1 avocado']);
    expect(d.steps.length, 3);
    expect(d.photo, 'https://static.tacotown.test/tacos.jpg');
    expect(d.servings, 4);
    expect(d.tags, <String>['Mexican']);
    expect(d.sourceName, 'tacotown.test');
  });

  test('isoDurations', () {
    final RecipeDraft d = parse('iso-durations.html').draft;
    expect(d.prepMinutes, 90);
    expect(d.cookMinutes, 90);
    expect(d.totalMinutes, 30);
  });

  test('durationParser_variants', () {
    expect(TextUtils.minutes('PT1H15M'), 75);
    expect(TextUtils.minutes('PT90M'), 90);
    expect(TextUtils.minutes('P0DT1H30M'), 90);
    expect(TextUtils.minutes('PT0.5H'), 30);
    expect(TextUtils.minutes('PT45S'), 1);
    expect(TextUtils.minutes('P1D'), 1440);
    expect(TextUtils.minutes('45'), 45);
    expect(TextUtils.minutes('1 hr 15 mins'), 75);
    expect(TextUtils.minutes('PT0M'), isNull);
    expect(TextUtils.minutes('PT'), isNull);
    expect(TextUtils.minutes(''), isNull);
    expect(TextUtils.minutes(null), isNull);
  });

  test('entitiesAndFractions_areDecoded', () {
    final RecipeDraft d = parse('entities-fractions.html').draft;
    expect(d.title, 'Mac & Cheese');
    expect(d.description, 'Creamy, baked and cheesy.');
    expect(d.ingredients, <String>[
      '1 ½ cups elbow macaroni',
      '½ cup butter',
      '2 cups cheddar & gruyère, grated',
      '1 tsp mustard',
      'salt to taste',
    ]);
    expect(d.steps[0], 'Boil the macaroni for 8 minutes.');
    expect(d.steps[1], 'Stir in the butter & cheese.');
    expect(d.servings, 4);
  });

  test('microdata_recipe', () {
    final ParsedRecipe p = parse('microdata.html', 'https://www.grandmas.test/biscuits');
    final RecipeDraft d = p.draft;
    expect(p.method, ParseMethod.microdata);
    expect(d.title, "Grandma's Biscuits");
    expect(d.description, 'Flaky buttermilk biscuits.');
    expect(d.ingredients, <String>['2 cups flour', '1 tbsp baking powder', '1/2 cup cold butter', '3/4 cup buttermilk']);
    expect(d.steps, <String>['Cut the butter into the flour.', 'Stir in the buttermilk.', 'Bake at 450F for 12 minutes.']);
    expect(d.photo, 'https://www.grandmas.test/photos/biscuits.jpg');
    expect(d.prepMinutes, 15);
    expect(d.cookMinutes, 12);
    expect(d.servings, isNull);
    expect(d.yieldText, 'Makes 12 biscuits');
    expect(d.tags, <String>['Bread']);
    expect(d.sourceName, 'grandmas.test');
    expect(p.missing.isEmpty, isTrue);
  });

  test('heuristicBlog_headingsAndParagraphSteps', () {
    final ParsedRecipe p = parse('heuristic-blog.html', 'https://crumbs.test/banana-bread/');
    final RecipeDraft d = p.draft;
    expect(p.method, ParseMethod.heuristic);
    expect(d.title, 'Best Banana Bread Ever');
    expect(d.ingredients, <String>['3 ripe bananas', '1/3 cup melted butter', '3/4 cup sugar', '2 tbsp brown sugar']);
    expect(p.ingredientSections, <String?>[null, null, null, 'For the topping']);
    expect(d.steps, <String>[
      'Heat the oven to 350F.',
      'Mash the bananas and stir in the butter.',
      'Mix in the sugar and bake for 60 minutes.',
    ]);
    expect(d.photo, 'https://crumbs.test/uploads/banana-bread.jpg');
    expect(p.missing, <RecipePart>{RecipePart.times, RecipePart.servings});
  });

  test('bodylessJsonLd_fallsThroughToHeuristic_keepingStructuredBits', () {
    final ParsedRecipe p = parse('empty-jsonld-heuristic.html', 'https://pickles.test/quick');
    expect(p.method, ParseMethod.heuristic);
    expect(p.draft.title, 'Quick Refrigerator Pickles');
    expect(p.draft.ingredients.length, 3);
    expect(p.draft.steps.last, 'Chill for 1 hour.');
    expect(p.draft.photo, 'https://pickles.test/jar.jpg');
    expect(p.draft.totalMinutes, 15);
  });

  test('malformedJsonLd_fallsBackToMicrodata', () {
    final ParsedRecipe p = parse('malformed-jsonld-microdata.html', 'https://littleitaly.test/bruschetta');
    expect(p.method, ParseMethod.microdata);
    expect(p.draft.title, 'Tomato Bruschetta');
    expect(p.draft.ingredients, <String>['4 ripe tomatoes', '1 baguette', 'Fresh basil']);
    expect(p.draft.steps, <String>['Toast the bread.', 'Top with chopped tomatoes and basil.']);
    expect(p.draft.photo, 'https://littleitaly.test/bruschetta.jpg');
    expect(p.draft.totalMinutes, 20);
    expect(p.draft.servings, 8);
    expect(p.draft.sourceName, 'Little Italy Kitchen');
  });

  test('noRecipe_returnsNull', () {
    expect(parser.parse(fixture('no-recipe.html'), 'https://company.test/about'), isNull);
    expect(parser.parse('', 'https://company.test/'), isNull);
  });

  test('loginAndPaywall_returnNull_andLookBlocked', () {
    for (final String name in <String>['login-wall.html', 'paywall-text.html']) {
      final String html = fixture(name);
      expect(parser.parse(html, 'https://premium.test/x'), isNull);
      expect(JsoupRecipeParser.looksBlocked(Jsoup.parse(html)), isTrue, reason: name);
    }
    expect(!JsoupRecipeParser.looksBlocked(Jsoup.parse(fixture('no-recipe.html'))), isTrue);
  });

  test('yieldVariants', () {
    expect(parse('yield-variants.html').draft.yieldText, 'Makes 24 cookies');
    expect(TextUtils.yieldOf('4'), const TextUtilsYield(4, null));
    expect(TextUtils.yieldOf('4 servings'), const TextUtilsYield(4, null));
    expect(TextUtils.yieldOf('Serves 6'), const TextUtilsYield(6, null));
    expect(TextUtils.yieldOf('Makes 24 cookies'), const TextUtilsYield(null, 'Makes 24 cookies'));
    expect(TextUtils.yieldOf('Yield: 2 loaves'), const TextUtilsYield(null, 'Makes 2 loaves'));
    expect(TextUtils.yieldOf('12 muffins'), const TextUtilsYield(null, 'Makes 12 muffins'));
    expect(TextUtils.yieldOf(''), const TextUtilsYield(null, null));
  });

  test('tags_dedupeTitleCaseAndSkipJunk', () {
    expect(
      TextUtils.tags(<String>['dinner', 'Dinner', 'BBQ', 'recipe', 'https://x.test', 'side dish', 'extra'], 'Ribs'),
      <String>['Dinner', 'BBQ', 'Side Dish'],
    );
  });
}
