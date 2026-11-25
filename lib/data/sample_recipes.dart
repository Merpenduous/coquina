// Port of core/data/SampleRecipes.kt and core/data/SamplePhotos.kt.
import 'package:meta/meta.dart';

import '../domain/model/models.dart';
import '../domain/parse/parsing.dart';

/// Four sample recipes so a signed-out first launch looks alive. Written for this app (not copied from any site). The
/// three starters carry bundled Pexels stock photos ([SamplePhotos]); the biscuits still show a letter tile.
abstract final class SampleRecipes {
  /// The samples' fixed, very old write time (epoch millis 1): any real edit or delete of a sample in the cloud is
  /// newer and wins the per-field merge, and a fresh phone seeding them again never overwrites the account's copy.
  static const int sampleTimestamp = 1;

  static List<Recipe> all() => <Recipe>[_soup(), _shakshuka(), _bananaBread(), _biscuits()];

  /// The three the first-run flow seeds ("Here are 3 recipes to get you started"): a soup, a breakfast, a bake.
  static List<Recipe> starters() => <Recipe>[_soup(), _shakshuka(), _bananaBread()];

  static Recipe _build(
    String id,
    String title,
    String description, {
    required int prep,
    required int cook,
    required int? servings,
    required String? yieldText,
    required List<String> tags,
    required List<String> ingredients,
    required List<String> steps,
    int? rating,
    bool favorite = false,
    String? photo,
  }) {
    final List<Ingredient> ings = <Ingredient>[for (final String it in ingredients) IngredientParser.parse(it)];
    return Recipe(
      id,
      title,
      description: description,
      prepMinutes: prep,
      cookMinutes: cook,
      totalMinutes: prep + cook,
      servings: servings,
      yieldText: yieldText,
      ingredients: ings,
      steps: StepLinker.link(ings, <Step>[for (final String it in steps) Step(it)]),
      tags: tags,
      rating: rating,
      favorite: favorite,
      photo: photo,
      createdAt: sampleTimestamp,
      updatedAt: sampleTimestamp,
    );
  }

  static Recipe _soup() => _build(
        'sample-tomato-soup',
        'Roasted Tomato Basil Soup',
        'Sheet-pan roasted tomatoes blended into a silky soup. Better the next day.',
        prep: 15,
        cook: 40,
        servings: 4,
        yieldText: null,
        tags: <String>['Soups', 'Weeknight', 'Vegetarian'],
        rating: 5,
        favorite: true,
        photo: SamplePhotos.uri('sample_tomato_soup'),
        ingredients: <String>[
          '3 lb ripe tomatoes, halved',
          '6 cloves garlic, peeled',
          '3 tbsp olive oil',
          '1 yellow onion, chopped',
          '1 tsp kosher salt',
          '½ tsp black pepper',
          '2 cups vegetable stock',
          '½ cup heavy cream',
          '1 cup fresh basil leaves',
        ],
        steps: <String>[
          'Heat the oven to 425°F. Spread the tomatoes, garlic and onion on a sheet pan, drizzle with the olive oil and season with the salt and pepper.',
          'Roast for 35 minutes, until the tomatoes collapse and their edges start to char.',
          'Tip everything into a pot with the vegetable stock and simmer for 5 minutes.',
          'Add the basil and blend until smooth.',
          'Stir in the heavy cream, taste for salt and serve hot.',
        ],
      );

  static Recipe _shakshuka() => _build(
        'sample-shakshuka',
        'Weekend Shakshuka',
        'Eggs poached in a spiced tomato and pepper sauce. One pan, lots of bread.',
        prep: 10,
        cook: 25,
        servings: 4,
        yieldText: null,
        tags: <String>['Breakfast', 'Under 30', 'Vegetarian'],
        rating: 4,
        photo: SamplePhotos.uri('sample_shakshuka'),
        ingredients: <String>[
          '2 tbsp olive oil',
          '1 onion, thinly sliced',
          '1 red bell pepper, sliced',
          '3 cloves garlic, minced',
          '1 tsp cumin',
          '1 tsp paprika',
          '¼ tsp red pepper flakes',
          '1 (28 oz) can crushed tomatoes',
          '6 eggs',
          'Kosher salt, to taste',
          'Chopped parsley, for serving',
        ],
        steps: <String>[
          'Heat the olive oil in a large skillet over medium heat. Cook the onion and bell pepper for 8 minutes, until soft.',
          'Stir in the garlic, cumin, paprika and red pepper flakes and cook for 1 minute.',
          'Pour in the crushed tomatoes, season with salt and simmer for 10 minutes, until thick.',
          'Make six wells in the sauce and crack an egg into each. Cover and cook for 6 to 8 minutes, until the whites are set.',
          'Scatter with parsley and serve from the pan.',
        ],
      );

