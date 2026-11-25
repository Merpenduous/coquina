// Port of domain/src/test/.../parse/StepLinkerTest.kt (3 tests).
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

final List<Ingredient> _ingredients = <String>[
  '1 cup unsalted butter, softened',
  '1 cup brown sugar',
  '½ cup granulated sugar',
  '2 large eggs',
  '1½ cups all-purpose flour',
  '1 tsp kosher salt',
  '3 ripe tomatoes',
].map(IngredientParser.parse).toList();

List<int> _refs(String text) => StepLinker.link(_ingredients, <Step>[Step(text)]).single.ingredientRefs;

void main() {
  test('matchesHeadNounAndAvoidsSubstrings', () {
    expect(_refs('Melt the butter.'), <int>[0]);
    expect(_refs('Beat the eggs, then fold in the flour.'), <int>[3, 4]);
    expect(_refs('Use unsalted butter for best results.'), <int>[0]);
    expect(_refs('Season with salt.'), <int>[5]);
    expect(_refs('Slice the tomato.'), <int>[6]);
  });

  test('specificPhraseWinsOverHead', () {
    expect(_refs('Cream the butter and brown sugar.'), <int>[0, 1]);
    expect(_refs('Whisk the sugars together.'), <int>[1, 2]);
  });

  test('keepsOtherFields', () {
    const Step step = Step('Add the flour.', section: 'Dough', highlights: <String>['Add']);
    final Step linked = StepLinker.link(_ingredients, <Step>[step]).single;
    expect(linked.section, 'Dough');
    expect(linked.highlights, <String>['Add']);
    expect(linked.ingredientRefs, <int>[4]);
  });
}
