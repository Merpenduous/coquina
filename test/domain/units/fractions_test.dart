// Port of domain/src/test/.../units/FractionsTest.kt (8 tests).
import 'package:coquina/domain/units/units.dart';
import 'package:test/test.dart';

void main() {
  test('formatsCommonFractions', () {
    expect(Fractions.format(0.5), '½');
    expect(Fractions.format(1.0 / 3), '⅓');
    expect(Fractions.format(0.6667), '⅔');
    expect(Fractions.format(0.25), '¼');
    expect(Fractions.format(0.75), '¾');
    expect(Fractions.format(0.125), '⅛');
    expect(Fractions.format(0.375), '⅜');
    expect(Fractions.format(0.625), '⅝');
    expect(Fractions.format(0.875), '⅞');
  });

  test('formatsMixedAndWholeNumbers', () {
    expect(Fractions.format(4.5), '4½');
    expect(Fractions.format(1.333), '1⅓');
    expect(Fractions.format(1.125), '1⅛');
    expect(Fractions.format(2.0), '2');
    expect(Fractions.format(2.02), '2');
    expect(Fractions.format(2.98), '3');
  });

  test('snapsWithinTolerance', () {
    expect(Fractions.format(0.24), '¼');
    expect(Fractions.format(1.49), '1½');
  });

  test('fallsBackToDecimals', () {
    expect(Fractions.format(0.1), '0.1');
    expect(Fractions.format(0.3), '0.3');
    expect(Fractions.format(0.05), '0.05');
  });

  test('largeValuesRound', () {
    expect(Fractions.format(23.7), '24');
    expect(Fractions.format(20.2), '20');
    expect(Fractions.format(12.5), '12½');
    expect(Fractions.format(12.2), '12');
    expect(Fractions.format(10.8), '11');
  });

  test('parsesAllForms', () {
    expect(Fractions.parse('1 1/2')!, closeTo(1.5, 1e-9));
    expect(Fractions.parse('1½')!, closeTo(1.5, 1e-9));
    expect(Fractions.parse('1 ½')!, closeTo(1.5, 1e-9));
    expect(Fractions.parse('½')!, closeTo(0.5, 1e-9));
    expect(Fractions.parse('1.5')!, closeTo(1.5, 1e-9));
    expect(Fractions.parse('3/4')!, closeTo(0.75, 1e-9));
    expect(Fractions.parse('1-1/2')!, closeTo(1.5, 1e-9));
    expect(Fractions.parse('.5')!, closeTo(0.5, 1e-9));
    expect(Fractions.parse(' 12 ')!, closeTo(12.0, 1e-9));
  });

  test('parseRejectsJunk', () {
    expect(Fractions.parse(''), isNull);
    expect(Fractions.parse('abc'), isNull);
    expect(Fractions.parse('1/0'), isNull);
    expect(Fractions.parse('NaN'), isNull);
    expect(Fractions.parse('1 2 3'), isNull);
    expect(Fractions.parse('2 3'), isNull);
  });

  test('roundFriendlySnapsOrRounds', () {
    expect(Fractions.roundFriendly(0.49), closeTo(0.5, 1e-9));
    expect(Fractions.roundFriendly(0.334), closeTo(1.0 / 3, 1e-9));
    expect(Fractions.roundFriendly(1.124), closeTo(1.125, 1e-9));
    expect(Fractions.roundFriendly(0.1), closeTo(0.1, 1e-9));
    expect(Fractions.roundFriendly(4.2299), closeTo(4.23, 0.03)); // snaps to 4¼ or stays 4.23
    expect(Fractions.roundFriendly(24.6), closeTo(25.0, 1e-9));
  });
}
