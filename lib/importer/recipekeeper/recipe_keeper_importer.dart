// Port of importer/recipekeeper/RecipeKeeperImporter.kt: the Recipe Keeper export types and the importer.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import 'recipe_keeper_html_parser.dart';
import 'zip_contents.dart';

/// Kotlin `RecipeKeeperRecipe`: one recipe from a Recipe Keeper export ("Export all recipes" -> zip of recipes.html +
/// images/).
///
/// [draft] carries what every importer produces (title, times, servings, ingredient and step lines); the fields only
/// Recipe Keeper has sit beside it. [ingredientSections] and [stepSections] run parallel to the draft's lines.
@immutable
final class RecipeKeeperRecipe {
  const RecipeKeeperRecipe(
    this.recipeId,
    this.draft, {
    this.ingredientSections = const <String?>[],
    this.stepSections = const <String?>[],
    this.favourite = false,
    this.rating = 0,
    this.course,
    this.categories = const <String>[],
    this.source,
    this.notes = '',
    this.nutrition = const <String, String>{},
    this.photoEntries = const <String>[],
  });

  /// Recipe Keeper's own id (a GUID). Stable across exports, so re-imports can be recognised.
  final String recipeId;
  final RecipeDraft draft;
  final List<String?> ingredientSections;
  final List<String?> stepSections;
  final bool favourite;

  /// 0..5 exactly as exported; 0 means "not rated".
  final int rating;
  final String? course;
  final List<String> categories;
  final String? source;
  final String notes;

  /// Keys without the "recipeNut" prefix: Calories, TotalFat, SaturatedFat, Cholesterol, Sodium, ... (in export
  /// order).
  final Map<String, String> nutrition;

  /// Paths inside the zip, main photo first. Only ones that really exist in the zip are listed.
  final List<String> photoEntries;

  String get title => draft.title;

  RecipeKeeperRecipe copyWith({
    String? recipeId,
    RecipeDraft? draft,
    List<String?>? ingredientSections,
    List<String?>? stepSections,
    bool? favourite,
    int? rating,
    Object? course = unset,
    List<String>? categories,
    Object? source = unset,
    String? notes,
    Map<String, String>? nutrition,
    List<String>? photoEntries,
  }) =>
      RecipeKeeperRecipe(
        recipeId ?? this.recipeId,
        draft ?? this.draft,
        ingredientSections: ingredientSections ?? this.ingredientSections,
        stepSections: stepSections ?? this.stepSections,
        favourite: favourite ?? this.favourite,
        rating: rating ?? this.rating,
        course: copyArg<String?>(course, this.course),
        categories: categories ?? this.categories,
        source: copyArg<String?>(source, this.source),
        notes: notes ?? this.notes,
        nutrition: nutrition ?? this.nutrition,
        photoEntries: photoEntries ?? this.photoEntries,
      );

  @override
  bool operator ==(Object other) =>
      other is RecipeKeeperRecipe &&
      other.recipeId == recipeId &&
      other.draft == draft &&
      const ListEquality<String?>().equals(other.ingredientSections, ingredientSections) &&
      const ListEquality<String?>().equals(other.stepSections, stepSections) &&
      other.favourite == favourite &&
      other.rating == rating &&
      other.course == course &&
      const ListEquality<String>().equals(other.categories, categories) &&
      other.source == source &&
      other.notes == notes &&
      const MapEquality<String, String>().equals(other.nutrition, nutrition) &&
      const ListEquality<String>().equals(other.photoEntries, photoEntries);

  @override
  int get hashCode => Object.hash(
        recipeId,
        draft,
        const ListEquality<String?>().hash(ingredientSections),
        const ListEquality<String?>().hash(stepSections),
        favourite,
        rating,
        course,
        const ListEquality<String>().hash(categories),
        source,
        notes,
        const MapEquality<String, String>().hash(nutrition),
        const ListEquality<String>().hash(photoEntries),
      );

  @override
  String toString() => 'RecipeKeeperRecipe(recipeId=$recipeId, draft=$draft, '
      'ingredientSections=${kotlinToString(ingredientSections)}, stepSections=${kotlinToString(stepSections)}, '
      'favourite=$favourite, rating=$rating, course=$course, categories=${kotlinToString(categories)}, '
      'source=$source, notes=$notes, nutrition=${kotlinToString(nutrition)}, '
      'photoEntries=${kotlinToString(photoEntries)})';
}

