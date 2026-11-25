// Fable-pass fix: Kotlin had two `formatMinutes` (LibraryViewModel.kt "1 hr 15", detail/RecipeText.kt
// "1 hr 15 min"). This is the one implementation for both; the outputs are unchanged.

/// "55 min", "1 hr", "1 hr 15" ([minuteUnit] false, the recipe cards) or "1 hr 15 min" ([minuteUnit] true, the recipe
/// page and Cook mode).
String formatMinutes(int minutes, {bool minuteUnit = false}) {
  if (minutes < 60) return '$minutes min';
  final int h = minutes ~/ 60;
  final int m = minutes % 60;
  if (m == 0) return '$h hr';
  return minuteUnit ? '$h hr $m min' : '$h hr $m';
}
