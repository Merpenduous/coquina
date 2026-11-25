// Port of domain/src/test/.../pantry/PantryDrawTest.kt (21 tests), plus Dart-only checks marked "Dart:" below.
//
// 0.2.4: the spice rack empties a bit each time you make a recipe. Kotlin `assertEquals(x, y, eps)` is
// `closeTo(x, eps)`; `PantryDrawRates.DEFAULT` is `PantryDrawRates.defaultRates`; Kotlin's named `factor = ..`,
// `rates = ..` and `now = ..` are `factor:`, `rates:` and the positional `now`.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

PantryItem _item(String name, {PantryCategory category = PantryCategory.spices, double fraction = 1.0, int uses = 0}) =>
    PantryItem(name.kotlinLowercase(), name, category: category, usesSinceRestock: uses).withFraction(fraction);

Recipe _recipe(List<String> lines) => Recipe('r', 'R', ingredients: lines.map(IngredientParser.parse).toList());

String? _best(String ingredient, List<PantryItem> pantry) =>
    PantryMatcher.bestFor(IngredientParser.parse(ingredient).name, pantry)?.name;

double _after(PantryItem pantry, List<String> lines, {double factor = 1.0}) =>
    PantryDraw.draw(_recipe(lines), <PantryItem>[pantry], 5, factor: factor).single.after.fraction;

const double _eps = 1e-9;

Matcher _near(double v) => closeTo(v, _eps);

