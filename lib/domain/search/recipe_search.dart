// Port of domain/search/RecipeSearch.kt.
//
// Kotlin `sealed interface RecipeFilter` with nested `Favorites`, `Under30`, `Tag(name)`, `ByCourse(course)` becomes a
// sealed class with flat subclasses (Dart has no nested classes): `RecipeFilterFavorites`, `RecipeFilterUnder30`,
// `RecipeFilterTag`, `RecipeFilterByCourse`. Build them as Kotlin reads: `RecipeFilter.favorites`,
// `RecipeFilter.under30`, `RecipeFilter.tag('x')`, `RecipeFilter.byCourse(Course.lunch)`. Their `toString()` is
// Kotlin's ("Favorites", "Tag(name=x)", "ByCourse(course=LUNCH)"), which [RecipeSearchQuery.listKey] depends on.
//
// Kotlin's overloaded `RecipeSearchQuery.toggle(filter)` / `toggle(field)` are [RecipeSearchQuery.toggle] and
// [RecipeSearchQuery.toggleField] (Dart has no overloading).
import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../grocery/grocery.dart';
import '../kotlin_compat.dart';
import '../model/course.dart';
import '../model/models.dart';
import '../pantry/pantry.dart';
import 'diet_tags.dart';
import 'library_filters.dart';

export 'library_filters.dart' show EaseLevel, TimeBucket, ProteinGuess;

/// The two ticks under the search field. None ticked = search everything; ticked = only those fields.
enum SearchField {
  ingredients('INGREDIENTS', 'Ingredients'),
  name('NAME', 'Meal name');

  const SearchField(this.wire, this.label);

  /// The Kotlin enum name (what Kotlin's `toString()` prints, e.g. inside [RecipeSearchQuery.listKey]).
  final String wire;
  final String label;

  /// Exact Kotlin enum name; null for anything else.
  static SearchField? fromWire(String wire) {
    for (final SearchField f in values) {
      if (f.wire == wire) return f;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// Text as search sees it: lower case, no accents, no apostrophes, anything else that isn't a letter or digit is one
/// space.
abstract final class SearchText {
  /// Letters that carry no separate accent mark to drop.
  static const Map<int, String> _plain = <int, String>{
    0xDF: 'ss',
    0xE6: 'ae',
    0x153: 'oe',
    0xF8: 'o',
    0x142: 'l',
    0x111: 'd',
    0x131: 'i',
  };

  // '\'', '`', U+2018, U+2019, U+02BC.
  static bool _isApostrophe(int c) => c == 0x27 || c == 0x60 || c == 0x2018 || c == 0x2019 || c == 0x2BC;

  static bool _isAscii(String s) {
    for (int i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) >= 128) return false;
    }
    return true;
  }

  /// Kotlin iterates UTF-16 chars, so a supplementary character is two surrogates: neither a letter nor a mark, so a
  /// gap (as on the JVM). Letters, digits and lower-casing are Kotlin's per-char rules ([KotlinChar]).
  static String fold(String s) {
    // NFD only when there is something to decompose: ASCII text goes straight through.
    final String t = _isAscii(s) ? s : normalizeNfd(s);
    final StringBuffer out = StringBuffer();
    bool gap = false;
    for (int i = 0; i < t.length; i++) {
      final int raw = t.codeUnitAt(i);
      if (_isApostrophe(raw)) continue;
      if (raw >= 128 && _isNonSpacingMark(raw)) continue;
      if (!KotlinChar.isLetterOrDigit(raw)) {
        gap = true;
        continue;
      }
      if (gap && out.isNotEmpty) out.writeCharCode(0x20);
      gap = false;
      final int c = KotlinChar.lowercaseChar(raw);
      final String? plain = c < 128 ? null : _plain[c];
      if (plain != null) {
        out.write(plain);
      } else {
        out.writeCharCode(c);
      }
    }
    return out.toString();
  }

  /// The distinct words of [query], folded, in order.
  static List<String> words(String query) =>
      fold(query).kotlinSplit(' ').where((String w) => w.isNotEmpty).toSet().toList();
}

// Java `Character.getType(ch) == NON_SPACING_MARK` (category Mn) for one UTF-16 unit; surrogates are never marks.
// The cache holds a pure function of the code unit (0 = not worked out yet, 1 = no, 2 = yes), so it can never change
// an answer; it only saves the regex.
final RegExp _rxNonSpacingMark = RegExp(r'\p{Mn}', unicode: true);
final Uint8List _nonSpacingMarkCache = Uint8List(0x10000);

bool _isNonSpacingMark(int c) {
  int v = _nonSpacingMarkCache[c];
  if (v == 0) {
    v = (c >= 0xD800 && c <= 0xDFFF) || !_rxNonSpacingMark.hasMatch(String.fromCharCode(c)) ? 1 : 2;
    _nonSpacingMarkCache[c] = v;
  }
  return v == 2;
}

final class _Doc {
  _Doc(this.recipe, this.name, this.ingredients, this.rest);

