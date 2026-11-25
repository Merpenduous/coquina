// Port of domain/ai/SimplifierTest.kt (10 tests).
//
// 0.2.9 (Todd: "take all the steps and rewrite them, and reduce the number of steps... I don't want 11 long winded
// steps just being 11 short ones"): the offline Simplifier rewrites the method into fewer, short, separate steps.
import 'dart:math' as math;

import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

Recipe _recipe(String title, List<String> ingredients, List<String> steps) => Recipe(
      title.kotlinLowercase().replaceAll(' ', '-'),
      title,
      ingredients: ingredients.map((String it) => IngredientParser.parse(it)).toList(),
      steps: steps.map((String it) => Step(it)).toList(),
    );

final Recipe _chili = _recipe(
  'Weeknight Beef Chili',
  <String>[
    '1 tbsp olive oil', '1 large onion, diced', '3 cloves garlic, minced', '2 lb ground beef',
    '2 tbsp chili powder', '1 tsp ground cumin', '1 tsp salt', '1 (28 oz) can crushed tomatoes',
    '2 (15 oz) cans kidney beans, drained', '1 cup beef broth', '1 cup shredded cheddar',
  ],
  <String>[
    'First, heat the olive oil in a large Dutch oven over medium-high heat.',
    'Add the diced onion and cook for 5 minutes, stirring occasionally, until softened.',
    'Next, add the minced garlic and cook for 1 minute until fragrant.',
    'Add the ground beef and cook, breaking it up with a spoon, for 8 to 10 minutes until browned and no longer pink.',
    'Drain off the excess fat (see note).',
    'Stir in the chili powder, cumin and salt.',
    'Add the crushed tomatoes and beef broth.',
    'Add the kidney beans.',
    'Bring the chili to a boil, then reduce the heat to low.',
    'Make sure to simmer, covered, for 30 minutes, stirring every 10 minutes so it does not stick.',
    'Taste and adjust the seasoning, then serve topped with the shredded cheddar.',
  ],
);

final Recipe _roastChicken = _recipe(
  'Lemon Roast Chicken',
  <String>['1 whole chicken (4 lb)', '2 tbsp butter, softened', '1 lemon, halved', '1 tsp salt'],
  <String>[
    'Preheat the oven to 425 degrees F.',
    'Pat the chicken dry with paper towels.',
    'Rub the softened butter all over the chicken and season with the salt.',
    'Place the lemon halves inside the cavity.',
    'Roast for 1 hour 15 minutes, until the thickest part of the thigh reads 165 degrees F.',
    'Let the chicken rest for 10 minutes before carving.',
  ],
);

final Recipe _pasta = _recipe(
  'Buttered Noodles',
  <String>['8 oz egg noodles', '2 tbsp butter', '¼ cup grated parmesan'],
  <String>[
    'Boil the noodles in salted water for 7 minutes.',
    'Drain the noodles.',
    'Toss with the butter and ¼ cup parmesan.',
  ],
);

final Recipe _smoothie = _recipe(
  'Berry Smoothie',
  <String>['1 cup frozen berries', '1 banana', '1 cup milk'],
  <String>['Blend the berries, banana and milk on high for 45 seconds until smooth.'],
);

final RegExp _numberRx = RegExp(r'\d+(?:[./]\d+)?|[½¼¾⅓⅔⅛]');

Map<String, int> _numbers(List<String> texts) {
  final Map<String, int> counts = <String, int>{};
  for (final String t in texts) {
    for (final RegExpMatch m in _numberRx.allMatches(t)) {
      counts[m[0]!] = (counts[m[0]!] ?? 0) + 1;
    }
  }
  return counts;
}

