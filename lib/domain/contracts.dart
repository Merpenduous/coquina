// Port of domain/Contracts.kt: contracts for the pure domain layer. UI and data code call ONLY these signatures.
// Implementations live beside this file, one file per object (units/, parse/, grocery/, ...).
// Changing a signature here means changing every caller: don't, without a reason.
//
// Kotlin interfaces with `suspend fun`s are abstract classes with `Future`s. `DuplicateMatch.Reason` is
// [DuplicateMatchReason] (nested Kotlin types are named Outer + Inner). `DetectedTimer.phrase` (a Kotlin IntRange) is
// the record `({int first, int last})`, with IntRange's inclusive `first` and `last`.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'kotlin_compat.dart';
import 'model/models.dart';

/// An ingredient ready to draw: [amountText] is bold in the UI ("4½ lb"), [rest] is plain ("ripe tomatoes").
@immutable
final class DisplayIngredient {
  const DisplayIngredient(this.amountText, this.rest);

  final String amountText;
  final String rest;

  String get full => <String>[amountText, rest].where((String it) => it.kotlinIsNotBlank).join(' ');

  DisplayIngredient copyWith({String? amountText, String? rest}) =>
      DisplayIngredient(amountText ?? this.amountText, rest ?? this.rest);

  @override
  bool operator ==(Object other) => other is DisplayIngredient && other.amountText == amountText && other.rest == rest;

  @override
  int get hashCode => Object.hash(amountText, rest);

  @override
  String toString() => 'DisplayIngredient(amountText=$amountText, rest=$rest)';
}

/// A time found in step text: "bake for 25 minutes" -> label "Bake", 1500 s, and where it sits in the text.
@immutable
final class DetectedTimer {
  const DetectedTimer(this.label, this.seconds, this.start, this.endExclusive);

  final String label;
  final int seconds;
  final int start;
  final int endExclusive;

  /// Kotlin `start until endExclusive`: an IntRange whose `first` is [start] and `last` is `endExclusive - 1`.
  ({int first, int last}) get phrase => (first: start, last: endExclusive - 1);

  DetectedTimer copyWith({String? label, int? seconds, int? start, int? endExclusive}) =>
      DetectedTimer(label ?? this.label, seconds ?? this.seconds, start ?? this.start, endExclusive ?? this.endExclusive);

  @override
  bool operator ==(Object other) =>
      other is DetectedTimer &&
      other.label == label &&
      other.seconds == seconds &&
      other.start == start &&
      other.endExclusive == endExclusive;

  @override
  int get hashCode => Object.hash(label, seconds, start, endExclusive);

  @override
  String toString() => 'DetectedTimer(label=$label, seconds=$seconds, start=$start, endExclusive=$endExclusive)';
}

/// What "Write my own / paste it all" produced before the check screen.
@immutable
final class RecipeDraft {
  const RecipeDraft({
    this.title = '',
    this.description = '',
    this.servings,
    this.yieldText,
    this.prepMinutes,
    this.cookMinutes,
    this.totalMinutes,
    this.ingredients = const <String>[],
    this.steps = const <String>[],
    this.sourceUrl,
    this.sourceName,
    this.photo,
    this.tags = const <String>[],
  });

  final String title;
  final String description;
  final int? servings;
  final String? yieldText;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;
  final List<String> ingredients;
  final List<String> steps;
  final String? sourceUrl;
  final String? sourceName;
  final String? photo;
  final List<String> tags;

  RecipeDraft copyWith({
    String? title,
    String? description,
    Object? servings = unset,
    Object? yieldText = unset,
    Object? prepMinutes = unset,
    Object? cookMinutes = unset,
    Object? totalMinutes = unset,
    List<String>? ingredients,
    List<String>? steps,
    Object? sourceUrl = unset,
    Object? sourceName = unset,
    Object? photo = unset,
    List<String>? tags,
  }) =>
      RecipeDraft(
        title: title ?? this.title,
        description: description ?? this.description,
        servings: copyArg<int?>(servings, this.servings),
        yieldText: copyArg<String?>(yieldText, this.yieldText),
        prepMinutes: copyArg<int?>(prepMinutes, this.prepMinutes),
        cookMinutes: copyArg<int?>(cookMinutes, this.cookMinutes),
        totalMinutes: copyArg<int?>(totalMinutes, this.totalMinutes),
        ingredients: ingredients ?? this.ingredients,
        steps: steps ?? this.steps,
        sourceUrl: copyArg<String?>(sourceUrl, this.sourceUrl),
        sourceName: copyArg<String?>(sourceName, this.sourceName),
        photo: copyArg<String?>(photo, this.photo),
        tags: tags ?? this.tags,
      );

  @override
  bool operator ==(Object other) =>
      other is RecipeDraft &&
      other.title == title &&
      other.description == description &&
      other.servings == servings &&
      other.yieldText == yieldText &&
      other.prepMinutes == prepMinutes &&
      other.cookMinutes == cookMinutes &&
      other.totalMinutes == totalMinutes &&
      const ListEquality<String>().equals(other.ingredients, ingredients) &&
      const ListEquality<String>().equals(other.steps, steps) &&
      other.sourceUrl == sourceUrl &&
      other.sourceName == sourceName &&
      other.photo == photo &&
      const ListEquality<String>().equals(other.tags, tags);

