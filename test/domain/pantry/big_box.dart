// Port of domain/src/test/.../pantry/BigBox.kt (a test helper, not a test).
//
// Kotlin `list.random(rnd)` is `list[rnd.nextInt(list.size)]`; with KotlinRandom (a port of kotlin.random's
// XorWowRandom) the generated box is the one the Kotlin tests build.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';

/// Kotlin `Collection.random(random)`.
T pick<T>(List<T> xs, KotlinRandom rnd) => xs[rnd.nextInt(xs.length)];

/// A box like the one that froze 0.2.10: 1000 recipes x 12 ingredients against 120 pantry items. Same every run.
abstract final class BigBox {
  static const List<String> _foods = <String>[
    'chicken breasts', 'chicken thighs', 'ground beef', 'pork shoulder', 'bacon', 'salmon fillets', 'shrimp', 'eggs', 'egg noodles',
    'butter', 'unsalted butter', 'peanut butter', 'buttermilk', 'butternut squash', 'milk', 'whole milk', 'coconut milk', 'heavy cream',
    'sour cream', 'cream cheese', 'ice cream', 'cream of tartar', 'cheddar cheese', 'Parmesan', 'mozzarella', 'yogurt',
    'all-purpose flour', 'bread flour', 'sugar', 'brown sugar', 'powdered sugar', 'baking soda', 'baking powder', 'cornstarch',
    'rolled oats', 'rice', 'pasta', 'spaghetti', 'olive oil', 'extra-virgin olive oil', 'vegetable oil', 'sesame oil', 'honey',
    'maple syrup', 'soy sauce', 'vinegar', 'rice vinegar', 'chicken stock', 'chicken broth', 'beef broth', 'tomatoes',
    'Roma tomatoes', 'cherry tomatoes', 'tomato paste', 'tomato sauce', 'onions', 'yellow onion', 'red onion', 'green onions',
    'garlic', 'cloves garlic', 'garlic powder', 'garlic salt', 'onion powder', 'carrots', 'celery', 'celery salt', 'potatoes',
    'sweet potatoes', 'bell pepper', 'red bell pepper', 'jalapeño pepper', 'jalapenos', 'cayenne pepper', 'cayenne', 'poblano peppers',
    'red pepper flakes', 'black pepper', 'freshly ground black pepper', 'pepper', 'salt', 'kosher salt', 'sea salt',
    'salt and pepper', 'salt & pepper', 'cinnamon', 'ground cinnamon', 'cumin', 'paprika', 'smoked paprika', 'chili powder',
    'nutmeg', 'cloves', 'ginger', 'fresh ginger', 'turmeric', 'oregano', 'dried oregano', 'basil', 'fresh basil', 'thyme',
    'rosemary', 'bay leaves', 'parsley', 'cilantro', 'dill', 'mint', 'lemon juice', 'lemons', 'lemon pepper', 'limes', 'vanilla',
    'vanilla extract', 'almond extract', 'almonds', 'almond milk', 'walnuts', 'pecans', 'chocolate chips', 'cocoa powder',
    'cocoa butter', 'water', 'warm water', 'ice', 'ice water', 'hot water', 'mushrooms', 'spinach', 'kale', 'zucchini',
    'broccoli', 'cabbage', 'lettuce', 'cucumber', 'avocado', 'black beans', 'chickpeas', 'lentils', 'mustard', 'Dijon mustard',
    'mayonnaise', 'ketchup', 'Worcestershire sauce', 'hot sauce', 'white wine', 'butter or margarine', 'raisins', 'apples',
    'bananas', 'blueberries', 'strawberries', 'peaches', 'cherries', 'tortillas', 'bread crumbs', 'gnocchi', 'molasses',
  ];
  static const List<String> _before = <String>[
    '', '', '', '', 'large ', 'fresh ', 'finely chopped ', 'organic ', 'ripe ', 'cold ', '(8 oz) ', "Trader Joe's ", '1/2-inch ',
  ];
  static const List<String> _after = <String>[
    '', '', '', '', ', chopped', ', divided', ' (optional)', ', softened', ' to taste', ', at room temperature', ' (about 2 cups)',
    ' for serving', ', plus more as needed', ' - peeled',
  ];

  static String name(KotlinRandom rnd) => '${pick(_before, rnd)}${pick(_foods, rnd)}${pick(_after, rnd)}';

  static List<Recipe> recipes({int count = 1000, int perRecipe = 12, int seed = 11}) {
    final KotlinRandom rnd = KotlinRandom(seed);
    return <Recipe>[
      for (int i = 0; i < count; i++)
        Recipe(
          'r$i',
          'Recipe $i',
          ingredients: <Ingredient>[
            for (int j = 0; j < perRecipe; j++)
              if (name(rnd) case final String n) Ingredient('1 cup $n', name: n),
          ],
        ),
    ];
  }

  static List<PantryItem> pantry({int count = 120, int seed = 7}) {
    final KotlinRandom rnd = KotlinRandom(seed);
    final List<String> starter = <String>[
      ...SpiceStarter.herbs,
      ...SpiceStarter.spices,
      ...SpiceStarter.basics,
      ...SpiceStarter.blends,
      ...SpiceStarter.staples,
      ...SpiceStarter.fridge,
    ];
    final List<PantryLevel> notOut = PantryLevel.values.where((PantryLevel it) => it != PantryLevel.out).toList();
    final List<String> names =
        distinctBy(<String>[...starter, ..._foods], (String it) => it.kotlinLowercase()).take(count).toList();
    return <PantryItem>[
      for (int i = 0; i < names.length; i++)
        PantryItem('p$i', names[i], level: rnd.nextInt(10) == 0 ? PantryLevel.out : pick(notOut, rnd)),
    ];
  }
}
