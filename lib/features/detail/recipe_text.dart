// Port of ui/detail/RecipeText.kt: small text helpers shared by the recipe page and Cook mode. formatMinutes is the
// one shared implementation in features/common/minutes.dart (5a Fable-pass fix), called with minuteUnit: true here.
import '../../domain/contracts.dart';
import '../../domain/cooking/inline_amounts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../../domain/units/units.dart';

final RegExp _leadingNumber = RegExp(r'\d+');

/// The count the amounts are written for: servings, else the number in a "Makes 12" yield.
int? baseCountOf(Recipe recipe) {
  final int? s = recipe.servings;
  if (s != null && s > 0) return s;
  final String? y = recipe.yieldText;
  if (y == null) return null;
  final String? digits = _leadingNumber.firstMatch(y)?.group(0);
  final int? n = digits == null ? null : int.tryParse(digits);
  // Kotlin toIntOrNull: a number past Int.MAX_VALUE is null.
  return n != null && n > 0 && n <= 0x7FFFFFFF ? n : null;
}

/// True when the stepper should read "Makes N" rather than "Serves N".
bool usesYield(Recipe recipe) =>
    (recipe.servings == null || recipe.servings == 0) && !(recipe.yieldText?.kotlinIsBlank ?? true);

/// Factor for a target count (0 or null = the recipe's own).
double factorFor(Recipe recipe, int? target) {
  final int? base = baseCountOf(recipe);
  if (base == null) return 1.0;
  if (target == null || target <= 0 || target == base) return 1.0;
  try {
    return Scaler.factor(base, target);
  } on Object {
    return target / base;
  }
}

/// IngredientFormatter.display, falling back to the raw line if the formatter fails.
DisplayIngredient displayOf(Ingredient ingredient, double factor, UnitSystem system) {
  try {
    return IngredientFormatter.display(ingredient, factor, system);
  } on Object {
    return DisplayIngredient('', ingredient.raw);
  }
}

List<DetectedTimer> timersIn(String text) {
  List<DetectedTimer> found;
  try {
    found = TimerDetector.find(text);
  } on Object {
    found = const <DetectedTimer>[];
  }
  return found
      .where((DetectedTimer it) => it.start >= 0 && it.endExclusive <= text.length && it.endExclusive > it.start)
      // Todd's change (1.0.2): "Don't offer a timer for under 1 minute". "Stir for 30 seconds" is neither a link nor a
      // timer row; a range counts by its upper end, as TimerDetector does ("45-60 seconds" still offers one minute).
      .where((DetectedTimer it) => it.seconds >= minTimerSeconds)
      .toList();
}

/// Todd's change (1.0.2): the shortest time phrase Cook mode offers as a timer.
const int minTimerSeconds = 60;

/// One run of step text with the same look: [highlight] (a Step.highlights phrase or a timer), [timer] (a detected
/// time phrase: a link in Cook mode) and [amount] (a written-in "2 cups flour").
class StepRun {
  const StepRun(this.text, {this.highlight = false, this.timer, this.amount = false, this.ingredientIndex});

  final String text;
  final bool highlight;
  final DetectedTimer? timer;
  final bool amount;

  /// Todd's change (1.0.18): for a written-in amount, which of Recipe.ingredients it came from (InlineAmount
  /// .ingredientIndex), so a long press in Cook mode can put that ingredient on the grocery list. Null otherwise.
  final int? ingredientIndex;
}

class _Segment {
  const _Segment(this.start, this.end, this.timer);

  final int start;
  final int end;
  final DetectedTimer? timer;
}

/// Kotlin `indexOf(other, ignoreCase = true)`.
int _indexOfIgnoreCase(String s, String other) {
  for (int i = 0; i + other.length <= s.length; i++) {
    if (s.substring(i, i + other.length).equalsIgnoreCase(other)) return i;
  }
  return -1;
}