void main() {
  // ------------------------------------------------------------------ matching

  test('smokedPaprikaPrefersTheSmokedVariantThenPlainPaprika', () {
    final PantryItem smoked = _item('Paprika (smoked)');
    final PantryItem plain = _item('Paprika');
    final PantryItem sweet = _item('Paprika (sweet)');
    expect(_best('1 tsp smoked paprika', <PantryItem>[plain, smoked]), 'Paprika (smoked)');
    expect(_best('1 tsp smoked paprika', <PantryItem>[smoked, plain]), 'Paprika (smoked)');
    expect(_best('1 tsp smoked paprika', <PantryItem>[plain, sweet]), 'Paprika');
    expect(_best('1 tsp smoked paprika', <PantryItem>[sweet]), isNull);
    expect(_best('1 tsp smoked paprika', <PantryItem>[_item('Smoked paprika'), plain]), 'Smoked paprika');
    expect(_best('1 tsp paprika', <PantryItem>[smoked, plain]), 'Paprika'); // the plain one when both are owned
    expect(_best('1 tsp paprika', <PantryItem>[smoked]), 'Paprika (smoked)'); // otherwise whatever paprika there is
  });

  test('garlicClovesAreNotTheSpiceCloves', () {
    final PantryItem cloves = _item('Cloves');
    final PantryItem garlic = _item('Garlic', category: PantryCategory.produce);
    expect(_best('2 cloves garlic', <PantryItem>[cloves, garlic]), 'Garlic');
    expect(PantryMatcher.bestFor('cloves garlic', <PantryItem>[cloves, garlic])?.name, 'Garlic');
    expect(PantryMatcher.bestFor('garlic cloves', <PantryItem>[cloves, garlic])?.name, 'Garlic');
    expect(PantryMatcher.bestFor('cloves garlic', <PantryItem>[cloves]), isNull);
    expect(_best('1/2 tsp ground cloves', <PantryItem>[cloves, garlic]), 'Cloves');
    expect(_best('6 whole cloves', <PantryItem>[cloves, garlic]), 'Cloves');
    expect(_best('1 tsp garlic powder', <PantryItem>[garlic]), isNull);
  });

  test('groundAndPluralFormsMatch', () {
    expect(_best('2 tsp ground cumin', <PantryItem>[_item('Cumin')]), 'Cumin');
    expect(_best('2 bay leaves', <PantryItem>[_item('Bay leaves', category: PantryCategory.herbs)]), 'Bay leaves');
    expect(
      _best('1/2 tsp crushed red pepper',
          <PantryItem>[_item('Red pepper flakes'), _item('Black pepper', category: PantryCategory.basics)]),
      'Red pepper flakes',
    );
    expect(
      _best('pinch of red pepper flakes',
          <PantryItem>[_item('Black pepper', category: PantryCategory.basics), _item('Red pepper flakes')]),
      'Red pepper flakes',
    );
  });

  test('pepperIsNotBellPepperEitherWay', () {
    final PantryItem black = _item('Black pepper', category: PantryCategory.basics);
    final PantryItem pepper = _item('Pepper', category: PantryCategory.basics);
    final PantryItem bell = _item('Bell pepper', category: PantryCategory.produce);
    expect(_best('1 bell pepper, diced', <PantryItem>[black]), isNull);
    expect(_best('1 bell pepper, diced', <PantryItem>[pepper]), isNull);
    expect(_best('2 red bell peppers', <PantryItem>[pepper]), isNull);
    expect(_best('1 jalapeño pepper', <PantryItem>[pepper]), isNull);
    expect(_best('1 tsp black pepper', <PantryItem>[bell]), isNull);
    expect(_best('salt and pepper', <PantryItem>[bell]), isNull);
    expect(_best('1/2 tsp freshly ground black pepper', <PantryItem>[black, bell]), 'Black pepper');
    expect(_best('pepper to taste', <PantryItem>[black, bell]), 'Black pepper');
    expect(_best('1 bell pepper', <PantryItem>[black, bell]), 'Bell pepper');
  });

  test('saltIsNotGarlicSaltUnlessOwned', () {
    final PantryItem kosher = _item('Kosher salt', category: PantryCategory.basics);
    final PantryItem garlicSalt = _item('Garlic salt');
    expect(_best('1 tsp garlic salt', <PantryItem>[kosher]), isNull);
    expect(_best('1 tsp salt', <PantryItem>[garlicSalt]), isNull);
    expect(_best('1 tsp garlic salt', <PantryItem>[kosher, garlicSalt]), 'Garlic salt');
    expect(_best('1 tsp salt', <PantryItem>[garlicSalt, kosher]), 'Kosher salt');
    expect(_best('1 cup unsalted butter', <PantryItem>[kosher]), isNull);
  });

  test('saltAndPepperDrawFromBoth', () {
    final List<PantryItem> pantry = <PantryItem>[
      _item('Kosher salt', category: PantryCategory.basics),
      _item('Black pepper', category: PantryCategory.basics),
    ];
    List<String> names(String ingredient) =>
        PantryMatcher.itemsFor(ingredient, pantry).map((PantryItem it) => it.name).toList();
    expect(names('salt and pepper'), <String>['Kosher salt', 'Black pepper']);
    expect(names('salt & freshly ground black pepper'), <String>['Kosher salt', 'Black pepper']);
    expect(names('salt or garlic salt'), <String>['Kosher salt']);
  });

  // ------------------------------------------------------------------ decrement math

  test('spicesDrainByTeaspoon', () {
    final PantryItem cumin = _item('Cumin');
    expect(_after(cumin, <String>['1 tsp ground cumin']), _near(0.92)); // 0.08 per tsp
    expect(_after(cumin, <String>['1/2 tsp cumin']), _near(0.96));
    expect(_after(cumin, <String>['1 tbsp cumin']), _near(0.76)); // tbsp = 3 tsp
    expect(_after(cumin, <String>['1-2 tsp cumin']), _near(0.88)); // a range uses the middle
    expect(_after(cumin, <String>['6 g cumin']), _near(0.84)); // 3 g per tsp
    expect(_after(_item('Thyme', category: PantryCategory.herbs), <String>['1 sprig thyme']), _near(0.96)); // sprig = 1/2 tsp
    expect(_after(_item('Bay leaves', category: PantryCategory.herbs), <String>['2 bay leaves']), _near(0.92)); // 0.04 a piece
  });

  test('unknownAmountsTakeTheMinimumAndTinyOnesTheKnownMinimum', () {
    final PantryItem cumin = _item('Cumin');
    expect(_after(cumin, <String>['cumin to taste']), _near(0.96)); // minUnknown 0.04
    expect(_after(cumin, <String>['some cumin']), _near(0.96));
    expect(_after(cumin, <String>['a pinch of cumin']), _near(0.99)); // pinch = 1/16 tsp -> 0.005 -> minKnown 0.01
    expect(_after(cumin, <String>['1 pinch cumin']), _near(0.99));
    expect(_after(cumin, <String>['1 dash cumin']), _near(0.99)); // 1/8 tsp -> 0.01
  });

  test('oneMakeIsCappedAtAThird', () {
    expect(_after(_item('Chili powder'), <String>['1/4 cup chili powder']), _near(0.66)); // 12 tsp = 0.96 -> cap 0.34
    expect(_after(_item('Cumin'), <String>['2 tbsp cumin', '1 tbsp ground cumin']), _near(0.66)); // two lines, one cap
    expect(_after(_item('Cumin'), <String>['1 tsp cumin', '2 tsp ground cumin']), _near(0.76)); // two lines add up
  });

  test('servingsScaleTheDraw', () {
    final PantryItem cumin = _item('Cumin');
    expect(_after(cumin, <String>['1 tsp cumin'], factor: 2.0), _near(0.84));
    expect(_after(cumin, <String>['1 tsp cumin'], factor: 0.5), _near(0.96));
    expect(_after(cumin, <String>['1 tbsp cumin'], factor: 4.0), _near(0.66)); // still capped
    expect(_after(cumin, <String>['1 tsp cumin'], factor: double.nan), _near(0.92)); // bad factor -> 1x
  });

  test('staplesUseASmallerRate', () {
    final PantryItem salt = _item('Kosher salt', category: PantryCategory.basics);
    expect(_after(salt, <String>['1 tsp kosher salt']), _near(0.98)); // 0.02 per tsp
    expect(_after(salt, <String>['salt to taste']), _near(0.98)); // staple minimum 0.02
    expect(_after(_item('Black pepper', category: PantryCategory.basics), <String>['1 tbsp black pepper']), _near(0.94));
    expect(_after(_item('Olive oil', category: PantryCategory.pantry), <String>['2 tbsp olive oil']), _near(0.94)); // oil 0.01 per tsp
    expect(_after(_item('Garlic salt'), <String>['1 tsp garlic salt']), _near(0.92)); // a seasoning salt is a spice jar
    expect(_after(_item('Lemon pepper'), <String>['1 tsp lemon pepper']), _near(0.92));
  });

  test('neverBelowZeroAndOutIsReported', () {
    final PantryItem low = _item('Paprika', fraction: 0.05);
    final PantryUse use = PantryDraw.draw(_recipe(<String>['1 tbsp paprika']), <PantryItem>[low], 9).single;
    expect(use.after.fraction, _near(0.0));
    expect(use.after.level, PantryLevel.out);
    expect(use.drained, isTrue);
    expect(use.nowOut, isTrue);
    expect(use.before, low); // Undo gets the exact previous item back
    expect(use.after.usesSinceRestock, 1);
    expect(use.after.updatedAt, 9);

    final PantryItem out = _item('Oregano', category: PantryCategory.herbs, fraction: 0.0);
    final PantryUse again = PantryDraw.draw(_recipe(<String>['1 tsp oregano']), <PantryItem>[out], 9).single;
    expect(again.after.fraction, _near(0.0));
    expect(again.drained, isFalse);
    expect(again.nowOut, isFalse);
  });

  test('onlyHerbsSpicesBlendsBasicsAndOilsDrain', () {
    final List<PantryItem> pantry = <PantryItem>[
      _item('Flour', category: PantryCategory.baking),
      _item('Eggs', category: PantryCategory.fridge),
      _item('Cumin'),
      _item('Oregano', category: PantryCategory.herbs),
      _item('Garam masala'),
      PantryItem('x', 'Smoked paprika'), // OTHER, but a spice by name
    ];
    final List<PantryUse> uses = PantryDraw.draw(
      _recipe(<String>[
        '2 cups flour', '2 eggs', '1 tsp cumin', '1 tsp oregano', '1 tsp garam masala', '1 tsp smoked paprika', '1 cup water',
      ]),
      pantry,
      1,
    );
    expect(
      uses.map((PantryUse it) => it.after.name).toList(),
      <String>['Flour', 'Eggs', 'Cumin', 'Oregano', 'Garam masala', 'Smoked paprika'],
    );
    expect(uses.map((PantryUse it) => it.drained).toList(), <bool>[false, false, true, true, true, true]);
    expect(uses[0].after.fraction, _near(1.0));
    expect(uses.every((PantryUse it) => it.after.usesSinceRestock == 1), isTrue);
  });

  test('nothingMatchedNothingChanges', () {
    expect(PantryDraw.draw(_recipe(<String>['1 lb beef', '2 cups water']), <PantryItem>[_item('Cumin')], 1), isEmpty);
  });

  test('ratesLiveInOneConfig', () {
    const PantryDrawRates fast = PantryDrawRates(spicePerTsp: 0.2);
    final PantryUse use = PantryDraw.draw(_recipe(<String>['1 tsp cumin']), <PantryItem>[_item('Cumin')], 1, rates: fast).single;
    expect(use.after.fraction, _near(0.8));
    expect(PantryDrawRates.defaultRates.spicePerTsp, _near(0.08));
    expect(PantryDrawRates.defaultRates.capPerMake, _near(0.34));
    expect(PantryDrawRates.defaultRates.minUnknown, _near(0.04));
  });

  // ------------------------------------------------------------------ fraction <-> level

  test('gaugeBucketsFromFraction', () {
    expect(PantryLevel.ofFraction(1.0), PantryLevel.full);
    expect(PantryLevel.ofFraction(0.67), PantryLevel.full);
    expect(PantryLevel.ofFraction(0.66), PantryLevel.half);
    expect(PantryLevel.ofFraction(0.5), PantryLevel.half);
    expect(PantryLevel.ofFraction(0.34), PantryLevel.half);
    expect(PantryLevel.ofFraction(0.33), PantryLevel.low);
    expect(PantryLevel.ofFraction(0.001), PantryLevel.low);
    expect(PantryLevel.ofFraction(0.0), PantryLevel.out);
    // Migration values: FULL 1.0, HALF 0.66, LOW 0.33, OUT 0.0, each back in its own bucket.
    expect(PantryLevel.values.map((PantryLevel it) => it.topFraction).toList(), <double>[1.0, 0.66, 0.33, 0.0]);
    expect(PantryLevel.values.map((PantryLevel it) => PantryLevel.ofFraction(it.topFraction)).toList(), PantryLevel.values);
  });

  test('levelWinsWhenTheTwoDisagree', () {
    expect(PantryItem('a', 'A', level: PantryLevel.low).fraction, _near(0.33)); // level-only constructor
    final PantryItem half = PantryItem('a', 'A').withFraction(0.5);
    expect(half.level, PantryLevel.half);
    expect(half.reconciled(), half); // same bucket: the fraction stands
    final PantryItem oldPhone = half.copyWith(level: PantryLevel.low); // a 0.2.3 phone wrote level only
    expect(oldPhone.reconciled().fraction, _near(0.33));
    expect(half.copyWith(level: PantryLevel.full).reconciled().fraction, _near(1.0));
    expect(PantryItem('a', 'A').withFraction(-3.0).fraction, _near(0.0));
    expect(PantryItem('a', 'A').withFraction(7.0).fraction, _near(1.0));
  });

  test('manualTapCycleDropsAWholeBarFromAnyPartialValue', () {
    PantryItem tap(PantryItem i) => i.withLevel(i.reconciled().level.next());
    PantryItem i = PantryItem('a', 'A');
    final List<double> seen = <double>[];
    for (int k = 0; k < 5; k++) {
      i = tap(i);
      seen.add(i.fraction);
    }
    expect(seen, <double>[0.66, 0.33, 0.0, 1.0, 0.66]);
    expect(tap(PantryItem('a', 'A').withFraction(0.5)).fraction, _near(0.33)); // 2 bars -> 1
    expect(tap(PantryItem('a', 'A').withFraction(0.9)).fraction, _near(0.66));
    expect(tap(PantryItem('a', 'A').withFraction(0.1)).fraction, _near(0.0));
  });

  // ------------------------------------------------------------------ review fixes

  test('chilePeppersMatchTheirShortNameButNeverBlackPepper', () {
    final PantryItem pepper = _item('Pepper', category: PantryCategory.basics);
    expect(
      _best('1 jalapeño pepper, seeded', <PantryItem>[_item('Jalapeños', category: PantryCategory.produce), pepper]),
      'Jalapeños',
    );
    expect(_best('1/4 tsp cayenne pepper', <PantryItem>[_item('Cayenne'), pepper]), 'Cayenne');
    expect(_best('1/4 tsp cayenne', <PantryItem>[_item('Cayenne pepper'), pepper]), 'Cayenne pepper');
    expect(_best('1/4 tsp cayenne pepper', <PantryItem>[pepper]), isNull);
    expect(_best('pepper to taste', <PantryItem>[_item('Cayenne pepper')]), isNull);
    expect(_best('2 poblano peppers', <PantryItem>[pepper]), isNull);
    expect(_after(_item('Cayenne pepper'), <String>['1 tsp cayenne']), _near(0.92)); // a spice jar, not the staple rate
  });

  test('freshHerbsCountAUseButDoNotDrainTheDriedJar', () {
    final PantryItem basil = _item('Basil', category: PantryCategory.herbs, uses: 1);
    final PantryUse use = PantryDraw.draw(_recipe(<String>['1 cup fresh basil leaves']), <PantryItem>[basil], 5).single;
    expect(use.after.fraction, _near(1.0));
    expect(use.after.usesSinceRestock, 2);
    expect(use.drained, isFalse);
    expect(
      PantryDraw.draw(_recipe(<String>['1 tbsp fresh ginger, grated']), <PantryItem>[_item('Ginger')], 5).single.after.fraction,
      _near(1.0),
    );
    expect(_after(_item('Nutmeg'), <String>['1 tsp fresh grated nutmeg']), _near(0.92)); // grated from the jar's nutmeg
    expect(_after(_item('Black pepper', category: PantryCategory.basics), <String>['1 tsp fresh ground black pepper']), _near(0.98));
    expect(_after(_item('Fresh basil', category: PantryCategory.herbs), <String>['1/2 tsp fresh basil']), _near(0.96)); // owned fresh
    expect(_after(basil, <String>['1 tsp dried basil']), _near(0.92));
  });

  test('aNonFiniteAmountTakesTheMinimumNeverRefills', () {
    final PantryItem cumin = _item('Cumin').withFraction(0.5);
    const Ingredient nan = Ingredient('NaN tsp cumin', amount: Amount(double.nan), unit: MeasureUnit.tsp, name: 'cumin');
    const Ingredient inf =
        Ingredient('lots of cumin', amount: Amount(double.infinity), unit: MeasureUnit.tsp, name: 'cumin');
    expect(PantryDraw.amountFor(cumin, nan), _near(0.04));
    expect(PantryDraw.amountFor(cumin, inf), _near(0.34));
    const Recipe r = Recipe('r', 'R', ingredients: <Ingredient>[nan]);
    expect(PantryDraw.draw(r, <PantryItem>[cumin], 5).single.after.fraction, _near(0.46));
  });

  group('Dart:', () {
    test('data classes print and compare like Kotlin', () {
      expect(
        PantryDrawRates.defaultRates.toString(),
        'PantryDrawRates(spicePerTsp=0.08, staplePerTsp=0.02, oilPerTsp=0.01, minUnknown=0.04, stapleMinUnknown=0.02, '
        'minKnown=0.01, capPerMake=0.34, pinchTsp=0.0625, dashTsp=0.125, dropTsp=0.013157894736842105, '
        'smidgenTsp=0.03125, sprigTsp=0.5, handfulTsp=6.0, bunchTsp=24.0, gramsPerTsp=3.0, perPiece=0.04, '
        'drainedCategories=[HERBS, SPICES, BASICS])',
      );
      expect(const PantryDrawRates(spicePerTsp: 0.08), PantryDrawRates.defaultRates);
      expect(PantryDrawRates.defaultRates.copyWith(spicePerTsp: 0.2), const PantryDrawRates(spicePerTsp: 0.2));
      expect(const PantryDrawRates(minKnown: 0.0) == const PantryDrawRates(minKnown: -0.0), isFalse); // Double.compare
      expect(const PantryDrawRates(minKnown: double.nan), const PantryDrawRates(minKnown: double.nan));
      final PantryItem a = PantryItem('a', 'A');
      expect(PantryUse(a, a).toString(), 'PantryUse(before=$a, after=$a)');
      expect(PantryUse(a, a), PantryUse(PantryItem('a', 'A'), PantryItem('a', 'A')));
    });

    test('teaspoons reads free units from the name or the unit text', () {
      const PantryDrawRates rates = PantryDrawRates.defaultRates;
      expect(PantryDraw.teaspoons(const Ingredient('a pinch of salt', name: 'a pinch of salt'), 2.0, rates), 0.125);
      expect(PantryDraw.teaspoons(const Ingredient('an handful', name: 'An handful of basil'), 1.0, rates), 6.0);
      expect(PantryDraw.teaspoons(const Ingredient('salt', name: 'salt'), 1.0, rates), isNull);
      expect(
        PantryDraw.teaspoons(const Ingredient('2 sprigs thyme', amount: Amount(2.0), unitText: 'sprigs', name: 'thyme'), 1.0, rates),
        1.0,
      );
      expect(PantryDraw.teaspoons(const Ingredient('1 inch ginger', amount: Amount(1.0), unit: MeasureUnit.inch, name: 'ginger'), 1.0, rates),
          isNull);
      expect(PantryDraw.teaspoons(const Ingredient('0 tsp', amount: Amount(0.0), unit: MeasureUnit.tsp, name: 'x'), 1.0, rates), isNull);
    });
  });
}
