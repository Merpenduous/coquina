// Todd's change (1.0.19): the Filters panel's Course / Diet / Ingredient filters (recipe_search.dart, diet_tags.dart).
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/diet_tags.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:test/test.dart';

void main() {
  late RecipeFinder finder;
  setUp(() => finder = RecipeFinder(RecipeSearchIndex()));

  Ingredient ing(String name) => Ingredient('1 $name', name: name);

  const Recipe pancakes = Recipe(
    'pancakes',
    'Pancakes',
    courses: <Course>[Course.breakfast],
    tags: <String>['gluten free', 'Quick'],
    ingredients: <Ingredient>[Ingredient('2 Large Eggs', name: 'Large Eggs'), Ingredient('1 cup milk', name: 'milk')],
  );
  final Recipe salad = Recipe(
    'salad',
    'Tomato Salad',
    courses: const <Course>[Course.lunch],
    tags: const <String>['Vegan', 'GLUTENFREE', 'Keto'],
    ingredients: <Ingredient>[ing('ripe tomatoes'), ing('olive oil'), ing('water')],
  );
  final Recipe stew = Recipe(
    'stew',
    'Beef Stew',
    courses: const <Course>[Course.dinner],
    tags: const <String>['Winter'],
    favorite: true,
    ingredients: <Ingredient>[ing('beef'), ing('tomato'), ing('egg')],
  );
  // Plainly vegan by its ingredients, but not tagged: the Diet filter must not guess.
  final Recipe untagged = Recipe(
    'beans',
    'Rice and Beans',
    courses: const <Course>[Course.dinner],
    ingredients: <Ingredient>[ing('rice'), ing('black beans')],
  );
  late List<Recipe> box;
  setUp(() => box = <Recipe>[pancakes, salad, stew, untagged]);

  List<String> ids(Iterable<RecipeFilter> f, [String text = '']) =>
      finder.find(box, RecipeSearchQuery(text: text, filters: f.toSet())).visible.map((Recipe r) => r.id).toList();

  group('diet tags', () {
    test('spellings are one diet: case, hyphen, space, underscore', () {
      for (final String s in <String>['Gluten-free', 'gluten free', 'GLUTENFREE', 'Gluten_Free', ' gluten - free ']) {
        expect(DietTags.key(s), 'glutenfree', reason: s);
      }
      expect(RecipeFilter.diet('gluten free'), RecipeFilter.diet('Gluten-free'));
      expect(RecipeFilter.diet('Vegan') == RecipeFilter.diet('Vegetarian'), isFalse);
    });

    test('a diet matches only recipes tagged with it, never by ingredients', () {
      expect(ids(<RecipeFilter>[RecipeFilter.diet('Gluten-free')]), <String>['pancakes', 'salad']);
      expect(ids(<RecipeFilter>[RecipeFilter.diet('Vegan')]), <String>['salad']);
      expect(ids(<RecipeFilter>[RecipeFilter.diet('Dairy-free')]), <String>[]);
      expect(ids(<RecipeFilter>[RecipeFilter.diet('Vegetarian')]), <String>[], reason: 'beans are not tagged');
    });

    test('diet-like tags', () {
      for (final String t in <String>['Keto', 'nut-free', 'Egg Free', 'Low-carb', 'paleo', 'Whole30', 'Vegetarian']) {
        expect(DietTags.isDiet(t), isTrue, reason: t);
      }
      for (final String t in <String>['Winter', 'Quick', 'Italian', 'free', 'Dinner', '']) {
        expect(DietTags.isDiet(t), isFalse, reason: t);
      }
    });

    test('toggle adds once and removes every spelling, leaving other tags alone', () {
      expect(DietTags.toggle(<String>['Quick'], 'Vegan'), <String>['Quick', 'Vegan']);
      expect(DietTags.toggle(<String>['gluten free', 'Quick', 'Gluten-Free'], 'Gluten-free'), <String>['Quick']);
      expect(DietTags.has(<String>['dairy free'], 'Dairy-free'), isTrue);
    });

    test('diet chips: built-in first, then the box\'s other diet tags; a diet tag is not also a tag chip', () {
      final RecipeSearchResult r = finder.find(box, RecipeSearchQuery(filters: <RecipeFilter>{RecipeFilter.diet('vegan')}));
      expect(r.dietChips.map((FilterChipUi c) => '${c.label}:${c.selected}').toList(), <String>[
        'Gluten-free:false',
        'Dairy-free:false',
        'Vegetarian:false',
        'Vegan:true',
        'Sugar-free:false',
        'Low-carb:false',
        'Keto:false',
      ]);
      final List<String> tagChips = <String>[
        for (final FilterChipUi c in r.chips)
          if (c.filter is RecipeFilterTag) c.label,
      ];
      expect(tagChips, <String>['Quick', 'Winter']);
    });
  });

  group('ingredients', () {
    test('a recipe matches by the normalised ingredient name', () {
      // "Large Eggs" and "egg" are both "egg"; "ripe tomatoes" and "tomato" are both "tomato".
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient('egg')]), <String>['pancakes', 'stew']);
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient('tomato')]), <String>['salad', 'stew']);
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient(IngredientKeys.keyOf('Black Beans'))]), <String>['beans']);
    });

    test('ingredient chips come from the box, most used first, without water', () {
      final List<String> labels =
          finder.find(box, const RecipeSearchQuery()).ingredientChips.map((FilterChipUi c) => c.label).toList();
      expect(labels.take(2).toList(), <String>['Egg', 'Tomato']);
      expect(labels, containsAll(<String>['Milk', 'Olive oil', 'Beef', 'Rice', 'Black bean']));
      expect(labels.contains('Water'), isFalse);
    });

    test('a picked ingredient the box no longer has still shows, picked', () {
      final RecipeSearchResult r =
          finder.find(box, RecipeSearchQuery(filters: <RecipeFilter>{const RecipeFilter.ingredient('saffron')}));
      expect(r.ingredientChips.last.label, 'Saffron');
      expect(r.ingredientChips.last.selected, isTrue);
      expect(r.visible, isEmpty);
    });
  });

  group('combining', () {
    test('within a kind any will do; across kinds all must hold', () {
      expect(ids(<RecipeFilter>[RecipeFilter.byCourse(Course.breakfast), RecipeFilter.byCourse(Course.lunch)]),
          <String>['pancakes', 'salad']);
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient('beef'), RecipeFilter.ingredient('rice')]),
          <String>['stew', 'beans']);
      expect(ids(<RecipeFilter>[RecipeFilter.diet('Vegan'), RecipeFilter.diet('Keto'), RecipeFilter.diet('gluten-free')]),
          <String>['pancakes', 'salad']);
      // Course AND diet AND ingredient.
      expect(
          ids(<RecipeFilter>[
            RecipeFilter.byCourse(Course.breakfast),
            RecipeFilter.byCourse(Course.lunch),
            RecipeFilter.diet('Gluten-free'),
            RecipeFilter.ingredient('tomato'),
          ]),
          <String>['salad']);
      expect(ids(<RecipeFilter>[RecipeFilter.byCourse(Course.dinner), RecipeFilter.diet('Vegan')]), <String>[]);
      // Favorites still narrows, and the typed search too.
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient('egg'), RecipeFilter.favorites]), <String>['stew']);
      expect(ids(<RecipeFilter>[RecipeFilter.ingredient('egg')], 'pancakes'), <String>['pancakes']);
      // Two tags: either.
      expect(ids(<RecipeFilter>[RecipeFilter.tag('Quick'), RecipeFilter.tag('winter')]), <String>['pancakes', 'stew']);
    });

    test('the count is the number picked', () {
      const RecipeSearchQuery none = RecipeSearchQuery(text: 'soup');
      expect(none.filterCount, 0);
      final RecipeSearchQuery three = none
          .toggle(RecipeFilter.byCourse(Course.lunch))
          .toggle(RecipeFilter.diet('Vegan'))
          .toggle(const RecipeFilter.ingredient('egg'));
      expect(three.filterCount, 3);
      expect(three.toggle(RecipeFilter.diet('vegan')).filterCount, 2, reason: 'another spelling toggles it off');
    });
  });

  test('filters are remembered as wires and read back', () {
    final Set<RecipeFilter> all = <RecipeFilter>{
      RecipeFilter.favorites,
      RecipeFilter.under30,
      RecipeFilter.tag('Winter'),
      RecipeFilter.byCourse(Course.snacks),
      RecipeFilter.diet('Gluten-free'),
      const RecipeFilter.ingredient('roma tomato'),
    };
    final String saved = RecipeFilter.encodeAll(all);
    expect(RecipeFilter.decodeAll(saved), all);
    expect((RecipeFilter.decodeAll(saved).firstWhere((RecipeFilter f) => f is RecipeFilterDiet) as RecipeFilterDiet).name,
        'Gluten-free');
    expect(RecipeFilter.decodeAll('["course:BRUNCH","nonsense","diet:","favorites"]'), <RecipeFilter>{RecipeFilter.favorites});
    expect(RecipeFilter.decodeAll('not json'), isEmpty);
    expect(RecipeFilter.decodeAll(null), isEmpty);
  });
}
