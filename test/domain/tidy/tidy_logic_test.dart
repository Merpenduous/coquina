// Port of domain/tidy/TidyLogicTest.kt: all 22 tests, same names, inputs and expected values. The two `photos...`
// tests also live in test/domain/recipe_photos_test.dart and the two `numbers...` tests in recipe_text_guard_test.dart
// (ported earlier with their packages); they are repeated here so this class is complete on its own.
import 'dart:io';

import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/recipe_photos.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/domain/tidy/duplicates.dart';
import 'package:coquina/domain/tidy/organize.dart';
import 'package:coquina/domain/tidy/pantry_tidy.dart';
import 'package:coquina/domain/tidy/recipe_text_guard.dart';
import 'package:test/test.dart';

Recipe recipe(String id, String title, List<String> lines, {List<String> steps = const <String>['Cook it.']}) => Recipe(
      id,
      title,
      ingredients: <Ingredient>[for (final String it in lines) IngredientParser.parse(it)],
      steps: <Step>[for (final String it in steps) Step(it)],
    );

/// Kotlin `File.createTempFile("photo", ".jpg").apply { writeBytes(byteArrayOf(1)); deleteOnExit() }`.
File tempPhoto() {
  final Directory dir = Directory.systemTemp.createTempSync('coquina-tidy');
  addTearDown(() => dir.deleteSync(recursive: true));
  return File('${dir.path}${Platform.pathSeparator}photo.jpg')..writeAsBytesSync(<int>[1]);
}

