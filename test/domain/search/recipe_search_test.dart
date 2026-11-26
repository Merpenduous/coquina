// Port of domain/src/test/.../search/RecipeSearchTest.kt (7 tests), plus Dart-only checks marked "Dart:" below.
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:test/test.dart';

void main() {
  // JUnit makes a new test-class instance per test, so each test gets a fresh index and finder.
  late RecipeSearchIndex index;
  late RecipeFinder finder;
  setUp(() {
    index = RecipeSearchIndex();
    finder = RecipeFinder(index);
  });

  const Recipe soup = Recipe(
    'soup',
    'Crème Brûlée Soup',
    description: 'Velvety',
    tags: <String>['Italian', 'weeknight'],
    courses: <Course>[Course.lunch],
    ingredients: <Ingredient>[Ingredient('2 jalapeños, diced', name: 'jalapeños', section: 'For the base')],
    steps: <Step>[Step('Simmer gently.', detail: 'low flame')],
    notes: "Grandma's favourite",
    sourceName: 'Smitten Pan',
    sourceUrl: 'https://www.tastysite.test/recipes/zucchini-x',
    favorite: true,
    totalMinutes: 20,
  );
  const Recipe stew = Recipe(
    'stew',
    'Beef Stew',
    tags: <String>['Winter'],
    courses: <Course>[Course.dinner],
    ingredients: <Ingredient>[Ingredient('1 lb beef', name: 'beef')],
    totalMinutes: 90,
  );
  const List<Recipe> box = <Recipe>[soup, stew];

  List<String> ids(String text, [List<SearchField> fields = const <SearchField>[]]) => finder
      .find(box, RecipeSearchQuery(text: text, fields: fields.toSet()))
      .visible
      .map((Recipe r) => r.id)
      .toList();

  test('everyFieldIsSearched', () {
    for (final String it in <String>[
      'creme',
      'jalapenos',
      'base',
      'simmer',
      'flame',
      'italian',
      'lunch',
      'grandmas',
      "grandma's",
      'velvety',
      'smitten',
      'tastysite',
    ]) {
      expect(ids(it), <String>['soup'], reason: it);
    }
    expect(ids('zucchini'), <String>[], reason: 'the words of the address are not searched');
  });

  test('caseAccentsAndPunctuation', () {
    expect(ids('  CREME  brulee '), <String>['soup']);
    expect(ids('CRÈME'), <String>['soup']);
    expect(ids('grandma’s'), <String>['soup']);
    expect(SearchText.fold('Straße-Œuf'), 'strasse oeuf');
    expect(ids('   ').length, 2);
    expect(ids('!!').length, 2);
  });

  test('allWordsMustMatch_inAnyFieldAndOrder', () {
    expect(ids('simmer italian creme'), <String>['soup']);
    expect(ids('simmer beef'), <String>[]);
  });

  test('ticksLimitTheFields', () {
    expect(ids('beef', <SearchField>[SearchField.ingredients]), <String>['stew']);
    expect(ids('stew', <SearchField>[SearchField.name]), <String>['stew']);
    expect(ids('stew', <SearchField>[SearchField.ingredients]), <String>[]);
    expect(ids('jalapenos', <SearchField>[SearchField.name]), <String>[]);
    expect(ids('simmer', <SearchField>[SearchField.name, SearchField.ingredients]), <String>[]);
    expect(ids('creme jalapenos', <SearchField>[SearchField.name, SearchField.ingredients]), <String>['soup']);
    expect(ids('creme jalapenos', <SearchField>[SearchField.name]), <String>[]);
  });

  test('filtersCombineWithSearch', () {
    List<String> f(String text, List<RecipeFilter> f) => finder
        .find(box, RecipeSearchQuery(text: text, filters: f.toSet()))
        .visible
        .map((Recipe r) => r.id)
        .toList();
    expect(
      f('', <RecipeFilter>[RecipeFilter.byCourse(Course.lunch), RecipeFilter.byCourse(Course.dinner)]),
      <String>['soup', 'stew'],
    );
    expect(
      f('', <RecipeFilter>[
        RecipeFilter.byCourse(Course.lunch),
        RecipeFilter.byCourse(Course.dinner),
        RecipeFilter.favorites,
      ]),
      <String>['soup'],
    );
    expect(f('', <RecipeFilter>[RecipeFilter.under30]), <String>['soup']);
    expect(f('beef', <RecipeFilter>[RecipeFilter.tag('winter')]), <String>['stew']);
    expect(f('beef', <RecipeFilter>[RecipeFilter.under30]), <String>[]);
  });

  test('aChangedRecipeIsReadAgain_othersAreNot', () {
    ids('x');
    expect(index.buildCount, 2);
    ids('y');
    ids('z');
    expect(index.buildCount, 2);
    final Recipe renamed = stew.copyWith(title: 'Goulash');
    expect(
      finder
          .find(<Recipe>[soup, renamed], const RecipeSearchQuery(text: 'goulash'))
          .visible
          .map((Recipe r) => r.id)
          .toList(),
      <String>['stew'],
    );
    expect(index.buildCount, 3);
  });

  // A timing test (PORTING.md: a benchmark, not a parity test). The limit is Kotlin's own 100 ms per letter.
  test('bigBoxAnswersQuickly', () {
    const List<String> words = <String>[
      'chicken', 'garlic', 'simmer', 'crème', 'parsley', 'onion', 'stir', 'bake', 'lemon', 'pepper', //
    ];
    final List<Recipe> big = List<Recipe>.generate(
      2000,
      (int n) => Recipe(
        'r$n',
        'Recipe $n ${words[n % 10]}',
        tags: <String>[words[n % 7]],
        ingredients: List<Ingredient>.generate(
          14,
          (int it) => Ingredient('$it cups ${words[(n + it) % 10]} number $n', name: words[(n + it) % 10]),
        ),
        steps: List<Step>.generate(
          10,
          (int it) => Step(
            'Then ${words[(n * it) % 10]} for $it minutes until it is golden and smells right, turning the pan now '
            'and then.',
          ),
        ),
      ),
    );
    final Stopwatch cold = Stopwatch()..start();
    index.warm(big);
    final int coldMs = cold.elapsedMilliseconds;
    final int built = index.buildCount;
    finder.find(big, const RecipeSearchQuery(text: 'warm up'));
    final Stopwatch t = Stopwatch()..start();
    int n = 0;
    const String typed = 'parsley golden 1999';
    for (int i = 0; i < typed.length; i++) {
      n += finder.find(big, RecipeSearchQuery(text: typed.substring(0, i + 1))).visible.length;
    }
    final double perLetter = t.elapsedMicroseconds / 1000.0 / 19;
    // ignore: avoid_print
    print('RecipeSearch 2000 recipes: index $coldMs ms, $perLetter ms per letter');
    expect(index.buildCount, built, reason: 'no letter rebuilds the index');
    expect(n > 0, isTrue);
    expect(perLetter < 100, isTrue, reason: '$perLetter ms per letter');
    expect(finder.find(big, const RecipeSearchQuery(text: '1999 golden')).visible.single.id, 'r1999');
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Dart: checks the Kotlin test class does not make. Expected values from RecipeSearch.kt compiled with kotlinc
  // 2.4.21 and run on JDK 21.0.13 (scratchpad probe, 2026-11-24).
  // ---------------------------------------------------------------------------------------------------------------

  group('Dart: parity', () {
    test('fold matches the JVM', () {
      for (final (String input, String expected) in _foldCases) {
        expect(SearchText.fold(input), expected, reason: input);
      }
    });

    test('words matches the JVM', () {
      expect(SearchText.words('  Crème brûlée, CRÈME   brulee!! '), <String>['creme', 'brulee']);
      expect(SearchText.words(''), <String>[]);
      expect(SearchText.words("Grandma's   'best'"), <String>['grandmas', 'best']);
    });

    test('listKey and toString match the JVM', () {
      final RecipeSearchQuery q = const RecipeSearchQuery(text: ' Crème  BRULEE crème ')
          .toggleField(SearchField.name)
          .toggleField(SearchField.ingredients)
          .toggle(RecipeFilter.under30)
          .toggle(RecipeFilter.tag('Winter'))
          .toggle(RecipeFilter.byCourse(Course.lunch))
          .toggle(RecipeFilter.favorites);
      expect(
        q.listKey,
        '[creme, brulee][INGREDIENTS, NAME][ByCourse(course=LUNCH), Favorites, Tag(name=Winter), Under30]',
      );
      expect(
        q.toString(),
        'RecipeSearchQuery(text= Crème  BRULEE crème , fields=[NAME, INGREDIENTS], '
        'filters=[Under30, Tag(name=Winter), ByCourse(course=LUNCH), Favorites])',
      );
      final RecipeSearchQuery off = q.toggle(RecipeFilter.under30).toggleField(SearchField.name);
      expect(off.toString(), 'RecipeSearchQuery(text= Crème  BRULEE crème , fields=[INGREDIENTS], '
          'filters=[Tag(name=Winter), ByCourse(course=LUNCH), Favorites])');
      expect(const RecipeSearchQuery().listKey, '[][][]');
    });

    test('chips: most common tags, then the selected ones', () {
      Recipe r(String id, List<String> tags) => Recipe(id, 'T $id', tags: tags);
      final List<Recipe> tagBox = <Recipe>[
        r('1', <String>['Winter', ' winter ', 'Soup']),
        r('2', <String>['soup', 'Quick']),
        r('3', <String>['Quick', 'Zesty', 'apple']),
        r('4', <String>['Banana', 'cherry', 'Date', 'quick']),
        r('5', <String>['', '  ', 'Eel']),
      ];
      final RecipeSearchResult res = finder.find(
        tagBox,
        RecipeSearchQuery(
          filters: <RecipeFilter>{RecipeFilter.tag('winter'), RecipeFilter.tag('Fig'), RecipeFilter.tag('Quick')},
        ),
      );
      expect(
        res.chips.map((FilterChipUi c) => '${c.label}:${c.selected}').toList(),
        <String>[
          'Favorites:false',
          'Quick:true',
          'Soup:false',
          'apple:false',
          'Banana:false',
          'cherry:false',
          'Date:false',
          'winter:true',
          'Fig:true',
          'Under 30:false',
        ],
      );
      expect(res.courseChips.map((FilterChipUi c) => c.toString()).toList(), <String>[
        'FilterChipUi(filter=ByCourse(course=BREAKFAST), label=Breakfast, selected=false)',
        'FilterChipUi(filter=ByCourse(course=LUNCH), label=Lunch, selected=false)',
        'FilterChipUi(filter=ByCourse(course=DINNER), label=Dinner, selected=false)',
        'FilterChipUi(filter=ByCourse(course=SNACKS), label=Snacks, selected=false)',
      ]);
      // Todd's change (1.0.19): several tags mean any of them (Kotlin: all of them, so none here).
      expect(res.visible.map((Recipe r) => r.id).toList(), <String>['1', '2', '3', '4']);
      expect(finder.find(null, const RecipeSearchQuery()).all, isNull);
      expect(finder.find(null, const RecipeSearchQuery()).chips.length, 2);
    });
  });

  group('Dart: caches never change answers', () {
    test('the tag chips follow a list changed in place', () {
      final List<Recipe> mutable = <Recipe>[const Recipe('a', 'A', tags: <String>['One'])];
      expect(finder.find(mutable, const RecipeSearchQuery()).chips.map((FilterChipUi c) => c.label).toList(),
          <String>['Favorites', 'One', 'Under 30']);
      mutable[0] = const Recipe('a', 'A', tags: <String>['Two']);
      expect(finder.find(mutable, const RecipeSearchQuery()).chips.map((FilterChipUi c) => c.label).toList(),
          <String>['Favorites', 'Two', 'Under 30']);
    });

    test('warm and a cold index give the same answers', () {
      final RecipeSearchIndex warmIndex = RecipeSearchIndex()..warm(box);
      final RecipeFinder warmFinder = RecipeFinder(warmIndex);
      for (final String q in <String>['creme', 'beef', 'base flame', 'tastysite', 'zucchini', 'dinner']) {
        expect(
          warmFinder.find(box, RecipeSearchQuery(text: q)).visible,
          RecipeFinder(RecipeSearchIndex()).find(box, RecipeSearchQuery(text: q)).visible,
          reason: q,
        );
      }
      expect(warmIndex.buildCount, 2);
    });

    test('the same id in another box is read on its own', () {
      final Recipe other = stew.copyWith(boxId: 'group-1', title: 'Chili');
      expect(finder.find(<Recipe>[stew, other], const RecipeSearchQuery(text: 'chili')).visible, <Recipe>[other]);
      expect(finder.find(<Recipe>[stew, other], const RecipeSearchQuery(text: 'stew')).visible, <Recipe>[stew]);
      expect(index.buildCount, 2);
    });
  });
}

/// (input, SearchText.fold(input) on JDK 21). Filled from the JVM probe.
const List<(String, String)> _foldCases = <(String, String)>[
  ('Cr\u00E8me Br\u00FBl\u00E9e Soup', 'creme brulee soup'),
  ('Stra\u00DFe-\u0152uf', 'strasse oeuf'),
  ('\u0130stanbul', 'istanbul'),
  ('jalape\u00F1o', 'jalapeno'),
  ('saut\u00E9', 'saute'),
  ('\u00C6\u00D8\u00C5 \u00E6\u00F8\u00E5', 'aeoa aeoa'),
  ('\u0141\u00F3d\u017A', 'lodz'),
  ('\u0110or\u0111e', 'dorde'),
  ('\u0131i', 'ii'),
  ('\uFB01sh', '\uFB01sh'),
  ('\u1E9E', 'ss'),
  ('\u01C4', '\u01C6'),
  ('\u01C5', '\u01C6'),
  ('\u03A9', '\u03C9'),
  ('\u0386\u03A3 \u039F\u0394\u039F\u03A3', '\u03B1\u03C3 \u03BF\u03B4\u03BF\u03C3'),
  ('\u216B', ''),
  ('\u00BD', ''),
  ('\u0663', '\u0663'),
  ('\uFF11\uFF12\uFF13', '\uFF11\uFF12\uFF13'),
  ('\uFF23\uFF41\uFF46\u00E9', '\uFF43\uFF41\uFF46e'),
  ('\uD83C\uDF72 soup', 'soup'),
  ('\uD835\uDC00bc', 'bc'),
  ('a\u0301', 'a'),
  ('e\u20DD', 'e'),
  ('n\u0303', 'n'),
  ('\u00A0nbsp\u2009thin', 'nbsp thin'),
  ('tab\u0009new\u000Aline', 'tab new line'),
  ('rock \'n\' roll', 'rock n roll'),
  ('don`t', 'dont'),
  ('it\u02BCs', 'its'),
  ('a\u2018b\u2019c', 'abc'),
  ('C++ & C#', 'c c'),
  ('  lead trail  ', 'lead trail'),
  ('---', ''),
  ('', ''),
  ('\u01F1', '\u01F3'),
  ('\u0149', '\u0149'),
  ('\u0202', 'a'),
  ('\u24B6', ''),
  ('\u13A0', '\uAB70'),
  ('\u1C90', '\u10D0'),
  ('\u01F0', 'j'),
  ('\u212B', 'a'),
  ('\u212A', 'k'),
  ('\uFB00', '\uFB00'),
  ('\u01C8', '\u01C9'),
  ('\u03AA\u0301', '\u03B9'),
  ('Ph\u1EDF', 'pho'),
  ('Ti\u1EBFng Vi\u1EC7t', 'tieng viet'),
  ('\uD55C\uAD6D\uC5B4', '\u1112\u1161\u11AB\u1100\u116E\u11A8\u110B\u1165'),
  ('\u304C\u304E', '\u304B\u304D'),
  ('\u0928\u092E\u0938\u094D\u0924\u0947', '\u0928\u092E\u0938\u0924'),
  ('\u0E20\u0E32\u0E29\u0E32\u0E44\u0E17\u0E22', '\u0E20\u0E32\u0E29\u0E32\u0E44\u0E17\u0E22'),
  ('\u0645\u064E\u0631\u0652\u062D\u064E\u0628\u064B\u0627', '\u0645\u0631\u062D\u0628\u0627'),
  ('\u05E9\u05B8\u05C1\u05DC\u05D5\u05B9\u05DD', '\u05E9\u05DC\u05D5\u05DD'),
  ('\u02BC', ''),
  ('\u013F', '\u0140'),
  ('\u00D8\u0308', 'o'),
  ('\u0419\u043E\u0433\u0443\u0440\u0442', '\u0438\u043E\u0433\u0443\u0440\u0442'),
  ('\u0401\u043B\u043A\u0430', '\u0435\u043B\u043A\u0430'),
  ('\u011E', 'g'),
  ('\u00F0', '\u00F0'),
  ('\u00DE', '\u00FE'),
  ('\u014B', '\u014B'),
  ('\uD800x', 'x'),
  ('x\uDC00', 'x'),
  ('ABC def', 'abc def'),
  ('Grandma\'s favourite', 'grandmas favourite'),
  ('1/2 cup', '1 2 cup'),
  ('100% Whole-Wheat', '100 whole wheat'),
  ('Mac \'n\' Cheese', 'mac n cheese'),
  ('PI\u00D1A COLADA', 'pina colada'),
  ('\u00D1and\u00FA', 'nandu'),
  ('Cr\u00EApes Suzette', 'crepes suzette'),
  ('Sm\u00F6rg\u00E5sbord', 'smorgasbord'),
  ('\u0152ufs \u00E0 la neige', 'oeufs a la neige'),
  ('\u00C6r\u00F8sk\u00F8bing', 'aeroskobing'),
  ('B\u00E1nh m\u00EC', 'banh mi'),
  ('K\u00E4sesp\u00E4tzle', 'kasespatzle'),
  ('\u0000\u0007bell', 'bell'),
  ('a\u0085b', 'a b'),
  ('a\uFEFFb', 'a b'),
  ('a\u200Bb', 'a b'),
  ('a\u00ADb', 'a b'),
  ('a\u0300\u0301', 'a'),
  ('\u0301lead', 'lead'),
  ('\u01C5ungla', '\u01C6ungla'),
  ('\u0132SSEL', '\u0133ssel'),
  ('\uA779', '\uA77A'),
  ('\u10A0', '\u2D00'),
  ('\u01C9', '\u01C9'),
  ('\u1E9E\u00DF', 'ssss'),
  ('\u0390', '\u03B9'),
  ('\uFB03', '\uFB03'),
  ('\u13E3', '\uABB3'),
  ('\uAB70', '\uAB70'),
];
