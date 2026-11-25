// Port of domain/src/test/.../DuplicateCheckerTest.kt (7 tests, same names, inputs and expected values), plus
// Dart-only checks in groups named 'Dart: ...' (Ids, print/compare/overlap, and a JVM parity sweep).
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/misc.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

/// Kotlin `r(id, title, url = null, vararg ings)`.
Recipe r(String id, String title, [String? url, List<String> ings = const <String>[]]) => Recipe(
      id,
      title,
      sourceUrl: url,
      ingredients: <Ingredient>[for (final String it in ings) IngredientParser.parse(it)],
    );

final Recipe soup = r('1', 'Roasted Tomato Soup', 'https://www.example.com/recipes/tomato-soup/?utm=x#top',
    <String>['3 lb tomatoes', '1 onion', '6 cloves garlic', '2 tbsp olive oil', '½ cup heavy cream']);

void main() {
  group('DuplicateCheckerTest', () {
    test('sameSourceUrl', () {
      final Recipe candidate = r('', 'Totally different name', 'http://EXAMPLE.com/recipes/tomato-soup');
      final DuplicateMatch match = DuplicateChecker.find(candidate, <Recipe>[soup])!;
      expect(match.reason, DuplicateMatchReason.sameSourceUrl);
      expect(match.existing.id, '1');
    });

    test('sameTitle', () {
      final Recipe candidate = r('', 'roasted tomato soup!');
      expect(DuplicateChecker.find(candidate, <Recipe>[soup])!.reason, DuplicateMatchReason.sameTitle);
      final Recipe punct = r('', '  Roasted-Tomato   Soup ');
      expect(DuplicateChecker.find(punct, <Recipe>[soup])!.reason, DuplicateMatchReason.sameTitle);
    });

    test('similarTitleAndIngredients', () {
      final Recipe candidate = r('', 'Easy Roasted Tomato Soup', null,
          <String>['4 ripe tomatoes', '1 large onion', '4 garlic cloves', 'olive oil', '1 cup heavy cream']);
      expect(
        DuplicateChecker.find(candidate, <Recipe>[soup])!.reason,
        DuplicateMatchReason.similarTitleAndIngredients,
      );
    });

    test('similarTitleDifferentIngredientsIsNotDuplicate', () {
      final Recipe candidate =
          r('', 'Easy Roasted Tomato Soup', null, <String>['1 lb carrots', '1 tsp cumin', '4 cups stock']);
      expect(DuplicateChecker.find(candidate, <Recipe>[soup]), isNull);
    });

    test('ignoresItself', () {
      expect(DuplicateChecker.find(soup, <Recipe>[soup]), isNull);
      expect(DuplicateChecker.find(r('', 'Pancakes'), <Recipe>[]), isNull);
    });

    test('differentPathsAreDifferent', () {
      final Recipe candidate = r('', 'Other', 'https://example.com/recipes/pea-soup');
      expect(DuplicateChecker.find(candidate, <Recipe>[soup]), isNull);
    });

    test('urlNormalisation', () {
      expect(DuplicateChecker.normaliseUrl('https://www.Example.COM/a/b/?q=1#x'), 'example.com/a/b');
      expect(DuplicateChecker.normaliseUrl('   '), isNull);
    });
  });

  group('Dart: Ids', () {
    test('newId is a lower-case RFC 4122 version-4 UUID in Java text form, and ids differ', () {
      final RegExp shape = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      final Set<String> seen = <String>{};
      for (int i = 0; i < 2000; i++) {
        final String id = Ids.newId();
        expect(id, matches(shape));
        seen.add(id);
      }
      expect(seen, hasLength(2000));
    });
  });

  group('Dart: print, compare, overlap', () {
    test('print keeps the query, drops a bare home page and keeps recipekeeper links', () {
      final DuplicateCheckerPrint p = DuplicateChecker.print(soup);
      expect(p.url, 'example.com/recipes/tomato-soup');
      expect(p.query, 'utm=x');
      expect(p.title, 'roasted tomato soup');
      expect(p.titleTokens.toList(), <String>['roasted', 'tomato', 'soup']);
      expect(DuplicateChecker.print(r('', 'x', 'https://www.Site.com/')).url, isNull);
      expect(DuplicateChecker.print(r('', 'x', 'recipekeeper:123')).url, 'recipekeeper:123');
      expect(DuplicateChecker.print(r('', 'x')).query, '');
      expect(DuplicateChecker.print(r('', 'x', 'a.com/p#frag?q=1')).query, '');
    });

    test('compare: a link that differs only in its query needs the same title', () {
      final DuplicateCheckerPrint a = DuplicateChecker.print(r('a', 'Soup', 'https://x.com/recipe?id=1'));
      final DuplicateCheckerPrint b = DuplicateChecker.print(r('b', 'Stew', 'https://x.com/recipe?id=2'));
      final DuplicateCheckerPrint c = DuplicateChecker.print(r('c', 'Soup', 'https://x.com/recipe?id=2'));
      expect(DuplicateChecker.compare(a, b), isNull);
      expect(DuplicateChecker.compare(a, c), DuplicateMatchReason.sameSourceUrl);
      expect(DuplicateChecker.compare(a, a), DuplicateMatchReason.sameSourceUrl);
    });

    test('Print toString is Kotlin data-class text', () {
      expect(
        const DuplicateCheckerPrint('a.com/x', 'q=1', 'soup', <String>{'soup'}, <String>{'onion', 'garlic'}).toString(),
        'Print(url=a.com/x, query=q=1, title=soup, titleTokens=[soup], keys=[onion, garlic])',
      );
      expect(
        const DuplicateCheckerPrint(null, '', '', <String>{}, <String>{}).toString(),
        'Print(url=null, query=, title=, titleTokens=[], keys=[])',
      );
    });

    test('overlap and print equality', () {
      expect(DuplicateChecker.overlap(<String>{'a', 'b'}, <String>{}), 0.0);
      expect(DuplicateChecker.overlap(<String>{'a', 'b', 'c'}, <String>{'b', 'c'}), 2 / 3);
      expect(DuplicateChecker.print(soup), DuplicateChecker.print(soup));
      expect(DuplicateChecker.print(soup).hashCode, DuplicateChecker.print(soup).hashCode);
      expect(
        const DuplicateCheckerPrint(null, '', 't', <String>{'a', 'b'}, <String>{}),
        const DuplicateCheckerPrint(null, '', 't', <String>{'b', 'a'}, <String>{}),
      );
    });
  });

  group('Dart: JVM parity (duplicate_checker_parity.json)', () {
    final File file = File(Platform.environment['DUPLICATE_PARITY_FILE'] ?? 'test/domain/duplicate_checker_parity.json');
    final bool present = file.existsSync();
    final Map<String, Object?> data =
        present ? (jsonDecode(file.readAsStringSync()) as Map<String, Object?>) : <String, Object?>{};

    List<Object?> rows(String key) => data[key]! as List<Object?>;

    Recipe recipeOf(Map<String, Object?> m) => r(
          m['id']! as String,
          m['title']! as String,
          m['url'] as String?,
          <String>[for (final Object? s in m['ings']! as List<Object?>) s! as String],
        );

    test('normaliseTitle', () {
      int n = 0;
      for (final Object? row in rows('titles')) {
        final List<Object?> pair = row! as List<Object?>;
        expect(DuplicateChecker.normaliseTitle(pair[0]! as String), pair[1], reason: jsonEncode(pair[0]));
        n++;
      }
      expect(n, greaterThan(100));
    }, skip: present ? false : 'parity file missing');

    test('normaliseUrl', () {
      int n = 0;
      for (final Object? row in rows('urls')) {
        final List<Object?> pair = row! as List<Object?>;
        expect(DuplicateChecker.normaliseUrl(pair[0] as String?), pair[1], reason: jsonEncode(pair[0]));
        n++;
      }
      expect(n, greaterThan(100));
    }, skip: present ? false : 'parity file missing');

    test('print (through Kotlin toString), compare for every pair, find for every candidate', () {
      final List<Recipe> recipes = <Recipe>[
        for (final Object? m in rows('recipes')) recipeOf(m! as Map<String, Object?>),
      ];
      int indexOf(Recipe x) => recipes.indexWhere((Recipe y) => identical(x, y));
      final List<Object?> prints = rows('prints');
      expect(prints, hasLength(recipes.length));
      final List<DuplicateCheckerPrint> mine = <DuplicateCheckerPrint>[for (final Recipe x in recipes) DuplicateChecker.print(x)];
      for (int i = 0; i < recipes.length; i++) {
        expect(mine[i].toString(), prints[i], reason: 'recipe $i');
      }
      const Map<DuplicateMatchReason?, String> code = <DuplicateMatchReason?, String>{
        null: '.',
        DuplicateMatchReason.sameSourceUrl: 'U',
        DuplicateMatchReason.sameTitle: 'T',
        DuplicateMatchReason.similarTitleAndIngredients: 'S',
      };
      final List<Object?> compares = rows('compare');
      for (int i = 0; i < recipes.length; i++) {
        final String line = <String>[
          for (int j = 0; j < recipes.length; j++) code[DuplicateChecker.compare(mine[i], mine[j])]!,
        ].join();
        expect(line, compares[i], reason: 'compare row $i');
      }
      final List<Object?> finds = rows('find');
      for (int i = 0; i < recipes.length; i++) {
        final DuplicateMatch? m = DuplicateChecker.find(recipes[i], recipes);
        final String got = m == null ? 'null' : '${m.reason}:${indexOf(m.existing)}';
        expect(got, finds[i], reason: 'find $i');
      }
      // Each candidate against the recipes after it only (a different "others" list and first-match order).
      final List<Object?> findsTail = rows('findTail');
      for (int i = 0; i < recipes.length; i++) {
        final List<Recipe> tail = recipes.sublist(i + 1);
        final DuplicateMatch? m = DuplicateChecker.find(recipes[i].copyWith(id: ''), tail);
        final String got = m == null ? 'null' : '${m.reason}:${indexOf(m.existing)}';
        expect(got, findsTail[i], reason: 'findTail $i');
      }
      // Each candidate (id kept) against every other recipe.
      final List<Object?> findsOthers = rows('findOthers');
      for (int i = 0; i < recipes.length; i++) {
        final List<Recipe> others = <Recipe>[
          for (int j = 0; j < recipes.length; j++)
            if (j != i) recipes[j],
        ];
        final DuplicateMatch? m = DuplicateChecker.find(recipes[i], others);
        final String got = m == null ? 'null' : '${m.reason}:${indexOf(m.existing)}';
        expect(got, findsOthers[i], reason: 'findOthers $i');
      }
    }, skip: present ? false : 'parity file missing');
  });
}