/// Kotlin `RecipeKeeperImport`: a parsed export: the recipes, what was skipped and why, and the zip itself for reading
/// photo bytes.
@immutable
final class RecipeKeeperImport {
  const RecipeKeeperImport(this.recipes, this.warnings, this.zip);

  final List<RecipeKeeperRecipe> recipes;
  final List<String> warnings;
  final ZipContents zip;

  Uint8List? photoBytes(String entry) => zip.bytes(entry);

  Uint8List? mainPhotoBytes(RecipeKeeperRecipe recipe) =>
      recipe.photoEntries.isEmpty ? null : zip.bytes(recipe.photoEntries.first);

  @override
  String toString() => 'RecipeKeeperImport(recipes=${kotlinToString(recipes)}, warnings=${kotlinToString(warnings)}, '
      'zip=$zip)';
}

/// Kotlin `sealed interface RecipeKeeperResult`.
@immutable
sealed class RecipeKeeperResult {
  const RecipeKeeperResult();
}

/// Kotlin `RecipeKeeperResult.Success`.
final class RecipeKeeperResultSuccess extends RecipeKeeperResult {
  const RecipeKeeperResultSuccess(this.import);

  final RecipeKeeperImport import;

  @override
  String toString() => 'Success(import=$import)';
}

/// Kotlin `RecipeKeeperResult.Failure`.
final class RecipeKeeperResultFailure extends RecipeKeeperResult {
  const RecipeKeeperResultFailure(this.error, [this.detail]);

  final RecipeKeeperError error;
  final String? detail;

  @override
  bool operator ==(Object other) => other is RecipeKeeperResultFailure && other.error == error && other.detail == detail;

  @override
  int get hashCode => Object.hash(error, detail);

  @override
  String toString() => 'Failure(error=$error, detail=$detail)';
}

/// Kotlin `RecipeKeeperError`.
enum RecipeKeeperError {
  notAZip('NOT_A_ZIP', "That file isn't a zip we can open. Export again from Recipe Keeper and pick the zip."),
  tooLarge('TOO_LARGE', 'That export is too big to import in one go.'),
  unsafe('UNSAFE', "That zip has files in places it shouldn't, so we didn't open it."),
  noRecipesFile('NO_RECIPES_FILE', "That zip has no recipes.html, so it isn't a Recipe Keeper export."),

  /// recipes.html without one recipe-details block: another app's zip (Copy Me That uses the same name), or junk.
  noRecipes('NO_RECIPES', "We didn't find any recipes in that export.");

  const RecipeKeeperError(this.wire, this.message);

  /// The Kotlin enum name.
  final String wire;
  final String message;

  @override
  String toString() => wire;
}

/// Kotlin `RecipeKeeperImporter`: reads a Recipe Keeper export. Pure Dart, no Flutter, no network. Run it off the UI
/// isolate: it inflates the whole zip (capped at [ZipContents.defaultMaxTotalBytes]) into memory.
///
/// Never throws: the whole file is refused with a [RecipeKeeperResultFailure], and a single bad recipe is skipped with
/// a line in [RecipeKeeperImport.warnings].
final class RecipeKeeperImporter {
  const RecipeKeeperImporter({
    this.maxTotalBytes = ZipContents.defaultMaxTotalBytes,
    this.maxEntries = ZipContents.defaultMaxEntries,
  });

  final int maxTotalBytes;
  final int maxEntries;

  /// Kotlin `import(bytes: ByteArray)`.
  RecipeKeeperResult import(List<int> bytes) {
    final ZipContents zip;
    try {
      zip = ZipContents.read(bytes, maxTotalBytes: maxTotalBytes, maxEntries: maxEntries);
    } on ZipRejected catch (e) {
      final RecipeKeeperError error = switch (e.reason) {
        ZipRejectedReason.notAZip => RecipeKeeperError.notAZip,
        ZipRejectedReason.tooLarge || ZipRejectedReason.tooManyEntries => RecipeKeeperError.tooLarge,
        ZipRejectedReason.unsafePath => RecipeKeeperError.unsafe,
      };
      return RecipeKeeperResultFailure(error, e.message);
    } on Object catch (e) {
      return RecipeKeeperResultFailure(RecipeKeeperError.notAZip, '$e');
    }
    return fromZip(zip);
  }

  /// Kotlin `import(input: InputStream)`: the whole stream, then [import].
  Future<RecipeKeeperResult> importStream(Stream<List<int>> input) async {
    final BytesBuilder b = BytesBuilder(copy: false);
    try {
      await for (final List<int> chunk in input) {
        b.add(chunk);
      }
    } on Object catch (e) {
      return RecipeKeeperResultFailure(RecipeKeeperError.notAZip, '$e');
    }
    return import(b.takeBytes());
  }

