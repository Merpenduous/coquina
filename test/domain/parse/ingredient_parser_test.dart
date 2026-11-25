// Port of domain/src/test/.../parse/IngredientParserTest.kt (3 tests), plus Dart-only checks in the 'Dart:' group.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

/// Kotlin `IngredientParserTest.Expect`.
final class _Expect {
  const _Expect(this.raw, this.min, {this.max, this.unit, this.unitText, required this.name, this.note});

  final String raw;
  final double? min;
  final double? max;
  final MeasureUnit? unit;
  final String? unitText;
  final String name;
  final String? note;
}

const List<_Expect> _cases = <_Expect>[
  _Expect('1 1/2 cups all-purpose flour, sifted', 1.5, unit: MeasureUnit.cup, name: 'all-purpose flour', note: 'sifted'),
  _Expect('1½ cups sugar', 1.5, unit: MeasureUnit.cup, name: 'sugar'),
  _Expect('½ cup heavy cream', 0.5, unit: MeasureUnit.cup, name: 'heavy cream'),
  _Expect('3 lb ripe tomatoes, halved', 3.0, unit: MeasureUnit.lb, name: 'ripe tomatoes', note: 'halved'),
  _Expect('6 cloves garlic, peeled', 6.0, unitText: 'cloves', name: 'garlic', note: 'peeled'),
  _Expect('1 (28 oz) can crushed tomatoes', 1.0, unitText: 'can', name: 'crushed tomatoes', note: '28 oz'),
  _Expect('2 (14.5 oz) cans diced tomatoes, drained', 2.0,
      unitText: 'cans', name: 'diced tomatoes', note: '14.5 oz, drained'),
  _Expect('Kosher salt, to taste', null, name: 'Kosher salt', note: 'to taste'),
  _Expect('salt and pepper to taste', null, name: 'salt and pepper', note: 'to taste'),
  _Expect('Juice of 1 lemon', null, name: 'Juice of 1 lemon'),
  _Expect('1 onion, chopped', 1.0, name: 'onion', note: 'chopped'),
  _Expect('2 large eggs', 2.0, name: 'large eggs'),
  _Expect('1 medium yellow onion, diced', 1.0, name: 'medium yellow onion', note: 'diced'),
  _Expect('2-3 tablespoons olive oil', 2.0, max: 3.0, unit: MeasureUnit.tbsp, name: 'olive oil'),
  _Expect('2–3 tbsp. lemon juice', 2.0, max: 3.0, unit: MeasureUnit.tbsp, name: 'lemon juice'),
  _Expect('2 to 3 cups chicken stock', 2.0, max: 3.0, unit: MeasureUnit.cup, name: 'chicken stock'),
  _Expect('1 T butter', 1.0, unit: MeasureUnit.tbsp, name: 'butter'),
  _Expect('1 t baking soda', 1.0, unit: MeasureUnit.tsp, name: 'baking soda'),
  _Expect('1/2 tsp. ground cinnamon', 0.5, unit: MeasureUnit.tsp, name: 'ground cinnamon'),
  _Expect('8 fl oz whole milk', 8.0, unit: MeasureUnit.flOz, name: 'whole milk'),
  _Expect('400g spaghetti', 400.0, unit: MeasureUnit.g, name: 'spaghetti'),
  _Expect('1.5 kg chicken thighs', 1.5, unit: MeasureUnit.kg, name: 'chicken thighs'),
  _Expect('• 2 cups of rolled oats', 2.0, unit: MeasureUnit.cup, name: 'rolled oats'),
  _Expect('▢ 1 bunch fresh cilantro', 1.0, unitText: 'bunch', name: 'fresh cilantro'),
  _Expect('1 pinch of nutmeg', 1.0, unitText: 'pinch', name: 'nutmeg'),
  _Expect('1 stick (½ cup) unsalted butter, softened', 1.0,
      unitText: 'stick', name: 'unsalted butter', note: '½ cup, softened'),
  _Expect('1-1/2 teaspoons vanilla extract', 1.5, unit: MeasureUnit.tsp, name: 'vanilla extract'),
  _Expect('2 sprigs thyme', 2.0, unitText: 'sprigs', name: 'thyme'),
  _Expect('1 9-inch pie crust', 1.0, name: '9-inch pie crust'),
  _Expect('3 pounds boneless pork shoulder (cut into chunks)', 3.0,
      unit: MeasureUnit.lb, name: 'boneless pork shoulder', note: 'cut into chunks'),
  _Expect('Fresh parsley, for garnish', null, name: 'Fresh parsley', note: 'for garnish'),
  _Expect('1 cup milk (whole or 2%)', 1.0, unit: MeasureUnit.cup, name: 'milk', note: 'whole or 2%'),
];

