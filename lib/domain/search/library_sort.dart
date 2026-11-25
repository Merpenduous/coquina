// Todd's change (1.0.2): "Give ability to sort by stars or cook time or alphabetical". The recipe box's sort choice
// (Kotlin had none: the box was always newest change first, which stays the default).
import '../kotlin_compat.dart';
import '../model/models.dart';

enum LibrarySort {
  /// Today's order: the box as the database gives it (last changed first).
  recent('recent', 'Recently changed'),
  alphabetical('az', 'A–Z'),
  stars('stars', 'Stars, high to low'),
  cookTime('time', 'Cook time, short to long');

  const LibrarySort(this.wire, this.label);

  /// Stored in settings under `library_sort`.
  final String wire;
  final String label;

  static LibrarySort fromWire(String? wire) =>
      LibrarySort.values.firstWhere((LibrarySort s) => s.wire == wire, orElse: () => LibrarySort.recent);
}

/// [recipes] in [sort] order. Stable: ties keep the box's order. A recipe without stars or without a time goes last.
/// [starsOf] defaults to your own rating (a group box passes the group's average).
List<Recipe> sortRecipes(List<Recipe> recipes, LibrarySort sort, {double? Function(Recipe)? starsOf}) {
  if (sort == LibrarySort.recent || recipes.length < 2) return recipes;
  final double? Function(Recipe) stars = starsOf ?? (Recipe r) => r.rating?.toDouble();
  int? minutes(Recipe r) {
    final int? m = r.effectiveTotalMinutes;
    return m != null && m > 0 ? m : null;
  }

  int nullsLast(num? a, num? b, {bool descending = false}) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }

  final Comparator<Recipe> by = switch (sort) {
    LibrarySort.recent => (Recipe a, Recipe b) => 0,
    LibrarySort.alphabetical => (Recipe a, Recipe b) =>
        a.title.kotlinTrim().kotlinLowercase().compareTo(b.title.kotlinTrim().kotlinLowercase()),
    LibrarySort.stars => (Recipe a, Recipe b) => nullsLast(stars(a), stars(b), descending: true),
    LibrarySort.cookTime => (Recipe a, Recipe b) => nullsLast(minutes(a), minutes(b)),
  };
  return List<Recipe>.unmodifiable(sortedWith<Recipe>(recipes, by));
}
