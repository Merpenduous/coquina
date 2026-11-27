// Todd's change (1.0.29): "Rating for meals should ... include your average time to make it." A cook is timed from
// the moment Cook mode opens to the moment it first reaches "You made it!", and saved with the cook. The recipe keeps
// a running total and a count (Recipe.makeSecondsTotal / makeTimedCount), so the average needs no history.
import '../model/models.dart';

abstract final class MakeTime {
  /// Shorter than this is a skim through the steps, not a cook.
  static const int minSeconds = 60;

  /// Longer than this, Cook mode was left open (overnight, say): not counted.
  static const int maxSeconds = 12 * 60 * 60;

  /// The seconds a cook took, from [startedAt] to [madeItAt] (epoch ms), or null when it should not count.
  static int? secondsBetween(int startedAt, int? madeItAt) {
    if (madeItAt == null) return null;
    final int seconds = (madeItAt - startedAt) ~/ 1000;
    if (seconds < minSeconds || seconds > maxSeconds) return null;
    return seconds;
  }

  /// [recipe] with one more timed cook of [seconds] (null: unchanged).
  static Recipe add(Recipe recipe, int? seconds) => seconds == null
      ? recipe
      : recipe.copyWith(
          makeSecondsTotal: recipe.makeSecondsTotal + seconds,
          makeTimedCount: recipe.makeTimedCount + 1,
        );

  /// The average in whole minutes (at least 1), or null before the first timed cook.
  static int? averageMinutes(Recipe recipe) {
    if (recipe.makeTimedCount <= 0 || recipe.makeSecondsTotal <= 0) return null;
    final int minutes = (recipe.makeSecondsTotal / recipe.makeTimedCount / 60).round();
    return minutes < 1 ? 1 : minutes;
  }

  /// "45 min", "1 hr", "1 hr 20 min".
  static String format(int minutes) {
    if (minutes < 60) return '$minutes min';
    final int h = minutes ~/ 60;
    final int m = minutes % 60;
    return m == 0 ? '$h hr' : '$h hr $m min';
  }

  /// "Your average time to make it: 45 min (3 times)", or null before the first timed cook.
  static String? summary(Recipe recipe) {
    final int? avg = averageMinutes(recipe);
    if (avg == null) return null;
    final int n = recipe.makeTimedCount;
    return 'Your average time to make it: ${format(avg)} (${n == 1 ? 'once' : '$n times'})';
  }
}