/// The checks every simplification must pass.
List<Step> _assertGoodSimplification(Recipe r) {
  final List<Step> out = Simplifier.simplify(r);
  final int n = r.steps.length;
  final int m = out.length;
  final String shown = <String>[for (int i = 0; i < out.length; i++) '${i + 1}. ${out[i].text}'].join('\n');
  // ignore: avoid_print
  print('${r.title}: $n -> $m\n$shown\n');
  expect(m <= n, isTrue, reason: 'never more than the original: $n -> $m');
  expect(m >= 1, isTrue, reason: 'at least 1: $n -> $m');
  if (n >= 4) expect(m >= 2, isTrue, reason: 'not one blob: $n -> $m');
  final Map<String, int> before = _numbers(r.steps.map((Step it) => it.text).toList());
  final Map<String, int> after = _numbers(out.map((Step it) => it.text).toList());
  before.forEach((String num, int count) {
    expect((after[num] ?? 0) >= count, isTrue, reason: 'number $num kept ($count times)\n$shown');
  });
  // Each combined step stays short; a long original step is never cut.
  final int longestOriginal = r.steps.map((Step it) => Simplifier.shorten(it.text).length).reduce(math.max);
  for (final Step s in out) {
    expect(s.text.length <= math.max(Simplifier.maxChars, longestOriginal), isTrue, reason: 'step too long: ${s.text}');
    expect(Simplifier.sentences(s.text) <= math.max(Simplifier.maxSentences, 2), isTrue,
        reason: 'too many sentences: ${s.text}');
  }
  return out;
}