  static Recipe _bananaBread() => _build(
        'sample-banana-bread',
        'Brown Butter Banana Bread',
        'Nutty brown butter and very ripe bananas. Slices cleanly once cool.',
        prep: 20,
        cook: 55,
        servings: 10,
        yieldText: null,
        tags: <String>['Baking', 'Dessert'],
        rating: 5,
        photo: SamplePhotos.uri('sample_banana_bread'),
        ingredients: <String>[
          '½ cup unsalted butter',
          '3 very ripe bananas, mashed',
          '¾ cup brown sugar',
          '2 eggs',
          '1 tsp vanilla extract',
          '1 ¾ cups all-purpose flour',
          '1 tsp baking soda',
          '½ tsp kosher salt',
          '½ tsp cinnamon',
        ],
        steps: <String>[
          'Heat the oven to 350°F and grease a 9 x 5 inch loaf pan.',
          'Melt the butter in a small pan and cook for 4 minutes, swirling, until it smells nutty and turns golden. Let it cool for 10 minutes.',
          'Whisk the bananas, brown sugar, eggs and vanilla into the brown butter.',
          'In another bowl, whisk the flour, baking soda, salt and cinnamon.',
          'Stir the flour mixture into the banana mixture until just combined.',
          'Scrape into the pan and bake for 55 minutes, until a skewer comes out clean.',
          'Cool in the pan for 15 minutes, then turn out onto a rack.',
        ],
      );

  static Recipe _biscuits() => _build(
        'sample-biscuits',
        'Buttermilk Biscuits',
        'Tall, flaky biscuits from cold butter and a quick fold.',
        prep: 15,
        cook: 15,
        servings: null,
        yieldText: 'Makes 12',
        tags: <String>['Baking', 'Breakfast', 'Under 30'],
        ingredients: <String>[
          '2 ½ cups all-purpose flour',
          '1 tbsp baking powder',
          '½ tsp baking soda',
          '1 tsp kosher salt',
          '1 tbsp sugar',
          '½ cup cold unsalted butter, cubed',
          '1 cup cold buttermilk',
        ],
        steps: <String>[
          'Heat the oven to 450°F and line a baking sheet.',
          'Whisk the flour, baking powder, baking soda, salt and sugar in a large bowl.',
          'Rub in the butter until it looks like coarse crumbs with a few pea-sized pieces.',
          'Stir in the buttermilk until a shaggy dough forms.',
          'Pat the dough out, fold it in half three times, then pat to 1 inch thick and cut 12 biscuits.',
          'Bake for 13 to 15 minutes, until tall and golden.',
        ],
      );
}

/// Kotlin `SamplePhotos.Credit`.
@immutable
final class SamplePhotoCredit {
  const SamplePhotoCredit(this.photographer, this.site, this.pageUrl);

  final String photographer;
  final String site;
  final String pageUrl;

  /// The line shown on the recipe detail.
  String get line => 'Photo: $photographer on $site';

  @override
  bool operator ==(Object other) =>
      other is SamplePhotoCredit && other.photographer == photographer && other.site == site && other.pageUrl == pageUrl;

  @override
  int get hashCode => Object.hash(photographer, site, pageUrl);
}

/// Bundled stock photos for the first-run sample recipes. A sample's `Recipe.photo` stores the stable, name-based
/// URI `android.resource://digital.bluegrass.coquina/drawable/<name>` (also synced to Firestore and to iPhones), and
/// it is matched on its `/drawable/<name>` tail, so the `.dev` build and other phones resolve it too. Flutter maps the
/// name to a bundled asset ([assetFor]): the Kotlin app's own WebP drawables, copied byte for byte into assets/samples.
abstract final class SamplePhotos {
  static const String uriPrefix = 'android.resource://digital.bluegrass.coquina/drawable/';

  static const Map<String, SamplePhotoCredit> _entries = <String, SamplePhotoCredit>{
    'sample_tomato_soup': SamplePhotoCredit(
        'Sacha Moreau', 'Pexels', 'https://www.pexels.com/photo/a-creamy-tomato-soup-17302314/'),
    'sample_shakshuka': SamplePhotoCredit('Abdus Salam', 'Pexels',
        'https://www.pexels.com/photo/delicious-shakshuka-with-fresh-salad-and-bread-28581598/'),
    'sample_banana_bread': SamplePhotoCredit(
        'Polina Tankilevitch', 'Pexels', 'https://www.pexels.com/photo/brown-bread-on-white-surface-5419308/'),
  };

  /// The URI to store in `Recipe.photo` for a bundled sample photo.
  static String uri(String name) => uriPrefix + name;

  static String? _nameOf(String? photo) {
    if (photo == null || !photo.startsWith('android.resource://')) return null;
    const String marker = '/drawable/';
    final int i = photo.indexOf(marker);
    if (i < 0) return null;
    final String name = photo.substring(i + marker.length);
    return _entries.containsKey(name) ? name : null;
  }

  /// True when [photo] is one of the bundled sample photos.
  static bool isSample(String? photo) => _nameOf(photo) != null;

  /// The Flutter asset for a bundled sample photo (Kotlin `drawableFor`), or null for anything else.
  static String? assetFor(String? photo) {
    final String? name = _nameOf(photo);
    return name == null ? null : 'assets/samples/$name.webp';
  }

  /// Kotlin `model(photo)`: what an image loads for [photo]: the bundled asset for a sample photo, otherwise [photo]
  /// unchanged (a file path or URL), or null.
  static String? model(String? photo) => assetFor(photo) ?? photo;

  /// Credit for a bundled sample photo, or null.
  static SamplePhotoCredit? creditFor(String? photo) {
    final String? name = _nameOf(photo);
    return name == null ? null : _entries[name];
  }
}