  final Recipe recipe;
  final String name;
  final String ingredients;
  final String rest;

  /// Todd's change (1.0.19): the recipe's ingredient keys ([IngredientKeys.of]), worked out on first use.
  Set<String>? keys;
}

/// Todd's change (1.0.19): an ingredient as the Ingredient filter sees it, the grocery list's merge key
/// ([GroceryMerger.keyOf]): "2 Large Eggs" and "egg" are both "egg", "ripe Roma tomatoes" is "roma tomato".
abstract final class IngredientKeys {
  /// The distinct keys of [recipe]'s ingredients, without water and ice ([PantryLogic.alwaysAssumed]).
  static Set<String> of(Recipe recipe) {
    final Set<String> out = <String>{};
    for (final Ingredient i in recipe.ingredients) {
      if (!i.name.kotlinIsNotBlank) continue;
      final String key = keyOf(i.name);
      if (key.kotlinIsNotBlank && !PantryLogic.alwaysAssumed.contains(key)) out.add(key);
    }
    return out;
  }

  /// One name's key (what a picked ingredient is stored as).
  static String keyOf(String name) => GroceryMerger.keyOf(name);

  /// "roma tomato" -> "Roma tomato".
  static String label(String key) => key.isEmpty ? key : '${key[0].toUpperCase()}${key.substring(1)}';
}

/// Each recipe's searchable text, folded once and reused until that recipe changes (recipes are immutable and the
/// repository hands back the same object for an unchanged row, so "changed" is a reference check: [identical]). One
/// per app: the recipe box and the plan's add-meal picker share it. (Kotlin's is thread-safe; a Dart isolate is
/// single-threaded.)
///
/// The cache never changes an answer as long as a [Recipe]'s lists are not mutated in place after it was searched
/// (Kotlin has the same contract): a recipe with the same box and id but a different object is read again.
class RecipeSearchIndex {
  final Map<String, _Doc> _docs = <String, _Doc>{};
  int _builds = 0;

  /// How many times a recipe's text has been worked out (tests).
  int get buildCount => _builds;

  /// Works out the text ahead of the first search.
  void warm(List<Recipe> recipes) {
    // Deleted recipes and old group boxes: start over rather than keep them for ever.
    if (_docs.length > recipes.length + 2000) _docs.clear();
    for (final Recipe r in recipes) {
      _doc(r);
    }
  }

  /// Every one of [words] (from [SearchText.words]) is found in [fields] (empty = everything).
  bool matches(Recipe recipe, List<String> words, Set<SearchField> fields) {
    if (words.isEmpty) return true;
    final _Doc d = _doc(recipe);
    final bool name = fields.isEmpty || fields.contains(SearchField.name);
    final bool ingredients = fields.isEmpty || fields.contains(SearchField.ingredients);
    return words.every(
      (String w) =>
          (name && d.name.contains(w)) ||
          (ingredients && d.ingredients.contains(w)) ||
          (fields.isEmpty && d.rest.contains(w)),
    );
  }

  /// Todd's change (1.0.19): [IngredientKeys.of], kept with the recipe's search text.
  Set<String> ingredientKeys(Recipe recipe) {
    final _Doc d = _doc(recipe);
    return d.keys ??= IngredientKeys.of(recipe);
  }

