// Port of domain/Misc.kt: `Ids` and `DuplicateChecker`.
//
// Mapping: Kotlin `Ids.new()` is [Ids.newId] (`new` is a reserved word in Dart). The nested data class
// `DuplicateChecker.Print` is [DuplicateCheckerPrint] (nested Kotlin types are named Outer + Inner); `print(recipe)` and
// `compare(a, b)` keep their Kotlin names. Kotlin `internal` normaliseTitle / normaliseUrl are public with
// @visibleForTesting (only Misc.kt and its test use them).
//
// java.util.regex notes: `[^a-z0-9à-ÿ]+` has no flags and runs on text already lower-cased with Kotlin's lowercase(),
// so a plain Dart RegExp matches it (a surrogate pair is two code units in Dart and one code point in Java, but both
// fall in the negated class and `+` folds the run into one space either way). The scheme regex is ASCII and anchored
// at the start of input (no MULTILINE), as is Dart's `^` without multiLine. Strings go through the compat helpers:
// kotlinTrim (Kotlin isWhitespace, which includes U+00A0), kotlinLowercase (Locale.ROOT), kotlinIsNotBlank.
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'contracts.dart';
import 'grocery/grocery.dart' show GroceryMerger;
import 'kotlin_compat.dart';
import 'model/models.dart';

/// Kotlin `object Ids`.
abstract final class Ids {
  static final math.Random _random = math.Random.secure();

