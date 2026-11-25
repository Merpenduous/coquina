// Port of domain/src/test/.../units/ScalerFormatterTest.kt (10 tests).
//
// As in Kotlin, `show(raw)` runs the real `IngredientParser.parse(raw)` first. What the Kotlin parser returned for
// these raw lines was recorded on the JVM and is checked against the Dart parser in
// test/domain/parse/ingredient_parser_test.dart (`_recordedByUnitsPort`).
import 'package:coquina/domain/contracts.dart' show DisplayIngredient;
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart' show IngredientParser;
import 'package:coquina/domain/units/units.dart';
import 'package:test/test.dart';

DisplayIngredient show(String raw, [double factor = 1.0, UnitSystem system = UnitSystem.us]) =>
    IngredientFormatter.display(IngredientParser.parse(raw), factor, system);

void main() {
  test('factor', () {
    expect(Scaler.factor(4, 6), closeTo(1.5, 1e-9));
    expect(Scaler.factor(4, 2), closeTo(0.5, 1e-9));
    expect(Scaler.factor(null, 6), closeTo(1.0, 1e-9));
    expect(Scaler.factor(0, 6), closeTo(1.0, 1e-9));
  });

  test('scaleMultipliesAmountAndRange', () {
    const Ingredient ing = Ingredient('2-3 cloves garlic', amount: Amount(2.0, 3.0), unitText: 'cloves', name: 'garlic');
    final Ingredient scaled = Scaler.scale(ing, 2.0);
    expect(scaled.amount, const Amount(4.0, 6.0));
    expect(scaled.unitText, 'cloves');
    expect(Scaler.scale(const Ingredient('salt', name: 'salt'), 2.0).amount, isNull);
  });

  test('briefExamples', () {
    final DisplayIngredient tomatoes = show('3 lb ripe tomatoes, halved', 1.5);
    expect(tomatoes.amountText, '4½ lb');
    expect(tomatoes.rest, 'ripe tomatoes, halved');
    final DisplayIngredient garlic = show('6 cloves garlic, peeled', 1.5);
    expect(garlic.amountText, '9 cloves');
    expect(garlic.rest, 'garlic, peeled');
    expect(show('½ cup heavy cream', 1.5).amountText, '¾ cup');
    expect(show('½ cup heavy cream', 1.5).full, '¾ cup heavy cream');
  });

  test('countsAndFreeUnits', () {
    final DisplayIngredient eggs = show('6 eggs');
    expect(eggs.amountText, '6');
    expect(eggs.rest, 'eggs');
    expect(show('2 cans crushed tomatoes', 0.5).amountText, '1 can');
    expect(show('1 can crushed tomatoes', 2.0).amountText, '2 cans');
    expect(show('2 cloves garlic', 0.5).amountText, '1 clove');
    expect(show('1 pinch salt', 2.0).amountText, '2 pinches');
  });

  test('noAmount', () {
    final DisplayIngredient salt = show('Kosher salt, to taste');
    expect(salt.amountText, '');
    expect(salt.rest, 'Kosher salt, to taste');
    expect(salt.full, 'Kosher salt, to taste');
  });

  test('pluralUnits', () {
    expect(show('1 cup flour', 2.0).amountText, '2 cups');
    expect(show('1 cup flour').amountText, '1 cup');
    expect(show('1 cup flour', 1.5).amountText, '1½ cups');
  });

  test('ranges', () {
    expect(show('2-3 tbsp olive oil').amountText, '2–3 tbsp');
    expect(show('2 to 3 tbsp olive oil', 1.5).amountText, '3–4½ tbsp');
  });

  test('promotesAwkwardVolumes', () {
    expect(show('1 tsp salt', 3.0).amountText, '1 tbsp');
    expect(show('1 tsp vanilla', 48.0).amountText, '1 cup');
    expect(show('4 tbsp butter', 2.0).amountText, '½ cup');
    expect(show('2 tbsp butter', 2.0).amountText, '¼ cup');
    expect(show('1 tsp salt', 2.0).amountText, '2 tsp');
    expect(show('5 tbsp water').amountText, '5 tbsp');
  });

  test('metricDisplay', () {
    expect(show('½ cup heavy cream', 1.0, UnitSystem.metric).amountText, '120 ml');
    expect(show('3 lb ripe tomatoes', 1.0, UnitSystem.metric).amountText, '1.35 kg');
    expect(show('1 tsp salt', 1.0, UnitSystem.metric).amountText, '5 ml');
    expect(show('6 cloves garlic', 1.5, UnitSystem.metric).amountText, '9 cloves');
    expect(show('200 g flour', 1.0, UnitSystem.metric).amountText, '200 g');
    expect(show('100 g flour', 1.0, UnitSystem.us).amountText, '3½ oz');
    expect(show('240 ml milk', 1.0, UnitSystem.us).amountText, '1 cup');
  });

  test('directIngredient', () {
    const Ingredient ing = Ingredient('x', amount: Amount(0.5), unit: MeasureUnit.cup, name: 'milk', note: 'warm');
    final DisplayIngredient d = IngredientFormatter.display(ing);
    expect(d.amountText, '½ cup');
    expect(d.rest, 'milk, warm');
  });
}
