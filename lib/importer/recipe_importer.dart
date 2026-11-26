// Port of importer/RecipeImporter.kt: the web import contracts.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../domain/contracts.dart';
import '../domain/kotlin_compat.dart';

/// Which parts of a recipe the page gave us. The check screen names the missing ones plainly.
enum RecipePart {
  title('TITLE'),
  ingredients('INGREDIENTS'),
  steps('STEPS'),
  photo('PHOTO'),
  times('TIMES'),
  servings('SERVINGS');

  const RecipePart(this.wire);

  /// The Kotlin enum name.
  final String wire;

  @override
  String toString() => wire;
}

/// How the recipe was found on the page, best first.
enum ParseMethod {
  jsonLd('JSON_LD'),
  microdata('MICRODATA'),
  heuristic('HEURISTIC');

  const ParseMethod(this.wire);

  /// The Kotlin enum name.
  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `ParsedRecipe`.
@immutable
final class ParsedRecipe {
  const ParsedRecipe(
    this.draft,
    this.method,
    this.missing, {
    this.ingredientSections = const <String?>[],
    this.stepSections = const <String?>[],
  });

  final RecipeDraft draft;
  final ParseMethod method;
  final Set<RecipePart> missing;

  /// Ingredient lines carry their section, e.g. "For the glaze", in parallel with draft.ingredients (null = none).
  final List<String?> ingredientSections;
  final List<String?> stepSections;

  ParsedRecipe copyWith({
    RecipeDraft? draft,
    ParseMethod? method,
    Set<RecipePart>? missing,
    List<String?>? ingredientSections,
    List<String?>? stepSections,
  }) =>
      ParsedRecipe(
        draft ?? this.draft,
        method ?? this.method,
        missing ?? this.missing,
        ingredientSections: ingredientSections ?? this.ingredientSections,
        stepSections: stepSections ?? this.stepSections,
      );

  @override
  bool operator ==(Object other) =>
      other is ParsedRecipe &&
      other.draft == draft &&
      other.method == method &&
      const SetEquality<RecipePart>().equals(other.missing, missing) &&
      const ListEquality<String?>().equals(other.ingredientSections, ingredientSections) &&
      const ListEquality<String?>().equals(other.stepSections, stepSections);

  @override
  int get hashCode => Object.hash(draft, method, const SetEquality<RecipePart>().hash(missing),
      const ListEquality<String?>().hash(ingredientSections), const ListEquality<String?>().hash(stepSections));

  @override
  String toString() => 'ParsedRecipe(draft=$draft, method=$method, missing=${kotlinToString(missing)}, '
      'ingredientSections=${kotlinToString(ingredientSections)}, stepSections=${kotlinToString(stepSections)})';
}

/// Kotlin `ImportError`: why a link could not be imported, in plain English.
enum ImportError {
  invalidUrl('INVALID_URL', "That doesn't look like a web link. Check it and try again."),
  noNetwork('NO_NETWORK', "You're offline. Connect and try again, or write it in by hand."),
  timeout('TIMEOUT', 'The site took too long to answer. Try again in a moment.'),
  notFound('NOT_FOUND', "That page wasn't found. The link may be old."),
  blocked('BLOCKED', "That page needs a login or subscription, so we can't read it."),
  tooLarge('TOO_LARGE', 'That page is too big to read.'),
  noRecipe('NO_RECIPE', "We couldn't find a recipe on that page. You can paste it in instead."),
  unknown('UNKNOWN', 'Something went wrong reading that page.');

  const ImportError(this.wire, this.message);

  /// The Kotlin enum name.
  final String wire;
  final String message;

  @override
  String toString() => wire;
}

/// Kotlin `sealed interface ImportResult`.
@immutable
sealed class ImportResult {
  const ImportResult();
}

/// Kotlin `ImportResult.Success`.
final class ImportResultSuccess extends ImportResult {
  const ImportResultSuccess(this.parsed, this.finalUrl);

  final ParsedRecipe parsed;
  final String finalUrl;

  @override
  bool operator ==(Object other) => other is ImportResultSuccess && other.parsed == parsed && other.finalUrl == finalUrl;

  @override
  int get hashCode => Object.hash(parsed, finalUrl);

  @override
  String toString() => 'Success(parsed=$parsed, finalUrl=$finalUrl)';
}

/// Kotlin `ImportResult.Failure`.
final class ImportResultFailure extends ImportResult {
  const ImportResultFailure(this.error, [this.detail]);

  final ImportError error;
  final String? detail;

  @override
  bool operator ==(Object other) => other is ImportResultFailure && other.error == error && other.detail == detail;

  @override
  int get hashCode => Object.hash(error, detail);

  @override
  String toString() => 'Failure(error=$error, detail=$detail)';
}

/// Runs on the device; one request per import, no crawling. Can move to a server later behind this interface.
abstract interface class RecipeImporter {
  Future<ImportResult> import(String url);
}

/// Todd's change (1.0.17): an importer that can also start from a page already loaded (the in-app browser), so the
/// page is not fetched a second time. Same parsing and the same results as [RecipeImporter.import].
abstract interface class HtmlRecipeImporter {
  ImportResult importHtml(String html, String pageUrl);
}

/// Pure parsing, no network: schema.org Recipe JSON-LD first, then microdata, then a heuristic.
abstract interface class RecipeHtmlParser {
  /// Null when the page has no recognisable recipe.
  ParsedRecipe? parse(String html, String pageUrl);
}

/// Pulls the first http(s) URL out of shared text ("Check this out! https://... via Chrome").
abstract final class SharedText {
  static final RegExp _urlRegex = RegExp('${JavaRegex.ignoreCase('https?')}://[^${JavaRegex.whitespaceChars}<>"\']+');

  static String? firstUrl(String? text) {
    if (text == null) return null;
    return _urlRegex.firstMatch(text)?.group(0)?.trimEndChars('.,);!?');
  }
}
