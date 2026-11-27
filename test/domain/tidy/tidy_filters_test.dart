// Todd's change (1.0.25): TidyFilters, the app's half of the Clean up / Organize repair.
import 'dart:convert';

import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/domain/tidy/organize.dart';
import 'package:coquina/domain/tidy/recipe_text_guard.dart';
import 'package:coquina/domain/tidy/tidy_filters.dart';
import 'package:test/test.dart';

Recipe recipe(String id, String title, List<String> lines, {List<String> steps = const <String>['Cook it.']}) => Recipe(
      id,
      title,
      ingredients: <Ingredient>[for (final String it in lines) IngredientParser.parse(it)],
      steps: <Step>[for (final String it in steps) Step(it)],
    );

void main() {
  test('trivialKey: the same text written another way is trivial; a real fix is not', () {
    for (final (String a, String b) in <(String, String)>[
      ('1 1/2 cups flour', '1½ cups flour'), ('1-1/2 cups flour', '1 ½ cups flour'), ('1/2 c. flour', '½ cup flour'),
      ('1 T oil', '1 tbsp oil'), ('1 t salt', '1 tsp salt'), ('salt', 'Salt'), ('2 to 3 cups stock', '2–3 cups stock'),
      ('.5 cup milk', '1/2 cup milk'), ('Mix well', 'Mix well.'), ('2 tablespoons butter', '2 Tbsp. butter'),
    ]) {
      expect(RecipeNumbers.isTrivialEdit(a, b), isTrue, reason: '$a -> $b');
    }
    for (final (String a, String b) in <(String, String)>[
      ('two egs', '2 eggs'), ('1 cup suger', '1 cup sugar'), ('<b>Mix</b>', 'Mix'), ('&frac12; cup milk', '½ cup milk'),
      ('1. Mix.', 'Mix.'), ('1 cup flour', '2 cups flour'),
    ]) {
      expect(RecipeNumbers.isTrivialEdit(a, b), isFalse, reason: '$a -> $b');
    }
    expect(RecipeNumbers.isTrivialEdit('salt', 'salt'), isFalse, reason: 'no edit at all');
  });

  test('dropTrivial: format-only lines keep their original text; real fixes stay', () {
    final Recipe r = recipe('m', 'choclate cake', <String>['1 1/2 c. flour', '2 egs'], steps: <String>['mix well']);
    const CleanedText answer =
        CleanedText('Chocolate cake', <String>['1½ cups flour', '2 eggs'], <String>['Mix well.'], <String>['Fixed.']);
    final CleanedText kept = TidyFilters.dropTrivial(r, answer);
    expect(kept.title, 'Chocolate cake');
    expect(kept.ingredients, <String>['1 1/2 c. flour', '2 eggs']);
    expect(kept.steps, <String>['mix well']);
    expect(kept.changes, isEmpty, reason: 'a line was put back, so the list of changes may be wrong');
    const CleanedText real = CleanedText('Chocolate cake', <String>['1 1/2 c. flour', '2 eggs'], <String>['mix well'],
        <String>['Fixed spelling.']);
    expect(TidyFilters.dropTrivial(r, real), real);
    final CleanedText allTrivial = TidyFilters.dropTrivial(
        r, const CleanedText('Choclate Cake', <String>['1½ cups flour', '2 egs'], <String>['Mix well.'], <String>[]));
    expect(CleanUpLogic.diff(r, allTrivial), isEmpty, reason: 'nothing to offer');
  });

  test('isJunkTag: stop-words, single letters, numbers and punctuation', () {
    for (final String t in <String>['If', 'if', 'A', 'x', '12', '1/2', '--', '', '  ', 'And', 'The', 'With', 'If And', '3 C', '#1']) {
      expect(TidyFilters.isJunkTag(t), isTrue, reason: t);
    }
    for (final String t in <String>['Chicken', 'Quick', 'Under 30', 'BBQ', "Mom's Favorites", 'Slow Cooker', 'Pie', 'Tex-Mex', 'Ox']) {
      expect(TidyFilters.isJunkTag(t), isFalse, reason: t);
    }
  });

  final List<Recipe> two = <Recipe>[
    recipe('a', 'Chicken soup', <String>['1 chicken']),
    recipe('b', 'Gluten free muffins', <String>['2 cups flour']),
  ];
  String reply(List<Map<String, Object?>> rs) => jsonEncode(<String, Object?>{'recipes': rs});
  Map<String, Object?> entry(String id, {List<Object?> courses = const <Object?>['Dinner'], List<Object?> tags = const <Object?>['Quick'],
          String cuisine = ''}) =>
      <String, Object?>{'id': id, 'courses': courses, 'tags': tags, 'cuisine': cuisine};

  test('scrubOrganizeAnswer: a claim, a junk tag or an unknown course no longer refuses the batch', () {
    final String text = reply(<Map<String, Object?>>[
      entry('1', tags: <Object?>['Vegan', 'If', 'Soup', '12'], cuisine: 'Keto', courses: <Object?>['Dinner', 'Brunch']),
      entry('2', tags: <Object?>['Gluten-Free', 'Baking']),
    ]);
    expect(OrganizeLogic.parse(two, text), isA<AiAnswerRefused>(), reason: 'the Kotlin-parity parse alone refuses');
    final AiAnswerOk<List<OrganizeSuggestion>> ok =
        OrganizeLogic.parse(two, TidyFilters.scrubOrganizeAnswer(two, text)) as AiAnswerOk<List<OrganizeSuggestion>>;
    expect(ok.value[0].tags, <String>['Soup']);
    expect(ok.value[0].cuisine, '');
    expect(ok.value[0].courses, <Course>[Course.dinner]);
    expect(ok.value[1].tags, <String>['Gluten-Free', 'Baking'], reason: 'the recipe itself says gluten free');
  });

  test('scrubOrganizeAnswer: what cannot be repaired is still refused; non-JSON passes through', () {
    expect(TidyFilters.scrubOrganizeAnswer(two, 'not json'), 'not json');
    final String unknown = reply(<Map<String, Object?>>[entry('1'), entry('9')]);
    expect(OrganizeLogic.parse(two, TidyFilters.scrubOrganizeAnswer(two, unknown)), isA<AiAnswerRefused>());
    final String missing = reply(<Map<String, Object?>>[entry('1')]);
    expect(OrganizeLogic.parse(two, TidyFilters.scrubOrganizeAnswer(two, missing)), isA<AiAnswerRefused>());
  });

  test('applyOrganize: a junk tag the recipe already had goes', () {
    final Recipe had = two[0].copyWith(tags: <String>['If', 'Family', 'a']);
    const OrganizeSuggestion s = OrganizeSuggestion('a', <Course>[Course.dinner], <String>['Soup'], '');
    expect(TidyFilters.applyOrganize(had, s, false).tags, <String>['Family', 'Soup']);
    expect(TidyFilters.applyOrganize(had, s, true).tags, <String>['Soup']);
  });
}