void main() {
  test('mergingKeepsARealLinkAndTheOtherAppsId', () {
    String? merged(List<String?> urls) => DuplicateFinder.merge(
          Recipe('a', 'A', sourceUrl: urls[0]),
          <Recipe>[for (int i = 1; i < urls.length; i++) Recipe('b${i - 1}', 'A', sourceUrl: urls[i])],
        ).sourceUrl;
    expect(merged(<String?>['coquina-import:paprika.1', 'https://x.org/p']), 'https://x.org/p#coquina-import=paprika.1');
    expect(merged(<String?>['recipekeeper:1', null, 'https://x.org/p#coquina-import=paprika.2']),
        'https://x.org/p#recipekeeper=1&coquina-import=paprika.2');
    expect(merged(<String?>['coquina-import:paprika.1', ' ']), 'coquina-import:paprika.1');
    expect(merged(<String?>['https://x.org/p', 'coquina-import:paprika.1']), 'https://x.org/p');
  });

  // ---- organize ----

  final List<Recipe> two = <Recipe>[
    recipe('a', 'Chili', <String>['1 lb beef']),
    recipe('b', 'Pancakes', <String>['2 eggs']),
  ];

  String entry(String id, {String courses = '"Dinner"', String tags = '"Quick"', String cuisine = ''}) =>
      '{"id":"$id","courses":[$courses],"tags":[$tags],"cuisine":"$cuisine"}';

  String reply(List<String> e) => '{"recipes":[${e.join(',')}]}';

  test('organize_payloadFitsAndUsesShortIds', () {
    final List<Recipe> long = <Recipe>[
      for (int it = 1; it <= 20; it++)
        recipe('uuid-$it', 'T' * 300, <String>[for (int i = 0; i < 60; i++) '$i cups ${'x' * 60}'])
            .copyWith(tags: List<String>.filled(40, 't' * 60)),
    ];
    final String p = OrganizeLogic.payload(long);
    expect(p.length <= OrganizeLogic.maxPayloadChars, isTrue);
    expect(p.contains('"id":"20"') && !p.contains('uuid'), isTrue);
    expect(p.contains('"courses":["Breakfast","Lunch","Dinner","Snacks"]'), isTrue);
  });

  test('organize_usesPerTwenty', () {
    expect(<int>[0, 1, 20, 21, 41].map(OrganizeLogic.usesFor).toList(), <int>[0, 1, 1, 2, 3]);
  });

  test('organize_mapsBackAndOnlyAdds', () {
    final AiAnswerOk<List<OrganizeSuggestion>> ok = OrganizeLogic.parse(
      two,
      reply(<String>[entry('2', courses: '"Breakfast"', tags: '"Sweet"', cuisine: 'American'), entry('1')]),
    ) as AiAnswerOk<List<OrganizeSuggestion>>;
    expect(ok.value.map((OrganizeSuggestion it) => it.recipeId).toList(), <String>['a', 'b']);
    final Recipe had = two[1].copyWith(courses: <Course>[Course.lunch], tags: <String>['sweet', 'Family']);
    final Recipe added = OrganizeLogic.apply(had, ok.value[1], false);
    expect(added.courses, <Course>[Course.breakfast, Course.lunch]);
    expect(added.tags, <String>['sweet', 'Family', 'American']);
    final Recipe replaced = OrganizeLogic.apply(had, ok.value[1], true);
    expect(replaced.courses, <Course>[Course.breakfast]);
    expect(replaced.tags, <String>['Sweet', 'American']);
    // An empty suggestion never wipes anything, even with replace on.
    expect(OrganizeLogic.apply(had, const OrganizeSuggestion('b', <Course>[], <String>[], ''), true), had);
  });

  test('organize_refusals', () {
    void refused(String text) =>
        expect(OrganizeLogic.parse(two, text), isA<AiAnswerRefused>(), reason: text);
    refused(reply(<String>[entry('1'), entry('9')]));
    refused(reply(<String>[entry('1'), entry('1')]));
    refused(reply(<String>[entry('1')]));
    refused(reply(<String>[entry('1'), entry('2', courses: '"Brunch"')]));
    refused(reply(<String>[entry('1'), entry('2', tags: '"Vegan"')]));
    refused('not json');
    expect(OrganizeLogic.parse(two, '{"stub":true,"recipes":[]}'), AiAnswer.stub);
  });

  // ---- clean up ----

  final Recipe messy = recipe(
    'm',
    'choclate CAKE',
    <String>['1/2 c. flour', '2 1/4 tsp salt', '1 tsp baking soda'],
    steps: <String>['1. Mix.<br>', 'Bake at 350 degrees F for 25 to 30 min.'],
  );

  AiAnswer<CleanedText> clean({
    String title = 'Chocolate Cake',
    List<String> ing = const <String>['½ cup flour', '2¼ tsp salt', '1 tsp baking soda'],
    List<String> steps = const <String>['Mix.', 'Bake at 350°F for 25 to 30 minutes.'],
  }) =>
      CleanUpLogic.check(messy, CleanedText(title, ing, steps, const <String>['Fixed spelling.']));

  test('cleanUp_acceptsAndApplies', () {
    final AiAnswerOk<CleanedText> ok = clean() as AiAnswerOk<CleanedText>;
    final Recipe out = CleanUpLogic.apply(messy.copyWith(photo: 'p', rating: 4), ok.value);
    expect(out.ingredients[0].raw, '½ cup flour');
    expect(out.ingredients[0].amount!.min, closeTo(0.5, 1e-9));
    expect(out.ingredients[0].name, 'flour');
    expect(out.photo, 'p');
    expect(out.rating, 4);
    expect(out.ingredients[2], messy.ingredients[2]);
    expect(CleanUpLogic.diff(messy, ok.value).length, 5);
  });

  test('cleanUp_refusesAnyLostOrChangedNumberOrLine', () {
    expect(clean(ing: <String>['½ cup flour', '2 tsp salt', '1 tsp baking soda']), isA<AiAnswerRefused>());
    expect(clean(ing: <String>['½ cup flour', '2¼ tsp salt']), isA<AiAnswerRefused>());
    expect(clean(ing: <String>['½ cup flour', '2¼ tbsp salt', '1 tsp baking soda']), isA<AiAnswerRefused>());
    expect(clean(steps: <String>['Mix.', 'Bake at 350°C for 25 to 30 min.']), isA<AiAnswerRefused>());
    expect(clean(steps: <String>['Mix.', 'Bake at 350°F for 25 min.']), isA<AiAnswerRefused>());
    expect(clean(steps: <String>['Mix.', '']), isA<AiAnswerRefused>());
    expect(clean(title: 'Vegan Chocolate Cake'), isA<AiAnswerRefused>());
    expect(clean(title: ''), isA<AiAnswerRefused>());
    expect(CleanUpLogic.parse(messy, '{"stub":true,"title":"","ingredients":[],"steps":[],"changes":[]}'),
        isA<AiAnswerStub>());
  });

  /// A numberless change of food ("baking soda" -> "baking powder") keeps the original line.
  test('cleanUp_ingredientFoodsNeverChange', () {
    final AiAnswerOk<CleanedText> ok =
        clean(ing: <String>['½ cup flour', '2¼ tsp salt and pepper', '1 tsp baking powder']) as AiAnswerOk<CleanedText>;
    expect(ok.value.ingredients, <String>['½ cup flour', '2 1/4 tsp salt', '1 tsp baking soda']);
    expect(CleanUpLogic.sameFood('1 cup unsalted butter', '1 cup salted butter'), isFalse);
    expect(CleanUpLogic.sameFood('2 tabelspoons choc chips, choped', '2 tablespoons chocolate chips, chopped'), isTrue);
  });

  test('cleanUp_differentFoodsAreNeverASpellingFix', () {
    for (final (String a, String b) in <(String, String)>[
      ('1 cup peas', '1 cup peanuts'), ('1 egg', '1 eggplant'), ('1 cup butter', '1 cup buttermilk'), //
      ('1 cup corn', '1 cup cornstarch'), ('corn', 'coriander'), ('crab', 'cranberry'), ('nuts', 'nutmeg'),
      ('butter or oil', 'butter and oil'), ('1 cup butter', '1 cup batter'),
      ('1 tsp salt plus 2 tbsp sugar', '1 tsp sugar plus 2 tbsp salt'), ('1 cup pine nuts', '1 cup nuts'),
      ('pepper', 'pepperoni'),
    ]) {
      expect(CleanUpLogic.sameFood(a, b), isFalse, reason: '$a -> $b');
    }
    for (final (String a, String b) in <(String, String)>[
      ('1 pkg choc chips', '1 package chocolate chips'), ('two eggs', '2 eggs'), //
      ('1 lg onion, choped', '1 large onion, chopped'), ('salt & pepper', 'Salt and pepper'),
      ('1 c. brocolli', '1 cup broccoli'),
    ]) {
      expect(CleanUpLogic.sameFood(a, b), isTrue, reason: '$a -> $b');
    }
  });

  /// A step that would say something else keeps its original text.
  test('cleanUp_stepsKeepTheirMeaning', () {
    const Set<String> foods = <String>{'sugar', 'flour'};
    for (final (String a, String b) in <(String, String)>[
      ('Do not eat raw chicken.', 'Eat raw chicken.'), ('Simmer on low 20 minutes', 'Boil on high 20 minutes'), //
      ('1 cup sugar and 2 cups flour', '1 cup flour and 2 cups sugar'), ('Cook until no longer pink.', 'Cook until pink.'),
      ('Mix the sugar and flour well.', 'Mix the flour well.'), ("Don't cover.", 'Cover.'),
      ('Bake the cake until set, then cool on a rack.', 'Bake until.'), ('Mix well.', 'Mix well with butter.'),
    ]) {
      expect(CleanUpLogic.sameStep(a, b, foods), isFalse, reason: '$a -> $b');
    }
    for (final (String a, String b) in <(String, String)>[
      ('mix teh flour<br>', 'Mix the flour.'), ('Cook on med heat till browned', 'Cook on medium heat until browned.'), //
      ('dont stir', "Don't stir."),
      ('Mix the sugar and flour together well. Subscribe today!', 'Mix the sugar and flour together well.'),
    ]) {
      expect(CleanUpLogic.sameStep(a, b, foods), isTrue, reason: '$a -> $b');
    }
    final AiAnswerOk<CleanedText> ok =
        clean(steps: <String>['Mix.', 'Broil at 350°F for 25 to 30 min.']) as AiAnswerOk<CleanedText>;
    expect(ok.value.steps[1], 'Bake at 350 degrees F for 25 to 30 min.');
    // The model's own list may describe the line that was not kept, so it is not shown.
    expect(ok.value.changes.isEmpty, isTrue);
  });

  test('cleanUp_dropsASimplifiedVersionOfStepsThatChanged', () {
    final Recipe r = messy.copyWith(simplifiedSteps: <Step>[const Step('Short.')]);
    expect(CleanUpLogic.apply(r, (clean() as AiAnswerOk<CleanedText>).value).simplifiedSteps, isNull);
    final CleanedText same =
        CleanedText('Cake', CleanUpLogic.ingredientLines(r), CleanUpLogic.stepLines(r), const <String>[]);
    expect(CleanUpLogic.apply(r, same).simplifiedSteps, r.simplifiedSteps);
  });

  test('organize_replaceKeepsTagsThatWereNeverSent', () {
    final Recipe many = two[0].copyWith(tags: <String>[for (int it = 1; it <= 14; it++) 'Tag $it']);
    final OrganizeSuggestion s =
        (OrganizeLogic.parse(<Recipe>[many], reply(<String>[entry('1')])) as AiAnswerOk<List<OrganizeSuggestion>>)
            .value
            .single;
    expect(OrganizeLogic.apply(many, s, true).tags, <String>['Quick', 'Tag 13', 'Tag 14']);
  });

  /// Same pairs as functions/test/model.test.js.
  test('numbers_unitsAnywhereInTheLine', () {
    for (final (String a, String b) in <(String, String)>[
      ('1 heaping tablespoon salt', '1 heaping teaspoon salt'), ('2 level tsp baking soda', '2 level tbsp baking soda'),
      ('1 scant cup', '1 scant quart'), ('Cook 5 more minutes', 'Cook 5 more hours'), ('20 (minutes)', '20 (hours)'),
      ('350 (F)', '350 (C)'), ('165 internal degrees F', '165 internal degrees C'), ('350\u02DAF', '350\u02DAC'),
      ('350 degrees Farenheit', '350 degrees Celcius'), ('Simmer ninety minutes', 'Simmer nineteen minutes'),
      ('one third cup', 'one eighth cup'), ('two thirds of the batter', 'two of the batter'),
      ('a third cup', 'a fourth cup'), ('a dozen eggs', 'eggs'),
    ]) {
      expect(RecipeNumbers.same(a, b), isFalse, reason: '$a -> $b');
    }
    for (final (String a, String b) in <(String, String)>[
      ('350\u02DAF', '350°F'), ('350 degrees Farenheit', '350°F'), ('two thirds cup', '⅔ cup'), ('a dozen eggs', '12 eggs'),
      ('1 heaping tbsp. salt', '1 heaping tablespoon salt'), ('2 heaping tabelspoons', '2 heaping tablespoons'),
      ("don't overmix, 2 min.", "Don't overmix, 2 minutes."), ('pour into 9 in pan', 'Pour into 9-inch pan'),
      ('bake at 180 c for 20 mins', 'Bake at 180°C for 20 minutes'),
    ]) {
      expect(RecipeNumbers.same(a, b), isTrue, reason: '$a -> $b');
    }
  });

  test('numbers_equalInValue', () {
    expect(RecipeNumbers.same('1/2 c. flour', '½ cup flour'), isTrue);
    expect(RecipeNumbers.same('0.5 cup', '½ cup'), isTrue);
    expect(RecipeNumbers.same('1 1/2 cups', '1½ cups'), isTrue);
    expect(RecipeNumbers.same('&frac12; cup', '½ cup'), isTrue);
    expect(RecipeNumbers.same('<p style="x:1">2 eggs</p>', '2 eggs'), isTrue);
    expect(RecipeNumbers.same('1 egg', '2 eggs'), isFalse);
    expect(RecipeNumbers.same('1 tsp', '1 tbsp'), isFalse);
    expect(RecipeNumbers.same('350 degrees', '350°F'), isFalse);
  });

  // ---- duplicates ----

  test('duplicates_threeReasonsAndNotDuplicates', () {
    final List<Recipe> box = <Recipe>[
      recipe('1', 'Chili', <String>['1 lb beef']).copyWith(sourceUrl: 'https://www.a.com/chili'),
      recipe('2', 'Best Chili Ever', <String>['9 beans']).copyWith(sourceUrl: 'http://a.com/chili/#x'),
      recipe('3', 'Banana Bread', <String>['2 bananas', '2 cups flour', '1 egg']),
      recipe('4', 'banana bread!', <String>['1 lemon']),
      recipe('5', 'Easy Tomato Soup', <String>['4 tomatoes', '1 onion', '1 cup cream']),
      recipe('6', 'Tomato Soup', <String>['tomatoes', 'onion', 'cream']),
      recipe('7', 'Plain Toast', <String>['1 slice bread']).copyWith(sourceUrl: 'https://a.com/'),
      recipe('8', 'Lemon Water', <String>['1 lemon']).copyWith(sourceUrl: 'https://a.com'),
    ];
    final List<DuplicateGroup> groups = DuplicateFinder.groups(box);
    expect(
      <String, DuplicateMatchReason>{for (final DuplicateGroup it in groups) it.key: it.reason},
      <String, DuplicateMatchReason>{
        '1|2': DuplicateMatchReason.sameSourceUrl,
        '3|4': DuplicateMatchReason.sameTitle,
        '5|6': DuplicateMatchReason.similarTitleAndIngredients,
      },
    );
    expect(groups.firstWhere((DuplicateGroup it) => it.key == '3|4').recipes.first.id, '3');
    expect(DuplicateFinder.groups(box, notDuplicates: <String>{DuplicateFinder.pairKey('4', '3')}).length, 2);
  });

  test('duplicates_queryPagesAreDifferentRecipes', () {
    final Recipe a = recipe('1', 'Soup', <String>['1 leek']).copyWith(sourceUrl: 'https://a.com/r?id=1');
    final Recipe b = recipe('2', 'Cake', <String>['1 egg']).copyWith(sourceUrl: 'https://a.com/r?id=2');
    expect(DuplicateFinder.groups(<Recipe>[a, b]).isEmpty, isTrue);
  });

  test('duplicates_mergeKeepsEverythingPersonal', () {
    final File real = tempPhoto();
    final Recipe keep = recipe('1', 'Chili', <String>['1 lb beef']).copyWith(
        photo: '/gone/x.jpg', tags: <String>['Spicy'], courses: <Course>[Course.dinner], notes: 'Mine', cookedCount: 1,
        createdAt: 9);
    final Recipe other = recipe('2', 'Chili', <String>['1 can beans']).copyWith(
        photo: real.path, tags: <String>['spicy', 'Beans'], courses: <Course>[Course.lunch], favorite: true, rating: 5,
        notes: 'Theirs', cookedCount: 2, createdAt: 4);
    final Recipe m = DuplicateFinder.merge(keep, <Recipe>[other]);
    expect(m.ingredients, keep.ingredients);
    expect(m.tags, <String>['Spicy', 'Beans']);
    expect(m.courses, <Course>[Course.lunch, Course.dinner]);
    expect(m.favorite, isTrue);
    expect(m.rating, 5);
    expect(m.notes, 'Mine\n\nTheirs');
    expect(m.photo, real.path);
    expect(m.cookedCount, 3);
    expect(m.createdAt, 4);
  });

  // ---- pantry ----

  PantryItem item(String id, String name, {double f = 1.0, PantryCategory c = PantryCategory.spices, String? note}) =>
      PantryItem(id, name, category: c, note: note).withFraction(f);

  test('pantry_mergesPluralsCaseAndOrderKeepingTheFuller', () {
    final List<PantryMerge> m = PantryTidy.merges(<PantryItem>[
      item('x', 'EGGS', f: 0.2, c: PantryCategory.fridge, note: 'Use by Thu'),
      item('y', 'egg', f: 0.9, c: PantryCategory.fridge),
      item('p', 'Paprika (smoked)', f: 1.0),
      item('starter-smoked-paprika', 'Smoked paprika', f: 0.3),
    ]);
    expect(m.length, 2);
    final PantryItem egg = m.firstWhere((PantryMerge it) => it.key == 'x|y').merged;
    expect(egg.fraction, closeTo(0.9, 1e-9));
    expect(egg.level, PantryLevel.full);
    expect(egg.note, 'Use by Thu');
    final PantryMerge paprika = m.firstWhere((PantryMerge it) => it.key != 'x|y');
    expect(paprika.merged.id, 'starter-smoked-paprika');
    expect(paprika.merged.fraction, closeTo(1.0, 1e-9));
    expect(paprika.removed.map((PantryItem it) => it.id).toList(), <String>['p']);
  });

  test('pantry_neverMergesVariants', () {
    const List<String> names = <String>[
      'Smoked paprika', 'Sweet paprika', 'Paprika', 'Black pepper', 'White pepper', 'Pepper', 'Ground ginger', //
      'Ginger', 'Fresh ginger', 'Salted butter', 'Unsalted butter', 'Butter', 'Sea salt', 'Kosher salt',
      'Chili powder', 'Chili flakes', 'Brown sugar', 'Sugar', 'Baking soda', 'Baking powder',
    ];
    expect(PantryTidy.merges(<PantryItem>[for (int i = 0; i < names.length; i++) item('$i', names[i])]).isEmpty, isTrue);
  });

  test('pantry_freshAndShelfStayApart', () {
    final List<PantryItem> all = <PantryItem>[
      item('1', 'Ginger'),
      item('2', 'Ginger', c: PantryCategory.produce),
      item('3', 'ginger', c: PantryCategory.other),
    ];
    expect(PantryTidy.merges(all).isEmpty, isTrue);
    expect(PantryTidy.merges(<PantryItem>[all[0], all[2]]).length, 1);
  });

  // ---- photos ----

  test('photos_missingFileIsNoPhoto', () {
    final File real = tempPhoto();
    expect(RecipePhotos.usable('/data/user/0/app/files/recipe-photos/gone.jpg'), isNull);
    expect(RecipePhotos.usable('file:///data/gone.jpg'), isNull);
    expect(RecipePhotos.usable(null), isNull);
    expect(RecipePhotos.usable(real.path), real.path);
    // Kotlin passes real.toURI().toString(): 'file:/C:/...' or 'file:/tmp/...' (one slash, no authority).
    expect(RecipePhotos.isWorkingLocal('file:${Uri.file(real.absolute.path).path}'), isTrue);
    expect(RecipePhotos.isWorkingLocal(Uri.file(real.path).toString()), isTrue); // Android Uri.fromFile's file:/// form
    for (final String it in <String>['https://a.com/x.jpg', 'android.resource://p/drawable/x']) {
      expect(RecipePhotos.usable(it), it);
      expect(RecipePhotos.isLocal(it), isFalse);
    }
  });

  test('photos_afterSync', () {
    final String real = tempPhoto().path;
    const String dead = '/other/phone.jpg';
    expect(RecipePhotos.afterSync(real, dead), real);
    expect(RecipePhotos.afterSync(real, null), real);
    expect(RecipePhotos.afterSync(real, 'https://a/x.jpg'), real);
    expect(RecipePhotos.afterSync('https://a/x.jpg', dead), 'https://a/x.jpg');
    expect(RecipePhotos.afterSync('https://a/x.jpg', 'https://a/y.jpg'), 'https://a/y.jpg');
    expect(RecipePhotos.afterSync('https://a/x.jpg', null), isNull);
    expect(RecipePhotos.afterSync(dead, 'https://a/x.jpg'), 'https://a/x.jpg');
  });
}
