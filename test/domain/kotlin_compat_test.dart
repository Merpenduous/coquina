// Tests for lib/domain/kotlin_compat.dart. Every expected value below was printed by kotlin-stdlib 2.4.21 and
// kotlinx-serialization-json 1.13.0 on JDK 21.0.13 (2026-11-24), the runtime the Kotlin :domain tests use.
import 'dart:async';
import 'dart:convert';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:test/test.dart';

void main() {
  group('javaStringHash', () {
    test('matches String.hashCode on the JVM', () {
      const Map<String, int> expected = <String, int>{
        'hello': 99162322,
        '': 0,
        'Roasted Tomato Basil Soup': -1962089606,
        'jalapeño': -867183297,
        '\u{1F600}': 1772899,
        'polygenelubricants': -2147483648,
        'a': 97,
        'Aa': 2112,
        'BB': 2112,
        'sample-tomato-soup': -1881700809,
        'my-box': -1061205462,
      };
      expected.forEach((String s, int h) => expect(javaStringHash(s), h, reason: s));
    });

    test('javaAbsInt keeps Int.MIN_VALUE negative, like abs() in Kotlin', () {
      expect(javaAbsInt(javaStringHash('polygenelubricants')), -2147483648);
      expect(javaAbsInt(-5), 5);
      expect(javaAbsInt(javaStringHash('Roasted Tomato Basil Soup')) % 4, 1962089606 % 4);
    });
  });

  group('kotlinDoubleToString', () {
    test('prints like Double.toString on JDK 21', () {
      final List<(double, String)> cases = <(double, String)>[
        (0.0, '0.0'),
        (-0.0, '-0.0'),
        (1.0, '1.0'),
        (100.0, '100.0'),
        (0.001, '0.001'),
        (0.0001, '1.0E-4'),
        (1.0E7, '1.0E7'),
        (9999999.0, '9999999.0'),
        (12345.678, '12345.678'),
        (1.5, '1.5'),
        (-2.25, '-2.25'),
        (0.1, '0.1'),
        (0.30000000000000004, '0.30000000000000004'),
        (1.0 / 3, '0.3333333333333333'),
        (2.0 / 3, '0.6666666666666666'),
        (123456789.0, '1.23456789E8'),
        (1.0E21, '1.0E21'),
        (1.0E22, '1.0E22'),
        (1.0E23, '1.0E23'),
        (2.0E23, '2.0E23'),
        (double.minPositive, '4.9E-324'),
        (2 * double.minPositive, '9.9E-324'),
        (double.maxFinite, '1.7976931348623157E308'),
        (4.35, '4.35'),
        (0.66, '0.66'),
        (0.33, '0.33'),
        (1e-7, '1.0E-7'),
        (1.2345e-5, '1.2345E-5'),
        (9.999999999999999E22, '1.0E23'),
        (1.0E100, '1.0E100'),
        (3.0, '3.0'),
        (1234567.0, '1234567.0'),
        (12345678.0, '1.2345678E7'),
        (0.00123, '0.00123'),
        (-0.0005, '-5.0E-4'),
        (1.005, '1.005'),
        (2.675, '2.675'),
        (1.0E15, '1.0E15'),
        (1.0E16, '1.0E16'),
        (double.nan, 'NaN'),
        (double.infinity, 'Infinity'),
        (double.negativeInfinity, '-Infinity'),
        (2.2250738585072014E-308, '2.2250738585072014E-308'),
        (99 * double.minPositive, '4.9E-322'),
      ];
      for (final (double d, String s) in cases) {
        expect(kotlinDoubleToString(d), s, reason: 'bits of $d');
      }
    });

    test('toFloat32 narrows like Kotlin toFloat()', () {
      expect(toFloat32(0.1), 0.10000000149011612);
      expect(toFloat32(1.0 / 3), 0.3333333432674408);
    });
  });

  group('BigDecimal HALF_UP on the shortest decimal string', () {
    test('setScale, stripTrailingZeros and toDouble match BigDecimal.valueOf', () {
      // value, scale, plain, stripped, toDouble printed by Kotlin
      final List<(double, int, String, String, String)> cases = <(double, int, String, String, String)>[
        (1.005, 2, '1.01', '1.01', '1.01'),
        (2.675, 2, '2.68', '2.68', '2.68'),
        (1.0, 2, '1.00', '1', '1.0'),
        (0.125, 2, '0.13', '0.13', '0.13'),
        (0.135, 2, '0.14', '0.14', '0.14'),
        (-1.005, 2, '-1.01', '-1.01', '-1.01'),
        (-0.004, 2, '0.00', '0', '0.0'),
        (-0.005, 2, '-0.01', '-0.01', '-0.01'),
        (-0.0, 2, '0.00', '0', '0.0'),
        (0.0, 0, '0', '0', '0.0'),
        (1.0E-4, 3, '0.000', '0', '0.0'),
        (1.0E-4, 4, '0.0001', '0.0001', '1.0E-4'),
        (5.0E-5, 4, '0.0001', '0.0001', '1.0E-4'),
        (1.0E7, 2, '10000000.00', '10000000', '1.0E7'),
        (12345678.9, 0, '12345679', '12345679', '1.2345679E7'),
        (0.5, 0, '1', '1', '1.0'),
        (1.5, 0, '2', '2', '2.0'),
        (2.5, 0, '3', '3', '3.0'),
        (-2.5, 0, '-3', '-3', '-3.0'),
        (0.3333333333333333, 2, '0.33', '0.33', '0.33'),
        (99.995, 2, '100.00', '100', '100.0'),
        (9.995, 2, '10.00', '10', '10.0'),
        (4.35, 1, '4.4', '4.4', '4.4'),
        (0.1 + 0.2, 2, '0.30', '0.3', '0.3'),
        (1.2345E-5, 6, '0.000012', '0.000012', '1.2E-5'),
        (123.0, 3, '123.000', '123', '123.0'),
        (0.06999999999999999, 2, '0.07', '0.07', '0.07'),
        (1.0E21, 1, '1000000000000000000000.0', '1000000000000000000000', '1.0E21'),
        (1.25, 1, '1.3', '1.3', '1.3'),
        (1.35, 1, '1.4', '1.4', '1.4'),
      ];
      for (final (double v, int scale, String plain, String stripped, String asDouble) in cases) {
        expect(bigDecimalHalfUp(v, scale), plain, reason: '$v at $scale');
        expect(bigDecimalStripTrailingZeros(bigDecimalHalfUp(v, scale)), stripped, reason: '$v at $scale');
        expect(kotlinDoubleToString(bigDecimalHalfUpToDouble(v, scale)), asDouble, reason: '$v at $scale');
      }
    });

    test('differs from toStringAsFixed where the binary value is below the half', () {
      expect(1.005.toStringAsFixed(2), '1.00');
      expect(bigDecimalHalfUp(1.005, 2), '1.01');
    });

    test('NaN and a negative scale are refused', () {
      expect(() => bigDecimalHalfUp(double.nan, 2), throwsArgumentError);
      expect(() => bigDecimalHalfUp(1.0, -1), throwsArgumentError);
    });
  });

  group('rounding', () {
    test('Math.round, roundToInt, roundToLong, toInt and toLong match the JVM', () {
      // value, Math.round, roundToInt (null = throws), roundToLong (null = throws), toInt, toLong
      final List<(double, int, int?, int?, int, int)> cases = <(double, int, int?, int?, int, int)>[
        (2.5, 3, 3, 3, 2, 2),
        (-2.5, -2, -2, -2, -2, -2),
        (0.5, 1, 1, 1, 0, 0),
        (-0.5, 0, 0, 0, 0, 0),
        (1.5, 2, 2, 2, 1, 1),
        (-1.5, -1, -1, -1, -1, -1),
        (0.49999999999999994, 0, 0, 0, 0, 0),
        (-0.49999999999999994, 0, 0, 0, 0, 0),
        (2.4999999999999996, 2, 2, 2, 2, 2),
        (1e20, longMaxValue, 2147483647, longMaxValue, 2147483647, longMaxValue),
        (-1e20, longMinValue, -2147483648, longMinValue, -2147483648, longMinValue),
        (3e9, 3000000000, 2147483647, 3000000000, 2147483647, 3000000000),
        (-3e9, -3000000000, -2147483648, -3000000000, -2147483648, -3000000000),
        (4503599627370497.0, 4503599627370497, 2147483647, 4503599627370497, 2147483647, 4503599627370497),
        (-4503599627370497.0, -4503599627370497, -2147483648, -4503599627370497, -2147483648, -4503599627370497),
        (0.0, 0, 0, 0, 0, 0),
        (-0.0, 0, 0, 0, 0, 0),
        (double.nan, 0, null, null, 0, 0),
        (1.0E19, longMaxValue, 2147483647, longMaxValue, 2147483647, longMaxValue),
        (-1.0E19, longMinValue, -2147483648, longMinValue, -2147483648, longMinValue),
        (2147483647.5, 2147483648, 2147483647, 2147483648, 2147483647, 2147483647),
        (-2147483648.5, -2147483648, -2147483648, -2147483648, -2147483648, -2147483648),
      ];
      for (final (double d, int round, int? toInt, int? toLong, int trunc, int truncLong) in cases) {
        expect(javaMathRound(d), round, reason: 'Math.round($d)');
        if (toInt == null) {
          expect(() => kotlinRoundToInt(d), throwsArgumentError);
        } else {
          expect(kotlinRoundToInt(d), toInt, reason: 'roundToInt($d)');
        }
        if (toLong == null) {
          expect(() => kotlinRoundToLong(d), throwsArgumentError);
        } else {
          expect(kotlinRoundToLong(d), toLong, reason: 'roundToLong($d)');
        }
        expect(kotlinDoubleToInt(d), trunc, reason: 'toInt($d)');
        expect(kotlinDoubleToLong(d), truncLong, reason: 'toLong($d)');
      }
    });

    test('Dart round() differs for negative halves', () {
      expect((-2.5).round(), -3);
      expect(javaMathRound(-2.5), -2);
    });

    test('toInt32 wraps like Kotlin Int', () {
      expect(toInt32(intMaxValue + 1), intMinValue);
      expect(toInt32(31 * 99162322), -1220935314); // 3074031982 wraps past Int.MAX_VALUE
    });
  });

  // kotlinToLongOrNull is also checked against 50 JVM-recorded cases in test/domain/units/units_parity_test.dart.
  // kotlinToIntOrNull runs the same stdlib algorithm with Int limits; these are its edges.
  group('toLongOrNull / toIntOrNull', () {
    test('kotlinToLongOrNull edges', () {
      expect(kotlinToLongOrNull('9223372036854775807'), longMaxValue);
      expect(kotlinToLongOrNull('9223372036854775808'), isNull);
      expect(kotlinToLongOrNull('-9223372036854775808'), longMinValue);
      expect(kotlinToLongOrNull('-9223372036854775809'), isNull);
      expect(kotlinToLongOrNull('+12'), 12);
    });

    test('kotlinToIntOrNull edges', () {
      expect(kotlinToIntOrNull('2147483647'), intMaxValue);
      expect(kotlinToIntOrNull('2147483648'), isNull);
      expect(kotlinToIntOrNull('-2147483648'), intMinValue);
      expect(kotlinToIntOrNull('-2147483649'), isNull);
      expect(kotlinToIntOrNull('+7'), 7);
      expect(kotlinToIntOrNull('-0'), 0);
      expect(kotlinToIntOrNull('007'), 7);
      expect(kotlinToIntOrNull('١٢'), 12); // Arabic-Indic digits: Character.digit reads any Nd digit
      expect(kotlinToIntOrNull('３'), 3); // fullwidth 3
      for (final String bad in <String>['', '+', '-', ' 7', '7 ', '0x1A', '1.0', '1_000', '1e3', '--1']) {
        expect(kotlinToIntOrNull(bad), isNull, reason: bad);
        expect(kotlinToLongOrNull(bad), isNull, reason: bad);
      }
    });
  });

  group('doubles: equality and coerceIn', () {
    test('kotlinDoubleEquals is Double.compare semantics', () {
      expect(kotlinDoubleEquals(0.0, -0.0), isFalse);
      expect(kotlinDoubleEquals(double.nan, double.nan), isTrue);
      expect(kotlinDoubleEquals(null, null), isTrue);
      expect(kotlinDoubleEquals(1.0, null), isFalse);
      expect(kotlinDoubleEquals(0.5, 0.5), isTrue);
    });

    test('coerceIn keeps NaN and -0.0, unlike clamp', () {
      expect(double.nan.coerceIn(0.0, 1.0).isNaN, isTrue);
      expect(double.nan.clamp(0.0, 1.0), 1.0);
      expect((-0.0).coerceIn(0.0, 1.0).isNegative, isTrue);
      expect(1.5.coerceIn(0.0, 1.0), 1.0);
      expect((-1.0).coerceIn(0.0, 1.0), 0.0);
      expect(0.25.coerceAtLeast(0.5), 0.5);
      expect(0.75.coerceAtMost(0.5), 0.5);
      expect(7.coerceIn(0, 5), 5);
      expect((-2).coerceAtLeast(0), 0);
      expect(() => 1.0.coerceIn(1.0, 0.0), throwsArgumentError);
    });
  });

  group('KotlinChar', () {
    test('predicates and simple case mappings match java.lang.Character', () {
      // code unit, flags (isLetter isDigit isLetterOrDigit isWhitespace isUpperCase isLowerCase), upper, lower
      final List<(int, String, int, int)> cases = <(int, String, int, int)>[
        (0x0061, '101001', 0x0041, 0x0061),
        (0x005A, '101010', 0x005A, 0x007A),
        (0x0035, '011000', 0x0035, 0x0035),
        (0x005F, '000000', 0x005F, 0x005F),
        (0x0020, '000100', 0x0020, 0x0020),
        (0x0009, '000100', 0x0009, 0x0009),
        (0x000B, '000100', 0x000B, 0x000B),
        (0x001C, '000100', 0x001C, 0x001C),
        (0x001F, '000100', 0x001F, 0x001F),
        (0x0085, '000000', 0x0085, 0x0085),
        (0x00A0, '000100', 0x00A0, 0x00A0),
        (0x1680, '000100', 0x1680, 0x1680),
        (0x2007, '000100', 0x2007, 0x2007),
        (0x200B, '000000', 0x200B, 0x200B),
        (0x2028, '000100', 0x2028, 0x2028),
        (0x202F, '000100', 0x202F, 0x202F),
        (0x3000, '000100', 0x3000, 0x3000),
        (0xFEFF, '000000', 0xFEFF, 0xFEFF),
        (0x180E, '000000', 0x180E, 0x180E),
        (0x00E9, '101001', 0x00C9, 0x00E9),
        (0x00C9, '101010', 0x00C9, 0x00E9),
        (0x00DF, '101001', 0x00DF, 0x00DF),
        (0x0130, '101010', 0x0130, 0x0069),
        (0x0131, '101001', 0x0049, 0x0131),
        (0x03C2, '101001', 0x03A3, 0x03C2),
        (0x03A3, '101010', 0x03A3, 0x03C3),
        (0x2160, '000010', 0x2160, 0x2170),
        (0x2170, '000001', 0x2160, 0x2170),
        (0x24B6, '000010', 0x24B6, 0x24D0),
        (0x24D0, '000001', 0x24B6, 0x24D0),
        (0x02C5, '000000', 0x02C5, 0x02C5),
        (0x01C5, '101000', 0x01C4, 0x01C6),
        (0x0660, '011000', 0x0660, 0x0660),
        (0xFF15, '011000', 0xFF15, 0xFF15),
        (0x2155, '000000', 0x2155, 0x2155),
        (0x00B2, '000000', 0x00B2, 0x00B2),
        (0x01F3, '101001', 0x01F1, 0x01F3),
        (0x01F2, '101000', 0x01F1, 0x01F3),
        (0x01F1, '101010', 0x01F1, 0x01F3),
        (0x1FB3, '101001', 0x1FBC, 0x1FB3),
        (0x1FBC, '101000', 0x1FBC, 0x1FB3),
        (0x10D0, '101001', 0x1C90, 0x10D0),
        (0x1C90, '101010', 0x1C90, 0x10D0),
        (0xD83D, '000000', 0xD83D, 0xD83D),
        (0xDE00, '000000', 0xDE00, 0xDE00),
        (0x0301, '000000', 0x0301, 0x0301),
        (0x02B0, '101001', 0x02B0, 0x02B0),
        (0x00AA, '101001', 0x00AA, 0x00AA),
        (0x4E2D, '101000', 0x4E2D, 0x4E2D),
        (0x0345, '000001', 0x0399, 0x0345),
        (0x0149, '101001', 0x0149, 0x0149),
        (0xFB01, '101001', 0xFB01, 0xFB01),
        (0x1E9E, '101010', 0x1E9E, 0x00DF),
        (0x212A, '101010', 0x212A, 0x006B),
        (0x2126, '101010', 0x2126, 0x03C9),
        (0x03A9, '101010', 0x03A9, 0x03C9),
        (0x1D2C, '101001', 0x1D2C, 0x1D2C),
        (0xA7AE, '101010', 0xA7AE, 0x026A),
      ];
      for (final (int c, String flags, int upper, int lower) in cases) {
        final String hex = c.toRadixString(16);
        final String got = <bool>[
          KotlinChar.isLetter(c),
          KotlinChar.isDigit(c),
          KotlinChar.isLetterOrDigit(c),
          KotlinChar.isWhitespace(c),
          KotlinChar.isUpperCase(c),
          KotlinChar.isLowerCase(c),
        ].map((bool b) => b ? '1' : '0').join();
        expect(got, flags, reason: 'flags of U+$hex');
        expect(KotlinChar.uppercaseChar(c), upper, reason: 'uppercaseChar U+$hex');
        expect(KotlinChar.lowercaseChar(c), lower, reason: 'lowercaseChar U+$hex');
      }
    });

    test('equalsIgnoreCase is per char, upper then lower', () {
      expect('ss'.equalsIgnoreCase('ß'), isFalse);
      expect('İ'.equalsIgnoreCase('i'), isTrue);
      expect('ı'.equalsIgnoreCase('I'), isTrue);
      expect('k'.equalsIgnoreCase('K'), isTrue);
      expect('σ'.equalsIgnoreCase('ς'), isTrue);
      expect('İ'.equalsIgnoreCase('ı'), isTrue);
      expect('K'.equalsIgnoreCase('k'), isTrue);
      expect('STRASSE'.containsIgnoreCase('stra'), isTrue);
      expect('İstanbul'.startsWithIgnoreCase('i'), isTrue);
      expect('Snacks'.endsWithIgnoreCase('KS'), isTrue);
      expect('abc'.indexOfIgnoreCase('C'), 2);
      expect('abc'.indexOfIgnoreCase('d'), -1);
    });
  });

  group('strings', () {
    test('kotlinLowercase and kotlinUppercase match Locale.ROOT case mapping', () {
      final List<(String, String, String)> cases = <(String, String, String)>[
        ('İstanbul', 'i̇stanbul', 'İSTANBUL'),
        ('STRASSE ß', 'strasse ß', 'STRASSE SS'),
        ('ΟΔΟΣ ΟΔΟΣ', 'οδος οδος',
            'ΟΔΟΣ ΟΔΟΣ'),
        ('ﬁne', 'ﬁne', 'FINE'),
        ('ẞ', 'ß', 'ẞ'),
        ('JalapeÑo', 'jalapeño', 'JALAPEÑO'),
        ('ǅ', 'ǆ', 'Ǆ'),
        ('ŉ', 'ŉ', 'ʼN'),
        ('ΑΣ', 'ας', 'ΑΣ'),
        ('Σ', 'σ', 'Σ'),
        ('ΑΣΑ', 'ασα', 'ΑΣΑ'),
        ('ΑΣ.', 'ας.', 'ΑΣ.'),
        ('Α.Σ', 'α.ς', 'Α.Σ'),
        ("ΑΣ'", "ας'", "ΑΣ'"),
        ('ΑΣ1', 'ας1', 'ΑΣ1'),
        ('ΆΣ', 'άς', 'ΆΣ'),
        ('ΟΔΟΣ ΚΑΙ', 'οδος και',
            'ΟΔΟΣ ΚΑΙ'),
        ('İİ', 'i̇i̇', 'İİ'),
        ('ﬃ ß', 'ﬃ ß', 'FFI SS'),
        ('აბ', 'აბ', 'ᲐᲑ'),
        ('\u{10400}', '\u{10428}', '\u{10400}'),
        ('Plain ASCII 123', 'plain ascii 123', 'PLAIN ASCII 123'),
      ];
      for (final (String s, String lower, String upper) in cases) {
        expect(s.kotlinLowercase(), lower, reason: 'lowercase of $s');
        expect(s.kotlinUppercase(), upper, reason: 'uppercase of $s');
      }
      // Dart's own mapping misses these.
      expect('İ'.toLowerCase(), 'i');
      expect('ß'.toUpperCase(), 'ß');
    });

    test('kotlinTrim and kotlinIsBlank use Kotlin whitespace', () {
      expect('\u0085\u001C a ﻿　 '.kotlinTrim(), '\u0085\u001C a ﻿');
      expect('\u0085\u001C a ﻿　 '.trim(), '\u001C a'); // Dart differs
      expect('\u001C x \u001F'.kotlinTrimStart(), 'x \u001F');
      expect('\u001C x \u001F'.kotlinTrimEnd(), '\u001C x');
      expect('  \t'.kotlinIsBlank, isTrue);
      expect('﻿'.kotlinIsBlank, isFalse);
      expect(''.kotlinIsBlank, isTrue);
      expect(' a '.kotlinIsNotBlank, isTrue);
      expect('..flour. '.trimEndChars('. '), '..flour');
      expect('..flour. '.trimChars('. '), 'flour');
      expect('..flour. '.trimStartChars('.'), 'flour. ');
    });

    test('take, drop, takeLast, dropLast never throw past the end', () {
      expect('abc'.take(5), 'abc');
      expect('abc'.take(2), 'ab');
      expect('abc'.drop(5), '');
      expect('abc'.drop(1), 'bc');
      expect('abc'.takeLast(2), 'bc');
      expect('abc'.takeLast(9), 'abc');
      expect('abc'.dropLast(1), 'ab');
      expect('abc'.dropLast(9), '');
      expect(() => 'abc'.take(-1), throwsArgumentError);
      expect(<int>[1, 2, 3].takeLast(2), <int>[2, 3]);
      expect(<int>[1, 2, 3].dropLast(5), <int>[]);
    });

    test('substring helpers and prefixes', () {
      expect('a?b#c'.substringBefore('?'), 'a');
      expect('abc'.substringBefore('?'), 'abc');
      expect('a/b/c'.substringAfter('/'), 'b/c');
      expect('a/b/c'.substringAfterLast('/'), 'c');
      expect('a/b/c'.substringBeforeLast('/'), 'a/b');
      expect('abc'.substringAfter('x', ''), '');
      expect('plan:e1'.removePrefix('plan:'), 'e1');
      expect('code/'.removeSuffix('/'), 'code');
      expect('mix well'.replaceFirstCharUppercase(), 'Mix well');
      expect('ßa'.replaceFirstCharUppercase(), 'ßa');
      expect('Mix'.replaceFirstCharLowercase(), 'mix');
    });

    test('kotlinLines and kotlinSplit keep the empty strings Kotlin keeps', () {
      expect('a\nb\r\nc\rd\n'.kotlinLines(), <String>['a', 'b', 'c', 'd', '']);
      expect('a\n'.kotlinLines(), <String>['a', '']);
      expect(''.kotlinLines(), <String>['']);
      expect('abc'.kotlinSplit(RegExp('')), <String>['', 'a', 'b', 'c', '']);
      expect('ab'.kotlinSplit(RegExp('x*')), <String>['', 'a', 'b', '']);
      expect(',a,,'.kotlinSplit(RegExp(',')), <String>['', 'a', '', '']);
      expect('abc'.kotlinSplit(''), <String>['', 'a', 'b', 'c', '']);
      expect('a,b,'.kotlinSplit(','), <String>['a', 'b', '']);
      expect('a,b,c'.kotlinSplit(',', limit: 2), <String>['a', 'b,c']);
      expect('abc'.kotlinSplit(','), <String>['abc']);
      // Dart's own split drops the empty edges.
      expect('abc'.split(''), <String>['a', 'b', 'c']);
    });

    test('kotlinReplace uses Java replacement syntax', () {
      expect('1 - 1/2'.kotlinReplace(RegExp(r'(\d)\s*-\s*(\d+/\d+)'), r'$1 $2'), '1 1/2');
      expect('xax'.kotlinReplace(RegExp('(a)'), r'[\$1 $1]'), r'x[$1 a]x');
      expect('350 degrees F'.kotlinReplace(RegExp(r'(\d+) degrees F'), r'$1°F'), '350°F');
      expect('a1b2'.kotlinReplaceFirst(RegExp(r'(\d)'), r'<$1>'), 'a<1>b2');
      expect('ab'.kotlinReplace(RegExp('(?<x>a)'), r'${x}!'), 'a!b');
      expect('ab'.kotlinReplace(RegExp('(a)|(b)'), r'[$2]'), '[][b]');
      expect(() => 'a'.kotlinReplace(RegExp('a'), r'$1'), throwsRangeError);
      expect(() => 'a'.kotlinReplace(RegExp('a'), r'$x'), throwsArgumentError);
    });

    test('kotlinMatches needs the whole input', () {
      expect('12'.kotlinMatches(RegExp(r'\d+')), isTrue);
      expect('12a'.kotlinMatches(RegExp(r'\d+')), isFalse);
      expect('ab'.kotlinMatches(RegExp('a|ab')), isTrue);
      expect('users/u1/recipes/r1/${'a' * 32}.jpg'.kotlinMatchEntire(RegExp(r'^users/([A-Za-z0-9_-]+)/(recipes|cooks)/([^/]+)/([0-9a-f]{32})\.jpg$'))?.group(2),
          'recipes');
    });
  });

  group('JavaRegex', () {
    List<int> positions(String pattern, String s, {bool unicode = false}) =>
        RegExp(pattern, unicode: unicode).allMatches(s).map((Match m) => m.start).toList();

    test(r'wordBoundary is JDK 21 \b (marks after a letter or digit are word chars)', () {
      final List<(String, List<int>)> cases = <(String, List<int>)>[
        ('café x', <int>[0, 5, 6, 7]),
        ('é́x', <int>[1, 3]),
        ('_́a', <int>[0, 1, 2, 3]),
        ('á́b', <int>[0, 4]),
        (' ́a', <int>[2, 3]),
        ('1́', <int>[0, 2]),
        ('café', <int>[0, 3]),
        ('a-b c_d', <int>[0, 1, 2, 3, 4, 7]),
        ('xéy', <int>[0, 1, 2, 3]),
        ('́', <int>[]),
        ('\u{1D400}a', <int>[2, 3]),
        ('naïve näive', <int>[0, 2, 3, 5, 6, 12]),
        ('a‍b', <int>[0, 1, 2, 3]),
      ];
      for (final (String s, List<int> expected) in cases) {
        expect(positions(JavaRegex.wordBoundary, s, unicode: true), expected, reason: s);
      }
      expect(positions(r'\b', 'café x'), <int>[0, 4, 6, 7]); // Dart's own \b differs
      expect(positions(JavaRegex.nonWordBoundary, 'ab', unicode: true), <int>[1]);
    });

    test(r'dollar is Java $ (also before one final line terminator)', () {
      final List<(String, List<int>)> cases = <(String, List<int>)>[
        ('ab', <int>[2]),
        ('ab\n', <int>[2, 3]),
        ('ab\r\n', <int>[2, 4]),
        ('ab\r', <int>[2, 3]),
        ('ab\u0085', <int>[2, 3]),
        ('ab ', <int>[2, 3]),
        ('ab\n\n', <int>[3, 4]),
        ('a\nb', <int>[3]),
      ];
      for (final (String s, List<int> expected) in cases) {
        expect(positions(JavaRegex.dollar, s), expected, reason: jsonEncode(s));
      }
      expect(RegExp('foo${JavaRegex.dollar}').hasMatch('foo\n'), isTrue);
      expect(RegExp(r'foo$').hasMatch('foo\n'), isFalse);
    });

    test('ignore-case trap: Java folds ASCII only; Dart non-unicode does too for ASCII patterns', () {
      // Java: (?i)s !~ 'ſ', (?i)k !~ Kelvin sign, (?i)é !~ 'É' (all false on JDK 21).
      expect(RegExp('s', caseSensitive: false).hasMatch('ſ'), isFalse);
      expect(RegExp('k', caseSensitive: false).hasMatch('K'), isFalse);
      expect(RegExp('s', caseSensitive: false, unicode: true).hasMatch('ſ'), isTrue); // differs from Java
      expect(RegExp('é', caseSensitive: false).hasMatch('É'), isTrue); // differs from Java
    });

    test(r'whitespace is Java \s (ASCII only) and dot excludes U+0085', () {
      expect(RegExp('^${JavaRegex.whitespace}\$').hasMatch(' '), isFalse);
      expect(RegExp(r'^\s$').hasMatch(' '), isTrue); // Dart differs
      expect(RegExp('^${JavaRegex.whitespace}\$').hasMatch('\u000b'), isTrue);
      expect(RegExp('^[^${JavaRegex.whitespaceChars}]\$').hasMatch(' '), isTrue);
      expect(RegExp('^${JavaRegex.nonWhitespace}\$').hasMatch('x'), isTrue);
      expect(RegExp('^${JavaRegex.dot}\$').hasMatch('\u0085'), isFalse);
      expect(RegExp('^${JavaRegex.dot}\$').hasMatch(' '), isFalse);
      expect(RegExp('^${JavaRegex.kotlinWhitespace}+\$').hasMatch('  \t\u001c'), isTrue);
      expect(RegExp('^${JavaRegex.kotlinWhitespace}\$').hasMatch('﻿'), isFalse);
    });
  });

  group('normalizeNfd', () {
    test('matches java.text.Normalizer NFD', () {
      final List<(String, String)> cases = <(String, String)>[
        ('jalapeño', 'jalapeño'),
        ('sauté', 'sauté'),
        ('İstanbul', 'İstanbul'),
        ('ﬁ', 'ﬁ'),
        ('Å', 'Å'),
        ('한', '한'),
        ('ẛ̣', 'ẛ̣'),
        ('\uD800x', '\uD800x'),
        ('café crème brûlée', 'café crème brûlée'),
      ];
      for (final (String s, String nfd) in cases) {
        expect(normalizeNfd(s), nfd, reason: jsonEncode(s));
      }
      final String jalapeno = normalizeNfd('jalapeño');
      expect(jalapeno.codeUnitAt(6), 0x6E);
      expect(jalapeno.codeUnitAt(7), 0x0303);
      expect(normalizeNfc('jalapeño'), 'jalapeño');
    });
  });

  group('javaUrlEncode', () {
    test('matches URLEncoder.encode(s, UTF_8)', () {
      final Map<String, String> cases = <String, String>{
        'salt & pepper': 'salt+%26+pepper',
        'jalapeño': 'jalape%C3%B1o',
        "a*b-c_d.e~f!g'h(i)j": 'a*b-c_d.e%7Ef%21g%27h%28i%29j',
        '50% off+more/x?y=z#': '50%25+off%2Bmore%2Fx%3Fy%3Dz%23',
        '\u{1F345} tomato': '%F0%9F%8D%85+tomato',
      };
      cases.forEach((String s, String encoded) => expect(javaUrlEncode(s), encoded, reason: s));
    });
  });

  group('dates', () {
    test('epoch days and ISO days of week match java.time.LocalDate', () {
      final List<(String, int, int)> cases = <(String, int, int)>[
        ('1970-01-01', 0, 4),
        ('2026-11-24', 20781, 2),
        ('1969-12-31', -1, 3),
        ('2000-02-29', 11016, 2),
        ('1900-03-01', -25508, 4),
        ('0001-01-01', -719162, 1),
        ('2024-03-10', 19792, 7), // a US DST change day
        ('2038-01-19', 24855, 2),
      ];
      for (final (String iso, int epochDay, int dow) in cases) {
        final LocalDate d = LocalDate.parse(iso);
        expect(d.toEpochDay(), epochDay, reason: iso);
        expect(d.dayOfWeek.value, dow, reason: iso);
        expect(LocalDate.ofEpochDay(epochDay), d, reason: iso);
        expect(d.toString(), iso);
        expect(epochDayOf(d.year, d.month, d.dayOfMonth), epochDay);
        expect(dateOfEpochDay(epochDay), DateTime.utc(d.year, d.month, d.dayOfMonth));
      }
      expect(LocalDate.ofEpochDay(20000).toString(), '2024-10-04');
    });

    test('toString pads and signs years like Java', () {
      expect(LocalDate.of(1, 1, 1).toString(), '0001-01-01');
      expect(LocalDate.of(-1, 1, 1).toString(), '-0001-01-01');
      expect(LocalDate.of(10000, 1, 1).toString(), '+10000-01-01');
      expect(LocalDate.of(999, 12, 31).toString(), '0999-12-31');
    });

    test('names, arithmetic and validation', () {
      expect(DayOfWeek.values.map((DayOfWeek d) => d.shortName).join(','), 'Mon,Tue,Wed,Thu,Fri,Sat,Sun');
      expect(<String>[for (int m = 1; m <= 12; m++) LocalDate.of(2026, m, 1).monthShortName].join(','),
          'Jan,Feb,Mar,Apr,May,Jun,Jul,Aug,Sep,Oct,Nov,Dec');
      final LocalDate d = LocalDate.of(2024, 2, 28);
      expect(d.plusDays(1), LocalDate.of(2024, 2, 29));
      expect(d.plusDays(2), LocalDate.of(2024, 3, 1));
      expect(d.minusDays(59), LocalDate.of(2023, 12, 31));
      expect(d.lengthOfMonth, 29);
      expect(d.isBefore(d.plusDays(1)), isTrue);
      expect(d.isAfter(d.plusDays(1)), isFalse);
      expect(d.dayOfYear, 59);
      expect(() => LocalDate.of(2023, 2, 29), throwsArgumentError);
      expect(() => LocalDate.of(2023, 13, 1), throwsArgumentError);
      expect(DayOfWeek.monday.toString(), 'MONDAY');
    });
  });

  group('KotlinRandom (XorWow)', () {
    List<int> ints(KotlinRandom r, int n, int Function(KotlinRandom) draw) => <int>[for (int i = 0; i < n; i++) draw(r)];

    test('Random(seed).nextInt() matches kotlin.random', () {
      final Map<int, List<int>> expected = <int, List<int>>{
        1: <int>[600123930, -1531902544, -527218591, -1598672019, -541439398],
        42: <int>[972016666, 1740578880, -408207414, -112774692, 1162768683],
        0: <int>[-1934310868, 1409199696, -649160781, -1454478562, -1464141532],
        -1: <int>[-280203964, -1115932487, -2122700674, 1389910083, 1386645512],
        123456789: <int>[-1501324036, 735685101, 1447161869, 934827088, 1029833079],
        -2147483648: <int>[-468773749, -303786953, 2109491522, 1936655093, 905126675],
      };
      expected.forEach((int seed, List<int> values) {
        expect(ints(KotlinRandom(seed), 5, (KotlinRandom r) => r.nextInt()), values, reason: 'seed $seed');
      });
    });

    test('bounded draws, doubles, longs and booleans match kotlin.random', () {
      expect(ints(KotlinRandom(42), 10, (KotlinRandom r) => r.nextInt(10)), <int>[3, 0, 1, 2, 1, 2, 1, 0, 9, 7]);
      expect(ints(KotlinRandom(7), 8, (KotlinRandom r) => r.nextInt(16)), <int>[15, 0, 8, 5, 5, 11, 14, 13]);
      expect(ints(KotlinRandom(5), 6, (KotlinRandom r) => r.nextInt(-3, 17)), <int>[-2, 3, 11, 11, 13, 13]);
      expect(ints(KotlinRandom(9), 4, (KotlinRandom r) => r.nextInt(intMinValue, intMaxValue)),
          <int>[62774084, -1649577990, 213265597, 458412605]);
      expect(ints(KotlinRandom(1000), 5, (KotlinRandom r) => r.nextInt(1000000007)),
          <int>[905852978, 744891055, 68440966, 98000135, 485764254]);
      final KotlinRandom d = KotlinRandom(3);
      expect(<double>[for (int i = 0; i < 4; i++) d.nextDouble()],
          <double>[0.505390207755844, 0.9402157036280201, 0.46892398222479326, 0.9704525903306145]);
      final KotlinRandom l = KotlinRandom(11);
      expect(<int>[for (int i = 0; i < 3; i++) l.nextLong()],
          <int>[7014864095688199764, 4381742073342526868, 5318133552599439978]);
      expect(<bool>[for (int i = 0; i < 6; i++) l.nextBoolean()], <bool>[true, false, true, false, true, false]);
      expect(() => KotlinRandom(1).nextInt(0), throwsArgumentError);
      expect(() => KotlinRandom(1).nextInt(5, 5), throwsArgumentError);
    });

    test('shuffled(Random(seed)) matches Kotlin', () {
      final List<int> digits = List<int>.generate(10, (int i) => i);
      expect(kotlinShuffled(digits, KotlinRandom(1)), <int>[1, 4, 0, 6, 2, 8, 9, 7, 3, 5]);
      expect(kotlinShuffled(digits, KotlinRandom(42)), <int>[5, 0, 4, 9, 2, 8, 1, 7, 6, 3]);
      final KotlinRandom r = KotlinRandom(1);
      expect(kotlinShuffled(<String>['a', 'b', 'c', 'd', 'e'], r), <String>['e', 'd', 'b', 'c', 'a']);
      expect(kotlinShuffled(<String>['a', 'b', 'c', 'd', 'e'], r), <String>['a', 'c', 'd', 'b', 'e']);
      expect(digits, List<int>.generate(10, (int i) => i), reason: 'shuffled copies');
    });

    test('the default random stays in range', () {
      for (int i = 0; i < 200; i++) {
        final int v = KotlinRandom.defaultRandom.nextInt(7);
        expect(v >= 0 && v < 7, isTrue);
        final double d = KotlinRandom.defaultRandom.nextDouble();
        expect(d >= 0 && d < 1, isTrue);
      }
    });
  });

  group('sorting', () {
    test('sortedBy is stable and puts nulls first', () {
      final List<(String, int?)> items = <(String, int?)>[('a', 2), ('b', 1), ('c', 2), ('d', null), ('e', 1), ('f', 2)];
      expect(sortedBy(items, ((String, int?) e) => e.$2).map(((String, int?) e) => e.$1).join(), 'dbeacf');
      expect(sortedByDescending(items, ((String, int?) e) => e.$2).map(((String, int?) e) => e.$1).join(), 'acfbed');
      expect(items.first.$1, 'a', reason: 'the input is not changed');
    });

    test('stable for many equal keys (Dart List.sort is not)', () {
      final List<(int, int)> items = <(int, int)>[for (int i = 0; i < 200; i++) (i % 3, i)];
      final List<(int, int)> sorted = sortedWith(items, ((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));
      for (int i = 1; i < sorted.length; i++) {
        if (sorted[i].$1 == sorted[i - 1].$1) expect(sorted[i].$2 > sorted[i - 1].$2, isTrue);
      }
      final List<(int, int)> inPlace = List<(int, int)>.of(items);
      sortBy(inPlace, ((int, int) e) => e.$1);
      expect(inPlace, sorted);
    });

    test('compareBy, thenBy, thenByDescending, reversed', () {
      final List<(String, int)> items = <(String, int)>[('b', 1), ('a', 2), ('b', 0), ('a', 1)];
      final Comparator<(String, int)> c = compareBy<(String, int)>(<Comparable<Object?>? Function((String, int))>[
        ((String, int) e) => e.$1,
      ]).thenByDescending(((String, int) e) => e.$2);
      expect(sortedWith(items, c), <(String, int)>[('a', 2), ('a', 1), ('b', 1), ('b', 0)]);
      expect(sortedWith(items, c.reversed()), <(String, int)>[('b', 0), ('b', 1), ('a', 1), ('a', 2)]);
      final Comparator<(String, int)> byNum = compareByDescending<(String, int)>(((String, int) e) => e.$2)
          .thenBy(((String, int) e) => e.$1);
      expect(sortedWith(items, byNum), <(String, int)>[('a', 2), ('a', 1), ('b', 1), ('b', 0)]);
      expect(sortedNatural(<String>['b', 'a', 'C']), <String>['C', 'a', 'b']);
      expect(sortedNaturalDescending(<int>[1, 3, 2]), <int>[3, 2, 1]);
      expect(compareValues(null, 'a'), -1);
    });

    test('maxByOrNull and minByOrNull keep the first of equal keys; distinctBy keeps the first', () {
      final List<(String, int)> items = <(String, int)>[('a', 1), ('b', 3), ('c', 3), ('d', 0), ('e', 0)];
      expect(maxByOrNull(items, ((String, int) e) => e.$2)!.$1, 'b');
      expect(minByOrNull(items, ((String, int) e) => e.$2)!.$1, 'd');
      expect(maxByOrNull(<int>[], (int e) => e), isNull);
      expect(distinctBy(items, ((String, int) e) => e.$2).map(((String, int) e) => e.$1).join(), 'abd');
    });
  });

  group('kotlinx JSON', () {
    test('kotlinJsonEncode prints like kotlinx', () {
      expect(kotlinJsonEncode(1.0), '1.0');
      expect(kotlinJsonEncode(1.0E7), '1.0E7');
      expect(kotlinJsonEncode(1.0E-4), '1.0E-4');
      expect(kotlinJsonEncode(0.5), '0.5');
      expect(kotlinJsonEncode(-0.0), '-0.0');
      expect(kotlinJsonEncode(100.0), '100.0');
      expect(kotlinJsonEncode('a"b\\c\n\t\u0001\u001f/é \uD800\u007f'),
          '"a\\"b\\\\c\\n\\t\\u0001\\u001f/é \uD800\u007f"');
      expect(
        kotlinJsonEncode(<String, Object?>{
          'a': 1.0E7,
          'b': 'x',
          'c': <Object?>[1, 2.5, null, true],
        }),
        '{"a":1.0E7,"b":"x","c":[1,2.5,null,true]}',
      );
      expect(jsonEncode(1.0E7), '10000000.0'); // why kotlinJsonEncode exists
      expect(() => kotlinJsonEncode(double.nan), throwsArgumentError);
      expect(() => kotlinJsonEncode(Object()), throwsArgumentError);
    });

    test('decoders accept and refuse what kotlinx does', () {
      // JSON text, then: Int, Long, Double, Boolean, String (null = kotlinx threw)
      final List<(String, int?, int?, double?, bool?, String?)> cases = <(String, int?, int?, double?, bool?, String?)>[
        ('4', 4, 4, 4.0, null, null),
        ('4.0', null, null, 4.0, null, null),
        ('"4"', 4, 4, 4.0, null, '4'),
        ('3000000000', null, 3000000000, 3.0E9, null, null),
        ('null', null, null, null, null, null),
        ('true', null, null, null, true, null),
        ('"true"', null, null, null, true, 'true'),
        ('"false"', null, null, null, false, 'false'),
        // Review 2026-11-24, probed on kotlinx 1.13: quoted booleans fold ASCII case.
        ('"TRUE"', null, null, null, true, 'TRUE'),
        ('"True"', null, null, null, true, 'True'),
        ('"FALSE"', null, null, null, false, 'FALSE'),
        ('"yes"', null, null, null, null, 'yes'),
      ];
      T? attempt<T>(JsonDecode<T> decode, Object? v) {
        try {
          return decode(v, 'x');
        } on SerializationException {
          return null;
        }
      }

      for (final (String text, int? i, int? l, double? d, bool? b, String? s) in cases) {
        final Object? v = jsonDecode(text);
        expect(attempt(KotlinJson.decodeInt, v), i, reason: 'Int from $text');
        expect(attempt(KotlinJson.decodeLong, v), l, reason: 'Long from $text');
        expect(attempt(KotlinJson.decodeDouble, v), d, reason: 'Double from $text');
        expect(attempt(KotlinJson.decodeBoolean, v), b, reason: 'Boolean from $text');
        expect(attempt(KotlinJson.decodeString, v), s, reason: 'String from $text');
      }
      expect(() => KotlinJson.decodeDouble('NaN', 'x'), throwsA(isA<SerializationException>()));
      expect(() => KotlinJson.decodeDouble(double.infinity, 'x'), throwsA(isA<FormatException>()));
    });

    test('field helpers apply defaults and refuse nulls in non-null fields', () {
      final Map<String, Object?> json = <String, Object?>{'a': 'x', 'n': null};
      expect(KotlinJson.required(json, 'a', KotlinJson.decodeString), 'x');
      expect(() => KotlinJson.required(json, 'missing', KotlinJson.decodeString), throwsA(isA<SerializationException>()));
      expect(() => KotlinJson.required(json, 'n', KotlinJson.decodeString), throwsA(isA<SerializationException>()));
      expect(KotlinJson.optional(json, 'missing', KotlinJson.decodeString, () => 'dflt'), 'dflt');
      expect(() => KotlinJson.optional(json, 'n', KotlinJson.decodeString, () => 'dflt'), throwsA(isA<SerializationException>()));
      expect(KotlinJson.nullable(json, 'missing', KotlinJson.decodeString), isNull);
      expect(KotlinJson.nullable(json, 'missing', KotlinJson.decodeString, orElse: () => 'd'), 'd');
      expect(KotlinJson.nullable(json, 'n', KotlinJson.decodeString, orElse: () => 'd'), isNull);
      expect(KotlinJson.requiredNullable(json, 'n', KotlinJson.decodeString), isNull);
      expect(() => KotlinJson.requiredNullable(json, 'missing', KotlinJson.decodeString), throwsA(isA<SerializationException>()));
      expect(KotlinJson.decodeList(<Object?>[1, 2], 'l', KotlinJson.decodeInt), <int>[1, 2]);
      expect(() => KotlinJson.decodeList(<Object?>[1, null], 'l', KotlinJson.decodeInt), throwsA(isA<SerializationException>()));
      expect(KotlinJson.decodeObject(<Object?, Object?>{'k': 1}, 'o'), <String, Object?>{'k': 1});
      expect(() => KotlinJson.decodeObject(<Object?, Object?>{1: 1}, 'o'), throwsA(isA<SerializationException>()));
    });

    test('kotlinToString and copyArg', () {
      expect(kotlinToString(<Object?>[1.0, 'a', null, 1.0E7]), '[1.0, a, null, 1.0E7]');
      expect(kotlinToString(<String, double>{'a': 0.5}), '{a=0.5}');
      expect(copyArg<String?>(unset, 'keep'), 'keep');
      expect(copyArg<String?>(null, 'keep'), isNull);
    });
  });

  group('MutableStateFlow', () {
    test('new listeners get the current value, then distinct changes', () async {
      final MutableStateFlow<int> flow = MutableStateFlow<int>(1);
      final List<int> seen = <int>[];
      final StreamSubscription<int> sub = flow.stream.listen(seen.add);
      await Future<void>.delayed(Duration.zero);
      flow.value = 1; // equal: no emission
      flow.value = 2;
      flow.update((int v) => v + 1);
      expect(flow.compareAndSet(5, 9), isFalse);
      expect(flow.compareAndSet(3, 4), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(seen, <int>[1, 2, 3, 4]);
      expect(flow.asStateFlow().value, 4);
      expect(flow.updateAndGet((int v) => v * 10), 40);
      await sub.cancel();
      await flow.close();
      expect(await flow.stream.toList(), <int>[40]);
    });
  });

  group('Mutex', () {
    test('withLock runs one holder at a time, in arrival order', () async {
      final Mutex mutex = Mutex();
      final List<String> log = <String>[];
      Future<void> job(String name, int ms) => mutex.withLock(() async {
            log.add('$name in');
            await Future<void>.delayed(Duration(milliseconds: ms));
            log.add('$name out');
          });
      await Future.wait(<Future<void>>[job('a', 20), job('b', 1), job('c', 5)]);
      expect(log, <String>['a in', 'a out', 'b in', 'b out', 'c in', 'c out']);
      expect(mutex.isLocked, isFalse);
    });

    test('tryLock, unlock and errors', () async {
      final Mutex mutex = Mutex();
      expect(mutex.tryLock(), isTrue);
      expect(mutex.tryLock(), isFalse);
      mutex.unlock();
      expect(mutex.isLocked, isFalse);
      expect(mutex.unlock, throwsStateError);
      await expectLater(mutex.withLock(() => throw StateError('boom')), throwsStateError);
      expect(mutex.isLocked, isFalse, reason: 'released after a throw');
    });
  });
}
