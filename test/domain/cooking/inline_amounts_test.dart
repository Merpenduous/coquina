// Port of domain/src/test/.../cooking/InlineAmountsTest.kt (29 tests, same names, inputs and expected values).
//
// Kotlin's `inline(step, *lines, factor = .., system = ..)` is `_inline(step, <String>[...], factor: .., system: ..)`;
// like Kotlin's, it swaps the no-break space InlineAmounts puts between amount and unit for a plain space.
import 'package:coquina/domain/cooking/inline_amounts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

List<Ingredient> _ings(List<String> lines) => lines.map((String it) => IngredientParser.parse(it)).toList();

String _inline(String step, List<String> lines, {double factor = 1.0, UnitSystem system = UnitSystem.us}) =>
    InlineAmounts.build(step, _ings(lines), factor, system).text.replaceAll(InlineAmounts.nbsp, ' ');

void main() {
  test('toddsExample_dropsTheArticleAndUsesFractions', () {
    expect(
      _inline('Whisk in the flour and sugar.', <String>['2 cups all-purpose flour', '1/2 cup sugar']),
      'Whisk in 2 cups flour and ½ cup sugar.',
    );
  });

  test('articlesAAnTheGo', () {
    expect(_inline('Crack an egg into the bowl.', <String>['1 egg']), 'Crack 1 egg into the bowl.');
    expect(_inline('Melt the butter in a pan.', <String>['3 tbsp butter']), 'Melt 3 tbsp butter in a pan.');
    expect(_inline('The bowl gets the milk.', <String>['1 cup milk']), 'The bowl gets 1 cup milk.');
  });

  test('pluralsAndVariants', () {
    expect(_inline('Beat in the eggs.', <String>['2 large eggs']), 'Beat in 2 eggs.');
    expect(_inline('Add the garlic.', <String>['3 cloves garlic, minced']), 'Add 3 cloves garlic.');
    expect(_inline('Slice the tomato.', <String>['3 ripe tomatoes']), 'Slice 3 tomatoes.');
    expect(_inline('Chop the onions.', <String>['1 yellow onion']), 'Chop 1 onion.');
    expect(_inline('Stir in the vanilla.', <String>['1 tsp vanilla extract']), 'Stir in 1 tsp vanilla.');
    expect(_inline('Add the garlic.', <String>['4 garlic cloves, minced']), 'Add 4 garlic cloves.');
  });

  test('stepDescriptorsStayAfterTheAmount', () {
    expect(_inline('Add the minced garlic.', <String>['3 cloves garlic, minced']), 'Add 3 cloves minced garlic.');
    expect(
      _inline('Cream the softened butter.', <String>['1 cup unsalted butter, softened']),
      'Cream 1 cup softened butter.',
    );
    expect(_inline('Add the all-purpose flour.', <String>['2 cups all-purpose flour']), 'Add 2 cups all-purpose flour.');
  });

  test('scalesByTheServingsFactor', () {
    const List<String> lines = <String>['2 cups all-purpose flour', '1/2 cup sugar', '1 egg'];
    const String step = 'Whisk the flour, sugar and egg.';
    expect(_inline(step, lines, factor: 2.0), 'Whisk 4 cups flour, 1 cup sugar and 2 eggs.');
    expect(_inline(step, lines, factor: 0.5), 'Whisk 1 cup flour, ¼ cup sugar and ½ egg.');
  });

  test('fractionsAndRanges', () {
    expect(_inline('Add the flour.', <String>['1 1/2 cups flour']), 'Add 1½ cups flour.');
    expect(_inline('Add the oil.', <String>['⅓ cup oil']), 'Add ⅓ cup oil.');
    expect(_inline('Add the water.', <String>['2-3 tbsp water']), 'Add 2–3 tbsp water.');
  });

  test('metricFollowsTheUnitSystem', () {
    expect(_inline('Add the milk.', <String>['1 cup milk'], system: UnitSystem.metric), 'Add 235 ml milk.');
  });

  test('neverDoublesAnAmountAlreadyWritten', () {
    expect(_inline('Add 2 cups flour.', <String>['2 cups flour']), 'Add 2 cups flour.');
    expect(_inline('Add 2 cups of flour.', <String>['2 cups flour']), 'Add 2 cups of flour.');
    expect(_inline('Add 1 tbsp of the butter.', <String>['4 tbsp butter']), 'Add 1 tbsp of the butter.');
    expect(_inline('Beat in 2 eggs.', <String>['2 eggs']), 'Beat in 2 eggs.');
    expect(_inline('Beat in two eggs.', <String>['2 eggs']), 'Beat in two eggs.');
    expect(_inline('Add ½ cup sugar.', <String>['1/2 cup sugar']), 'Add ½ cup sugar.');
  });

  test('noQuantityMeansNothingInserted', () {
    expect(_inline('Season with the salt.', <String>['salt to taste']), 'Season with the salt.');
    expect(_inline('Season with salt and pepper.', <String>['salt and pepper to taste']), 'Season with salt and pepper.');
  });

  test('halfRemainingAndTheRestGetNoNumber', () {
    const List<String> lines = <String>['2 cups flour', '1 cup sugar', '2 eggs'];
    expect(_inline('Add half the flour.', lines), 'Add half the flour.');
    expect(_inline('Add the remaining flour.', lines), 'Add the remaining flour.');
    expect(_inline('Add the rest of the flour.', lines), 'Add the rest of the flour.');
    expect(_inline('Add half of the sugar.', lines), 'Add half of the sugar.');
    // Another clause still gets its amount.
    expect(
      _inline('Add the remaining flour, then beat in the eggs.', lines),
      'Add the remaining flour, then beat in 2 eggs.',
    );
  });

  test('multipleIngredientsEachOncePerStep', () {
    const List<String> lines = <String>['2 cups flour', '1 cup sugar', '1 tsp baking soda'];
    expect(
      _inline('Mix the flour, sugar and baking soda. Sift the flour again.', lines),
      'Mix 2 cups flour, 1 cup sugar and 1 tsp baking soda. Sift the flour again.',
    );
  });

  test('mostSpecificIngredientWins_pepperVsBellPepper', () {
    const List<String> lines = <String>['½ tsp black pepper', '1 red bell pepper, diced'];
    expect(_inline('Add the bell pepper.', lines), 'Add 1 bell pepper.');
    expect(_inline('Season with pepper.', lines), 'Season with ½ tsp pepper.');
    expect(
      _inline('Add the red bell pepper and black pepper.', lines),
      'Add 1 red bell pepper and ½ tsp black pepper.',
    );
  });

  test('mostSpecificIngredientWins_oilVsOliveOil', () {
    const List<String> lines = <String>['¼ cup oil', '2 tbsp olive oil'];
    expect(_inline('Drizzle with the olive oil.', lines), 'Drizzle with 2 tbsp olive oil.');
    expect(_inline('Heat the oil.', lines), 'Heat ¼ cup oil.');
    // "oil" alone with two oils of the same specificity is ambiguous: no number.
    expect(_inline('Heat the oil.', <String>['2 tbsp olive oil', '1 tbsp sesame oil']), 'Heat the oil.');
    // Only one oil: "the oil" is the olive oil.
    expect(_inline('Heat the oil.', <String>['2 tbsp olive oil']), 'Heat 2 tbsp oil.');
  });

  test('longerNameOwnsItsWords', () {
    const List<String> lines = <String>['1 lb chicken thighs', '2 cups chicken broth'];
    expect(_inline('Pour in the chicken broth.', lines), 'Pour in 2 cups chicken broth.');
  });

  test('notAnAddition_noNumber', () {
    expect(
      _inline('Roast for 35 minutes, until the tomatoes collapse.', <String>['3 lb ripe tomatoes']),
      'Roast for 35 minutes, until the tomatoes collapse.',
    );
    expect(_inline('Fold in the egg mixture.', <String>['2 eggs']), 'Fold in the egg mixture.');
    expect(_inline('Stir, taste for salt and serve.', <String>['1 tsp kosher salt']), 'Stir, taste for salt and serve.');
    expect(_inline('Bring a pot of water to a boil.', <String>['4 cups water']), 'Bring a pot of water to a boil.');
    expect(_inline('Add the juice of the lemon.', <String>['1 lemon']), 'Add the juice of 1 lemon.');
  });

  test('sampleSoupStepReadsNaturally', () {
    const List<String> lines = <String>[
      '3 lb ripe tomatoes, halved', '6 cloves garlic, peeled', '3 tbsp olive oil', '1 yellow onion, chopped',
      '1 tsp kosher salt', '½ tsp black pepper',
    ];
    expect(
      _inline(
        'Heat the oven to 425°F. Spread the tomatoes, garlic and onion on a sheet pan, drizzle with the olive oil '
        'and season with the salt and pepper.',
        lines,
      ),
      'Heat the oven to 425°F. Spread 3 lb tomatoes, 6 cloves garlic and 1 onion on a sheet pan, '
      'drizzle with 3 tbsp olive oil and season with 1 tsp salt and ½ tsp pepper.',
    );
  });

  test('simplifiedCombinedStepsToo', () {
    const List<String> lines = <String>[
      '1 lb ground beef', '1 onion, diced', '2 cloves garlic, minced', '1 (28 oz) can crushed tomatoes',
    ];
    expect(
      _inline('Brown the beef with the onion, then add the garlic and the crushed tomatoes.', lines),
      'Brown 1 lb beef with 1 onion, then add 2 cloves garlic and 1 can crushed tomatoes.',
    );
  });

  test('amountsRangesAndOffsetMapping', () {
    final InlineStep r = InlineAmounts.build('Bake 10 min. Add the flour.', _ings(<String>['2 cups flour']));
    expect(r.text.replaceAll(InlineAmounts.nbsp, ' '), 'Bake 10 min. Add 2 cups flour.');
    final InlineAmount a = r.amounts.single;
    expect(r.text.substring(a.start, a.end).replaceAll(InlineAmounts.nbsp, ' '), '2 cups flour');
    expect(a.ingredientIndex, 0);
    // Offsets before the change stay; after it move by the inserted length minus the article.
    expect(r.mapOffset(5), 5);
    final int dot = 'Bake 10 min. Add the flour.'.lastIndexOf('.');
    expect(r.mapOffset(dot), r.text.lastIndexOf('.'));
  });

  test('numberAndUnitNeverWrapApart', () {
    final InlineStep r = InlineAmounts.build('Add the sugar.', _ings(<String>['1/2 cup sugar']));
    expect(r.text, 'Add ½\u00A0cup sugar.');
  });

  // ---- Review 0.2.10: wrong matches and broken grammar found by the adversarial pass. ----

  test('aStepModifierTheRecipeDoesNotList_neverSplitsTheName', () {
    expect(_inline('Add the garlic salt.', <String>['1 tsp salt']), 'Add the garlic salt.');
    expect(_inline('Add the bell pepper.', <String>['1/2 tsp black pepper']), 'Add the bell pepper.');
    expect(_inline('Add the sour cream.', <String>['1 cup heavy cream']), 'Add the sour cream.');
    expect(_inline('Serve with ice cream.', <String>['1 cup heavy cream']), 'Serve with ice cream.');
    expect(_inline('Stir in the brown sugar.', <String>['1 cup sugar']), 'Stir in the brown sugar.');
    expect(_inline('Stir in brown sugar.', <String>['1 cup sugar']), 'Stir in brown sugar.');
    expect(_inline('Add sweet potatoes.', <String>['3 potatoes']), 'Add sweet potatoes.');
    expect(_inline('Stir in Parmesan cheese.', <String>['1 cup shredded cheese']), 'Stir in Parmesan cheese.');
    // When the recipe does list it, the full name matches.
    expect(_inline('Add the garlic salt.', <String>['1 tsp salt', '1 tsp garlic salt']), 'Add 1 tsp garlic salt.');
  });

  test('bareSaltAndPepper_neverStandForGarlicSaltOrABellPepper', () {
    expect(_inline('Season with salt.', <String>['1 tsp garlic salt']), 'Season with salt.');
    expect(
      _inline('Season with salt and pepper.', <String>['1 red bell pepper', '1 tsp salt']),
      'Season with 1 tsp salt and pepper.',
    );
    expect(_inline('Add the jalapeño and pepper.', <String>['1 jalapeño pepper']), 'Add the jalapeño and pepper.');
  });

  test('aCompoundTheRecipeDoesNotList_getsNoNumber', () {
    expect(_inline('Whisk the egg whites until stiff.', <String>['3 eggs']), 'Whisk the egg whites until stiff.');
    expect(_inline('Stir in the tomato paste.', <String>['3 tomatoes']), 'Stir in the tomato paste.');
    expect(_inline('Add the garlic powder.', <String>['3 cloves garlic']), 'Add the garlic powder.');
    expect(
      _inline('Toss the bread crumbs with the butter.', <String>['4 slices bread', '2 tbsp butter']),
      'Toss the bread crumbs with 2 tbsp butter.',
    );
    expect(_inline('Simmer the sauce for 10 minutes.', <String>['1 cup tomato sauce']), 'Simmer the sauce for 10 minutes.');
  });

  test('eggIsNotEggplant_creamIsNotSourOrIceCream', () {
    expect(
      _inline('Add the eggplant and the eggs.', <String>['1 large eggplant', '2 eggs']),
      'Add 1 eggplant and 2 eggs.',
    );
    expect(_inline('Whip the cream.', <String>['1 cup heavy cream', '1/2 cup sour cream']), 'Whip the cream.');
  });

  test('anIngredientUsedAsAVerb_isLeftAlone', () {
    expect(_inline('Flour the pan.', <String>['2 cups flour']), 'Flour the pan.');
    expect(
      _inline('Butter and flour a 9-inch pan.', <String>['2 cups flour', '1 cup butter']),
      'Butter and flour a 9-inch pan.',
    );
    expect(
      _inline('Grease and flour the pan, then add the flour.', <String>['2 cups flour']),
      'Grease and flour the pan, then add 2 cups flour.',
    );
    // "a" after a bare ingredient is not an object: this is an addition.
    expect(
      _inline('Whisk in the flour and sugar a little at a time.', <String>['2 cups flour', '1/2 cup sugar']),
      'Whisk in 2 cups flour and ½ cup sugar a little at a time.',
    );
    expect(
      _inline('Salt the water and add the pasta.', <String>['1 tbsp salt', '1 lb pasta', '4 quarts water']),
      'Salt 4 quarts water and add 1 lb pasta.',
    );
  });

  test('partWordsOnlyCountInsideTheIngredientsOwnPhrase', () {
    expect(
      _inline('In another bowl, whisk the eggs and sugar.', <String>['2 eggs', '1 cup sugar']),
      'In another bowl, whisk 2 eggs and 1 cup sugar.',
    );
    expect(
      _inline('Cook 2 more minutes and add the garlic.', <String>['2 cloves garlic']),
      'Cook 2 more minutes and add 2 cloves garlic.',
    );
    expect(
      _inline('Add the remaining flour and the butter.', <String>['2 cups flour', '1 cup butter']),
      'Add the remaining flour and 1 cup butter.',
    );
    // A bare item joined on shares the part; and a part still uses up the ingredient's one mention.
    expect(_inline('Add half the flour and sugar.', <String>['2 cups flour', '1 cup sugar']), 'Add half the flour and sugar.');
    expect(
      _inline('Add the remaining flour, then sift the flour.', <String>['2 cups flour']),
      'Add the remaining flour, then sift the flour.',
    );
    expect(_inline('Add another egg.', <String>['3 eggs']), 'Add another egg.');
  });

  test('aAsOneInFrontOfAUnit_isAnAmountAlready', () {
    expect(_inline('Add a cup of the flour.', <String>['2 cups flour']), 'Add a cup of the flour.');
    expect(_inline('Add a pinch of salt.', <String>['1 tsp salt']), 'Add a pinch of salt.');
  });

  test('listsWithAndWithoutArticles', () {
    expect(
      _inline('Add the butter, sugar, and the eggs.', <String>['1 cup butter', '1 cup sugar', '2 eggs']),
      'Add 1 cup butter, 1 cup sugar, and 2 eggs.',
    );
    expect(
      _inline('Mix flour, sugar and salt in a bowl.', <String>['2 cups flour', '1 cup sugar', '1 tsp salt']),
      'Mix 2 cups flour, 1 cup sugar and 1 tsp salt in a bowl.',
    );
    expect(_inline('Stir in butter until melted.', <String>['2 tbsp butter']), 'Stir in 2 tbsp butter until melted.');
  });

  test('timersStayWhereTheyWere', () {
    const String step = 'Cook the bacon for 5 minutes, then add the onion.';
    final InlineStep r = InlineAmounts.build(step, _ings(<String>['4 slices bacon', '1 onion']));
    expect(r.text.replaceAll(InlineAmounts.nbsp, ' '), 'Cook 4 slices bacon for 5 minutes, then add 1 onion.');
    final int s = step.indexOf('5 minutes');
    expect(r.text.substring(r.mapOffset(s), r.mapOffset(s + '5 minutes'.length)), '5 minutes');
  });

  test('noIngredientsOrNoMatch_unchanged', () {
    expect(_inline('Preheat the oven.', <String>['2 cups flour']), 'Preheat the oven.');
    final InlineStep r = InlineAmounts.build('Stir.', const <Ingredient>[]);
    expect(r.text, 'Stir.');
    expect(r.amounts.isEmpty, isTrue);
  });

  // Dart-only checks. Every expected value below was printed by the real Kotlin InlineAmounts on JDK 21 (the parity
  // harness described in inline_amounts_parity_test.dart); they are pinned here so the rules read as examples.
  group('Dart:', () {
    test('nbsp is U+00A0 and sits only inside the amount text', () {
      expect(InlineAmounts.nbsp.codeUnits, <int>[0xA0]);
      expect(InlineAmounts.build('Add the garlic.', _ings(<String>['3 cloves garlic, minced'])).text,
          'Add 3\u00A0cloves garlic.');
      // A trimmed key ("garlic" for "garlic cloves") writes the count and the name's last word: no unit, no NBSP.
      expect(InlineAmounts.build('Add the garlic.', _ings(<String>['4 garlic cloves, minced'])).text,
          'Add 4 garlic cloves.');
    });

    test('the step section picks between same-named ingredients', () {
      final List<Ingredient> ings = <Ingredient>[
        for (final (String, String?) l in <(String, String?)>[
          ('2 cups flour', 'Dough'), ('1 cup sugar', 'Dough'), ('1/2 cup butter', 'Dough'), ('3 tbsp sugar', 'Filling'),
          ('2 tbsp butter', 'Filling'), ('4 apples, sliced', 'Filling'), ('1 tsp cinnamon', 'Filling'),
          ('1 tbsp flour', 'Filling'), ('1 egg', 'Glaze'), ('2 tbsp milk', 'Glaze'), ('1 cup sugar', null),
          ('2 tbsp butter', null),
        ])
          IngredientParser.parse(l.$1, l.$2),
      ];
      const String step = 'Add the sugar and butter.';
      // No section, or one nobody has: three sugars with different amounts tie, so nothing is written.
      for (final String? section in <String?>[null, 'Glaze', 'Other', '']) {
        expect(InlineAmounts.build(step, ings, 1.0, UnitSystem.us, section).text, step, reason: '$section');
      }
      final InlineStep dough = InlineAmounts.build(step, ings, 1.0, UnitSystem.us, 'Dough');
      expect(
        dough.toString(),
        'InlineStep(original=Add the sugar and butter., text=Add 1\u00A0cup sugar and ½\u00A0cup butter., '
        'amounts=[InlineAmount(start=4, end=15, ingredientIndex=1), InlineAmount(start=20, end=32, ingredientIndex=2)], '
        'edits=[InlineEdit(start=4, end=13, replacement=1\u00A0cup sugar), '
        'InlineEdit(start=18, end=24, replacement=½\u00A0cup butter)])',
      );
      expect(InlineAmounts.build(step, ings, 1.0, UnitSystem.us, 'Filling').text,
          'Add 3\u00A0tbsp sugar and 2\u00A0tbsp butter.');
    });

    test('a count is plural above 1 + 1e-6', () {
      expect(_inline('Add the egg.', <String>['1.000001 eggs']), 'Add 1 egg.');
      expect(_inline('Add the egg.', <String>['1.0000011 eggs']), 'Add 1 eggs.');
      expect(_inline('Add the eggs.', <String>['1/2 egg']), 'Add ½ egg.');
      expect(_inline('Add the egg.', <String>['1-2 eggs']), 'Add 1–2 eggs.');
    });

    test('a failure anywhere leaves the step as written', () {
      // Two overlapping edits ("cold" is an ingredient and a descriptor): Kotlin's StringBuilder.append throws.
      const String cold = 'Add the cold cold butter.';
      expect(InlineAmounts.build(cold, _ings(<String>['1 cup cold', '2 tbsp butter'])), InlineStep.unchanged(cold));
      // A formatter that throws (NaN in metric) only drops that amount; in US units NaN prints as 0.
      const String step = 'Whisk in the flour and sugar.';
      const List<String> lines = <String>['2 cups all-purpose flour', '1/2 cup sugar'];
      expect(_inline(step, lines, factor: double.nan, system: UnitSystem.metric), step);
      expect(_inline(step, lines, factor: double.nan), 'Whisk in 0 cup flour and 0 cup sugar.');
    });

    test('mapOffset: inside an edit maps to its start, after it shifts', () {
      final InlineStep r = InlineAmounts.build('Bake 10 min. Add the flour.', _ings(<String>['2 cups flour']));
      expect(r.edits, <InlineEdit>[const InlineEdit(17, 26, '2\u00A0cups flour')]);
      expect(<int>[for (int o = -2; o <= 29; o++) r.mapOffset(o)], <int>[
        -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, //
        17, 17, 17, 17, 17, 17, 17, 17, 29, 30, 31, 32,
      ]);
    });

    test('data classes: equality, copyWith and Kotlin toString', () {
      expect(InlineStep.unchanged('Add 2 cups flour.').toString(),
          'InlineStep(original=Add 2 cups flour., text=Add 2 cups flour., amounts=[], edits=[])');
      final InlineStep a = InlineAmounts.build('Add the flour.', _ings(<String>['2 cups flour']));
      final InlineStep b = InlineAmounts.build('Add the flour.', _ings(<String>['2 cups flour']));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == a.copyWith(text: 'x'), isFalse);
      expect(a.copyWith(), a);
      expect(const InlineAmount(1, 2, 3).copyWith(end: 5), const InlineAmount(1, 5, 3));
      expect(const InlineAmount(1, 2, 3).toString(), 'InlineAmount(start=1, end=2, ingredientIndex=3)');
      expect(const InlineEdit(1, 2, 'x').copyWith(replacement: 'y'), const InlineEdit(1, 2, 'y'));
      expect(const InlineEdit(1, 2, 'x').toString(), 'InlineEdit(start=1, end=2, replacement=x)');
      expect(() => a.amounts.add(const InlineAmount(0, 0, 0)), throwsUnsupportedError);
    });
  });

  // Todd's change (1.0.2): "Can is a unit, ie 1 can of black beans should go into the step, not one bean".
  group("Todd's change (1.0.2): containers go into the step", () {
    test('a can is written as a can, never as a count of the item', () {
      const String step = 'Add the black beans.';
      expect(_inline(step, <String>['1 can black beans']), 'Add 1 can black beans.');
      expect(_inline(step, <String>['1 can of black beans, drained and rinsed']), 'Add 1 can black beans.');
      expect(_inline(step, <String>['2 cans black beans']), 'Add 2 cans black beans.');
      expect(_inline(step, <String>['1 (15 oz) can black beans']), 'Add 1 can black beans.');
      expect(_inline(step, <String>['1 15-oz can black beans']), 'Add 1 can black beans.');
      expect(_inline(step, <String>['1 15 oz can black beans']), 'Add 1 can black beans.');
      expect(_inline(step, <String>['1 15-oz can black beans'], factor: 2.0), 'Add 2 cans black beans.');
    });

    test('other containers', () {
      expect(_inline('Stir in the salsa.', <String>['1 16 oz jar salsa']), 'Stir in 1 jar salsa.');
      expect(_inline('Beat the cream cheese.', <String>['2 8 oz packages cream cheese']), 'Beat 2 packages cream cheese.');
      expect(_inline('Add the tomatoes.', <String>['1 x 400g tin chopped tomatoes']), 'Add 1 tin tomatoes.');
      expect(_inline('Add the cilantro.', <String>['1 bunch cilantro']), 'Add 1 bunch cilantro.');
      expect(_inline('Pour in the broth.', <String>['1 32 oz carton chicken broth']), 'Pour in 1 carton broth.');
    });
  });
}
