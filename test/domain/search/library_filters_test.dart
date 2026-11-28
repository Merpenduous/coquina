// Todd's change (1.0.39): Library filters (Ease three levels, Time buckets, Protein guess) and how they search.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:flutter_test/flutter_test.dart';

Recipe _r(String title, List<String> ingredients, {int? total, int? prep, int? cook, int? ease}) => Recipe('id-$title', title,
    ingredients: <Ingredient>[for (final String i in ingredients) IngredientParser.parse(i)],
    totalMinutes: total,
    prepMinutes: prep,
    cookMinutes: cook,
    easeRating: ease);

void main() {
  test('ease: the stored 1..5 folds into three levels without being rewritten; a pick writes 1, 3 or 5', () {
    expect(<EaseLevel?>[for (int? e in <int?>[null, 1, 2, 3, 4, 5]) EaseLevel.of(e)],
        <EaseLevel?>[null, EaseLevel.effort, EaseLevel.effort, EaseLevel.medium, EaseLevel.easy, EaseLevel.easy]);
    for (final EaseLevel l in EaseLevel.values) {
      expect(EaseLevel.of(l.stored), l);
    }
  });

  test('time: under 30 quick, 30 to 60 average, over 60 long; prep + cook when there is no total', () {
    expect(TimeBucket.of(_r('a', <String>[], total: 29)), TimeBucket.quick);
    expect(TimeBucket.of(_r('a', <String>[], total: 30)), TimeBucket.average);
    expect(TimeBucket.of(_r('a', <String>[], total: 60)), TimeBucket.average);
    expect(TimeBucket.of(_r('a', <String>[], total: 61)), TimeBucket.long);
    expect(TimeBucket.of(_r('a', <String>[], prep: 20, cook: 25)), TimeBucket.average);
    expect(TimeBucket.of(_r('a', <String>[])), isNull);
  });

  test('protein: guessed from the title and ingredients; eggs in baking do not count', () {
    expect(ProteinGuess.of(_r('Lemon chicken', <String>['2 chicken breasts', '1 lemon'])), 'Chicken');
    expect(ProteinGuess.of(_r('Shrimp tacos', <String>['1 lb shrimp', '8 tortillas'])), 'Seafood');
    expect(ProteinGuess.of(_r('Weeknight dinner', <String>['1 lb salmon fillets'])), 'Fish');
    expect(ProteinGuess.of(_r('Chili', <String>['1 lb ground beef', '1 can kidney beans'])), 'Beef');
    expect(ProteinGuess.of(_r('Dal', <String>['1 cup red lentils'])), 'Beans and lentils');
    expect(ProteinGuess.of(_r('Vanilla cake', <String>['2 cups flour', '1 cup sugar', '3 eggs'])), 'Vegetarian');
    expect(ProteinGuess.of(_r('Scrambled eggs', <String>['3 eggs', 'butter'])), 'Eggs');
    expect(ProteinGuess.of(_r('Breakfast', <String>['2 eggs', '1 tomato'])), 'Eggs');
    expect(ProteinGuess.of(_r('Garden salad', <String>['1 head lettuce'])), 'Vegetarian');
  });

  test('a protein the cook picked wins over the guess; it is written only when set', () {
    final Recipe soup = _r('Bean soup', <String>['1 can beans', '1 ham hock']);
    expect(ProteinGuess.of(soup), 'Pork');
    final Recipe picked = soup.copyWith(protein: 'Beans and lentils');
    expect(ProteinGuess.of(picked), 'Beans and lentils');
    expect(ProteinGuess.guess(picked), 'Pork');
    expect(soup.toJson().containsKey('protein'), isFalse, reason: 'older apps and the web app see nothing new');
    expect(Recipe.fromJson(picked.toJson()), picked);
    expect(ProteinGuess.of(soup.copyWith(protein: 'Unicorn')), 'Pork', reason: 'an unknown name falls back to the guess');
  });

  test('they search with the other filters, and are never saved', () {
    final List<Recipe> box = <Recipe>[
      _r('Lemon chicken', <String>['chicken'], total: 25, ease: 5),
      _r('Pot roast', <String>['beef chuck roast'], total: 180, ease: 2),
      _r('Chicken stew', <String>['chicken thighs'], total: 90, ease: 3),
    ];
    final RecipeFinder search = RecipeFinder(RecipeSearchIndex());
    List<String> titles(RecipeSearchQuery q) => search.find(box, q).visible.map((Recipe r) => r.title).toList();
    final RecipeSearchQuery chicken = const RecipeSearchQuery().setOne(const RecipeFilter.protein('Chicken'));
    expect(titles(chicken), <String>['Lemon chicken', 'Chicken stew']);
    expect(titles(chicken.setOne(const RecipeFilter.time(TimeBucket.long))), <String>['Chicken stew']);
    expect(titles(chicken.setOne(const RecipeFilter.ease(EaseLevel.easy))), <String>['Lemon chicken']);
    // One choice per kind: picking another replaces it; null takes it off.
    final RecipeSearchQuery q = chicken.setOne(const RecipeFilter.protein('Beef'));
    expect(q.filters, <RecipeFilter>{const RecipeFilter.protein('Beef')});
    expect(q.setOne<RecipeFilterProtein>(null).filters, isEmpty);
    // Not saved, and not counted on the Filters button.
    final Set<RecipeFilter> all = <RecipeFilter>{const RecipeFilter.tag('Soup'), ...q.filters};
    expect(RecipeFilter.decodeAll(RecipeFilter.encodeAll(all)), <RecipeFilter>{const RecipeFilter.tag('Soup')});
    expect(RecipeSearchQuery(filters: all).filterCount, 1);
  });
}
