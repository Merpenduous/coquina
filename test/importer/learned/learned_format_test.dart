// Todd's change (1.0.11): learned import formats (the mapping interpreter and its check).
import 'dart:convert';

import 'package:coquina/importer/learned/learned_format.dart';
import 'package:test/test.dart';

const String ckb = '{"cookbookPro": 3, "recipeList": ['
    '{"name": "Tomato Soup", "items": ["4 tomatoes", "1 onion", "2 cups stock"], "method": "Chop.\\nSimmer 20 minutes.", "serves": "4 people", "time": "PT1H5M"},'
    '{"name": "Pancakes", "items": ["1 cup flour", "1 egg"], "method": "Mix.\\nFry.", "serves": "2"}'
    ']}';

LearnedFormat json() => LearnedFormat.fromJson(<String, Object?>{
      'formatName': 'Cookbook Pro',
      'container': 'json',
      'extensions': <String>['ckb'],
      'mustContain': <String>['"cookbookPro"', '"recipeList"'],
      'recordsPath': 'recipeList',
      'fields': <String, String>{'title': 'name', 'ingredients': 'items', 'steps': 'method', 'servings': 'serves', 'totalMinutes': 'time'},
      'stepSplit': r'\n',
    })!;

void main() {
  test('a JSON mapping reads every recipe, splits steps, reads servings and ISO times', () {
    final List<LearnedRecipe> r = json().read(ckb);
    expect(r.map((LearnedRecipe x) => x.title), <String>['Tomato Soup', 'Pancakes']);
    expect(r.first.ingredients, hasLength(3));
    expect(r.first.steps, <String>['Chop.', 'Simmer 20 minutes.']);
    expect(r.first.servings, 4);
    expect(r.first.totalMinutes, 65);
  });

  test('it matches by extension and markers near the start only', () {
    expect(json().matches('mine.ckb', ckb), isTrue);
    expect(json().matches('mine.json', ckb), isFalse);
    expect(json().matches('mine.ckb', '{"recipeList": []}'), isFalse);
  });

  test('CSV: quoted cells, newlines inside quotes, other delimiters', () {
    final LearnedFormat csv = LearnedFormat.fromJson(<String, Object?>{
      'formatName': 'Sheet', 'container': 'csv', 'mustContain': <String>['Recipe;Ingredients'], 'delimiter': ';',
      'fields': <String, String>{'title': 'Recipe', 'ingredients': 'Ingredients', 'steps': 'Steps'},
      'ingredientSplit': '|',
    })!;
    final List<LearnedRecipe> r = csv.read('Recipe;Ingredients;Steps\n"Soup; hot";1 onion|2 cups water;"Boil.\nServe."\n');
    expect(r.single.title, 'Soup; hot');
    expect(r.single.ingredients, <String>['1 onion', '2 cups water']);
    expect(r.single.steps, <String>['Boil.', 'Serve.']);
  });

  test('plain text with headings', () {
    final LearnedFormat t = LearnedFormat.fromJson(<String, Object?>{
      'formatName': 'Card file', 'container': 'text', 'mustContain': <String>['== RECIPE'],
      'recordStart': r'^== RECIPE', 'ingredientsHeading': r'^You need', 'stepsHeading': r'^Do this',
      'fields': <String, String>{'title': r'^== RECIPE: (.+)$', 'servings': r'Serves (\d+)'},
    })!;
    final List<LearnedRecipe> r =
        t.read('== RECIPE: Toast\nServes 1\nYou need\n1 slice bread\nDo this\nToast it.\n== RECIPE: Tea\nYou need\n1 tea bag\n');
    expect(r.map((LearnedRecipe x) => x.title), <String>['Toast', 'Tea']);
    expect(r.first.servings, 1);
    expect(r.first.steps, <String>['Toast it.']);
    expect(r.last.ingredients, <String>['1 tea bag']);
  });

  test('bad mappings are refused: unknown container, no markers, broken regex', () {
    expect(LearnedFormat.fromJson(<String, Object?>{'formatName': 'X', 'container': 'exe', 'mustContain': <String>['ab'], 'fields': <String, String>{'title': 't'}}), isNull);
    expect(LearnedFormat.fromJson(<String, Object?>{'formatName': 'X', 'container': 'json', 'mustContain': <String>[], 'fields': <String, String>{'title': 't'}}), isNull);
    expect(LearnedFormat.fromJson(<String, Object?>{'formatName': 'X', 'container': 'text', 'mustContain': <String>['ab'], 'recordStart': '(', 'ingredientsHeading': 'x'}), isNull);
    expect(json().read('not json at all'), isEmpty);
  });

  test('the check: it must read the recipes advanced features found', () {
    final List<LearnedRecipe> read = json().read(ckb);
    final List<LearnedRecipe> same = LearnedFormat.answerRecipes(<String, Object?>{
      'recipes': <Object?>[
        <String, Object?>{'title': 'Tomato soup', 'ingredients': <String>['a', 'b', 'c'], 'steps': <String>[]},
        <String, Object?>{'title': 'Pancakes', 'ingredients': <String>['a', 'b'], 'steps': <String>[]},
      ],
    });
    expect(LearnedFormat.agrees(read, same), isTrue);
    final List<LearnedRecipe> other = LearnedFormat.answerRecipes(<String, Object?>{
      'recipes': <Object?>[
        <String, Object?>{'title': 'Lasagne', 'ingredients': <String>['a'], 'steps': <String>[]},
      ],
    });
    expect(LearnedFormat.agrees(read, other), isFalse);
    expect(LearnedFormat.agrees(const <LearnedRecipe>[], same), isFalse);
  });

  test('round trip and schema.org output', () {
    final LearnedFormat f = json();
    expect(LearnedFormat.fromJson(f.toJson())!.toJson(), f.toJson());
    final Map<String, Object?> doc = jsonDecode(LearnedFormat.schemaOrgFile(f.read(ckb))) as Map<String, Object?>;
    final List<Object?> g = doc['@graph']! as List<Object?>;
    expect((g.first! as Map<String, Object?>)['@type'], 'Recipe');
    expect((g.first! as Map<String, Object?>)['totalTime'], 'PT65M');
  });
}