void main() {
  test('elevenStepChiliRoughlyHalves', () {
    final List<Step> out = _assertGoodSimplification(_chili);
    expect(out.length >= 5 && out.length <= 6, isTrue, reason: '11 -> ${out.length}');
    final String all = out.map((Step it) => it.text).join(' ');
    final String lower = all.kotlinLowercase();
    // Order kept.
    const List<String> order = <String>[
      'olive oil', 'onion', 'garlic', 'ground beef', 'fat', 'chili powder', 'tomatoes', 'kidney beans', 'boil',
      'simmer', 'cheddar',
    ];
    final List<int> positions = order.map(lower.indexOf).toList();
    expect(positions.contains(-1), isFalse, reason: 'all present: $positions');
    expect(positions, sortedNatural(positions));
    // Filler gone, times standardised.
    expect(all.contains('First,'), isFalse);
    expect(all.contains('Next,'), isFalse);
    expect(all.contains('Make sure to'), isFalse);
    expect(all.contains('(see note)'), isFalse);
    expect(all.contains('8 to 10 min'), isTrue);
    expect(all.contains('30 min'), isTrue);
    expect(out.any((Step s) => s.text.kotlinSplit(', then ').length > 2), isFalse, reason: 'no triple chains');
    expect(out.any((Step it) => it.highlights.contains('30 min')), isTrue);
    // Ingredients still linked.
    expect(out.expand((Step it) => it.ingredientRefs).toSet().containsAll(<int>[3, 7, 8]), isTrue);
  });

  test('sixStepRoastChickenKeepsFoodSafetyAndStandardisesTemps', () {
    final List<Step> out = _assertGoodSimplification(_roastChicken);
    expect(out.length >= 3 && out.length <= 4, isTrue, reason: '6 -> ${out.length}');
    final String all = out.map((Step it) => it.text).join(' ');
    expect(all.contains('425°F'), isTrue, reason: all);
    expect(all.contains('165°F'), isTrue, reason: all);
    expect(all.contains('1 hr 15 min'), isTrue, reason: all);
    expect(all.containsIgnoreCase('rest for 10 min'), isTrue, reason: all);
    expect(all.contains('degrees'), isFalse);
  });

  test('threeStepRecipeGoesToTwo', () {
    final List<Step> out = _assertGoodSimplification(_pasta);
    expect(out.length, 2);
    expect(out.map((Step it) => it.text).join(' ').contains('7 min'), isTrue);
  });

  test('oneStepRecipeIsOnlyShortened', () {
    final List<Step> out = _assertGoodSimplification(_smoothie);
    expect(out.length, 1);
    expect(out[0].text, 'Blend the berries, banana and milk on high for 45 sec until smooth.');
  });

  test('targetIsAboutHalfButNeverOneBlob', () {
    expect(Simplifier.targetCount(11), 6);
    expect(Simplifier.targetCount(6), 3);
    expect(Simplifier.targetCount(4), 2);
    expect(Simplifier.targetCount(3), 2);
    expect(Simplifier.targetCount(2), 2);
    expect(Simplifier.targetCount(1), 1);
    for (int n = 4; n <= 40; n++) {
      final int t = Simplifier.targetCount(n);
      expect(t >= 2 && t <= n, isTrue, reason: '$n -> $t');
    }
  });

  test('longStepsAreNeverCombinedPastTheCap', () {
    const String long = 'Whisk the eggs, sugar and melted butter together in a large bowl until the mixture is pale, '
        'thick and glossy, which takes about 3 minutes by hand.';
    final Recipe r =
        _recipe('Long', const <String>[], List<String>.generate(4, (int it) => long.replaceAll('3', '${it + 3}')));
    final List<Step> out = _assertGoodSimplification(r);
    // Two of these would be over 200 characters, so nothing can be combined.
    expect(out.length, 4);
  });

  test('sectionsAreNeverCombined', () {
    const Recipe r = Recipe(
      's',
      'Two parts',
      steps: <Step>[
        Step('Add the flour.', section: 'Dough'),
        Step('Add the water.', section: 'Dough'),
        Step('Add the sugar.', section: 'Glaze'),
        Step('Add the milk.', section: 'Glaze'),
      ],
    );
    final List<Step> out = Simplifier.simplify(r);
    expect(out.map((Step it) => it.section).toList(), <String>['Dough', 'Glaze']);
    expect(out[0].text, 'Add the flour, then add the water.');
  });

  test('shortenStandardisesWithoutLosingNumbers', () {
    expect(Simplifier.shorten('Then, bake at 350 degrees Fahrenheit for 25 minutes'), 'Bake at 350°F for 25 min.');
    expect(Simplifier.shorten('Now heat the oven to 180 degrees C.'), 'Heat the oven to 180°C.');
    expect(Simplifier.shorten('Be sure to chill for 2 hours.'), 'Chill for 2 hr.');
    expect(Simplifier.shorten('Bake at 375F.'), 'Bake at 375°F.');
    expect(Simplifier.shorten('   '), '');
  });

  /// Review fix: "25 mins. Let cool" used to become "25 min Let cool", running two sentences together.
  test('abbreviationDotThatEndsASentenceIsKept', () {
    expect(Simplifier.shorten('Bake for 25 mins. Let cool on a rack.'), 'Bake for 25 min. Let cool on a rack.');
    expect(Simplifier.shorten('Cook 2 hrs. Serve hot.'), 'Cook 2 hr. Serve hot.');
    expect(Simplifier.shorten('Toast 30 secs. Flip.'), 'Toast 30 sec. Flip.');
    expect(Simplifier.shorten('Chill 1 hr.'), 'Chill 1 hr.');
    // Mid-sentence the dot is still an abbreviation and goes.
    expect(Simplifier.shorten('Bake about 20 min. or until golden.'), 'Bake about 20 min or until golden.');
    const Recipe r = Recipe(
      'c',
      'Cake',
      steps: <Step>[
        Step('Preheat the oven to 350°F.'),
        Step('Mix the flour and sugar.'),
        Step('Bake 30 mins. Cool.'),
        Step('Spread the frosting over the cake.'),
      ],
    );
    final List<Step> out = _assertGoodSimplification(r);
    expect(out.any((Step it) => it.text.contains('30 min. Cool')), isTrue,
        reason: out.map((Step it) => it.text).join(' '));
    expect(out.any((Step it) => it.text.contains('min Cool')), isFalse);
  });

  test('joinChainsTwoShortSentences', () {
    expect(Simplifier.join('Beat in the eggs.', 'Stir in the vanilla.'), 'Beat in the eggs, then stir in the vanilla.');
    // Already chained: kept as a second sentence instead of "..., then ..., then ...".
    expect(
      Simplifier.join('Beat in the eggs, then stir in the vanilla.', 'Add the flour.'),
      'Beat in the eggs, then stir in the vanilla. Add the flour.',
    );
  });
}
