// Port of importer/src/test/.../RecipeKeeperPhotoMatcherTest.kt: same test names, inputs and expected values.
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_importer.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_mapper.dart';
import 'package:coquina/importer/recipekeeper/recipe_keeper_photo_matcher.dart';
import 'package:test/test.dart';

RecipeKeeperRecipe rk(String id, String title,
        {String? source, bool photo = true, List<String> lines = const <String>['2 eggs', '1 cup milk']}) =>
    RecipeKeeperRecipe(id, RecipeDraft(title: title, ingredients: lines),
        source: source, photoEntries: photo ? <String>['images/$id.jpg'] : const <String>[]);

/// Kotlin `ours(from, id, photo = "/gone/$id.jpg")`: a missing default photo path unless [photo] is given.
Recipe ours(RecipeKeeperRecipe from, String id, [Object? photo = _gone]) =>
    RecipeKeeperMapper.toRecipe(from, id: id, photo: identical(photo, _gone) ? '/gone/$id.jpg' : photo as String?);

const Object _gone = Object();

Map<String, String> pairs(List<RecipeKeeperRecipe> exported, List<Recipe> box) => <String, String>{
      for (final PhotoRestore it in RecipeKeeperPhotoMatcher.plan(exported, box).matches) it.recipe.id: it.from.recipeId,
    };

void main() {
  test('matchesById_evenWhenRenamed', () {
    final RecipeKeeperRecipe e = rk('k1', 'Frittata');
    expect(pairs(<RecipeKeeperRecipe>[e], <Recipe>[ours(e, 'a').copyWith(title: 'Sunday eggs'), const Recipe('z', 'Frittata')]),
        <String, String>{'a': 'k1'});
  });

  test('matchesBySourceLinkThenByTitleAndIngredients', () {
    final RecipeKeeperRecipe e = rk('k1', 'Frittata', source: 'https://www.site.com/frittata');
    expect(pairs(<RecipeKeeperRecipe>[e], <Recipe>[const Recipe('a', 'Other name', sourceUrl: 'http://site.com/frittata/')]),
        <String, String>{'a': 'k1'});
    final RecipeKeeperRecipe plain = rk('k2', 'Milk  Pancakes!');
    final Recipe mine = ours(plain, 'b').copyWith(title: 'milk pancakes', sourceUrl: null);
    expect(pairs(<RecipeKeeperRecipe>[plain], <Recipe>[mine]), <String, String>{'b': 'k2'});
    // Same name, different food: not a match.
    expect(
      pairs(<RecipeKeeperRecipe>[plain], <Recipe>[
        Recipe('c', 'Milk Pancakes', ingredients: ours(rk('x', 'x', lines: <String>['1 lb beef']), 'x').ingredients),
      ]).isEmpty,
      isTrue,
    );
  });

  test('workingPhotosAndPhotolessExportsAreLeftAlone', () {
    final RecipeKeeperRecipe e = rk('k1', 'Frittata');
    expect(pairs(<RecipeKeeperRecipe>[e], <Recipe>[ours(e, 'a', 'https://site.com/x.jpg')]).isEmpty, isTrue);
    final RecipeKeeperRecipe none = rk('k2', 'Toast', photo: false);
    expect(pairs(<RecipeKeeperRecipe>[none], <Recipe>[ours(none, 'b', null)]).isEmpty, isTrue);
  });

  /// Imported as another Recipe Keeper recipe: that one it stays, even with the same page or name.
  test('anotherRecipeKeeperRecipeNeverGetsThePhoto', () {
    final RecipeKeeperRecipe cake = rk('222', 'Cake', source: 'https://site.com/x');
    final RecipeKeeperRecipe frosting = rk('111', 'Frosting', source: 'https://site.com/x', photo: false);
    final Recipe ourFrosting = ours(frosting, 'f', null);
    expect(pairs(<RecipeKeeperRecipe>[cake, frosting], <Recipe>[ourFrosting]).isEmpty, isTrue);
    expect(pairs(<RecipeKeeperRecipe>[cake], <Recipe>[ourFrosting]).isEmpty, isTrue);
    final RecipeKeeperRecipe chili = rk('333', 'Chili');
    expect(pairs(<RecipeKeeperRecipe>[chili], <Recipe>[ours(rk('444', 'Chili'), 'c', null)]).isEmpty, isTrue);
    // No id stored on ours, and a photoless export recipe fits as well: listed, not guessed.
    final PhotoRestorePlan plan = RecipeKeeperPhotoMatcher.plan(
        <RecipeKeeperRecipe>[chili, rk('444', 'Chili', photo: false)], <Recipe>[ours(chili, 'c', null).copyWith(sourceUrl: null)]);
    expect(plan.matches.isEmpty, isTrue);
    expect(plan.unsure, <String>['Chili']);
  });

  test('ambiguousIsListedNotGuessed', () {
    final RecipeKeeperRecipe e = rk('k1', 'Frittata');
    final PhotoRestorePlan twoOfOurs = RecipeKeeperPhotoMatcher.plan(<RecipeKeeperRecipe>[e],
        <Recipe>[ours(e, 'a').copyWith(sourceUrl: null), ours(e, 'b').copyWith(sourceUrl: null)]);
    expect(twoOfOurs.matches.isEmpty, isTrue);
    expect(twoOfOurs.unsure, <String>['Frittata']);
    final PhotoRestorePlan twoOfTheirs = RecipeKeeperPhotoMatcher.plan(
        <RecipeKeeperRecipe>[e, rk('k2', 'Frittata')], <Recipe>[ours(e, 'a').copyWith(sourceUrl: null)]);
    expect(twoOfTheirs.matches.isEmpty, isTrue);
    expect(twoOfTheirs.unsure, <String>['Frittata']);
    // The id our own import stored decides between two exported namesakes.
    expect(pairs(<RecipeKeeperRecipe>[e, rk('k2', 'Frittata')], <Recipe>[ours(e, 'a')]), <String, String>{'a': 'k1'});
  });
}