  _Doc _doc(Recipe r) {
    final String key = '${r.boxId}|${r.id}';
    final _Doc? cached = _docs[key];
    if (cached != null && identical(cached.recipe, r)) return cached;
    _builds++;
    final List<String> ingredients = <String>[
      for (final Ingredient i in r.ingredients) ...<String>[
        i.raw,
        if (i.name != i.raw) i.name,
        if (i.note != null) i.note!,
        if (i.section != null) i.section!,
      ],
    ];
    // There is no cuisine field: a cuisine is a tag (import and Tidy up both file it there).
    final List<String> rest = <String>[
      ...r.tags,
      for (final Course c in r.courses) c.label,
      for (final Step s in <Step>[...r.steps, ...?r.simplifiedSteps]) ...<String>[
        s.text,
        if (s.section != null) s.section!,
        if (s.detail != null) s.detail!,
      ],
      r.description,
      r.notes,
      if (r.sourceName != null) r.sourceName!,
      if (r.sourceUrl != null) _host(r.sourceUrl!),
    ];
    final _Doc d = _Doc(r, SearchText.fold(r.title), _join(ingredients), _join(rest));
    _docs[key] = d;
    return d;
  }

  static String _join(List<String> parts) {
    final StringBuffer out = StringBuffer();
    for (final String p in parts) {
      if (p.kotlinIsNotBlank) {
        out
          ..write(SearchText.fold(p))
          ..write('\n');
      }
    }
    return out.toString();
  }

  /// "https://www.example.com/a/b" -> "example.com": the site, not the words of its address.
  static String _host(String url) =>
      url.substringAfter('://').substringBefore('/').substringBefore('?').removePrefix('www.');
}

/// A filter chip under the search field. Filters combine with AND, except that several [RecipeFilterByCourse] chips
/// mean "any of these meals" (Breakfast + Lunch shows recipes for either) and that group is then ANDed with the rest.
@immutable
sealed class RecipeFilter {
  const RecipeFilter._();

  /// Kotlin `RecipeFilter.Favorites`.
  static const RecipeFilterFavorites favorites = RecipeFilterFavorites._();

  /// Kotlin `RecipeFilter.Under30`.
  static const RecipeFilterUnder30 under30 = RecipeFilterUnder30._();

  /// Kotlin `RecipeFilter.Tag(name)`.
  const factory RecipeFilter.tag(String name) = RecipeFilterTag;

  /// Kotlin `RecipeFilter.ByCourse(course)`.
  const factory RecipeFilter.byCourse(Course course) = RecipeFilterByCourse;

  /// Todd's change (1.0.19): recipes tagged with this diet ([DietTags]).
  factory RecipeFilter.diet(String name) = RecipeFilterDiet;

  /// Todd's change (1.0.19): recipes with this ingredient; [key] is an [IngredientKeys] key.
  const factory RecipeFilter.ingredient(String key) = RecipeFilterIngredient;

  /// Todd's change (1.0.39): how easy it was to make (three levels), how long it takes, and the main protein.
  /// One of each at a time, and for this visit only: never saved with the other filters.
  const factory RecipeFilter.ease(EaseLevel level) = RecipeFilterEase;
  const factory RecipeFilter.time(TimeBucket bucket) = RecipeFilterTime;
  const factory RecipeFilter.protein(String name) = RecipeFilterProtein;

  bool get sessionOnly => this is RecipeFilterEase || this is RecipeFilterTime || this is RecipeFilterProtein;

  /// Todd's change (1.0.19): how a filter is remembered in settings ("course:LUNCH", "diet:Gluten-free", ...).
  static String toWire(RecipeFilter f) => switch (f) {
        RecipeFilterFavorites() => 'favorites',
        RecipeFilterUnder30() => 'under30',
        RecipeFilterTag(:final String name) => 'tag:$name',
        RecipeFilterByCourse(:final Course course) => 'course:${course.wire}',
        RecipeFilterDiet(:final String name) => 'diet:$name',
        RecipeFilterIngredient(:final String key) => 'ingredient:$key',
        RecipeFilterEase(:final EaseLevel level) => 'ease:${level.name}',
        RecipeFilterTime(:final TimeBucket bucket) => 'time:${bucket.name}',
        RecipeFilterProtein(:final String name) => 'protein:$name',
      };

  /// Null for anything this version does not know.
  static RecipeFilter? fromWire(String wire) {
    if (wire == 'favorites') return favorites;
    if (wire == 'under30') return under30;
    final int colon = wire.indexOf(':');
    if (colon <= 0) return null;
    final String kind = wire.substring(0, colon);
    final String value = wire.substring(colon + 1);
    if (value.kotlinIsBlank) return null;
    return switch (kind) {
      'tag' => RecipeFilter.tag(value),
      'course' => switch (Course.fromWire(value)) { final Course c => RecipeFilter.byCourse(c), null => null },
      'diet' => DietTags.key(value).isEmpty ? null : RecipeFilter.diet(value),
      'ingredient' => RecipeFilter.ingredient(value),
      _ => null,
    };
  }