  /// Kotlin `Ids.new()` = `UUID.randomUUID().toString()`: a random RFC 4122 version-4 UUID in Java's text form
  /// (lower-case hex, 8-4-4-4-12). Like Java's, the 122 random bits come from a cryptographically secure source.
  static String newId() {
    final List<int> b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0F) | 0x40; // version 4
    b[8] = (b[8] & 0x3F) | 0x80; // IETF variant (10xx)
    final String h = b.map((int x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

/// Kotlin `DuplicateChecker.Print`: a recipe's comparison keys, worked out once (whole-box scans compare every pair).
@immutable
final class DuplicateCheckerPrint {
  const DuplicateCheckerPrint(this.url, this.query, this.title, this.titleTokens, this.keys);

  final String? url;

  /// The link's own query: [DuplicateChecker.normaliseUrl] drops it, but "/recipe?id=1" and "/recipe?id=2" are
  /// different pages.
  final String query;
  final String title;
  final Set<String> titleTokens;
  final Set<String> keys;

  DuplicateCheckerPrint copyWith({
    Object? url = unset,
    String? query,
    String? title,
    Set<String>? titleTokens,
    Set<String>? keys,
  }) =>
      DuplicateCheckerPrint(
        copyArg<String?>(url, this.url),
        query ?? this.query,
        title ?? this.title,
        titleTokens ?? this.titleTokens,
        keys ?? this.keys,
      );

  static const SetEquality<String> _sets = SetEquality<String>();

  @override
  bool operator ==(Object other) =>
      other is DuplicateCheckerPrint &&
      other.url == url &&
      other.query == query &&
      other.title == title &&
      _sets.equals(other.titleTokens, titleTokens) &&
      _sets.equals(other.keys, keys);

  @override
  int get hashCode => Object.hash(url, query, title, _sets.hash(titleTokens), _sets.hash(keys));

  @override
  String toString() => 'Print(url=$url, query=$query, title=$title, titleTokens=${kotlinToString(titleTokens)}, '
      'keys=${kotlinToString(keys)})';
}

/// Kotlin `object DuplicateChecker`.
abstract final class DuplicateChecker {
  static const double _similar = 0.6;
  static final RegExp _notWord = RegExp('[^a-z0-9à-ÿ]+');
  static final RegExp _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  /// Same source URL (ignoring scheme, www, query, trailing slash), same normalised title, or similar title plus mostly
  /// the same ingredients.
  static DuplicateMatch? find(Recipe candidate, List<Recipe> existing) {
    final List<Recipe> others = <Recipe>[
      for (final Recipe it in existing)
        if (!(candidate.id.kotlinIsNotBlank && it.id == candidate.id)) it,
    ];
    final String? url = normaliseUrl(candidate.sourceUrl);
    if (url != null) {
      for (final Recipe it in others) {
        if (normaliseUrl(it.sourceUrl) == url) return DuplicateMatch(it, DuplicateMatchReason.sameSourceUrl);
      }
    }
    final String title = normaliseTitle(candidate.title);
    if (title.isNotEmpty) {
      for (final Recipe it in others) {
        if (normaliseTitle(it.title) == title) return DuplicateMatch(it, DuplicateMatchReason.sameTitle);
      }
    }
    final Set<String> titleTokens = _tokens(title);
    final Set<String> keys = _ingredientKeys(candidate);
    if (titleTokens.isEmpty || keys.isEmpty) return null;
    for (final Recipe other in others) {
      final Set<String> ot = _tokens(normaliseTitle(other.title));
      final Set<String> ok = _ingredientKeys(other);
      if (ot.isNotEmpty &&
          ok.isNotEmpty &&
          _jaccard(titleTokens, ot) >= _similar &&
          keys.intersection(ok).length / math.max(keys.length, ok.length) >= _similar) {
        return DuplicateMatch(other, DuplicateMatchReason.similarTitleAndIngredients);
      }
    }
    return null;
  }

  /// Kotlin `print(recipe)`: the recipe's [DuplicateCheckerPrint].
  static DuplicateCheckerPrint print(Recipe recipe) {
    final String title = normaliseTitle(recipe.title);
    // A bare home page ("site.com") says nothing about which recipe it is.
    final String? normalised = normaliseUrl(recipe.sourceUrl);
    final String? url =
        (normalised != null && (normalised.contains('/') || normalised.startsWith('recipekeeper:'))) ? normalised : null;
    return DuplicateCheckerPrint(
      url,
      (recipe.sourceUrl ?? '').substringBefore('#').substringAfter('?', ''),
      title,
      _tokens(title),
      _ingredientKeys(recipe),
    );
  }

  /// The same three rules as [find], for one pair; links that differ only in their query need a matching title too.
  static DuplicateMatchReason? compare(DuplicateCheckerPrint a, DuplicateCheckerPrint b) {
    if (a.url != null && a.url == b.url && (a.query == b.query || (a.title.isNotEmpty && a.title == b.title))) {
      return DuplicateMatchReason.sameSourceUrl;
    }
    if (a.title.isNotEmpty && a.title == b.title) return DuplicateMatchReason.sameTitle;
    if (a.titleTokens.isEmpty || b.titleTokens.isEmpty || a.keys.isEmpty || b.keys.isEmpty) return null;
    return (_jaccard(a.titleTokens, b.titleTokens) >= _similar && overlap(a.keys, b.keys) >= _similar)
        ? DuplicateMatchReason.similarTitleAndIngredients
        : null;
  }

  /// Shared ingredients over the longer list, 0.0..1.0.
  static double overlap(Set<String> a, Set<String> b) =>
      (a.isEmpty || b.isEmpty) ? 0.0 : a.intersection(b).length / math.max(a.length, b.length);

  /// `title.split(' ').filter { it.isNotEmpty() }.toSet()` (insertion-ordered, like Kotlin's LinkedHashSet).
  static Set<String> _tokens(String title) =>
      Set<String>.unmodifiable(title.split(' ').where((String it) => it.isNotEmpty));

  static Set<String> _ingredientKeys(Recipe recipe) => Set<String>.unmodifiable(<String>[
        for (final Ingredient it in recipe.ingredients) GroceryMerger.keyOf(it.name),
      ].where((String it) => it.kotlinIsNotBlank));

  static double _jaccard(Set<String> a, Set<String> b) {
    final int union = a.union(b).length;
    return union == 0 ? 0.0 : a.intersection(b).length / union;
  }

  @visibleForTesting
  static String normaliseTitle(String title) => title.kotlinLowercase().replaceAll(_notWord, ' ').kotlinTrim();

  @visibleForTesting
  static String? normaliseUrl(String? url) {
    String u = url?.kotlinTrim() ?? '';
    if (u.isEmpty) return null;
    u = u.replaceAll(_scheme, '');
    u = u.substringBefore('#').substringBefore('?');
    final int slash = u.indexOf('/');
    String host = slash >= 0 ? u.substring(0, slash) : u;
    final String path = slash >= 0 ? u.substring(slash) : '';
    host = host.kotlinLowercase().removePrefix('www.');
    final String result = (host + path).trimEndChars('/');
    return result.isEmpty ? null : result;
  }
}
