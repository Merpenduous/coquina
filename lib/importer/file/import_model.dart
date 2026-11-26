// Port of importer/file/ImportModel.kt: what an import found, and the limits it is read within.
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../recipekeeper/recipe_keeper_importer.dart';
import 'photos.dart';
import 'safe_zip.dart';

/// Kotlin `ImportFormat`: the apps and file kinds we can read. [tested] false = built from published descriptions, no
/// real export seen yet. [wire] is the Kotlin enum name.
enum ImportFormat {
  recipeKeeper('RECIPE_KEEPER', 'Recipe Keeper'),
  paprika('PAPRIKA', 'Paprika'),
  recipeSage('RECIPE_SAGE', 'RecipeSage'),
  schemaOrg('SCHEMA_ORG', 'a recipe page or recipe data file'),
  tandoor('TANDOOR', 'Tandoor'),
  mealie('MEALIE', 'Mealie', tested: false),
  mealMaster('MEAL_MASTER', 'Meal-Master'),
  planToEat('PLAN_TO_EAT', 'Plan to Eat'),
  copyMeThat('COPY_ME_THAT', 'Copy Me That', tested: false),
  mastercookMxp('MASTERCOOK_MXP', 'MasterCook', tested: false),
  mastercookMx2('MASTERCOOK_MX2', 'MasterCook (MX2)', tested: false),
  livingCookbook('LIVING_COOKBOOK', 'Living Cookbook', tested: false),

  /// Todd's change (1.0.15): Coquina's own export (Settings > Export my recipes), read natively, everything kept.
  coquina('COQUINA', 'a Coquina export'),

  /// A web page with no recipe data in it: the recipe is a guess.
  webPage('WEB_PAGE', 'a saved web page'),
  plainText('PLAIN_TEXT', 'plain text');

  const ImportFormat(this.wire, this.label, {this.tested = true});

  /// The Kotlin enum name.
  final String wire;
  final String label;
  final bool tested;

  /// Shown beside the app name, or null.
  String? get testedNote => tested ? null : untested;

  static const String untested = 'Not tested with a real export yet';