/// What the real Kotlin IngredientParser.parse returned for the raw lines of ScalerFormatterTest (recorded by the units
/// port on JDK 21 with kotlinc 2.4.21). test/domain/units/scaler_formatter_test.dart now parses those lines with the
/// Dart parser, so this table is what ties its inputs to Kotlin's.
const Map<String, Ingredient> _recordedByUnitsPort = <String, Ingredient>{
  '3 lb ripe tomatoes, halved': Ingredient('3 lb ripe tomatoes, halved',
      amount: Amount(3.0), unit: MeasureUnit.lb, name: 'ripe tomatoes', note: 'halved'),
  '6 cloves garlic, peeled': Ingredient('6 cloves garlic, peeled',
      amount: Amount(6.0), unitText: 'cloves', name: 'garlic', note: 'peeled'),
  '½ cup heavy cream': Ingredient('½ cup heavy cream', amount: Amount(0.5), unit: MeasureUnit.cup, name: 'heavy cream'),
  '6 eggs': Ingredient('6 eggs', amount: Amount(6.0), name: 'eggs'),
  '2 cans crushed tomatoes': Ingredient('2 cans crushed tomatoes',
      amount: Amount(2.0), unitText: 'cans', name: 'crushed tomatoes'),
  '1 can crushed tomatoes': Ingredient('1 can crushed tomatoes',
      amount: Amount(1.0), unitText: 'can', name: 'crushed tomatoes'),
  '2 cloves garlic': Ingredient('2 cloves garlic', amount: Amount(2.0), unitText: 'cloves', name: 'garlic'),
  '1 pinch salt': Ingredient('1 pinch salt', amount: Amount(1.0), unitText: 'pinch', name: 'salt'),
  'Kosher salt, to taste': Ingredient('Kosher salt, to taste', name: 'Kosher salt', note: 'to taste'),
  '1 cup flour': Ingredient('1 cup flour', amount: Amount(1.0), unit: MeasureUnit.cup, name: 'flour'),
  '2-3 tbsp olive oil': Ingredient('2-3 tbsp olive oil',
      amount: Amount(2.0, 3.0), unit: MeasureUnit.tbsp, name: 'olive oil'),
  '2 to 3 tbsp olive oil': Ingredient('2 to 3 tbsp olive oil',
      amount: Amount(2.0, 3.0), unit: MeasureUnit.tbsp, name: 'olive oil'),
  '1 tsp salt': Ingredient('1 tsp salt', amount: Amount(1.0), unit: MeasureUnit.tsp, name: 'salt'),
  '1 tsp vanilla': Ingredient('1 tsp vanilla', amount: Amount(1.0), unit: MeasureUnit.tsp, name: 'vanilla'),
  '4 tbsp butter': Ingredient('4 tbsp butter', amount: Amount(4.0), unit: MeasureUnit.tbsp, name: 'butter'),
  '2 tbsp butter': Ingredient('2 tbsp butter', amount: Amount(2.0), unit: MeasureUnit.tbsp, name: 'butter'),
  '5 tbsp water': Ingredient('5 tbsp water', amount: Amount(5.0), unit: MeasureUnit.tbsp, name: 'water'),
  '3 lb ripe tomatoes': Ingredient('3 lb ripe tomatoes', amount: Amount(3.0), unit: MeasureUnit.lb, name: 'ripe tomatoes'),
  '6 cloves garlic': Ingredient('6 cloves garlic', amount: Amount(6.0), unitText: 'cloves', name: 'garlic'),
  '200 g flour': Ingredient('200 g flour', amount: Amount(200.0), unit: MeasureUnit.g, name: 'flour'),
  '100 g flour': Ingredient('100 g flour', amount: Amount(100.0), unit: MeasureUnit.g, name: 'flour'),
  '240 ml milk': Ingredient('240 ml milk', amount: Amount(240.0), unit: MeasureUnit.ml, name: 'milk'),
};

