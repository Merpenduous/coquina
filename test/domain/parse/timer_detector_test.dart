// Port of domain/src/test/.../parse/TimerDetectorTest.kt (8 tests).
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

DetectedTimer _one(String text) => TimerDetector.find(text).single;

String _phrase(String text) {
  final DetectedTimer t = _one(text);
  return text.substring(t.start, t.endExclusive);
}

void main() {
  test('roastMinutes', () {
    final DetectedTimer t = _one('Roast for 35 minutes, until browned.');
    expect(t.label, 'Roast');
    expect(t.seconds, 2100);
    expect(_phrase('Roast for 35 minutes, until browned.'), '35 minutes');
  });

  test('rangeUsesUpperBound', () {
    const String text = 'Bake at 350°F for 10 to 12 min, until golden.';
    final DetectedTimer t = _one(text);
    expect(t.label, 'Bake');
    expect(t.seconds, 720);
    expect(text.substring(t.start, t.endExclusive), '10 to 12 min');
    // Kotlin `t.start until t.endExclusive` (an IntRange: first = start, last = endExclusive - 1).
    expect(t.phrase, (first: t.start, last: t.endExclusive - 1));
  });

  test('hyphenRange', () {
    const String text = 'Simmer gently 45-50 minutes.';
    expect(_one(text).seconds, 3000);
    expect(_one(text).label, 'Simmer');
    expect(_phrase(text), '45-50 minutes');
  });

  test('compoundDuration', () {
    const String text = 'Braise in the oven for 1 hour 15 minutes.';
    expect(_one(text).seconds, 4500);
    expect(_phrase(text), '1 hour 15 minutes');
    expect(_one('Cook 1 hour and 15 minutes').seconds, 4500);
  });

  test('fractionalHoursAndSeconds', () {
    expect(_one('Let the dough rise for 1½ hours.').seconds, 5400);
    expect(_one('Let the dough rise for 1½ hours.').label, 'Rise');
    expect(_one('Boil for 30 seconds.').seconds, 30);
    expect(_one('Chill 2 hrs.').seconds, 7200);
    expect(_one('Chill 2 hrs.').label, 'Chill');
    expect(_one('Refrigerate for 1/2 hour').seconds, 1800);
  });

  test('labelsFromSameSentenceOnly', () {
    const String text = 'Bake the crust. Then wait 5 minutes.';
    expect(_one(text).label, 'Timer');
    final List<DetectedTimer> two = TimerDetector.find('Bake for 25 minutes, then cool for 10 minutes.');
    expect(two.length, 2);
    expect(two[0].label, 'Bake');
    expect(two[1].label, 'Cool');
    expect(_one('Sauté the onions for 5 minutes.').label, 'Sauté');
    expect(_one('Let it sit 10 minutes.').label, 'Let it sit');
    expect(_one('Marinate the chicken for 2 hours.').label, 'Marinate');
  });

  test('ignoresTemperaturesAndPlainNumbers', () {
    expect(TimerDetector.find('Preheat the oven to 350°F.').isEmpty, isTrue);
    expect(TimerDetector.find('Add 2 cups of flour and 400 g sugar.').isEmpty, isTrue);
    expect(TimerDetector.find('').isEmpty, isTrue);
  });

  test('durationParsing', () {
    expect(TimerDetector.parseDurationSeconds('1 hour 15 minutes'), 4500);
    expect(TimerDetector.parseDurationSeconds('1 hr'), 3600);
    expect(TimerDetector.parseDurationSeconds('the onions for 5 minutes'), null);
  });

  // Expected values below were printed by the real Kotlin TimerDetector on JDK 21 (see parsing_parity_test.dart).
  group('Dart:', () {
    test("IGNORE_CASE folds '\u017F', '\u0131', '\u0130' and the Kelvin sign as Kotlin's UNICODE_CASE does", () {
      expect(TimerDetector.find('cook 5 minute\u017F'), const <DetectedTimer>[DetectedTimer('Cook', 300, 5, 14)]);
      expect(TimerDetector.find('\u017Fimmer 5 min'), const <DetectedTimer>[DetectedTimer('Simmer', 300, 7, 12)]);
      expect(TimerDetector.find('R\u0130se 1 hour'), const <DetectedTimer>[DetectedTimer('Rise', 3600, 5, 11)]);
      expect(TimerDetector.find('r\u0131se 1 hour'), const <DetectedTimer>[DetectedTimer('Rise', 3600, 5, 11)]);
      expect(TimerDetector.find('Soa\u212A 1 hour'), const <DetectedTimer>[DetectedTimer('Soak', 3600, 5, 11)]);
      expect(TimerDetector.find('SAUTÉ 5 minutes'), const <DetectedTimer>[DetectedTimer('Sauté', 300, 6, 15)]);
      // Matches, but Kotlin's lowercase() keeps 'ſ', so "ſix" is no number word: no timer.
      expect(TimerDetector.find('bake \u017Fix minutes'), isEmpty);
      // The Kelvin sign is a letter right after the unit.
      expect(TimerDetector.find('cook 5 minutes\u212A'), isEmpty);
    });

    test('a sentence ends at a dot before Kotlin whitespace (NBSP is, U+0085 is not)', () {
      expect(TimerDetector.find('Bake.\u00A05 minutes').single.label, 'Timer');
      expect(TimerDetector.find('Bake.\u00855 minutes').single.label, 'Bake');
    });

    test('huge durations clamp like roundToInt', () {
      expect(TimerDetector.find('cook 99999999999 hours'), const <DetectedTimer>[DetectedTimer('Cook', 2147483647, 5, 22)]);
    });

    test("Java's trim keeps a final U+0085, and the duration still reads", () {
      expect(TimerDetector.parseDurationSeconds('15 minutes\u0085'), 900);
    });
  });
}