  /// A JSON list of [toWire] strings.
  static String encodeAll(Iterable<RecipeFilter> filters) =>
      jsonEncode(<String>[for (final RecipeFilter f in filters) if (!f.sessionOnly) toWire(f)]);

  /// [encodeAll] read back; anything unreadable is left out (never an error).
  static Set<RecipeFilter> decodeAll(String? saved) {
    if (saved == null || saved.kotlinIsBlank) return const <RecipeFilter>{};
    try {
      final Object? list = jsonDecode(saved);
      if (list is! List<Object?>) return const <RecipeFilter>{};
      return Set<RecipeFilter>.unmodifiable(<RecipeFilter>{
        for (final Object? w in list)
          if (w is String) ...<RecipeFilter>[?fromWire(w)],
      });
    } on FormatException {
      return const <RecipeFilter>{};
    }
  }
}

/// Kotlin `data object RecipeFilter.Favorites`.
final class RecipeFilterFavorites extends RecipeFilter {
  const RecipeFilterFavorites._() : super._();

  @override
  bool operator ==(Object other) => other is RecipeFilterFavorites;

  @override
  int get hashCode => 'Favorites'.hashCode;

  @override
  String toString() => 'Favorites';
}

/// Kotlin `data object RecipeFilter.Under30`.
final class RecipeFilterUnder30 extends RecipeFilter {
  const RecipeFilterUnder30._() : super._();

  @override
  bool operator ==(Object other) => other is RecipeFilterUnder30;

  @override
  int get hashCode => 'Under30'.hashCode;

  @override
  String toString() => 'Under30';
}

/// Kotlin `data class RecipeFilter.Tag(val name: String)`.
final class RecipeFilterTag extends RecipeFilter {
  const RecipeFilterTag(this.name) : super._();

  final String name;

  RecipeFilterTag copyWith({String? name}) => RecipeFilterTag(name ?? this.name);

  @override
  bool operator ==(Object other) => other is RecipeFilterTag && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'Tag(name=$name)';
}

/// Kotlin `data class RecipeFilter.ByCourse(val course: Course)`.
final class RecipeFilterByCourse extends RecipeFilter {
  const RecipeFilterByCourse(this.course) : super._();

  final Course course;

  RecipeFilterByCourse copyWith({Course? course}) => RecipeFilterByCourse(course ?? this.course);

  @override
  bool operator ==(Object other) => other is RecipeFilterByCourse && other.course == course;

  @override
  int get hashCode => course.hashCode;

  @override
  String toString() => 'ByCourse(course=$course)';
}

/// Todd's change (1.0.19): a diet. [name] is how it is shown; two spellings with the same [DietTags.key] are the same
/// filter.
final class RecipeFilterDiet extends RecipeFilter {
  RecipeFilterDiet(this.name)
      : key = DietTags.key(name),
        super._();

  final String name;
  final String key;

  @override
  bool operator ==(Object other) => other is RecipeFilterDiet && other.key == key;

  @override
  int get hashCode => Object.hash('Diet', key);

  @override
  String toString() => 'Diet(name=$key)';
}

/// Todd's change (1.0.19): an ingredient, by its [IngredientKeys] key.
final class RecipeFilterIngredient extends RecipeFilter {
  const RecipeFilterIngredient(this.key) : super._();

  final String key;

  @override
  bool operator ==(Object other) => other is RecipeFilterIngredient && other.key == key;

  @override
  int get hashCode => Object.hash('Ingredient', key);

  @override
  String toString() => 'Ingredient(key=$key)';
}

/// Todd's change (1.0.39): three levels of "how easy was it to make".
final class RecipeFilterEase extends RecipeFilter {
  const RecipeFilterEase(this.level) : super._();

  final EaseLevel level;

  @override
  bool operator ==(Object other) => other is RecipeFilterEase && other.level == level;

  @override
  int get hashCode => Object.hash('Ease', level);

  @override
  String toString() => 'Ease(level=${level.name})';
}

/// Todd's change (1.0.39): Quick, Average or Long.
final class RecipeFilterTime extends RecipeFilter {
  const RecipeFilterTime(this.bucket) : super._();

  final TimeBucket bucket;

