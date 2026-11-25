// Tests for lib/domain/tidy/recipe_text_guard.dart (RecipeNumbers, FoodClaims). Not a whole Kotlin test class:
// TidyLogicTest (Wave 3) is the Kotlin home of these checks. Here:
// - guard_pairs.json: the pairs TidyLogicTest.numbers_unitsAnywhereInTheLine shares with functions/test/model.test.js;
// - numbersEqualInValue: TidyLogicTest.numbers_equalInValue, same inputs and expectations;
// - recipe_text_guard_kotlin.json: what the real Kotlin RecipeTextGuard.kt answered for 252 texts and 147 pairs
//   (entities, tags, Unicode spaces, combining marks, 'ſ', the Kelvin sign, 'İ', line terminators, huge numbers ...),
//   compiled read-only with kotlinc 2.4.21 and run on JDK 21 (see the file's generatedBy).
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/tidy/recipe_text_guard.dart';
import 'package:test/test.dart';

Map<String, Object?> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

List<(String, String)> _pairs(Object? list) => <(String, String)>[
      for (final Object? p in list! as List<Object?>)
        if (p case [final String a, final String b]) (a, b) else throw FormatException('not a pair: $p'),
    ];

String _show(String s) => jsonEncode(s);

void main() {
  group('guard_pairs.json (same pairs as TidyLogicTest and functions/test/model.test.js)', () {
    final Map<String, Object?> pairs = _json('test/domain/tidy/guard_pairs.json');

    test('numbersUnitsAnywhereInTheLine: a changed unit, temperature or number word is different', () {
      final List<(String, String)> different = _pairs(pairs['different']);
      expect(different, hasLength(14));
      for (final (String a, String b) in different) {
        expect(RecipeNumbers.same(a, b), isFalse, reason: '$a -> $b');
      }
    });

    test('numbersUnitsAnywhereInTheLine: the same value and unit written another way is the same', () {
      final List<(String, String)> same = _pairs(pairs['same']);
      expect(same, hasLength(9));
      for (final (String a, String b) in same) {
        expect(RecipeNumbers.same(a, b), isTrue, reason: '$a -> $b');
      }
    });
  });

  // TidyLogicTest.numbers_equalInValue.
  test('numbersEqualInValue', () {
    expect(RecipeNumbers.same('1/2 c. flour', '½ cup flour'), isTrue);
    expect(RecipeNumbers.same('0.5 cup', '½ cup'), isTrue);
    expect(RecipeNumbers.same('1 1/2 cups', '1½ cups'), isTrue);
    expect(RecipeNumbers.same('&frac12; cup', '½ cup'), isTrue);
    expect(RecipeNumbers.same('<p style="x:1">2 eggs</p>', '2 eggs'), isTrue);
    expect(RecipeNumbers.same('1 egg', '2 eggs'), isFalse);
    expect(RecipeNumbers.same('1 tsp', '1 tbsp'), isFalse);
    expect(RecipeNumbers.same('350 degrees', '350°F'), isFalse);
  });

  group('matches the Kotlin RecipeTextGuard.kt', () {
    final Map<String, Object?> kotlin = _json('test/domain/tidy/recipe_text_guard_kotlin.json');

    test('plain, numbers and claims of every text', () {
      final List<Object?> texts = kotlin['texts']! as List<Object?>;
      expect(texts, hasLength(252));
      final List<String> problems = <String>[];
      for (final Object? t in texts) {
        final Map<String, Object?> row = t! as Map<String, Object?>;
        final String text = row['text']! as String;
        final String plain = RecipeNumbers.plain(text);
        if (plain != row['plain']) problems.add('plain(${_show(text)}) = ${_show(plain)}, Kotlin ${_show(row['plain']! as String)}');
        String numbers;
        try {
          numbers = jsonEncode(<List<String?>>[
            for (final RecipeNumbersNum n in RecipeNumbers.of(text)) <String?>[kotlinDoubleToString(n.value), n.unit, n.word],
          ]);
        } on Object catch (e) {
          numbers = 'threw ${e.runtimeType}';
        }
        // Kotlin threw (a number word with 'İ' or 'ı'): the port must throw too.
        final Object? kotlinNumbers = row['numbers'];
        final String expected = kotlinNumbers is String
            ? 'threw'
            : jsonEncode(<List<String?>>[
                for (final Object? n in kotlinNumbers! as List<Object?>)
                  <String?>[for (final Object? x in n! as List<Object?>) x as String?],
              ]);
        if (kotlinNumbers is String ? !numbers.startsWith('threw') : numbers != expected) {
          problems.add('of(${_show(text)}) = $numbers, Kotlin ${kotlinNumbers is String ? 'threw $kotlinNumbers' : expected}');
        }
        final List<String> claims = FoodClaims.of(text).toList();
        final List<String> expectedClaims = <String>[for (final Object? c in row['claims']! as List<Object?>) c! as String];
        if (jsonEncode(claims) != jsonEncode(expectedClaims)) {
          problems.add('FoodClaims.of(${_show(text)}) = ${jsonEncode(claims)}, Kotlin ${jsonEncode(expectedClaims)}');
        }
      }
      expect(problems, isEmpty);
    });

    test('same, claimsSame and claimsAdds of every pair', () {
      final List<Object?> pairs = kotlin['pairs']! as List<Object?>;
      expect(pairs, hasLength(147));
      final List<String> problems = <String>[];
      for (final Object? p in pairs) {
        final Map<String, Object?> row = p! as Map<String, Object?>;
        final String a = row['a']! as String, b = row['b']! as String;
        final String label = '${_show(a)} -> ${_show(b)}';
        Object same;
        try {
          same = RecipeNumbers.same(a, b);
        } on Object catch (e) {
          same = 'threw ${e.runtimeType}';
        }
        final Object? kotlinSame = row['same'];
        if (kotlinSame is String ? !'$same'.startsWith('threw') : same != kotlinSame) {
          problems.add('same $label = $same: Kotlin $kotlinSame');
        }
        if (FoodClaims.same(a, b) != row['claimsSame']) problems.add('FoodClaims.same $label: Kotlin ${row['claimsSame']}');
        if (FoodClaims.adds(a, b) != row['claimsAdds']) problems.add('FoodClaims.adds $label: Kotlin ${row['claimsAdds']}');
      }
      expect(problems, isEmpty);
    });

    test('misspelled and editDistance', () {
      final List<Object?> rows = kotlin['misspelled']! as List<Object?>;
      expect(rows, hasLength(350));
      for (final Object? r in rows) {
        final List<Object?> row = r! as List<Object?>;
        final String word = row[0]! as String, unit = row[1]! as String;
        expect(RecipeNumbers.misspelled(word, unit), row[2], reason: 'misspelled($word, $unit)');
        expect(RecipeNumbers.editDistance(word, unit), row[3], reason: 'editDistance($word, $unit)');
      }
    });
  });

  group('RecipeNumbers', () {
    test('reads mixed numbers, fractions, glyphs, counted fractions, plain numbers and number words', () {
      expect(RecipeNumbers.of('1 1/2 cups flour'), <RecipeNumbersNum>[const RecipeNumbersNum(1.5, 'cup', 'cups')]);
      expect(RecipeNumbers.of('2½ T sugar'), <RecipeNumbersNum>[const RecipeNumbersNum(2.5, 'tbsp', 'T')]);
      expect(RecipeNumbers.of('two thirds cup'), <RecipeNumbersNum>[const RecipeNumbersNum(2.0 / 3, 'cup', 'cup')]);
      expect(RecipeNumbers.of('1,000 g and .5 t'),
          <RecipeNumbersNum>[const RecipeNumbersNum(1000.0, 'g', 'g'), const RecipeNumbersNum(0.5, 'tsp', 't')]);
      expect(RecipeNumbers.of('a dozen eggs'), <RecipeNumbersNum>[const RecipeNumbersNum(12.0, null, 'eggs')]);
      expect(RecipeNumbers.of(''), isEmpty);
    });

    test('degrees, percent and inch marks', () {
      expect(RecipeNumbers.of('350°F').single.unit, 'degF');
      expect(RecipeNumbers.of('350 degrees Farenheit').single.unit, 'degF');
      expect(RecipeNumbers.of('350 degrees').single.unit, 'deg');
      expect(RecipeNumbers.of('180 c').single.unit, 'degC');
      expect(RecipeNumbers.of('2 c').single.unit, 'cup');
      expect(RecipeNumbers.of('50 %').single.unit, 'pct');
      expect(RecipeNumbers.of('9" pan').single.unit, 'inch');
    });

    test('a minus inside a sentence is a negative, a leading one is a bullet and "10 -18" is a range', () {
      expect(RecipeNumbers.of('freeze at -18 C').single, const RecipeNumbersNum(-18.0, 'degC', 'C'));
      expect(RecipeNumbers.of('- 2 cups').single.value, 2.0);
      expect(RecipeNumbers.of('10 -18').map((RecipeNumbersNum n) => n.value), <double>[10.0, 18.0]);
      // Java's `$` also matches before one final line terminator, so this "-" still counts.
      expect(RecipeNumbers.of('x -\n5 g').single.value, -5.0);
    });

    test('Java \\s is ASCII: a thin space does not join "1" and "½"', () {
      expect(RecipeNumbers.of('1\u2009½ cup').map((RecipeNumbersNum n) => n.value), <double>[1.0, 0.5]);
      expect(RecipeNumbers.of('1\u00A0½ cup').single.value, 1.5); // plain() turns a no-break space into a space
    });

    // Kotlin's IGNORE_CASE is Unicode-aware on the JVM: 'ſ', the Kelvin sign, 'İ' and 'ı' match ASCII letters, and the
    // matched word then goes through Kotlin's lowercase().
    test('ignore-case folds the long s, the Kelvin sign and the Turkish i the way Kotlin does', () {
      expect(RecipeNumbers.of('2 cup\u017F').single, const RecipeNumbersNum(2.0, null, 'cup\u017F')); // lowercase keeps '\u017F'
      expect(RecipeNumbers.of('1 \u212Ag').single, const RecipeNumbersNum(1.0, 'kg', 'kg')); // Kelvin sign -> 'k'
      expect(RecipeNumbers.of('1 KG').single, const RecipeNumbersNum(1.0, 'kg', 'kg'));
      expect(RecipeNumbers.of('\u017Fix eggs'), isEmpty); // no word boundary before '\u017F' (not an ASCII word char)
      expect(RecipeNumbers.same('350 degree\u017F F', '350 degrees F'), isTrue);
    });

    test('a number word with a Turkish i matches and then is missing from the map: Kotlin throws, so does the port', () {
      expect(() => RecipeNumbers.of('f\u0131ve eggs'), throwsStateError); // Kotlin: NoSuchElementException (getValue)
      expect(() => RecipeNumbers.of('2 TH\u0130RDS cup'), throwsStateError);
      expect(() => RecipeNumbers.same('5 eggs', 'f\u0131ve eggs'), throwsStateError);
      expect(RecipeNumbers.of('FIVE eggs').single.value, 5.0);
    });

    test('a combining mark after a letter is part of the word (JDK 19+ \\b)', () {
      expect(RecipeNumbers.of('one\u0301 cup'), isEmpty);
      expect(RecipeNumbers.of('one cup').single.value, 1.0);
    });

    test('plain decodes entities and drops tags', () {
      expect(RecipeNumbers.plain('&frac12;&nbsp;cup'), '½ cup');
      expect(RecipeNumbers.plain('&#189; &#xBD; &#X00bd;'), '½ ½ ½');
      expect(RecipeNumbers.plain('&#1114112;x'), ' x');
      expect(RecipeNumbers.plain('&amp;frac12;'), '&frac12;');
      expect(RecipeNumbers.plain('<b>2</b> eggs'), ' 2  eggs');
      expect(RecipeNumbers.plain('1\u20442 \u22125 350\u02DAF 350\u00BAF a\u00A0b'), '1/2 -5 350°F 350°F a b');
      expect(RecipeNumbers.plain('&#xD800;').codeUnits, <int>[0xD800]);
    });

    test('Num is a value with a Kotlin toString', () {
      expect(const RecipeNumbersNum(0.5, 'cup', 'cups'), const RecipeNumbersNum(0.5, 'cup', 'cups'));
      expect(const RecipeNumbersNum(0.0, null, ''), isNot(const RecipeNumbersNum(-0.0, null, '')));
      expect(const RecipeNumbersNum(1e7, null, '').toString(), 'Num(value=1.0E7, unit=null, word=)');
      expect(const RecipeNumbersNum(1.0, 'cup', 'c').copyWith(unit: null), const RecipeNumbersNum(1.0, null, 'c'));
    });

    test('unitOf, words and misspelled', () {
      expect(RecipeNumbers.unitOf['tablespoons'], 'tbsp');
      expect(RecipeNumbers.unitOf['c'], 'cup');
      expect(RecipeNumbers.unitOf.length, 87);
      expect(RecipeNumbers.words['dozen'], 12.0);
      expect(RecipeNumbers.misspelled('tabelspoons', 'tbsp'), isTrue);
      expect(RecipeNumbers.misspelled('cupz', 'cup'), isTrue);
      expect(RecipeNumbers.misspelled('cupzzz', 'cup'), isFalse); // 6 letters allow one edit
      expect(RecipeNumbers.misspelled('cps', 'cup'), isFalse); // under 4 letters never
      expect(RecipeNumbers.editDistance('kitten', 'sitting'), 3);
    });
  });

  group('FoodClaims', () {
    test('finds diet and allergy words after lowercasing, joining dashes and squeezing ASCII spaces', () {
      expect(FoodClaims.of('GLUTEN-FREE flour, Vegan'), <String>{'gluten free', 'vegan'});
      expect(FoodClaims.of('nut\u2010free and  low   carb'), <String>{'nut free', 'low carb'});
      expect(FoodClaims.of('keto-friendly'), <String>{'keto'});
      expect(FoodClaims.of('free of nuts; allergies'), <String>{'free of nuts', 'allergies'});
      expect(FoodClaims.of('dairy&nbsp;free'), <String>{'dairy free'});
      expect(FoodClaims.of('gluten\u2009free'), isEmpty); // a thin space is not Java whitespace
      expect(FoodClaims.of(''), isEmpty);
    });

    test('a combining dot from lowercasing \u0130 joins the word that follows', () {
      expect(FoodClaims.of('\u0130VEGAN'), isEmpty); // "i\u0307vegan": no word boundary before 'v' in Java
      expect(FoodClaims.of('\u0130 VEGAN'), <String>{'vegan'});
    });

    test('adds and same', () {
      expect(FoodClaims.adds('2 cups flour', '2 cups gluten-free flour'), isTrue);
      expect(FoodClaims.adds('2 cups gluten free flour', '2 cups gluten-free flour'), isFalse);
      expect(FoodClaims.adds('vegan, keto', 'keto'), isFalse);
      expect(FoodClaims.same('vegan, keto', 'keto, vegan'), isTrue);
      expect(FoodClaims.same('vegan, keto', 'keto'), isFalse);
    });
  });
}
