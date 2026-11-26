// Todd's feedback (1.0.4): the pantry lists the recipes you can make, and the ones one or two things short.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/pantry/what_can_i_make.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

import 'big_box.dart';

Ingredient _ing(String raw) => IngredientParser.parse(raw);

PantryItem _p(String name, {PantryLevel level = PantryLevel.full}) => PantryItem(name, name, level: level);

void main() {
  final List<PantryItem> pantry = <PantryItem>[
    _p('Flour'),
    _p('Sugar', level: PantryLevel.low),
    _p('Eggs'),
    _p('Butter', level: PantryLevel.out),
  ];
  final Recipe easy = Recipe('1', 'Easy', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 egg'), _ing('½ cup water')]);
  final Recipe sweet = Recipe('5', 'Sweet', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 cup sugar')]);
  final Recipe almost =
      Recipe('2', 'Almost', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 cup sugar'), _ing('1 cup butter')]);
  final Recipe far = Recipe('3', 'Far', ingredients: <Ingredient>[_ing('1 lb beef'), _ing('1 onion')]);
  final Recipe farther =
      Recipe('6', 'Farther', ingredients: <Ingredient>[_ing('1 lb beef'), _ing('1 onion'), _ing('2 carrots')]);
  const Recipe empty = Recipe('4', 'Empty');

  test('ready first (fewest low first), then by how many are missing; a recipe with no ingredients never shows', () {
    final List<PantryMatch> m = WhatCanIMake.of(<Recipe>[far, almost, sweet, empty, easy, farther], pantry);
    expect(m.map((PantryMatch it) => it.recipe.title), <String>['Easy', 'Sweet', 'Almost', 'Far']);
    expect(m.map((PantryMatch it) => it.ready), <bool>[true, true, false, false]);
  });

  test('says what is missing and what is low, by the names in the recipe', () {
    final List<PantryMatch> m = WhatCanIMake.of(<Recipe>[easy, sweet, almost, far], pantry);
    expect(m.firstWhere((PantryMatch it) => it.recipe == sweet).low, <String>['sugar']);
    expect(m.firstWhere((PantryMatch it) => it.recipe == almost).missing, <String>['butter']);
    expect(m.firstWhere((PantryMatch it) => it.recipe == far).missing, <String>['beef', 'onion']);
    expect(m.firstWhere((PantryMatch it) => it.recipe == easy).missing, isEmpty);
  });

  test('a name used twice is missing once', () {
    final Recipe twice =
        Recipe('7', 'Twice', ingredients: <Ingredient>[_ing('1 cup flour'), _ing('1 lime'), _ing('2 lime')]);
    expect(WhatCanIMake.of(<Recipe>[twice], pantry).single.missing, hasLength(1));
  });

  test('maxMissing 0 is exactly PantryLogic.canMake, so the card count and the list agree', () {
    final List<Recipe> box = <Recipe>[...BigBox.recipes(count: 300, seed: 11), easy, sweet, almost, far, empty];
    final List<PantryItem> big = BigBox.pantry();
    expect(
      WhatCanIMake.of(box, big, maxMissing: 0).map((PantryMatch it) => it.recipe.id).toSet(),
      PantryLogic.canMake(box, big).map((Recipe it) => it.id).toSet(),
    );
    expect(
      WhatCanIMake.of(box, big).where((PantryMatch it) => it.ready).length,
      PantryLogic.canMake(box, big).length,
    );
  });

  test('an empty pantry lists nothing', () {
    expect(WhatCanIMake.of(<Recipe>[easy], const <PantryItem>[]), isEmpty);
  });

  test('keepGoing can stop a run', () {
    expect(() => WhatCanIMake.of(<Recipe>[easy], pantry, keepGoing: () => throw StateError('stop')), throwsStateError);
  });
}