  @override
  bool operator ==(Object other) => other is RecipeFilterTime && other.bucket == bucket;

  @override
  int get hashCode => Object.hash('Time', bucket);

  @override
  String toString() => 'Time(bucket=${bucket.name})';
}

/// Todd's change (1.0.39): the main protein ([ProteinGuess]).
final class RecipeFilterProtein extends RecipeFilter {
  const RecipeFilterProtein(this.name) : super._();

  final String name;

  @override
  bool operator ==(Object other) => other is RecipeFilterProtein && other.name == name;

  @override
  int get hashCode => Object.hash('Protein', name);

  @override
  String toString() => 'Protein(name=$name)';
}

@immutable
final class FilterChipUi {
  const FilterChipUi(this.filter, this.label, this.selected);

  final RecipeFilter filter;
  final String label;
  final bool selected;

  FilterChipUi copyWith({RecipeFilter? filter, String? label, bool? selected}) =>
      FilterChipUi(filter ?? this.filter, label ?? this.label, selected ?? this.selected);

  @override
  bool operator ==(Object other) =>
      other is FilterChipUi && other.filter == filter && other.label == label && other.selected == selected;

  @override
  int get hashCode => Object.hash(filter, label, selected);

  @override
  String toString() => 'FilterChipUi(filter=$filter, label=$label, selected=$selected)';
}

/// What is typed, ticked and filtered. The sets keep insertion order, as Kotlin's do.
@immutable
final class RecipeSearchQuery {
  const RecipeSearchQuery({
    this.text = '',
    this.fields = const <SearchField>{},
    this.filters = const <RecipeFilter>{},
  });

  final String text;
  final Set<SearchField> fields;
  final Set<RecipeFilter> filters;

  /// A different key = a different list: the screen goes back to its top.
  String get listKey => '${kotlinToString(SearchText.words(text))}'
      '${kotlinToString(sortedBy(fields, (SearchField f) => f.index))}'
      '${kotlinToString(sortedNatural(<String>[for (final RecipeFilter f in filters) f.toString()]))}';

  /// Todd's change (1.0.19): what the Filters button counts ("Filters · 3"). Since 1.0.39 the main row's own chips
  /// (Favorites, Ease, Time, Protein) are not counted: they show their choice themselves.
  int get filterCount => filters.where((RecipeFilter f) => !f.sessionOnly && f is! RecipeFilterFavorites).length;

  /// Todd's change (1.0.39): the main row's dropdowns hold one choice each: [filter] replaces any of its kind, null
  /// clears that kind.
  /// The kind is the new filter's own class (RecipeFilter.time(...) is typed RecipeFilter), or [T] to clear.
  RecipeSearchQuery setOne<T extends RecipeFilter>(T? filter) {
    final Type kind = filter?.runtimeType ?? T;
    return copyWith(
      filters: Set<RecipeFilter>.unmodifiable(<RecipeFilter>{
        for (final RecipeFilter f in filters)
          if (f.runtimeType != kind) f,
        ?filter,
      }),
    );
  }

  /// Kotlin `toggle(filter: RecipeFilter)`.
  RecipeSearchQuery toggle(RecipeFilter filter) => copyWith(
        filters: filters.contains(filter)
            ? Set<RecipeFilter>.unmodifiable(filters.where((RecipeFilter f) => f != filter))
            : Set<RecipeFilter>.unmodifiable(<RecipeFilter>{...filters, filter}),
      );

  /// Kotlin `toggle(field: SearchField)`.
  RecipeSearchQuery toggleField(SearchField field) => copyWith(
        fields: fields.contains(field)
            ? Set<SearchField>.unmodifiable(fields.where((SearchField f) => f != field))
            : Set<SearchField>.unmodifiable(<SearchField>{...fields, field}),
      );

  RecipeSearchQuery copyWith({String? text, Set<SearchField>? fields, Set<RecipeFilter>? filters}) =>
      RecipeSearchQuery(text: text ?? this.text, fields: fields ?? this.fields, filters: filters ?? this.filters);

  @override
  bool operator ==(Object other) =>
      other is RecipeSearchQuery &&
      other.text == text &&
      const SetEquality<SearchField>().equals(other.fields, fields) &&
      const SetEquality<RecipeFilter>().equals(other.filters, filters);

  @override
  int get hashCode =>
      Object.hash(text, const SetEquality<SearchField>().hash(fields), const SetEquality<RecipeFilter>().hash(filters));

