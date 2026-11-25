// Port of importer/src/test/.../RecipeKeeperMapperTest.kt: same test names, inputs and expected values.
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/misc.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_importer.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_mapper.dart';
import 'package:test/test.dart';

import 'recipe_keeper_fixture.dart';

const String frittataId = RecipeKeeperFixture.frittataId;
const String chiliId = RecipeKeeperFixture.chiliId;
const String lemonId = RecipeKeeperFixture.lemonId;

void main() {
  late final RecipeKeeperImport import =
      (const RecipeKeeperImporter().import(RecipeKeeperFixture.zip()) as RecipeKeeperResultSuccess).import;
  RecipeKeeperRecipe rk(String id) => import.recipes.where((RecipeKeeperRecipe it) => it.recipeId == id).single;
  Recipe mapped(String id, {String? photo}) => RecipeKeeperMapper.toRecipe(rk(id), photo: photo);

  test('linkOfHidesTheMarkerAndStripsTheFragment', () {
    expect(RecipeKeeperMapper.linkOf(null), isNull);
    expect(RecipeKeeperMapper.linkOf('  '), isNull);
    expect(RecipeKeeperMapper.linkOf('recipekeeper:abc-123'), isNull);
    expect(RecipeKeeperMapper.linkOf('RecipeKeeper:abc-123'), isNull);
    expect(RecipeKeeperMapper.linkOf('https://example.com/soup#recipekeeper=abc-123'), 'https://example.com/soup');
    expect(RecipeKeeperMapper.linkOf(RecipeKeeperMapper.marker('abc', 'https://example.com/soup')), 'https://example.com/soup');
    expect(RecipeKeeperMapper.linkOf('https://example.com/soup#step-2&recipekeeper=abc'), 'https://example.com/soup#step-2');
    expect(RecipeKeeperMapper.linkOf('https://example.com/soup#top'), 'https://example.com/soup#top');
    expect(RecipeKeeperMapper.linkOf('https://example.com/soup'), 'https://example.com/soup');
  });

  test('frittataMapsEveryField', () {
    final Recipe r = mapped(frittataId, photo: '/data/files/recipe-photos/x.jpg');
    expect(r.id, '');
    expect(r.title, 'Test Garden Frittata');
    expect(r.favorite, isTrue);
    expect(r.rating, 4);
    // "Breakfast" is a course now, so it is not also a tag.
    expect(r.tags, <String>['Vegetarian', 'Quick Eats']);
    expect(r.courses, <Course>[Course.breakfast]);
    expect(r.sourceName, 'Test Kitchen Notebook');
    expect(r.sourceUrl, 'recipekeeper:$frittataId');
    expect(r.notes, 'Leftovers keep two days.');
    expect(r.photo, '/data/files/recipe-photos/x.jpg');
    expect(r.servings, 4);
    expect(r.prepMinutes, 10);
    expect(r.cookMinutes, 20);
    expect(r.effectiveTotalMinutes, 30);
  });

  test('ingredientsAreParsedWithSections', () {
    final Recipe r = mapped(frittataId);
    expect(r.ingredients.length, 5);
    final Ingredient milk = r.ingredients[1];
    expect(milk.amount!.min, closeTo(0.25, 1e-9));
    expect(milk.unit, MeasureUnit.cup);
    expect(milk.name, 'milk');
    expect(milk.section, isNull);
    expect(r.ingredients[3].section, 'For the topping');
    expect(r.ingredients[4].section, 'For the topping');
    expect(mapped(lemonId).ingredients.map((Ingredient it) => it.section).toList(),
        <String?>['CRUST', 'CRUST', 'FILLING', 'FILLING', 'FILLING']);
  });

  test('stepsAreLinkedToIngredients', () {
    final Recipe r = mapped(frittataId);
    expect(r.steps.length, 4);
    // "Whisk the eggs and milk in a bowl." -> eggs (0) and milk (1)
    expect(r.steps[1].ingredientRefs, <int>[0, 1]);
  });

  test('ratingZeroBecomesNullAndCourseIsTitleCased', () {
    final Recipe r = mapped(lemonId);
    expect(r.rating, isNull);
    expect(r.favorite, isFalse);
    expect(r.tags, <String>['Dessert']);
    expect(r.courses, <Course>[]);
    expect(r.sourceName, isNull);
    expect(r.sourceUrl, 'recipekeeper:$lemonId');
    expect(r.yieldText, 'Makes 24');
    expect(r.photo, isNull);
  });

  test('linkSourceKeepsAWorkingUrlWithTheIdInTheFragment', () {
    final Recipe r = mapped(chiliId);
    expect(r.sourceUrl, 'https://example.com/test-weeknight-chili#recipekeeper=$chiliId');
    expect(r.sourceName, 'example.com');
    expect(r.tags, <String>['Comfort Food']);
    expect(r.courses, <Course>[Course.dinner]);
    expect(r.rating, 5);
    expect(r.notes.startsWith('Nutrition (from Recipe Keeper): Serving size 1 bowl · Calories 410'), isTrue,
        reason: r.notes);
    expect(r.notes.contains('Protein 32g'), isTrue);
  });

  test('recipeIdRoundTrips', () {
    for (final String id in <String>[frittataId, chiliId, lemonId]) {
      expect(RecipeKeeperMapper.recipeIdOf(mapped(id)), id);
    }
    expect(RecipeKeeperMapper.recipeIdOf(const Recipe('a', 'x', sourceUrl: 'https://example.com/a')), isNull);
    expect(RecipeKeeperMapper.recipeIdOf(const Recipe('a', 'x')), isNull);
  });

  test('duplicateBySameRecipeKeeperIdEvenWhenRenamed', () {
    final Recipe existing = mapped(frittataId).copyWith(id: 'old-1', title: 'Frittata (renamed by me)');
    final RecipeKeeperMapperDuplicate dup = RecipeKeeperMapper.findDuplicate(rk(frittataId), <Recipe>[existing])!;
    expect(dup.reason, RecipeKeeperMapperDuplicateReason.sameRecipeKeeperId);
    expect(dup.existing.id, 'old-1');
  });

  test('duplicateBySameNormalisedTitle', () {
    const Recipe existing = Recipe('hand-1', '  test lemon SQUARES! ');
    final RecipeKeeperMapperDuplicate dup = RecipeKeeperMapper.findDuplicate(rk(lemonId), <Recipe>[existing])!;
    expect(dup.reason, RecipeKeeperMapperDuplicateReason.sameTitle);
  });

  test('noDuplicateForUnrelatedRecipes', () {
    const List<Recipe> others = <Recipe>[
      Recipe('1', 'Pancakes'),
      Recipe('2', 'Chili', sourceUrl: 'recipekeeper:someone-else'),
    ];
    expect(RecipeKeeperMapper.findDuplicate(rk(chiliId), others), isNull);
    expect(RecipeKeeperMapper.findDuplicate(rk(chiliId), const <Recipe>[]), isNull);
  });

  test('theAppsOwnDuplicateCheckerStillMatchesTheSamePageFromTheWeb', () {
    const Recipe fromWeb =
        Recipe('web-1', 'Weeknight Chili (site title)', sourceUrl: 'https://www.example.com/test-weeknight-chili/');
    final DuplicateMatch? match = DuplicateChecker.find(mapped(chiliId), <Recipe>[fromWeb]);
    expect(match?.reason, DuplicateMatchReason.sameSourceUrl);
  });

  test('titleCaseAndDedupe', () {
    expect(RecipeKeeperMapper.titleCase('quick   EATS'), 'Quick Eats');
    expect(RecipeKeeperMapper.titleCase('gluten-free'), 'Gluten-Free');
    final RecipeKeeperRecipe r =
        rk(frittataId).copyWith(course: 'breakfast', categories: <String>['Breakfast', ' ', 'BREAKFAST', 'brunch']);
    expect(RecipeKeeperMapper.tagsOf(r), <String>['Brunch']);
    expect(RecipeKeeperMapper.coursesOf(r), <Course>[Course.breakfast]);
  });

  test('courseMappingTable', () {
    final Map<String, Course> table = <String, Course>{
      'breakfast': Course.breakfast,
      'BREAKFAST': Course.breakfast,
      ' Breakfast ': Course.breakfast,
      'lunch': Course.lunch,
      'Lunch': Course.lunch,
      'dinner': Course.dinner,
      'Main': Course.dinner,
      'main dish': Course.dinner,
      'Main  Dish': Course.dinner,
      'MAIN COURSE': Course.dinner,
      'entree': Course.dinner,
      'Entrée': Course.dinner,
      'ENTRÉE': Course.dinner,
      'snack': Course.snacks,
      'Snacks': Course.snacks,
      'appetizer': Course.snacks,
      'Appetizers': Course.snacks,
    };
    table.forEach((String text, Course course) => expect(RecipeKeeperMapper.courseOf(text), course, reason: text));
    for (final String other in <String>['dessert', 'side dish', 'brunch', 'soup', 'drinks', '', 'mains', 'dinner party']) {
      expect(RecipeKeeperMapper.courseOf(other), isNull, reason: other);
    }
  });

  test('courseFromCourseAndCategoriesIsMultiSelectAndNotDuplicatedAsTags', () {
    final RecipeKeeperRecipe r = rk(frittataId)
        .copyWith(course: 'Main Dish', categories: <String>['lunch', 'Appetizers', 'dessert', 'Entree', 'Picnic']);
    final Recipe mapped = RecipeKeeperMapper.toRecipe(r);
    expect(mapped.courses, <Course>[Course.lunch, Course.dinner, Course.snacks]);
    expect(mapped.tags, <String>['Dessert', 'Picnic']);
    final Recipe none =
        RecipeKeeperMapper.toRecipe(rk(frittataId).copyWith(course: null, categories: <String>['Side Dish']));
    expect(none.courses, <Course>[]);
    expect(none.tags, <String>['Side Dish']);
  });
}