  static ImportFormat? fromWire(String wire) {
    for (final ImportFormat f in values) {
      if (f.wire == wire) return f;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// Kotlin `ImportLimits`. Every number is a judgement call: far above a real box, well below what hurts a phone.
@immutable
final class ImportLimits {
  const ImportLimits({
    this.maxFileBytes = 250 << 20,
    this.maxInflatedBytes = 1 << 30,
    this.maxEntries = 10000,
    this.maxCentralDirectoryBytes = 8 << 20,
    this.maxEntryBytes = 100 << 20,
    this.maxPaprikaEntryBytes = 40 << 20,
    this.maxHtmlPageBytes = 10 << 20,
    this.maxHtmlTags = 400000,
    this.maxRatio = 200,
    this.ratioFloorBytes = 8 << 20,
    this.maxPhotoBytes = 15 << 20,
    this.maxPhotoPixels = 50000000,
    this.maxStagedBytes = 600 << 20,
    this.maxPhotosPerRecipe = 20,
    this.maxRecipes = 5000,
    this.maxTotalChars = 30000000,
    this.maxRecipeChars = 200000,
    this.maxIngredients = 500,
    this.maxSteps = 500,
    this.maxIngredientChars = 1000,
    this.maxStepChars = 20000,
    this.maxFieldChars = 100000,
    this.maxTitleChars = 300,
    this.maxLineChars = 10000,
    this.maxTags = 50,
    this.maxJsonDepth = 64,
    this.maxJsonNodes = 200000,
    this.maxStringChars = 200000,
    this.maxTableRows = 500000,
    this.maxPlainTextBytes = 5 << 20,
    this.maxWarnings = 500,
    this.maxSeconds = 600,
    this.maxPlainTextLines = 100000,
  });

  final int maxFileBytes;

  /// Inflated bytes over every level (zip, zip in zip, gzip in zip) of one import.
  final int maxInflatedBytes;

  /// Entries over every level.
  final int maxEntries;
  final int maxCentralDirectoryBytes;

  /// One text / JSON / XML / HTML entry inside a zip. Read as a stream, so this is not memory.
  final int maxEntryBytes;

  /// One Paprika recipe: its photos are text inside it.
  final int maxPaprikaEntryBytes;

  /// An HTML page with no recipe blocks is held in memory.
  final int maxHtmlPageBytes;
  final int maxHtmlTags;

  /// Inflated : compressed, only looked at once [ratioFloorBytes] came out. Real text stays under about 20.
  final int maxRatio;
  final int ratioFloorBytes;
  final int maxPhotoBytes;
  final int maxPhotoPixels;

  /// Pictures written to the private work folder by one import.
  final int maxStagedBytes;
  final int maxPhotosPerRecipe;
  final int maxRecipes;
  final int maxTotalChars;
  final int maxRecipeChars;
  final int maxIngredients;
  final int maxSteps;
  final int maxIngredientChars;
  final int maxStepChars;
  final int maxFieldChars;
  final int maxTitleChars;
  final int maxLineChars;
  final int maxTags;
  final int maxJsonDepth;
  final int maxJsonNodes;

  /// A longer JSON / XML string is a picture (kept on disk) or is cut.
  final int maxStringChars;
  final int maxTableRows;
  final int maxPlainTextBytes;
  final int maxWarnings;

  /// The last resort: what was read by then is kept. A 250 MB export takes well under a minute on a desktop.
  final int maxSeconds;
  final int maxPlainTextLines;

  ImportLimits copyWith({
    int? maxFileBytes,
    int? maxInflatedBytes,
    int? maxEntries,
    int? maxEntryBytes,
    int? maxPaprikaEntryBytes,
    int? maxPhotoBytes,
    int? maxStagedBytes,
    int? maxRecipes,
    int? maxSeconds,
  }) =>
      ImportLimits(
        maxFileBytes: maxFileBytes ?? this.maxFileBytes,
        maxInflatedBytes: maxInflatedBytes ?? this.maxInflatedBytes,
        maxEntries: maxEntries ?? this.maxEntries,
        maxCentralDirectoryBytes: maxCentralDirectoryBytes,
        maxEntryBytes: maxEntryBytes ?? this.maxEntryBytes,
        maxPaprikaEntryBytes: maxPaprikaEntryBytes ?? this.maxPaprikaEntryBytes,
        maxHtmlPageBytes: maxHtmlPageBytes,
        maxHtmlTags: maxHtmlTags,
        maxRatio: maxRatio,
        ratioFloorBytes: ratioFloorBytes,
        maxPhotoBytes: maxPhotoBytes ?? this.maxPhotoBytes,
        maxPhotoPixels: maxPhotoPixels,
        maxStagedBytes: maxStagedBytes ?? this.maxStagedBytes,
        maxPhotosPerRecipe: maxPhotosPerRecipe,
        maxRecipes: maxRecipes ?? this.maxRecipes,
        maxTotalChars: maxTotalChars,
        maxRecipeChars: maxRecipeChars,
        maxIngredients: maxIngredients,
        maxSteps: maxSteps,
        maxIngredientChars: maxIngredientChars,
        maxStepChars: maxStepChars,
        maxFieldChars: maxFieldChars,
        maxTitleChars: maxTitleChars,
        maxLineChars: maxLineChars,
        maxTags: maxTags,
        maxJsonDepth: maxJsonDepth,
        maxJsonNodes: maxJsonNodes,
        maxStringChars: maxStringChars,
        maxTableRows: maxTableRows,
        maxPlainTextBytes: maxPlainTextBytes,
        maxWarnings: maxWarnings,
        maxSeconds: maxSeconds ?? this.maxSeconds,
        maxPlainTextLines: maxPlainTextLines,
      );
}

/// Kotlin `ImportedLine`: one line (ingredient or step) with the heading it stands under.
@immutable
final class ImportedLine {
  const ImportedLine(this.text, [this.section]);

  final String text;
  final String? section;

  @override
  bool operator ==(Object other) => other is ImportedLine && other.text == text && other.section == section;

  @override
  int get hashCode => Object.hash(text, section);

  @override
  String toString() => 'ImportedLine(text=$text, section=$section)';
}

/// Kotlin `ImportedPhoto`: a photo found in the file. Read it with [ImportSession.photoBytes]; nothing is decoded
/// before that. Made only by the importer (Kotlin `internal constructor`).
final class ImportedPhoto {
  ImportedPhoto(this.file, this.entry);

  final File? file;
  final String? entry;
}

/// Kotlin `ImportedRecipe`: one recipe as the file has it, plain text only. Amounts are exactly the file's words.
@immutable
final class ImportedRecipe {
  const ImportedRecipe({
    required this.key,
    required this.format,
    this.externalId,
    required this.title,
    this.description = '',
    this.ingredients = const <ImportedLine>[],
    this.steps = const <ImportedLine>[],
    this.servings,
    this.yieldText,
    this.prepMinutes,
    this.cookMinutes,
    this.totalMinutes,
    this.rating,
    this.favorite = false,
    this.tags = const <String>[],
    this.notes = '',
    this.sourceName,
    this.sourceUrl,
    this.photos = const <ImportedPhoto>[],
    this.photoLink,
    this.warnings = const <String>[],
    this.needsReview = false,
    this.recipeKeeper,
    this.coquina,
  });

  /// Unique in this session.
  final String key;
  final ImportFormat format;

  /// The other app's own id, so a second import recognises it.
  final String? externalId;
  final String title;
  final String description;
  final List<ImportedLine> ingredients;
  final List<ImportedLine> steps;
  final int? servings;
  final String? yieldText;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;

  /// 1..5, null = not rated.
  final int? rating;
  final bool favorite;

  /// Categories, courses and tags together, as written.
  final List<String> tags;
  final String notes;
  final String? sourceName;

  /// http(s) only.
  final String? sourceUrl;

  /// Main photo first.
  final List<ImportedPhoto> photos;

  /// A picture that is only on the web: http(s) link, never fetched.
  final String? photoLink;
  final List<String> warnings;

  /// Guesswork was needed: show it before saving.
  final bool needsReview;

  /// Set for [ImportFormat.recipeKeeper]: what RecipeKeeperMapper and RecipeKeeperPhotoMatcher work with.
  final RecipeKeeperRecipe? recipeKeeper;

  /// Todd's change (1.0.15): set for [ImportFormat.coquina]: the whole recipe and its cooks, as exported.
  final CoquinaRecipe? coquina;

  ImportedRecipe copyWith({
    String? key,
    ImportFormat? format,
    Object? externalId = unset,
    String? title,
    String? description,
    List<ImportedLine>? ingredients,
    List<ImportedLine>? steps,
    Object? servings = unset,
    Object? yieldText = unset,
    Object? prepMinutes = unset,
    Object? cookMinutes = unset,
    Object? totalMinutes = unset,
    Object? rating = unset,
    bool? favorite,
    List<String>? tags,
    String? notes,
    Object? sourceName = unset,
    Object? sourceUrl = unset,
    List<ImportedPhoto>? photos,
    Object? photoLink = unset,
    List<String>? warnings,
    bool? needsReview,
    Object? recipeKeeper = unset,
    Object? coquina = unset,
  }) =>
      ImportedRecipe(
        key: key ?? this.key,
        format: format ?? this.format,
        externalId: copyArg<String?>(externalId, this.externalId),
        title: title ?? this.title,
        description: description ?? this.description,
        ingredients: ingredients ?? this.ingredients,
        steps: steps ?? this.steps,
        servings: copyArg<int?>(servings, this.servings),
        yieldText: copyArg<String?>(yieldText, this.yieldText),
        prepMinutes: copyArg<int?>(prepMinutes, this.prepMinutes),
        cookMinutes: copyArg<int?>(cookMinutes, this.cookMinutes),
        totalMinutes: copyArg<int?>(totalMinutes, this.totalMinutes),
        rating: copyArg<int?>(rating, this.rating),
        favorite: favorite ?? this.favorite,
        tags: tags ?? this.tags,
        notes: notes ?? this.notes,
        sourceName: copyArg<String?>(sourceName, this.sourceName),
        sourceUrl: copyArg<String?>(sourceUrl, this.sourceUrl),
        photos: photos ?? this.photos,
        photoLink: copyArg<String?>(photoLink, this.photoLink),
        warnings: warnings ?? this.warnings,
        needsReview: needsReview ?? this.needsReview,
        recipeKeeper: copyArg<RecipeKeeperRecipe?>(recipeKeeper, this.recipeKeeper),
        coquina: copyArg<CoquinaRecipe?>(coquina, this.coquina),
      );

  @override
  bool operator ==(Object other) =>
      other is ImportedRecipe &&
      other.key == key &&
      other.format == format &&
      other.externalId == externalId &&
      other.title == title &&
      other.description == description &&
      const ListEquality<ImportedLine>().equals(other.ingredients, ingredients) &&
      const ListEquality<ImportedLine>().equals(other.steps, steps) &&
      other.servings == servings &&
      other.yieldText == yieldText &&
      other.prepMinutes == prepMinutes &&
      other.cookMinutes == cookMinutes &&
      other.totalMinutes == totalMinutes &&
      other.rating == rating &&
      other.favorite == favorite &&
      const ListEquality<String>().equals(other.tags, tags) &&
      other.notes == notes &&
      other.sourceName == sourceName &&
      other.sourceUrl == sourceUrl &&
      const ListEquality<ImportedPhoto>().equals(other.photos, photos) &&
      other.photoLink == photoLink &&
      const ListEquality<String>().equals(other.warnings, warnings) &&
      other.needsReview == needsReview &&
      other.recipeKeeper == recipeKeeper &&
      identical(other.coquina, coquina);

  @override
  int get hashCode => Object.hashAll(<Object?>[
        key,
        format,
        externalId,
        title,
        description,
        const ListEquality<ImportedLine>().hash(ingredients),
        const ListEquality<ImportedLine>().hash(steps),
        servings,
        yieldText,
        prepMinutes,
        cookMinutes,
        totalMinutes,
        rating,
        favorite,
        const ListEquality<String>().hash(tags),
        notes,
        sourceName,
        sourceUrl,
        const ListEquality<ImportedPhoto>().hash(photos),
        photoLink,
        const ListEquality<String>().hash(warnings),
        needsReview,
        recipeKeeper,
        identityHashCode(coquina),
      ]);

  @override
  String toString() => 'ImportedRecipe(key=$key, format=$format, externalId=$externalId, title=$title, '
      'description=$description, ingredients=${kotlinToString(ingredients)}, steps=${kotlinToString(steps)}, '
      'servings=$servings, yieldText=$yieldText, prepMinutes=$prepMinutes, cookMinutes=$cookMinutes, '
      'totalMinutes=$totalMinutes, rating=$rating, favorite=$favorite, tags=${kotlinToString(tags)}, notes=$notes, '
      'sourceName=$sourceName, sourceUrl=$sourceUrl, photos=[${photos.length}], photoLink=$photoLink, '
      'warnings=${kotlinToString(warnings)}, needsReview=$needsReview, recipeKeeper=$recipeKeeper)';
}

/// Kotlin `SkippedRecipe`: a recipe left out, and why.
@immutable
final class SkippedRecipe {
  const SkippedRecipe(this.name, this.reason);

  final String name;
  final String reason;

  @override
  bool operator ==(Object other) => other is SkippedRecipe && other.name == name && other.reason == reason;

  @override
  int get hashCode => Object.hash(name, reason);

  @override
  String toString() => 'SkippedRecipe(name=$name, reason=$reason)';
}

/// Kotlin `Certainty`.
enum Certainty {
  sure('SURE'),
  unsure('UNSURE');

  const Certainty(this.wire);

  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `ImportSession`: what was found. Nothing has been written to the box. Holds the file open and may hold
/// photos in a private work folder: [close] it (also after cancel) to drop both.
final class ImportSession implements AutoCloseable {
  ImportSession({
    required this.format,
    required this.certainty,
    required this.recipes,
    required this.warnings,
    required this.skipped,
    required this.alternatives,
    required SafeZip? zip,
    required Staging staging,
    required ImportLimits limits,
    this.chosen = false,
    this.coquina,
  })  : _zip = zip, // ignore: prefer_initializing_formals
        _staging = staging, // ignore: prefer_initializing_formals
        _limits = limits; // ignore: prefer_initializing_formals

  final ImportFormat format;
  final Certainty certainty;
  final List<ImportedRecipe> recipes;

  /// About the file as a whole: a limit that was reached, an unusual encoding.
  final List<String> warnings;
  final List<SkippedRecipe> skipped;

  /// Other formats the same file also looks like; offer `open(..., treatAs: ...)`.
  final List<ImportFormat> alternatives;
  final SafeZip? _zip;
  final Staging _staging;
  final ImportLimits _limits;

  /// It was read as something the person chose, so nothing was recognised.
  final bool chosen;

  /// Todd's change (1.0.15): a Coquina export's meal plan, pantry and grocery list (each null when not in it).
  final CoquinaExtras? coquina;
  bool _closed = false;

  int get photoCount => recipes.fold(0, (int sum, ImportedRecipe it) => sum + it.photos.length);

  bool get needsReview => certainty == Certainty.unsure || recipes.any((ImportedRecipe it) => it.needsReview);

  /// "Looks like Paprika, 12 recipes" / "Not sure what this is. Read as plain text, 1 recipe".
  String get headline {
    final String n = recipes.length == 1 ? '1 recipe' : '${recipes.length} recipes';
    if (chosen) return 'Read as ${format.label}, $n';
    return certainty == Certainty.sure
        ? 'Looks like ${format.label}, $n'
        : 'Not sure what this is. Read as ${format.label}, $n';
  }

  /// The picture's bytes, or null when it is missing, too big, or not a JPEG / PNG / WebP / GIF / HEIC. Blocking.
  Uint8List? photoBytes(ImportedPhoto photo) {
    if (_closed) return null;
    try {
      Uint8List? bytes;
      final File? file = photo.file;
      final String? entry = photo.entry;
      if (file != null) {
        final int length = file.lengthSync();
        bytes = (length >= 1 && length <= _limits.maxPhotoBytes) ? file.readAsBytesSync() : null;
      } else if (entry != null) {
        bytes = _zip?.photo(entry, _limits.maxPhotoBytes);
      }
      return (bytes != null && ImageSniff.acceptable(bytes, _limits.maxPhotoPixels)) ? bytes : null;
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      return null;
    }
  }

  /// For RecipeKeeperPhotoMatcher results, whose photos are named by their place in the zip.
  Uint8List? photoBytesOf(RecipeKeeperRecipe recipe) {
    final String? first = recipe.photoEntries.firstOrNull;
    return first == null ? null : photoBytes(ImportedPhoto(null, first));
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _zip?.close();
    } on Object {
      // runCatching
    }
    try {
      _staging.close();
    } on Object {
      // runCatching
    }
  }
}

/// Kotlin `RefusalReason`: why a whole file was refused. [wire] is the Kotlin enum name.
enum RefusalReason {
  empty('EMPTY', 'That file is empty.'),
  tooBig('TOO_BIG', 'That file is too big to import. The most is 250 MB.'),
  limit('LIMIT', 'That file goes past what we can safely open, so we stopped.'),
  unsafe('UNSAFE', "That zip has files in places it shouldn't, so we didn't open it."),
  unsafeXml('UNSAFE_XML',
      "That file defines its own XML entities, which a recipe export never needs, so we didn't open it."),
  damaged('DAMAGED', "That file is damaged or cut short, so we couldn't open it."),
  encrypted('ENCRYPTED', 'That zip has a password. Export it again without one.'),
  notRecipes('NOT_RECIPES', "That's a picture, document or app, not a recipe export."),
  database('DATABASE', "That's an app's own database. Use that app's export instead."),
  mz2('MZ2', "MasterCook MZ2 files can't be read yet. In MasterCook, export as MX2 or MXP instead."),
  livingCookbookBackup('LIVING_COOKBOOK_BACKUP', "That's a Living Cookbook backup. In Living Cookbook, export as FDX instead."),
  bigOven('BIG_OVEN', "BigOven has no export file we can read. Share each recipe's link to Coquina instead."),
  mastercookMac('MASTERCOOK_MAC', "That's an older MasterCook text layout we can't read. Export as MX2 or MXP instead."),
  noRecipes('NO_RECIPES', "We didn't find any recipes in that file."),

  /// Todd's change (1.0.15): a Coquina export made by a later app version.
  newerCoquina('NEWER_COQUINA', 'This file is from a newer Coquina. Update the app and try again.'),
  unknown('UNKNOWN', "We don't know this kind of file.");

  const RefusalReason(this.wire, this.message);

  /// The Kotlin enum name.
  final String wire;
  final String message;

  static RefusalReason? fromWire(String wire) {
    for (final RefusalReason r in values) {
      if (r.wire == wire) return r;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// Kotlin `ImportOutcome`.
sealed class ImportOutcome {
  const ImportOutcome();
}

/// Kotlin `ImportOutcome.Ready`. Close [session] when done with it.
final class ImportOutcomeReady extends ImportOutcome {
  const ImportOutcomeReady(this.session);

  final ImportSession session;

  @override
  bool operator ==(Object other) => other is ImportOutcomeReady && identical(other.session, session);

  @override
  int get hashCode => identityHashCode(session);

  @override
  String toString() => 'Ready(session=${session.headline})';
}

/// Kotlin `ImportOutcome.Refused`. [detail] never holds file contents. [canTreatAsText]: it is readable text, so offer
/// `treatAs: ImportFormat.plainText`.
final class ImportOutcomeRefused extends ImportOutcome {
  const ImportOutcomeRefused(this.reason, [this.detail, this.canTreatAsText = false]);

  final RefusalReason reason;
  final String? detail;
  final bool canTreatAsText;

  String get message => reason.message;

  @override
  bool operator ==(Object other) =>
      other is ImportOutcomeRefused &&
      other.reason == reason &&
      other.detail == detail &&
      other.canTreatAsText == canTreatAsText;

  @override
  int get hashCode => Object.hash(reason, detail, canTreatAsText);

  @override
  String toString() => 'Refused(reason=$reason, detail=$detail, canTreatAsText=$canTreatAsText)';
}

/// Kotlin `ImportOutcome.Cancelled` (a data object: every instance is equal).
final class ImportOutcomeCancelled extends ImportOutcome {
  const ImportOutcomeCancelled();

  static const ImportOutcomeCancelled instance = ImportOutcomeCancelled();

  @override
  bool operator ==(Object other) => other is ImportOutcomeCancelled;

  @override
  int get hashCode => 0x43616e63;

  @override
  String toString() => 'Cancelled';
}

/// Todd's change (1.0.15): one recipe of a Coquina export. [recipe] is exactly as exported except [Recipe.photo], which
/// is a zip entry (`photos/...`), a web link, or null; the same for each cook's [CookLog.photo].
final class CoquinaRecipe {
  const CoquinaRecipe(this.recipe, {this.cooks = const <CookLog>[]});

  final Recipe recipe;
  final List<CookLog> cooks;
}

/// Todd's change (1.0.15): what else a Coquina export holds. Null = not in the file.
final class CoquinaExtras {
  const CoquinaExtras({required this.version, this.app, this.plan, this.pantry, this.grocery, this.stores});

  final int version;

  /// The app version that wrote it ("1.0.15 (115)"), when the manifest says.
  final String? app;
  final List<PlanEntry>? plan;
  final List<PantryItem>? pantry;
  final List<GroceryItem>? grocery;

  /// StoreBookFile's own JSON (`{"book": ..., "history": [...]}`).
  final Map<String, Object?>? stores;

  bool get any => plan != null || pantry != null || grocery != null || stores != null;
}