  @override
  String toString() =>
      'RecipeSearchQuery(text=$text, fields=${kotlinToString(fields)}, filters=${kotlinToString(filters)})';
}

@immutable
final class RecipeSearchResult {
  const RecipeSearchResult({
    this.query = const RecipeSearchQuery(),
    this.chips = const <FilterChipUi>[],
    this.courseChips = const <FilterChipUi>[],
    this.dietChips = const <FilterChipUi>[],
    this.ingredientChips = const <FilterChipUi>[],
    this.all,
    this.visible = const <Recipe>[],
  });

  final RecipeSearchQuery query;

  /// Favorites, the box's most common tags, Under 30. Todd's change (1.0.19): a tag that reads as a diet is offered
  /// under [dietChips] instead.
  final List<FilterChipUi> chips;

  /// One per [Course], always shown.
  final List<FilterChipUi> courseChips;

  /// Todd's change (1.0.19): [DietTags.builtIn], then the box's other diet tags (most used first), then any selected
  /// one the box no longer has.
  final List<FilterChipUi> dietChips;

  /// Todd's change (1.0.19): every ingredient in the box, in the most recipes first, then any selected one it no
  /// longer has.
  final List<FilterChipUi> ingredientChips;

  /// Null until the box has been read.
  final List<Recipe>? all;

  /// Matches, in the box's order.
  final List<Recipe> visible;

  RecipeSearchResult copyWith({
    RecipeSearchQuery? query,
    List<FilterChipUi>? chips,
    List<FilterChipUi>? courseChips,
    List<FilterChipUi>? dietChips,
    List<FilterChipUi>? ingredientChips,
    Object? all = unset,
    List<Recipe>? visible,
  }) =>
      RecipeSearchResult(
        query: query ?? this.query,
        chips: chips ?? this.chips,
        courseChips: courseChips ?? this.courseChips,
        dietChips: dietChips ?? this.dietChips,
        ingredientChips: ingredientChips ?? this.ingredientChips,
        all: copyArg<List<Recipe>?>(all, this.all),
        visible: visible ?? this.visible,
      );

  @override
  bool operator ==(Object other) =>
      other is RecipeSearchResult &&
      other.query == query &&
      const ListEquality<FilterChipUi>().equals(other.chips, chips) &&
      const ListEquality<FilterChipUi>().equals(other.courseChips, courseChips) &&
      const ListEquality<FilterChipUi>().equals(other.dietChips, dietChips) &&
      const ListEquality<FilterChipUi>().equals(other.ingredientChips, ingredientChips) &&
      const ListEquality<Recipe>().equals(other.all, all) &&
      const ListEquality<Recipe>().equals(other.visible, visible);

  @override
  int get hashCode => Object.hash(
        query,
        const ListEquality<FilterChipUi>().hash(chips),
        const ListEquality<FilterChipUi>().hash(courseChips),
        const ListEquality<FilterChipUi>().hash(dietChips),
        const ListEquality<FilterChipUi>().hash(ingredientChips),
        all == null ? null : const ListEquality<Recipe>().hash(all),
        const ListEquality<Recipe>().hash(visible),
      );

  @override
  String toString() => 'RecipeSearchResult(query=$query, chips=${kotlinToString(chips)}, '
      'courseChips=${kotlinToString(courseChips)}, all=${kotlinToString(all)}, visible=${kotlinToString(visible)})';
}

/// The one search + filter engine, for the recipe box and the plan's add-meal picker.
class RecipeFinder {
  RecipeFinder(this._index);

  final RecipeSearchIndex _index;

  static const int _maxTagChips = 6;

  /// What the box offers (tags, diets, ingredients) for the last box seen: they only change with the box, not with
  /// every letter. Kotlin reuses its tags while the same list object comes back; this also checks that its recipes are
  /// the same objects (a Dart list can be changed in place), so the cache can never show another box's tags.
  List<Recipe>? _lastList;
  List<Recipe>? _lastSnapshot;
  _BoxOffers? _lastOffers;

