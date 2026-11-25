// Port of domain/grocery/MeijerSearch.kt.
//
// Java `\s` is [JavaRegex.whitespace] (ASCII only) and Java `\b` is [JavaRegex.wordBoundary] (needs `unicode: true`).
// Kotlin `const val SEARCH_URL` / `APP_PACKAGE` are [MeijerSearch.searchUrl] / [MeijerSearch.appPackage] (the lints
// refuse SCREAMING_CAPS). Kotlin's overload `url(item: GroceryItem)` is [MeijerSearch.urlForItem] (Dart has no
// overloading); `url(query: String)` keeps its name.
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show IngredientParser;

const String _ws = JavaRegex.whitespace;

/// Meijer product search links for grocery items.
///
/// URL format verified on 2026-11-22 in a browser (read-only, signed out):
/// `https://www.meijer.com/shopping/search.html?text=roma%20tomatoes` loads the results page and redirects to the
/// canonical `https://www.meijer.com/shopping/search/roma%20tomatoes`. Both `%20` and `+` work for spaces; we send
/// `%20`, which is what the site itself uses. See docs/m2-contracts.md.
abstract final class MeijerSearch {
  /// Kotlin `SEARCH_URL`.
  static const String searchUrl = 'https://www.meijer.com/shopping/search.html?text=';

  /// Meijer's Android app (Play Store id). Opened with ACTION_VIEW on the https search URL when installed. Kotlin
  /// `APP_PACKAGE`.
  static const String appPackage = 'com.meijer.mobile.meijer';

  // Words that describe preparation or size, not the product. Product-defining words ("ground" beef, "grated"
  // parmesan, "shredded" cheese, "unsalted" butter) are deliberately kept.
  static const Set<String> _prepWords = <String>{
    'large', 'small', 'medium', 'extra-large', 'jumbo', 'ripe', 'fresh', 'freshly', 'chopped', 'minced', 'diced',
    'sliced', 'softened', 'melted', 'cold', 'warm', 'room-temperature', 'finely', 'roughly', 'coarsely', 'thinly',
    'peeled', 'seeded', 'deseeded', 'cored', 'pitted', 'packed', 'lightly', 'firmly', 'beaten', 'whisked', 'divided',
    'halved', 'quartered', 'cubed', 'trimmed', 'rinsed', 'drained', 'patted', 'heaping', 'scant', 'level',
    'optional', 'about', 'approximately', 'roughly-chopped', 'finely-chopped', 'thinly-sliced', 'torn', 'crushed-up',
    'plus', 'more',
  };
  static const Set<String> _leadingFiller = <String>{'of', 'a', 'an', 'the', 'some'};
  static const Set<String> _trailingFiller = <String>{'or', 'and', 'of', 'for', 'to', 'with'};
  static const List<String> _phrases = <String>[
    'to taste', 'as needed', 'or to taste', 'for serving', 'for garnish', 'for frying', 'for greasing',
    'if desired', 'at room temperature', 'room temperature', 'plus more', 'or more',
  ];

  /// Kotlin `\b(?:<phrases, longest first>)\b` (a stable sort, so equal lengths keep their order).
  static final RegExp _phraseRx = RegExp(
    '${JavaRegex.wordBoundary}(?:'
    '${sortedByDescending(_phrases, (String it) => it.length).map(RegExp.escape).join('|')}'
    ')${JavaRegex.wordBoundary}',
    unicode: true,
  );
  static const List<String> _productHeads = <String>['tomato', 'almond', 'olive'];
  static final RegExp _juiceOfRx = RegExp(
    '^$_ws*(?:juice|zest)(?:$_ws+and$_ws+(?:juice|zest))?$_ws+of$_ws+'
    '(?:\\d+$_ws+|one$_ws+|a$_ws+|half$_ws+(?:a$_ws+)?)?',
  );
  static const String _fractionGlyphs = '½⅓⅔¼¾⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚';
  static final RegExp _parenRx = RegExp(r'\([^)]*\)?');
  static final RegExp _notWordRx = RegExp("[^a-z0-9à-ÿ&'\\-${JavaRegex.whitespaceChars}]");
  static final RegExp _spacesRx = RegExp('$_ws+');

  /// Plain product words for a search box: "2 lb ripe Roma tomatoes, diced" -> "roma tomatoes".
  /// Strips amounts, units, parentheses, anything after a comma, "to taste"-style tails and prep/size words.
  /// Plurals are kept as written (Meijer's search handles both). Never returns blank: falls back to the item key.
  static String query(GroceryItem item) {
    final String q = queryFor(item.name);
    if (q.kotlinIsNotBlank) return q;
    final String key = item.key.kotlinTrim();
    if (key.kotlinIsNotBlank) return key;
    return item.name.kotlinTrim().kotlinLowercase();
  }

  /// Same as [query] for free text (manual items, tests).
  static String queryFor(String text) {
    // DELIBERATE DEVIATION (review 2026-11-24, PORTING.md "Accepted deviations"). Kotlin's first step reads
    // `text.replace(' ', ' ')` with two plain spaces: a copy of Parsing.kt's U+00A0 line that lost its no-break space,
    // so in Kotlin "salt to taste" searched for "salt to taste". Dart does what the line meant. The result is
    // only a search URL, never stored or synced, so the two apps differing here harms no data.
    String s = text.replaceAll(' ', ' ').kotlinTrim();
    if (s.isEmpty) return '';
    // Amount and unit at the front ("1 1/2 cups", "2 (14 oz) cans", "½ tsp") go through the shared parser.
    final int first = s.codeUnitAt(0);
    if (KotlinChar.isDigit(first) || _fractionGlyphs.contains(s[0])) {
      s = IngredientParser.parse(s).name;
    }
    s = s.kotlinLowercase().replaceAll(_parenRx, ' ').substringBefore(',').substringBefore(';');
    s = s.replaceAll(_phraseRx, ' ');
    s = s.replaceAll(_juiceOfRx, '');
    s = s.replaceAll(_notWordRx, ' ');
    final List<String> raw = s
        .kotlinSplit(_spacesRx)
        .map((String it) => it.trimChars("-'"))
        .where((String it) => it.isNotEmpty)
        .toList();
    // A prep word is part of the product name in front of a few canned/packaged goods: "diced tomatoes",
    // "crushed tomatoes", "sliced almonds", "sliced olives".
    final List<String> words = <String>[
      for (int i = 0; i < raw.length; i++)
        if (!_prepWords.contains(raw[i]) ||
            (i + 1 < raw.length && _productHeads.any((String head) => raw[i + 1].startsWith(head))))
          raw[i],
    ];
    while (words.isNotEmpty && _leadingFiller.contains(words.first)) {
      words.removeAt(0);
    }
    while (words.isNotEmpty && _trailingFiller.contains(words.last)) {
      words.removeAt(words.length - 1);
    }
    return words.join(' ');
  }

  /// Search URL for an already-built query, percent-encoded ("roma tomatoes" -> ...?text=roma%20tomatoes).
  static String url(String query) => searchUrl + javaUrlEncode(query.kotlinTrim()).replaceAll('+', '%20');

  /// Convenience: [url] of [query]. Kotlin's `url(item: GroceryItem)` overload.
  static String urlForItem(GroceryItem item) => url(query(item));
}
