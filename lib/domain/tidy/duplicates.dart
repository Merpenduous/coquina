// Port of domain/tidy/Duplicates.kt: "Find duplicates" (on the phone, free) and merging a group of copies.
//
// Kotlin's Boolean sort keys (false before true) are 0/1 ints here, because Dart's bool is not Comparable.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../contracts.dart' show DuplicateMatchReason;
import '../kotlin_compat.dart';
import '../misc.dart' show DuplicateChecker, DuplicateCheckerPrint;
import '../model/course.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show StepLinker;
import '../recipe_photos.dart';

/// Recipes that look like copies of each other. [recipes] best copy first; [reason] is the strongest match in the
/// group.
@immutable
final class DuplicateGroup {
  const DuplicateGroup(this.recipes, this.reason);

  final List<Recipe> recipes;
  final DuplicateMatchReason reason;

  String get key => sortedNatural(<String>[for (final Recipe it in recipes) it.id]).join('|');

  DuplicateGroup copyWith({List<Recipe>? recipes, DuplicateMatchReason? reason}) =>
      DuplicateGroup(recipes ?? this.recipes, reason ?? this.reason);

  @override
  bool operator ==(Object other) =>
      other is DuplicateGroup && const ListEquality<Recipe>().equals(other.recipes, recipes) && other.reason == reason;

  @override
  int get hashCode => Object.hash(const ListEquality<Recipe>().hash(recipes), reason);

  @override
  String toString() => 'DuplicateGroup(recipes=${kotlinToString(recipes)}, reason=$reason)';
}

/// "Find duplicates": on the phone, free.
abstract final class DuplicateFinder {
  /// "Not duplicates" is remembered per pair, so a third copy added later is still found.
  static String pairKey(String a, String b) => sortedNatural(<String>[a, b]).join('|');

  static List<DuplicateGroup> groups(List<Recipe> recipes, {Set<String> notDuplicates = const <String>{}}) {
    final List<DuplicateCheckerPrint> prints = <DuplicateCheckerPrint>[
      for (final Recipe it in recipes) DuplicateChecker.print(it),
    ];
    final List<List<int>> groups = <List<int>>[];
    final List<DuplicateMatchReason> reasons = <DuplicateMatchReason>[];
    // A recipe joins a group only when it matches EVERY member: A~B and B~C must not drag unlike A and C together.
    for (int i = 0; i < prints.length; i++) {
      bool placed = false;
      for (int g = 0; g < groups.length; g++) {
        final List<int> members = groups[g];
        final List<DuplicateMatchReason?> found = <DuplicateMatchReason?>[
          for (final int j in members)
            notDuplicates.contains(pairKey(recipes[i].id, recipes[j].id))
                ? null
                : DuplicateChecker.compare(prints[i], prints[j]),
        ];
        if (found.every((DuplicateMatchReason? it) => it != null)) {
          reasons[g] = minByOrNull(<DuplicateMatchReason>[...found.nonNulls, reasons[g]],
              (DuplicateMatchReason it) => it.index)!;
          members.add(i);
          placed = true;
          break;
        }
      }
      if (!placed) {
        groups.add(<int>[i]);
        reasons.add(DuplicateMatchReason.similarTitleAndIngredients);
      }
    }
    return List<DuplicateGroup>.unmodifiable(<DuplicateGroup>[
      for (int g = 0; g < groups.length; g++)
        if (groups[g].length >= 2)
          DuplicateGroup(
            List<Recipe>.unmodifiable(
                sortedWith<Recipe>(<Recipe>[for (final int it in groups[g]) recipes[it]], _bestFirst)),
            reasons[g],
          ),
    ]);
  }

  static int _flag(bool b) => b ? 1 : 0;

  /// Kotlin `compareByDescending { has ingredients and steps }.thenByDescending { text length }
  /// .thenByDescending { has a photo }.thenBy { createdAt }.thenBy { id }` (false sorts before true).
  static final Comparator<Recipe> _bestFirst =
      compareByDescending<Recipe>((Recipe it) => _flag(it.ingredients.isNotEmpty && it.steps.isNotEmpty))
          .thenByDescending((Recipe r) => toInt32(r.ingredients.fold<int>(0, (int s, Ingredient it) => s + it.raw.length) +
              r.steps.fold<int>(0, (int s, Step it) => s + it.text.length)))
          .thenByDescending((Recipe it) => _flag(RecipePhotos.usable(it.photo) != null || it.photoRef != null))
          .thenBy((Recipe it) => it.createdAt)
          .thenBy((Recipe it) => it.id);