  @override
  int get hashCode => Object.hash(
        title,
        description,
        servings,
        yieldText,
        prepMinutes,
        cookMinutes,
        totalMinutes,
        const ListEquality<String>().hash(ingredients),
        const ListEquality<String>().hash(steps),
        sourceUrl,
        sourceName,
        photo,
        const ListEquality<String>().hash(tags),
      );

  @override
  String toString() => 'RecipeDraft(title=$title, description=$description, servings=$servings, yieldText=$yieldText, '
      'prepMinutes=$prepMinutes, cookMinutes=$cookMinutes, totalMinutes=$totalMinutes, '
      'ingredients=${kotlinToString(ingredients)}, steps=${kotlinToString(steps)}, sourceUrl=$sourceUrl, '
      'sourceName=$sourceName, photo=$photo, tags=${kotlinToString(tags)})';
}

/// Kotlin `DuplicateMatch.Reason`.
enum DuplicateMatchReason {
  sameSourceUrl('SAME_SOURCE_URL'),
  sameTitle('SAME_TITLE'),
  similarTitleAndIngredients('SIMILAR_TITLE_AND_INGREDIENTS');

  const DuplicateMatchReason(this.wire);

  /// The Kotlin enum name.
  final String wire;

  static DuplicateMatchReason? fromWire(String wire) {
    for (final DuplicateMatchReason r in values) {
      if (r.wire == wire) return r;
    }
    return null;
  }

  @override
  String toString() => wire;
}

@immutable
final class DuplicateMatch {
  const DuplicateMatch(this.existing, this.reason);

  final Recipe existing;
  final DuplicateMatchReason reason;

  DuplicateMatch copyWith({Recipe? existing, DuplicateMatchReason? reason}) =>
      DuplicateMatch(existing ?? this.existing, reason ?? this.reason);

  @override
  bool operator ==(Object other) => other is DuplicateMatch && other.existing == existing && other.reason == reason;

  @override
  int get hashCode => Object.hash(existing, reason);

  @override
  String toString() => 'DuplicateMatch(existing=$existing, reason=$reason)';
}

/// "Have it" / "Need" marker next to an ingredient on the detail screen.
enum PantryMark {
  haveIt('HAVE_IT'),
  low('LOW'),
  need('NEED'),
  unknown('UNKNOWN');

  const PantryMark(this.wire);

  /// The Kotlin enum name.
  final String wire;

  static PantryMark? fromWire(String wire) {
    for (final PantryMark m in values) {
      if (m.wire == wire) return m;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// The AI behind the app. Milestone 1 ships only the offline, rule-based FakeRecipeAi (ai/).
abstract class RecipeAi {
  /// Fewest steps, same result. Must not mutate [recipe]; result goes in Recipe.simplifiedSteps.
  Future<List<Step>> simplify(Recipe recipe);

  /// Todd's change (1.0.26): "Go further": one more, bolder pass ([pass] 2 or 3) over the [current] simplified steps.
  /// Null when it could not go further (no advanced features, a refused or unchanged answer): nothing is replaced.
  Future<List<Step>?> simplifyFurther(Recipe recipe, List<Step> current, int pass);

  /// Tidy an imported/pasted recipe: trim story text, fix capitalisation, drop "Advertisement" lines.
  Future<CleanUpResult> cleanUp(Recipe recipe);

  /// Up to 3 suggested tags not already on the recipe.
  Future<List<String>> suggestTags(Recipe recipe);

  /// One-line substitution for an ingredient the user is out of, or null.
  Future<String?> substitute(String ingredientName);
}

@immutable
final class CleanUpResult {
  const CleanUpResult(this.recipe, this.removedLines, this.summary);

  final Recipe recipe;
  final int removedLines;
  final String summary;

  CleanUpResult copyWith({Recipe? recipe, int? removedLines, String? summary}) =>
      CleanUpResult(recipe ?? this.recipe, removedLines ?? this.removedLines, summary ?? this.summary);

  @override
  bool operator ==(Object other) =>
      other is CleanUpResult && other.recipe == recipe && other.removedLines == removedLines && other.summary == summary;

  @override
  int get hashCode => Object.hash(recipe, removedLines, summary);

  @override
  String toString() => 'CleanUpResult(recipe=$recipe, removedLines=$removedLines, summary=$summary)';
}

// Milestone-2 seams (AuthService, SyncService, AiGateway, EntitlementService, BillingGateway, UiHost) live in
// cloud_contracts.dart. See Claude/android/docs/m2-contracts.md.

/// Kroger / Instacart / Walmart. Kroger needs a server-side secret, so milestone 1 is a fake.
abstract class GroceryStoreService {
  String get storeName;

  Future<int?> estimateTotalCents(List<String> items);

  Future<String?> aisleFor(String itemName);

  Future<bool> sendToCart(List<String> items);
}