  RecipeSearchResult find(List<Recipe>? recipes, RecipeSearchQuery query) {
    final List<Recipe> all = recipes ?? const <Recipe>[];
    final _BoxOffers offers = _cachedOffers(all) ?? _remember(all, _offersOf(all));
    final List<String> topTags = offers.tags;
    final List<String> selectedTags = <String>[
      for (final RecipeFilter f in query.filters)
        if (f is RecipeFilterTag) f.name,
    ];
    final List<String> tagLabels = <String>[
      ...topTags,
      ...selectedTags.where((String s) => !topTags.any((String t) => t.equalsIgnoreCase(s))),
    ];
    FilterChipUi chip(RecipeFilter f, String label) => FilterChipUi(f, label, query.filters.contains(f));

    final List<String> words = SearchText.words(query.text);
    final Set<Course> wantedCourses = <Course>{
      for (final RecipeFilter f in query.filters)
        if (f is RecipeFilterByCourse) f.course,
    };
    // Todd's change (1.0.19): within one kind (courses, diets, ingredients, tags) any of them will do; the kinds and
    // Favorites / Under 30 must all hold.
    final Set<String> wantedDiets = <String>{
      for (final RecipeFilter f in query.filters)
        if (f is RecipeFilterDiet) f.key,
    };
    final Set<String> wantedIngredients = <String>{
      for (final RecipeFilter f in query.filters)
        if (f is RecipeFilterIngredient) f.key,
    };
    final List<String> wantedTags = selectedTags;
    final List<RecipeFilter> others = <RecipeFilter>[
      for (final RecipeFilter f in query.filters)
        if (f is RecipeFilterFavorites || f is RecipeFilterUnder30 || f.sessionOnly) f,
    ];
    return RecipeSearchResult(
      query: query,
      chips: List<FilterChipUi>.unmodifiable(<FilterChipUi>[
        // Todd's change (1.0.39): Favorites also has its own chip on the main row.
        chip(RecipeFilter.favorites, 'Favorites'),
        for (final String t in tagLabels) chip(RecipeFilter.tag(t), t),
        chip(RecipeFilter.under30, 'Under 30'),
      ]),
      courseChips: List<FilterChipUi>.unmodifiable(<FilterChipUi>[
        for (final Course c in Course.values) chip(RecipeFilter.byCourse(c), c.label),
      ]),
      dietChips: List<FilterChipUi>.unmodifiable(<FilterChipUi>[
        for (final String d in offers.diets) chip(RecipeFilter.diet(d), d),
        for (final RecipeFilter f in query.filters)
          if (f is RecipeFilterDiet && !offers.dietKeys.contains(f.key)) FilterChipUi(f, f.name, true),
      ]),
      ingredientChips: List<FilterChipUi>.unmodifiable(<FilterChipUi>[
        for (final String k in offers.ingredients)
          FilterChipUi(RecipeFilter.ingredient(k), IngredientKeys.label(k), wantedIngredients.contains(k)),
        for (final RecipeFilter f in query.filters)
          if (f is RecipeFilterIngredient && !offers.ingredientKeys.contains(f.key))
            FilterChipUi(f, IngredientKeys.label(f.key), true),
      ]),
      all: recipes,
      visible: List<Recipe>.unmodifiable(all.where(
        (Recipe r) =>
            (wantedCourses.isEmpty || r.courses.any(wantedCourses.contains)) &&
            (wantedDiets.isEmpty || r.tags.any((String t) => wantedDiets.contains(DietTags.key(t)))) &&
            (wantedIngredients.isEmpty || _index.ingredientKeys(r).any(wantedIngredients.contains)) &&
            (wantedTags.isEmpty || wantedTags.any((String name) => _hasTag(r, name))) &&
            others.every((RecipeFilter f) => _matches(r, f)) &&
            _index.matches(r, words, query.fields),
      )),
    );
  }

  _BoxOffers? _cachedOffers(List<Recipe> all) {
    final List<Recipe>? snapshot = _lastSnapshot;
    if (!identical(_lastList, all) || snapshot == null || snapshot.length != all.length) return null;
    for (int i = 0; i < all.length; i++) {
      if (!identical(snapshot[i], all[i])) return null;
    }
    return _lastOffers;
  }

  _BoxOffers _remember(List<Recipe> all, _BoxOffers offers) {
    _lastList = all;
    _lastSnapshot = List<Recipe>.of(all, growable: false);
    _lastOffers = offers;
    return offers;
  }

  static bool _hasTag(Recipe r, String name) => r.tags.any((String t) => t.kotlinTrim().equalsIgnoreCase(name));

