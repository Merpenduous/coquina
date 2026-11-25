// Port of domain/ai/FakeRecipeAiTest.kt (6 tests). Kotlin's runTest bodies are async tests here.
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

void main() {
  const FakeRecipeAi ai = FakeRecipeAi();

  final Recipe cookies = Recipe(
    'oat',
    'Chewy Oatmeal Cookies',
    servings: 24,
    ingredients: <String>[
      '1½ cups all-purpose flour',
      '3 cups old-fashioned rolled oats',
      '1 tsp baking soda',
      '1 tsp ground cinnamon',
      '½ tsp salt',
      '1 cup unsalted butter, softened',
      '¾ cup brown sugar',
      '½ cup granulated sugar',
      '2 large eggs',
      '2 tsp vanilla extract',
    ].map((String it) => IngredientParser.parse(it)).toList(),
    steps: <String>[
      'Preheat the oven to 350°F.',
      'Cream the butter and both sugars until light and fluffy.',
      'Beat in the eggs one at a time.',
      'Stir in the vanilla.',
      'In another bowl, whisk the flour.',
      'Add the baking soda, cinnamon and salt.',
      'Stir in the oats.',
      'Add the flour mixture to the butter mixture and stir until just combined.',
      'Drop spoonfuls onto a lined baking sheet and bake for 10 to 12 min, until golden at the edges.',
    ].map((String it) => Step(it)).toList(),
  );

  test('simplifiesOatmealCookiesIntoFewerSeparateSteps', () async {
    // Kotlin `cookies.copy()` shares the lists; copying them too also catches an in-place change.
    final Recipe snapshot =
        cookies.copyWith(ingredients: List<Ingredient>.of(cookies.ingredients), steps: List<Step>.of(cookies.steps));
    final List<Step> steps = await ai.simplify(cookies);
    expect(steps.length, Simplifier.targetCount(9),
        reason: 'got ${steps.length}: ${steps.map((Step it) => it.text).toList()}');
    final String all = steps.map((Step it) => it.text).join(' ');
    expect(all.contains('350°F'), isTrue);
    expect(all.contains('10 to 12 min'), isTrue);
    final Step bake = steps.singleWhere((Step it) => it.text.contains('10 to 12 min'));
    expect(bake.highlights.contains('10 to 12 min'), isTrue);
    // Combining adjacent additions keeps both actions, in order.
    expect(all.indexOf('eggs') < all.indexOf('vanilla'), isTrue, reason: all);
    expect(steps.any((Step it) => it.ingredientRefs.contains(1)), isTrue); // oats still linked
    // Original untouched
    expect(cookies, snapshot);
    expect(cookies.steps.length, 9);
    expect(cookies.simplifiedSteps, isNull);
  });

  test('simplifyIsDeterministicAndNeverGrows', () async {
    expect(await ai.simplify(cookies), await ai.simplify(cookies));
    const Recipe plain = Recipe('p', 'Toast', steps: <Step>[
      Step('Toast the bread until deep golden brown and crisp all the way through.'),
      Step('Butter it generously while it is still hot from the toaster.'),
    ]);
    expect((await ai.simplify(plain)).length, 2);
    expect((await ai.simplify(const Recipe('e', 'Empty'))).isEmpty, isTrue);
  });

  test('preheatMergesWithNextPrepStep', () async {
    final Recipe r = Recipe(
      'b',
      'Brownies',
      ingredients: <Ingredient>[IngredientParser.parse('1 cup sugar')],
      steps: const <Step>[
        Step('Preheat the oven to 325°F.'),
        Step('Line a 9x13 pan with parchment paper and grease it lightly.'),
        Step('Melt the chocolate and sugar together over low heat, stirring constantly, until completely smooth and '
            'glossy.'),
      ],
    );
    final List<Step> steps = await ai.simplify(r);
    expect(steps.length, 2);
    expect(
      steps[0].text,
      'Preheat the oven to 325°F, then line a 9x13 pan with parchment paper and grease it lightly.',
    );
  });

  test('cleanUpDropsJunk', () async {
    const Recipe r = Recipe(
      'c',
      '  Pasta   Night ',
      ingredients: <Ingredient>[
        Ingredient('1 lb spaghetti', name: 'spaghetti.'),
        Ingredient('Advertisement', name: 'Advertisement'),
        Ingredient('2  cups   tomato sauce', name: 'tomato   sauce'),
      ],
      steps: <Step>[
        Step('Jump to Recipe'),
        Step('boil the   spaghetti for 10 minutes.'),
        Step('ADVERTISEMENT'),
        Step('Toss with the tomato sauce.'),
        Step(''),
      ],
    );
    final CleanUpResult result = await ai.cleanUp(r);
    expect(result.removedLines, 4);
    expect(result.summary, 'Skipped 4 lines of ads and clutter. Found 2 ingredients and 2 steps.');
    expect(result.recipe.title, 'Pasta Night');
    expect(result.recipe.ingredients.map((Ingredient it) => it.name).toList(), <String>['spaghetti', 'tomato sauce']);
    expect(result.recipe.steps[0].text, 'Boil the spaghetti for 10 minutes.');
    expect(result.recipe.steps[0].ingredientRefs, <int>[0]);
    final CleanUpResult clean = await ai.cleanUp(result.recipe);
    expect(clean.removedLines, 0);
    expect(clean.summary, 'Found 2 ingredients and 2 steps.');
  });

  test('suggestsTags', () async {
    expect(await ai.suggestTags(cookies), <String>['Baking', 'Dessert', 'Vegetarian']);
    expect(await ai.suggestTags(cookies.copyWith(tags: <String>['baking'])), <String>['Dessert', 'Vegetarian']);
    final Recipe soup = Recipe(
      's',
      'Chicken Noodle Soup',
      totalMinutes: 25,
      ingredients: <Ingredient>[
        IngredientParser.parse('1 lb chicken thighs'),
        IngredientParser.parse('8 oz egg noodles'),
      ],
    );
    expect(await ai.suggestTags(soup), <String>['Soups', 'Under 30', 'Dinner']);
    final List<String> tags = await ai.suggestTags(Recipe(
      'x',
      'Veggie Omelette',
      prepMinutes: 5,
      cookMinutes: 5,
      ingredients: <Ingredient>[IngredientParser.parse('3 eggs')],
    ));
    expect(tags, <String>['Under 30', 'Vegetarian', 'Breakfast']);
    expect((await ai.suggestTags(const Recipe('y', 'Thing'))).isEmpty, isTrue);
  });

  test('substitutions', () async {
    expect(await ai.substitute('brown sugar'), 'Use 1 cup white sugar plus 1 tbsp molasses for each cup.');
    expect(await ai.substitute('Buttermilk'), 'Stir 1 tbsp lemon juice into 1 cup milk and let it stand 5 minutes.');
    expect(await ai.substitute('heavy cream'), isNotNull);
    expect(await ai.substitute('unsalted butter'), isNotNull);
    expect((await ai.substitute('large eggs'))!.contains('flax'), isTrue);
    expect((await ai.substitute('sour cream'))!.contains('yogurt'), isTrue);
    expect(await ai.substitute('self-rising flour'), isNotNull);
    expect(await ai.substitute('cake flour'), isNotNull);
    expect(await ai.substitute('baking powder'), isNotNull);
    expect(await ai.substitute('honey'), isNotNull);
    expect(await ai.substitute('dry white wine'), isNotNull);
    expect((await ai.substitute('fresh basil'))!.contains('dried'), isTrue);
    expect(await ai.substitute('peanut butter'), isNull);
    expect(await ai.substitute('sugar'), isNull);
    expect(await ai.substitute('quinoa'), isNull);
    expect((await ai.substitute('buttermilk'))!.contains('oil'), isFalse);
  });
}
