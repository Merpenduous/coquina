// Port of domain/src/test/.../units/UnitConverterTest.kt (8 tests). Kotlin `Pair.first`/`.second` are the record's
// `$1`/`$2`.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/units/units.dart';
import 'package:test/test.dart';

void main() {
  test('parsesUnitSpellings', () {
    const Map<String, MeasureUnit> cases = <String, MeasureUnit>{
      'tsp': MeasureUnit.tsp, 't': MeasureUnit.tsp, 'teaspoons': MeasureUnit.tsp, 'Tsp.': MeasureUnit.tsp,
      'tbsp': MeasureUnit.tbsp, 'T': MeasureUnit.tbsp, 'tbs': MeasureUnit.tbsp, 'Tablespoons': MeasureUnit.tbsp,
      'T.': MeasureUnit.tbsp, 'cup': MeasureUnit.cup, 'Cups': MeasureUnit.cup, 'c.': MeasureUnit.cup,
      'fl oz': MeasureUnit.flOz, 'fl. oz.': MeasureUnit.flOz, 'fluid ounces': MeasureUnit.flOz,
      'pt': MeasureUnit.pint, 'pint': MeasureUnit.pint, 'qt': MeasureUnit.quart, 'quarts': MeasureUnit.quart,
      'gal': MeasureUnit.gallon, 'gallon': MeasureUnit.gallon, 'ml': MeasureUnit.ml, 'mL': MeasureUnit.ml,
      'milliliters': MeasureUnit.ml, 'millilitre': MeasureUnit.ml, 'l': MeasureUnit.l, 'L': MeasureUnit.l,
      'liter': MeasureUnit.l, 'litres': MeasureUnit.l, 'oz': MeasureUnit.oz, 'ounces': MeasureUnit.oz,
      'lb': MeasureUnit.lb, 'lbs': MeasureUnit.lb, 'Pounds': MeasureUnit.lb, 'g': MeasureUnit.g,
      'grams': MeasureUnit.g, 'kg': MeasureUnit.kg, 'kilograms': MeasureUnit.kg, 'inch': MeasureUnit.inch,
      'in': MeasureUnit.inch, 'inches': MeasureUnit.inch, 'cm': MeasureUnit.cm,
    };
    cases.forEach((String token, MeasureUnit unit) => expect(UnitConverter.parseUnit(token), unit, reason: token));
  });

  test('rejectsNonUnits', () {
    for (final String it in <String>['clove', 'large', 'can', 'onion', '', 'pinch']) {
      expect(UnitConverter.parseUnit(it), isNull, reason: it);
    }
  });

  test('convertsUsVolumeToMetric', () {
    final (Amount a, MeasureUnit u) = UnitConverter.convert(const Amount(0.5), MeasureUnit.cup, UnitSystem.metric);
    expect(u, MeasureUnit.ml);
    expect(a.min, closeTo(120.0, 1e-9)); // 118 ml -> nearest 5
    final (Amount b, MeasureUnit bu) = UnitConverter.convert(const Amount(1.0), MeasureUnit.tsp, UnitSystem.metric);
    expect(bu, MeasureUnit.ml);
    expect(b.min, closeTo(5.0, 1e-9));
    final (Amount c, MeasureUnit cu) = UnitConverter.convert(const Amount(2.0), MeasureUnit.cup, UnitSystem.metric);
    expect(cu, MeasureUnit.ml);
    expect(c.min, closeTo(470.0, 1e-9)); // 473 -> nearest 10
    final (Amount d, MeasureUnit du) = UnitConverter.convert(const Amount(5.0), MeasureUnit.cup, UnitSystem.metric);
    expect(du, MeasureUnit.l);
    expect(d.min, closeTo(1.2, 1e-9));
  });

  test('convertsWeightAndLength', () {
    final (Amount a, MeasureUnit u) = UnitConverter.convert(const Amount(3.0), MeasureUnit.lb, UnitSystem.metric);
    expect(u, MeasureUnit.kg);
    expect(a.min, closeTo(1.35, 1e-9));
    final (Amount b, MeasureUnit bu) = UnitConverter.convert(const Amount(4.0), MeasureUnit.oz, UnitSystem.metric);
    expect(bu, MeasureUnit.g);
    expect(b.min, closeTo(115.0, 1e-9));
    final (Amount c, MeasureUnit cu) = UnitConverter.convert(const Amount(9.0), MeasureUnit.inch, UnitSystem.metric);
    expect(cu, MeasureUnit.cm);
    expect(c.min, closeTo(23.0, 1e-9));
  });

  test('convertsMetricToUs', () {
    expect(UnitConverter.convert(const Amount(10.0), MeasureUnit.ml, UnitSystem.us).$2, MeasureUnit.tsp);
    expect(UnitConverter.convert(const Amount(30.0), MeasureUnit.ml, UnitSystem.us).$2, MeasureUnit.tbsp);
    final (Amount cups, MeasureUnit cu) = UnitConverter.convert(const Amount(250.0), MeasureUnit.ml, UnitSystem.us);
    expect(cu, MeasureUnit.cup);
    expect(cups.min, closeTo(1.0, 1e-9));
    expect(UnitConverter.convert(const Amount(200.0), MeasureUnit.g, UnitSystem.us).$2, MeasureUnit.oz);
    final (Amount lb, MeasureUnit lu) = UnitConverter.convert(const Amount(1.0), MeasureUnit.kg, UnitSystem.us);
    expect(lu, MeasureUnit.lb);
    expect(lb.min, closeTo(2.25, 1e-9));
    expect(UnitConverter.convert(const Amount(200.0), MeasureUnit.g, UnitSystem.us).$1.min, closeTo(7.0, 1e-9));
    expect(UnitConverter.convert(const Amount(20.0), MeasureUnit.cm, UnitSystem.us).$2, MeasureUnit.inch);
  });

  test('sameSystemUnchanged', () {
    const Amount amount = Amount(1.5, 2.0);
    expect(UnitConverter.convert(amount, MeasureUnit.cup, UnitSystem.us), (amount, MeasureUnit.cup));
    expect(
      UnitConverter.convert(const Amount(200.0), MeasureUnit.g, UnitSystem.metric),
      (const Amount(200.0), MeasureUnit.g),
    );
  });

  test('convertsRanges', () {
    final (Amount a, MeasureUnit _) = UnitConverter.convert(const Amount(1.0, 2.0), MeasureUnit.cup, UnitSystem.metric);
    expect(a.min, closeTo(235.0, 1e-9));
    expect(a.max!, closeTo(470.0, 1e-9));
  });

  test('labels', () {
    expect(UnitConverter.label(MeasureUnit.cup, false), 'cup');
    expect(UnitConverter.label(MeasureUnit.cup, true), 'cups');
    expect(UnitConverter.label(MeasureUnit.tbsp, true), 'tbsp');
    expect(UnitConverter.label(MeasureUnit.tsp, true), 'tsp');
    expect(UnitConverter.label(MeasureUnit.flOz, true), 'fl oz');
    expect(UnitConverter.label(MeasureUnit.pint, true), 'pints');
    expect(UnitConverter.label(MeasureUnit.quart, false), 'quart');
    expect(UnitConverter.label(MeasureUnit.gallon, true), 'gallons');
    expect(UnitConverter.label(MeasureUnit.l, true), 'L');
    expect(UnitConverter.label(MeasureUnit.ml, true), 'ml');
    expect(UnitConverter.label(MeasureUnit.lb, true), 'lb');
    expect(UnitConverter.label(MeasureUnit.kg, true), 'kg');
    expect(UnitConverter.label(MeasureUnit.inch, true), 'inches');
    expect(UnitConverter.label(MeasureUnit.inch, false), 'inch');
  });
}