  static bool _matches(Recipe r, RecipeFilter f) => switch (f) {
        RecipeFilterFavorites() => r.favorite,
        RecipeFilterUnder30() => _under30(r.effectiveTotalMinutes),
        RecipeFilterTag(:final String name) => _hasTag(r, name),
        RecipeFilterByCourse(:final Course course) => r.courses.contains(course),
        RecipeFilterDiet(:final String key) => r.tags.any((String t) => DietTags.key(t) == key),
        RecipeFilterIngredient(:final String key) => IngredientKeys.of(r).contains(key),
        RecipeFilterEase(:final EaseLevel level) => EaseLevel.of(r.easeRating) == level,
        RecipeFilterTime(:final TimeBucket bucket) => TimeBucket.of(r) == bucket,
        RecipeFilterProtein(:final String name) => ProteinGuess.of(r) == name,
      };

  // Kotlin `effectiveTotalMinutes?.let { it <= 30 } == true`: no time is not under 30.
  static bool _under30(int? minutes) => minutes != null && minutes <= 30;

  _BoxOffers _offersOf(List<Recipe> recipes) {
    final List<String> tags = _mostCommonTags(recipes);
    // Diets: the built-in ones, then the box's other diet tags by use (first-seen spelling).
    final Map<String, (String, int)> diets = <String, (String, int)>{};
    final Map<String, int> ingredients = <String, int>{};
    for (final Recipe r in recipes) {
      final Set<String> seen = <String>{};
      for (final String raw in r.tags) {
        final String t = raw.kotlinTrim();
        if (!DietTags.isDiet(t)) continue;
        final String k = DietTags.key(t);
        if (!seen.add(k)) continue;
        final (String label, int n) = diets[k] ?? (t, 0);
        diets[k] = (label, n + 1);
      }
      for (final String k in _index.ingredientKeys(r)) {
        ingredients[k] = (ingredients[k] ?? 0) + 1;
      }
    }
    final Set<String> builtInKeys = <String>{for (final String d in DietTags.builtIn) DietTags.key(d)};
    final List<String> dietLabels = <String>[
      ...DietTags.builtIn,
      ...sortedWith(
        <(String, String, int)>[
          for (final MapEntry<String, (String, int)> e in diets.entries)
            if (!builtInKeys.contains(e.key)) (e.key, e.value.$1, e.value.$2),
        ],
        compareByDescending<(String, String, int)>(((String, String, int) p) => p.$3)
            .thenBy(((String, String, int) p) => p.$1),
      ).map(((String, String, int) p) => p.$2),
    ];
    final List<String> ingredientKeys = sortedWith(
      ingredients.entries,
      compareByDescending<MapEntry<String, int>>((MapEntry<String, int> e) => e.value)
          .thenBy((MapEntry<String, int> e) => e.key),
    ).map((MapEntry<String, int> e) => e.key).toList(growable: false);
    return _BoxOffers(
      tags,
      List<String>.unmodifiable(dietLabels),
      <String>{for (final String d in dietLabels) DietTags.key(d)},
      List<String>.unmodifiable(ingredientKeys),
      ingredientKeys.toSet(),
    );
  }

  static List<String> _mostCommonTags(List<Recipe> recipes) {
    // Count case-insensitively; show the most common spelling's first-seen form. Todd's change (1.0.19): a tag that
    // reads as a diet is offered with the diets instead.
    final Map<String, (String, int)> counts = <String, (String, int)>{};
    for (final Recipe r in recipes) {
      final List<String> tags = distinctBy(
        r.tags.map((String t) => t.kotlinTrim()).where((String t) => t.isNotEmpty && !DietTags.isDiet(t)),
        (String t) => t.kotlinLowercase(),
      );
      for (final String tag in tags) {
        final String key = tag.kotlinLowercase();
        final (String label, int n) = counts[key] ?? (tag, 0);
        counts[key] = (label, n + 1);
      }
    }
    return List<String>.unmodifiable(sortedWith(
      counts.values,
      compareByDescending<(String, int)>(((String, int) p) => p.$2).thenBy(((String, int) p) => p.$1.kotlinLowercase()),
    ).take(_maxTagChips).map(((String, int) p) => p.$1));
  }
}

/// What one box offers in the Filters panel.
final class _BoxOffers {
  const _BoxOffers(this.tags, this.diets, this.dietKeys, this.ingredients, this.ingredientKeys);

  final List<String> tags;
  final List<String> diets;
  final Set<String> dietKeys;
  final List<String> ingredients;
  final Set<String> ingredientKeys;
}