  RecipeKeeperResult fromZip(ZipContents zip) {
    final String? htmlName = _findRecipesHtml(zip);
    if (htmlName == null) return const RecipeKeeperResultFailure(RecipeKeeperError.noRecipesFile);
    final Uint8List html = zip.bytes(htmlName)!;
    final String baseDir = htmlName.substringBeforeLast('/', '');
    final RecipeKeeperHtmlParserParsed parsed =
        RecipeKeeperHtmlParser.parse(html, (String src) => resolvePhoto(baseDir, src, zip.resolve));
    if (parsed.recipes.isEmpty) {
      return RecipeKeeperResultFailure(RecipeKeeperError.noRecipes, parsed.warnings.firstOrNull);
    }
    return RecipeKeeperResultSuccess(RecipeKeeperImport(parsed.recipes, parsed.warnings, zip));
  }

  static String? _findRecipesHtml(ZipContents zip) => minByOrNull<String>(
        zip.names.where((String it) => it.substringAfterLast('/').equalsIgnoreCase('recipes.html')),
        (String it) => '/'.allMatches(it).length,
      );

  static final RegExp _uriScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

  /// An img src -> a path that exists in the zip, or null (remote URLs and missing files are not photos we have).
  /// Kotlin `internal`: the file importer's HtmlFormats uses it too.
  static String? resolvePhoto(String baseDir, String src, String? Function(String) resolve) {
    final String s = src.kotlinTrim().substringBefore('?').substringBefore('#');
    if (s.isEmpty || _uriScheme.hasMatch(s)) return null;
    String decoded;
    try {
      decoded = javaUrlDecode(s.replaceAll('+', '%2B'));
    } on ArgumentError {
      decoded = s;
    }
    final List<String> candidates = <String>[baseDir.isEmpty ? decoded : '$baseDir/$decoded', decoded];
    for (final String c in candidates) {
      final String? r = resolve(c);
      if (r != null) return r;
    }
    return null;
  }
}

/// Java `URLDecoder.decode(s, UTF_8)`: '+' is a space, runs of %XX are UTF-8 bytes (bad sequences U+FFFD). Throws
/// [ArgumentError] (Java's IllegalArgumentException) on a broken escape.
@visibleForTesting
String javaUrlDecode(String s) {
  final StringBuffer sb = StringBuffer();
  int i = 0;
  final int n = s.length;
  while (i < n) {
    final int c = s.codeUnitAt(i);
    if (c == 0x2B) {
      sb.write(' ');
      i++;
    } else if (c == 0x25) {
      final List<int> bytes = <int>[];
      while (i + 2 < n && s.codeUnitAt(i) == 0x25) {
        final int v = _parseHexInt(s.substring(i + 1, i + 3));
        if (v < 0) throw ArgumentError('URLDecoder: Illegal hex characters in escape (%) pattern - negative value');
        bytes.add(v & 0xFF);
        i += 3;
      }
      // A trailing, incomplete escape such as "%x" is an error.
      if (i < n && s.codeUnitAt(i) == 0x25) {
        throw ArgumentError('URLDecoder: Incomplete trailing escape (%) pattern');
      }
      sb.write(utf8.decode(bytes, allowMalformed: true));
    } else {
      sb.writeCharCode(c);
      i++;
    }
  }
  return sb.toString();
}

/// Java `Integer.parseInt(s, 16)` for two chars (a sign is allowed); throws [ArgumentError] like NumberFormatException.
int _parseHexInt(String s) {
  int sign = 1;
  String digits = s;
  if (digits.startsWith('+') || digits.startsWith('-')) {
    if (digits.startsWith('-')) sign = -1;
    digits = digits.substring(1);
  }
  if (digits.isEmpty) throw ArgumentError('URLDecoder: Illegal hex characters in escape (%) pattern');
  int v = 0;
  for (final int c in digits.codeUnits) {
    final int d = (c >= 0x30 && c <= 0x39)
        ? c - 0x30
        : (c >= 0x61 && c <= 0x66)
            ? c - 0x57
            : (c >= 0x41 && c <= 0x46)
                ? c - 0x37
                : -1;
    if (d < 0) throw ArgumentError('URLDecoder: Illegal hex characters in escape (%) pattern');
    v = v * 16 + d;
  }
  return sign * v;
}