void main() {
  test('realWorldLines', () {
    for (final _Expect c in _cases) {
      final Ingredient ing = IngredientParser.parse(c.raw, 'Main');
      final String msg = "for '${c.raw}' got $ing";
      expect(ing.raw, c.raw, reason: msg);
      final double? min = c.min;
      expect(ing.amount, min == null ? null : Amount(min, c.max), reason: msg);
      expect(ing.unit, c.unit, reason: msg);
      expect(ing.unitText, c.unitText, reason: msg);
      expect(ing.name, c.name, reason: msg);
      expect(ing.note, c.note, reason: msg);
      expect(ing.section, 'Main', reason: msg);
    }
    expect(_cases.length >= 20, isTrue);
  });

  test('neverThrows', () {
    const List<String> weird = <String>[
      '', '   ', '(', ')', '1/', '/2', '--', '½½½', '1 1/0 cup', 'to to to', '1 to', '\u0000', '🍅 tomato',
    ];
    for (final String w in weird) {
      final Ingredient ing = IngredientParser.parse(w);
      expect(ing.raw, w);
    }
  });

  test('rawKeptVerbatim', () {
    const String raw = '  - 2  cups   flour  ';
    final Ingredient ing = IngredientParser.parse(raw);
    expect(ing.raw, raw);
    expect(ing.name, 'flour');
    expect(ing.note, isNull);
  });

  group('Dart:', () {
    test('matches every IngredientParser.parse the units port recorded from Kotlin', () {
      _recordedByUnitsPort.forEach((String raw, Ingredient expected) {
        expect(IngredientParser.parse(raw), expected, reason: raw);
      });
    });

    // Expected values printed by the real Kotlin IngredientParser on JDK 21 (see parsing_parity_test.dart).
    test(r"Java's `$` also matches before a final U+0085, which Kotlin's trim() keeps", () {
      expect(
        IngredientParser.parse('1 cup\u0085'),
        const Ingredient('1 cup\u0085', amount: Amount(1.0), unit: MeasureUnit.cup, name: '\u0085'),
      );
      expect(
        IngredientParser.parse('salt to taste\u0085'),
        const Ingredient('salt to taste\u0085', name: 'salt', note: 'to taste'),
      );
      // U+2028 is not Java's \s: the unit word does not end there.
      expect(
        IngredientParser.parse('1 cup\u2028flour'),
        const Ingredient('1 cup\u2028flour', amount: Amount(1.0), name: 'cup\u2028flour'),
      );
    });

    test('IGNORE_CASE tails and "of" keep their spelling in the note', () {
      expect(IngredientParser.parse('Salt TO TASTE'), const Ingredient('Salt TO TASTE', name: 'Salt', note: 'TO TASTE'));
      expect(
        IngredientParser.parse('2 cups OF flour'),
        const Ingredient('2 cups OF flour', amount: Amount(2.0), unit: MeasureUnit.cup, name: 'flour'),
      );
    });

    test('takeInnerParens keeps text outside parentheses and collects the insides as notes', () {
      final List<String> notes = <String>[];
      expect(IngredientParser.takeInnerParens('a (b) c ( d )e', notes), 'a   c  e');
      expect(notes, <String>['b', 'd']);
      expect(IngredientParser.takeInnerParens('no parens', null), 'no parens');
      expect(IngredientParser.takeInnerParens('open (only', null), 'open (only');
      expect(IngredientParser.takeInnerParens('((((((', null), '((((((');
    });
  });

  // Todd's change (1.0.2): "Can is a unit, ie 1 can of black beans should go into the step, not one bean".
  group("Todd's change (1.0.2): a size before a container", () {
    Ingredient p(String raw) => IngredientParser.parse(raw);

    test('the container is the unit and the size a note', () {
      expect(p('1 15-oz can black beans'),
          const Ingredient('1 15-oz can black beans', amount: Amount(1.0), unitText: 'can', name: 'black beans', note: '15-oz'));
      expect(p('1 15 oz can black beans, rinsed'), const Ingredient('1 15 oz can black beans, rinsed',
          amount: Amount(1.0), unitText: 'can', name: 'black beans', note: '15 oz, rinsed'));
      expect(p('2 14.5-ounce cans diced tomatoes').unitText, 'cans');
      expect(p('2 14.5-ounce cans diced tomatoes').name, 'diced tomatoes');
      expect(p('2 8 oz packages cream cheese').unitText, 'packages');
      expect(p('2 8 oz packages cream cheese').name, 'cream cheese');
      expect(p('1 x 400g tin chopped tomatoes').unitText, 'tin');
      expect(p('1 x 400g tin chopped tomatoes').name, 'chopped tomatoes');
      expect(p('1 32 oz carton chicken broth').name, 'chicken broth');
      expect(p('1 16 oz jar salsa').unitText, 'jar');
      expect(p('1 2 lb bag carrots').unitText, 'bag');
    });

    test('the forms Kotlin already read are unchanged', () {
      for (final String raw in <String>[
        '1 can black beans',
        '2 cans black beans',
        '1 can of black beans, drained',
        '1 (15 oz) can black beans',
        '1 can (15 oz) black beans',
        '1 jar salsa',
        '1 package cream cheese',
        '1 bag spinach',
        '1 box pasta',
        '1 bottle beer',
        '1 carton broth',
        '1 bunch cilantro',
        '3 cloves garlic',
        '1 lb ground beef',
        '2 cups flour',
        '1 12 inch pizza crust',
        '2 1-inch pieces ginger',
        '1 15 oz black beans',
      ]) {
        expect(IngredientParser.changedFromKotlin(raw), isFalse, reason: raw);
      }
      expect(IngredientParser.changedFromKotlin('1 15-oz can black beans'), isTrue);
    });
  });
}