  /// [keep]'s own words, plus everything personal from [others]: nothing rated, noted, tagged or photographed is lost.
  static Recipe merge(Recipe keep, List<Recipe> others) {
    final List<Recipe> all = <Recipe>[keep, ...others];
    final List<Ingredient> ingredients =
        all.firstWhereOrNull((Recipe it) => it.ingredients.isNotEmpty)?.ingredients ?? const <Ingredient>[];
    final List<Step> steps = all.firstWhereOrNull((Recipe it) => it.steps.isNotEmpty)?.steps ?? const <Step>[];
    final bool borrowed = !const ListEquality<Ingredient>().equals(ingredients, keep.ingredients) ||
        !const ListEquality<Step>().equals(steps, keep.steps);
    // The kept copy's photo if it has one (on this phone or backed up); otherwise the first copy that does.
    final Recipe? photoFrom =
        all.firstWhereOrNull((Recipe it) => RecipePhotos.usable(it.photo) != null || it.photoRef != null);
    List<String> tags = const <String>[];
    for (final Recipe r in all) {
      final List<String> acc = tags;
      tags = <String>[
        ...acc,
        for (final String t in r.tags)
          if (!acc.any((String it) => it.equalsIgnoreCase(t))) t,
      ];
    }
    final List<int> ratings = <int>[
      for (final Recipe it in others)
        if (it.rating case final int r) r,
    ];
    final List<int> created = <int>[
      for (final Recipe it in all)
        if (it.createdAt > 0) it.createdAt,
    ];
    return keep.copyWith(
      description: all.map((Recipe it) => it.description).firstWhereOrNull((String d) => d.kotlinIsNotBlank) ?? '',
      photo: photoFrom == null ? keep.photo : photoFrom.photo,
      photoRef: photoFrom?.photoRef,
      prepMinutes: all.map((Recipe it) => it.prepMinutes).nonNulls.firstOrNull,
      cookMinutes: all.map((Recipe it) => it.cookMinutes).nonNulls.firstOrNull,
      totalMinutes: all.map((Recipe it) => it.totalMinutes).nonNulls.firstOrNull,
      // Servings go with the amounts, so they are only borrowed along with the ingredients.
      servings: keep.servings ??
          others.firstWhereOrNull((Recipe it) => it.ingredients.isNotEmpty && keep.ingredients.isEmpty)?.servings,
      sourceUrl: _mergedLink(<String>[
        for (final Recipe it in all)
          if (it.sourceUrl?.kotlinTrim() case final String u when u.isNotEmpty) u,
      ]),
      sourceName: all.map((Recipe it) => it.sourceName).firstWhereOrNull((String? n) => n != null && n.kotlinIsNotBlank),
      ingredients: ingredients,
      steps: borrowed ? StepLinker.link(ingredients, steps) : steps,
      tags: List<String>.unmodifiable(tags),
      courses: Course.normalize(<Course>[for (final Recipe it in all) ...it.courses]),
      favorite: all.any((Recipe it) => it.favorite),
      rating: keep.rating ?? (ratings.isEmpty ? null : ratings.reduce((int a, int b) => a >= b ? a : b)),
      notes: <String>{
        for (final Recipe it in all)
          if (it.notes.kotlinTrim() case final String n when n.isNotEmpty) n,
      }.join('\n\n'),
      cookedCount: toInt32(all.fold<int>(0, (int s, Recipe it) => s + it.cookedCount)),
      createdAt: created.isEmpty ? keep.createdAt : created.reduce((int a, int b) => a <= b ? a : b),
    );
  }

  /// The first one; but when that is only another app's id ("coquina-import:paprika.1", no link), the first real link
  /// with that id kept behind its "#", so neither the page nor a later import of the same recipe is lost.
  static String? _mergedLink(List<String> urls) {
    final String? first = urls.firstOrNull;
    if (first == null) return null;
    final String? marker = _markers.firstWhereOrNull(first.startsWithIgnoreCase);
    if (marker == null) return first;
    final String? link = urls
        .firstWhereOrNull((String it) => it.startsWithIgnoreCase('http://') || it.startsWithIgnoreCase('https://'));
    if (link == null) return first;
    final String id = '${marker.dropLast(1)}=${first.substring(marker.length)}';
    final List<String> rest = <String>[
      for (final String it in link.substringAfter('#', '').split('&'))
        if (it.isNotEmpty && it != id) it,
    ];
    return '${link.substringBefore('#')}#${<String>[id, ...rest].join('&')}';
  }

  /// How :importer stores an id without a link; with one it is `<link>#recipekeeper=<id>` or
  /// `<link>#coquina-import=<id>`.
  static const List<String> _markers = <String>['recipekeeper:', 'coquina-import:'];

  /// Unchanged since the review? Timestamps alone, or a photo backed up meanwhile, don't count.
  static bool sameContent(Recipe a, Recipe b) =>
      a.copyWith(updatedAt: 0, photoRef: null) == b.copyWith(updatedAt: 0, photoRef: null);
}