/// Kotlin `stepAnnotated`: step text with each [Step.highlights] phrase and every detected timer marked as highlighted
/// (timers carry their [DetectedTimer] so Cook mode can make them links). [inline] = Cook mode's step with the
/// ingredient amounts written in (InlineAmounts); null = the step as written. [amounts] marks the written-in runs.
List<StepRun> stepRuns(Step step, {InlineStep? inline, bool amounts = false}) {
  final String original = step.text;
  final InlineStep? used = inline != null && inline.original == original ? inline : null;
  final String text = used?.text ?? original;
  int map(int i) => used?.mapOffset(i) ?? i;
  // Timers and highlights are found in the original text (timer keys use its offsets), then moved into [text].
  final List<_Segment> timers = <_Segment>[
    for (final DetectedTimer t in timersIn(original)) _Segment(map(t.start), map(t.endExclusive), t),
  ];
  final List<_Segment> phrases = <_Segment>[];
  for (final String h in step.highlights) {
    if (h.kotlinIsBlank) continue;
    final int i = _indexOfIgnoreCase(original, h);
    if (i < 0) continue;
    final _Segment p = _Segment(map(i), map(i + h.length), null);
    if (timers.any((_Segment t) => p.start < t.end && t.start < p.end)) continue;
    phrases.add(p);
  }
  final List<_Segment> segments = <_Segment>[...timers, ...phrases]
      .where((_Segment s) => s.start >= 0 && s.start <= s.end && s.end <= text.length)
      .toList();
  mergeSortStable(segments, (_Segment a, _Segment b) => a.start.compareTo(b.start));

  // Per character: which segment (or none) and whether it is a written-in amount.
  final List<int> seg = List<int>.filled(text.length, -1);
  int pos = 0;
  for (int k = 0; k < segments.length; k++) {
    final _Segment s = segments[k];
    if (s.start < pos) continue;
    for (int c = s.start; c < s.end; c++) {
      seg[c] = k;
    }
    pos = s.end;
  }
  final List<bool> amount = List<bool>.filled(text.length, false);
  // Todd's change (1.0.18): which ingredient each written-in character came from (-1 = none), so two amounts that touch
  // still come out as two runs.
  final List<int> ingredient = List<int>.filled(text.length, -1);
  if (used != null && amounts) {
    for (final InlineAmount a in used.amounts) {
      if (a.start < 0 || a.start > a.end || a.end > text.length) continue;
      for (int c = a.start; c < a.end; c++) {
        amount[c] = true;
        ingredient[c] = a.ingredientIndex;
      }
    }
  }
  final List<StepRun> runs = <StepRun>[];
  int start = 0;
  for (int c = 1; c <= text.length; c++) {
    if (c == text.length || seg[c] != seg[start] || amount[c] != amount[start] || ingredient[c] != ingredient[start]) {
      final int k = seg[start];
      runs.add(StepRun(
        text.substring(start, c),
        highlight: k >= 0,
        timer: k >= 0 ? segments[k].timer : null,
        amount: amount[start],
        ingredientIndex: ingredient[start] >= 0 ? ingredient[start] : null,
      ));
      start = c;
    }
  }
  return runs;
}

/// A stable sort (Kotlin sortedBy is stable; Dart's List.sort is not guaranteed to be).
void mergeSortStable<T>(List<T> list, int Function(T a, T b) compare) {
  final List<T> copy = List<T>.of(list);
  final List<int> order = List<int>.generate(copy.length, (int i) => i)
    ..sort((int a, int b) {
      final int c = compare(copy[a], copy[b]);
      return c != 0 ? c : a.compareTo(b);
    });
  for (int i = 0; i < order.length; i++) {
    list[i] = copy[order[i]];
  }
}

/// Plain-text version of a recipe, for sharing when there is no source link.
String shareTextOf(Recipe r) {
  final StringBuffer b = StringBuffer();
  void line([String s = '']) => b.write('$s\n');
  line(r.title);
  if (r.description.kotlinIsNotBlank) {
    line();
    line(r.description);
  }
  if (r.ingredients.isNotEmpty) {
    line();
    line('Ingredients');
    for (final Ingredient it in r.ingredients) {
      line('- ${it.raw}');
    }
  }
  if (r.steps.isNotEmpty) {
    line();
    line('Steps');
    for (int i = 0; i < r.steps.length; i++) {
      line('${i + 1}. ${r.steps[i].text}');
    }
  }
  if (r.notes.kotlinIsNotBlank) {
    line();
    line('Notes');
    line(r.notes);
  }
  return b.toString().kotlinTrimEnd();
}
