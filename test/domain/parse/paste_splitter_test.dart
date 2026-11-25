// Port of domain/src/test/.../parse/PasteSplitterTest.kt (7 tests).
//
// Kotlin's raw strings use `.trimIndent()`; these Dart strings are written already de-indented, with the same lines.
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

const String _withHeadings = '''Jump to Recipe
Print
Grandma's Tomato Soup
A cozy weeknight soup that tastes like summer.
Prep time: 15 minutes
Cook: 1 hr
Total time 1 hour 15 minutes
Servings: 6

INGREDIENTS:
• 3 lb ripe tomatoes, halved
• 1 onion, chopped
- 6 cloves garlic, peeled
* 2 tbsp olive oil
▢ ½ cup heavy cream
Advertisement
Kosher salt, to taste

Directions
1. Preheat the oven to 400°F and toss the tomatoes, onion and garlic with the olive
oil on a sheet pan.
2) Roast for 35 minutes, until soft and browned at the edges.
Step 3: Blend everything until smooth, then stir in the cream.
Step 4 Season with salt and serve hot.''';

const String _withoutHeadings = '''Buttermilk Biscuits
Makes 12 biscuits
2 cups all-purpose flour
1 tbsp baking powder
1 tsp kosher salt
½ cup cold butter, cubed
¾ cup buttermilk
Whisk the flour, baking powder and salt together in a large bowl.
Cut in the butter until it looks like coarse crumbs.
Stir in the buttermilk until just combined, then pat the dough out and cut into rounds.
Bake at 425°F for 12 to 15 minutes, until golden.''';

void main() {
  test('recipeWithHeadings', () {
    final RecipeDraft d = PasteSplitter.split(_withHeadings);
    expect(d.title, "Grandma's Tomato Soup");
    expect(d.description, 'A cozy weeknight soup that tastes like summer.');
    expect(d.prepMinutes, 15);
    expect(d.cookMinutes, 60);
    expect(d.totalMinutes, 75);
    expect(d.servings, 6);
    expect(d.yieldText, isNull);
    expect(
      d.ingredients,
      <String>[
        '3 lb ripe tomatoes, halved', '1 onion, chopped', '6 cloves garlic, peeled', '2 tbsp olive oil',
        '½ cup heavy cream', 'Kosher salt, to taste',
      ],
    );
    expect(d.steps.length, 4);
    expect(
      d.steps[0],
      'Preheat the oven to 400°F and toss the tomatoes, onion and garlic with the olive oil on a sheet pan.',
    );
    expect(d.steps[1], 'Roast for 35 minutes, until soft and browned at the edges.');
    expect(d.steps[2], 'Blend everything until smooth, then stir in the cream.');
    expect(d.steps[3], 'Season with salt and serve hot.');
  });

  test('recipeWithoutHeadings', () {
    final RecipeDraft d = PasteSplitter.split(_withoutHeadings);
    expect(d.title, 'Buttermilk Biscuits');
    expect(d.servings, isNull);
    expect(d.yieldText, 'Makes 12 biscuits');
    expect(d.ingredients.length, 5);
    expect(d.ingredients.first, '2 cups all-purpose flour');
    expect(d.ingredients.last, '¾ cup buttermilk');
    expect(d.steps.length, 4);
    expect(d.steps.last.startsWith('Bake at 425°F'), isTrue);
  });

  test('servingsAndYieldForms', () {
    expect(PasteSplitter.split('Soup\nServes 4\nIngredients\n1 cup water\nSteps\nBoil it.').servings, 4);
    expect(PasteSplitter.split('Pie\nYield: 8\nIngredients\n1 crust').servings, 8);
    expect(
      PasteSplitter.split('Cookies\nYield: 24 cookies\nIngredients\n1 cup flour').yieldText,
      'Yield: 24 cookies',
    );
  });

  test('headingCaseAndColons', () {
    final RecipeDraft d = PasteSplitter.split('Toast\ningredients:\n1 slice bread\nMETHOD\nToast the bread.');
    expect(d.ingredients, <String>['1 slice bread']);
    expect(d.steps, <String>['Toast the bread.']);
  });

  test('splitLinesStripsBulletsAndNumbers', () {
    final List<String> lines = PasteSplitter.splitLines('''• 1 cup flour
- 2 eggs

* 1 tsp salt
▢ 1 cup milk
1. Whisk everything together in a large bowl until it is
completely smooth and lump free.
2) Rest 10 minutes.
Step 3: Cook in a hot pan.''');
    expect(
      lines,
      <String>[
        '1 cup flour', '2 eggs', '1 tsp salt', '1 cup milk',
        'Whisk everything together in a large bowl until it is completely smooth and lump free.',
        'Rest 10 minutes.', 'Cook in a hot pan.',
      ],
    );
  });

  test('shortLowercaseLinesAreNotJoined', () {
    expect(PasteSplitter.splitLines('1 cup flour\nsalt'), <String>['1 cup flour', 'salt']);
    expect(PasteSplitter.splitLines('1.5 cups milk'), <String>['1.5 cups milk']);
  });

  test('emptyInput', () {
    final RecipeDraft d = PasteSplitter.split('  \n\n ');
    expect(d.title, '');
    expect(d.ingredients.isEmpty, isTrue);
  });
}
