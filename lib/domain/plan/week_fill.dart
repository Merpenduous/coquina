// Port of domain/plan/WeekFill.kt.
//
// Epoch days and epoch milliseconds are Kotlin Longs, Dart ints. `WeekFill.draft`'s Kotlin default
// `random: Random = Random.Default` is the named `random:` (null = [KotlinRandom.defaultRandom]); pass
// `KotlinRandom(seed)` for Kotlin's `Random(seed)`. The shuffle is Kotlin's (kotlinShuffled over the XorWowRandom
// port), so a seeded Dart draft picks the same order as Kotlin: test/domain/plan/week_fill_test.dart pins the JVM's
// orders for seeds 1, 42, 0, -1, 123456789 and Int.MIN_VALUE.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import '../model/course.dart';
import '../model/meal_slot.dart';
import '../model/models.dart';
import '../search/recipe_search.dart';
import 'meal_variety.dart';

/// What "Fill my week" picks from.
enum FillStyle {
  recentFavorites(
    'RECENT_FAVORITES',
    'Recent favorites',
    'Favorites, rated a smile or better, or cooked lately',
    'No favorite dinners to pick from. Heart or rate a few, or try Something new.',
  ),
  somethingNew(
    'SOMETHING_NEW',
    'Something new',
    'Never cooked first, then the longest ago',
    'No other dinners to pick from. Add more recipes to your box first.',
  );

  const FillStyle(this.wire, this.label, this.help, this.none);

  /// The Kotlin enum name (what Kotlin's `toString()` prints).
  final String wire;
  final String label;
  final String help;
  final String none;

  /// Exact Kotlin enum name; null for anything else.
  static FillStyle? fromWire(String wire) {
    for (final FillStyle s in values) {
      if (s.wire == wire) return s;
    }
    return null;
  }

  @override
  String toString() => wire;
}

/// One night of the preview.
@immutable
final class WeekPick {
  const WeekPick(this.epochDay, this.recipe, {this.slot = MealSlot.dinner});

  final int epochDay;
  final Recipe recipe;

  /// Todd's change (1.0.12): the meal slot it fills (Kotlin filled dinner only).
  final MealSlot slot;

  /// Swap / remove key: the day for dinner (as Kotlin), a separate negative key for the other slots.
  int get key => slot == MealSlot.dinner ? epochDay : -(epochDay * 10 + slot.index + 1);

  WeekPick copyWith({int? epochDay, Recipe? recipe}) =>
      WeekPick(epochDay ?? this.epochDay, recipe ?? this.recipe, slot: slot); // 1.0.28: keeps its slot

  @override
  bool operator ==(Object other) => other is WeekPick && other.epochDay == epochDay && other.recipe == recipe;

  @override
  int get hashCode => Object.hash(epochDay, recipe);

  @override
  String toString() => 'WeekPick(epochDay=$epochDay, recipe=$recipe)';
}

/// The preview: nothing is saved until the person says so.
@immutable
final class WeekDraft {
  /// [short] defaults to `openNights - picks.length`, as in Kotlin. [copyWith] keeps it unless given (Kotlin `copy`),
  /// so [swap] and [remove] never change it. (Not const: the default needs `picks.length`.)
  WeekDraft(this.style, this.picks, this.spare, this.openNights, {int? short})
      : short = short ?? _defaultShort(openNights, picks);

  static int _defaultShort(int openNights, List<WeekPick> picks) => openNights - picks.length;

  final FillStyle style;
  final List<WeekPick> picks;

  /// Next ones to swap in, best first. Never holds a recipe that is in [picks].
  final List<Recipe> spare;

  /// Nights that had no dinner when this was made.
  final int openNights;

  /// Nights there was no recipe for.
  final int short;

  bool get canSwap => spare.isNotEmpty;

  /// Another recipe for that night; the one it had goes to the back of the line. [epochDay] is the pick's [WeekPick.key]
  /// (the day for dinner, its own key for another slot). Todd's bug (1.0.28): "refresh grabbed 4 things at once":
  /// every pick on that day used to be replaced (and lose its slot); now only the one tapped is.
  WeekDraft swap(int epochDay) {
    final Recipe? next = spare.firstOrNull;
    if (next == null) return this;
    final WeekPick? old = picks.firstWhereOrNull((WeekPick p) => p.key == epochDay);
    if (old == null) return this;
    return copyWith(
      picks: List<WeekPick>.unmodifiable(<WeekPick>[
        for (final WeekPick p in picks) identical(p, old) ? p.copyWith(recipe: next) : p,
      ]),
      spare: List<Recipe>.unmodifiable(<Recipe>[...spare.skip(1), old.recipe]),
    );
  }

  /// Leaves that night empty.
  WeekDraft remove(int epochDay) {
    final WeekPick? old = picks.firstWhereOrNull((WeekPick p) => p.key == epochDay);
    if (old == null) return this;
    // Kotlin `picks - old`: without the first pick equal to it.
    final List<WeekPick> rest = List<WeekPick>.of(picks)..remove(old);
    return copyWith(
      picks: List<WeekPick>.unmodifiable(rest),
      spare: List<Recipe>.unmodifiable(<Recipe>[...spare, old.recipe]),
    );
  }

  WeekDraft copyWith({
    FillStyle? style,
    List<WeekPick>? picks,
    List<Recipe>? spare,
    int? openNights,
    int? short,
  }) =>
      WeekDraft(
        style ?? this.style,
        picks ?? this.picks,
        spare ?? this.spare,
        openNights ?? this.openNights,
        short: short ?? this.short,
      );

  @override
  bool operator ==(Object other) =>
      other is WeekDraft &&
      other.style == style &&
      const ListEquality<WeekPick>().equals(other.picks, picks) &&
      const ListEquality<Recipe>().equals(other.spare, spare) &&
      other.openNights == openNights &&
      other.short == short;

  @override
  int get hashCode => Object.hash(
        style,
        const ListEquality<WeekPick>().hash(picks),
        const ListEquality<Recipe>().hash(spare),
        openNights,
        short,
      );

  @override
  String toString() => 'WeekDraft(style=$style, picks=${kotlinToString(picks)}, spare=${kotlinToString(spare)}, '
      'openNights=$openNights, short=$short)';
}

/// "Fill my week" (0.2.12): on the phone, no AI. It fills the Dinner slot of nights that have no dinner (a note or
/// leftovers there count as a dinner), from today on, and never uses a recipe twice in the week.
abstract final class WeekFill {
  /// Kotlin `RECENT_DAYS`.
  static const int recentDays = 60;
  static const int _dayMs = 86400000;

  /// Todd's change (1.0.12): a recipe fits a slot: dinner as [isDinner]; another slot when it is one of its courses.
  static bool fitsSlot(Recipe r, MealSlot slot) => slot == MealSlot.dinner ? isDinner(r) : r.courses.contains(slot.course);

  /// The week's days from [today] on with nothing in [slot] (Todd's change 1.0.12; [openNights] is the dinner one).
  static List<int> openDays(int weekStart, int today, List<PlanEntry> entries, MealSlot slot) {
    final Set<int> taken = <int>{
      for (final PlanEntry e in entries)
        if ((e.course ?? MealSlot.defaultSlot) == slot) e.epochDay,
    };
    return List<int>.unmodifiable(<int>[
      for (int d = weekStart; d <= weekStart + 6; d++)
        if (d >= today && !taken.contains(d)) d,
    ]);
  }

  /// Fill my week over several slots: [draftMix] per slot (in slot order), never one recipe twice in the week.
  static WeekDraft draftMixSlots(
    int favoritePercent,
    Map<MealSlot, List<int>> openBySlot,
    List<Recipe> recipes,
    List<PlanEntry> weekEntries,
    Map<String, int> lastCooked,
    int now, {
    KotlinRandom? random,
    bool mixed = false,
  }) {
    final List<WeekPick> picks = <WeekPick>[];
    final List<Recipe> spare = <Recipe>[];
    final List<PlanEntry> taken = List<PlanEntry>.of(weekEntries);
    int open = 0;
    for (final MealSlot slot in MealSlot.values) {
      final List<int>? days = openBySlot[slot];
      if (days == null || days.isEmpty) continue;
      open += days.length;
      final WeekDraft d =
          draftMix(favoritePercent, days, recipes, taken, lastCooked, now, random: random, slot: slot, mixed: mixed);
      picks.addAll(d.picks);
      for (final WeekPick p in d.picks) {
        taken.add(PlanEntry('fill-${p.key}', p.epochDay, PlanKind.recipe, p.recipe.title, recipeId: p.recipe.id, course: slot));
      }
      for (final Recipe r in d.spare) {
        if (!spare.any((Recipe s) => s.id == r.id) && !picks.any((WeekPick p) => p.recipe.id == r.id)) spare.add(r);
      }
    }
    picks.sort((WeekPick a, WeekPick b) => a.epochDay != b.epochDay ? a.epochDay.compareTo(b.epochDay) : a.slot.index.compareTo(b.slot.index));
    return WeekDraft(favoritePercent >= 50 ? FillStyle.recentFavorites : FillStyle.somethingNew,
        List<WeekPick>.unmodifiable(picks), List<Recipe>.unmodifiable(spare), open);
  }

  /// The week's nights from [today] on with nothing in the Dinner slot.
  static List<int> openNights(int weekStart, int today, List<PlanEntry> entries) {
    final Set<int> taken = <int>{
      for (final PlanEntry e in entries)
        if ((e.course ?? MealSlot.defaultSlot) == MealSlot.dinner) e.epochDay,
    };
    return List<int>.unmodifiable(<int>[
      for (int d = weekStart; d <= weekStart + 6; d++)
        if (d >= today && !taken.contains(d)) d,
    ]);
  }

  /// [lastCooked]: recipe id -> when it was last cooked (epoch ms), from this phone's cook history. A recipe cooked on
  /// another phone has only a count: it is not new, and counts as cooked longest ago.
  static WeekDraft draft(
    FillStyle style,
    List<int> nights,
    List<Recipe> recipes,
    List<PlanEntry> weekEntries,
    Map<String, int> lastCooked,
    int now, {
    KotlinRandom? random,
  }) {
    final KotlinRandom rnd = random ?? KotlinRandom.defaultRandom;
    final Set<String> usedIds = <String>{
      for (final PlanEntry e in weekEntries)
        if (e.recipeId != null) e.recipeId!,
    };
    final Set<String> seenTitles = <String>{for (final PlanEntry e in weekEntries) SearchText.fold(e.title)};
    final List<Recipe> line = <Recipe>[
      for (final Recipe r in _ordered(
        style,
        <Recipe>[
          for (final Recipe r in recipes)
            if (!usedIds.contains(r.id) && isDinner(r)) r,
        ],
        lastCooked,
        now,
        rnd,
      ))
        // Two copies of one recipe would look like a repeat.
        if (seenTitles.add(SearchText.fold(r.title))) r,
    ];
    final int n = nights.length < line.length ? nights.length : line.length;
    final List<WeekPick> picks = List<WeekPick>.unmodifiable(<WeekPick>[
      for (int i = 0; i < n; i++) WeekPick(nights[i], line[i]),
    ]);
    return WeekDraft(style, picks, List<Recipe>.unmodifiable(line.skip(picks.length)), nights.length);
  }

  /// Todd's change (1.0.7): "Fill my week add slider for new and faves". How many of [nights] go to favorites at
  /// [favoritePercent] (0 = all new, 100 = all favorites), rounded half up: (favorites, new).
  static (int, int) split(int nights, int favoritePercent) {
    final int n = nights < 0 ? 0 : nights;
    final int p = favoritePercent.clamp(0, 100);
    final int fav = (n * p + 50) ~/ 100;
    return (fav, n - fav);
  }

  /// "3 favorites, 4 new" / "All 7 favorites" / "All 7 new".
  static String mixLabel(int nights, int favoritePercent) {
    final (int fav, int fresh) = split(nights, favoritePercent);
    if (nights <= 0) return 'No empty nights';
    if (fresh == 0) return nights == 1 ? '1 favorite' : 'All $nights favorites';
    if (fav == 0) return nights == 1 ? '1 new' : 'All $nights new';
    return '$fav favorite${fav == 1 ? '' : 's'}, $fresh new';
  }

  /// The slider's draft: [split] of the nights from the Recent favorites line and the rest from the Something new line
  /// (the same two lines [draft] uses; a recipe on both counts as a favorite). When one line runs short the other fills
  /// in. Favorites and new are spread through the week rather than bunched. [WeekDraft.style] is the larger share.
  /// Todd's change (1.0.20): [mixed] ("Mixed") keeps the same counts but takes, from the line due, the first recipe
  /// whose main protein and cuisine differ from the day before and after (best effort: the least repeating one).
  static WeekDraft draftMix(
    int favoritePercent,
    List<int> nights,
    List<Recipe> recipes,
    List<PlanEntry> weekEntries,
    Map<String, int> lastCooked,
    int now, {
    KotlinRandom? random,
    MealSlot slot = MealSlot.dinner,
    bool mixed = false,
  }) {
    final KotlinRandom rnd = random ?? KotlinRandom.defaultRandom;
    final Set<String> usedIds = <String>{
      for (final PlanEntry e in weekEntries)
        if (e.recipeId != null) e.recipeId!,
    };
    final Set<String> weekTitles = <String>{for (final PlanEntry e in weekEntries) SearchText.fold(e.title)};
    final List<Recipe> pool = <Recipe>[
      for (final Recipe r in recipes)
        if (!usedIds.contains(r.id) && fitsSlot(r, slot)) r,
    ];
    final List<Recipe> favs = _ordered(FillStyle.recentFavorites, pool, lastCooked, now, rnd);
    final Set<String> favIds = <String>{for (final Recipe r in favs) r.id};
    final List<Recipe> fresh = <Recipe>[
      for (final Recipe r in _ordered(FillStyle.somethingNew, pool, lastCooked, now, rnd))
        if (!favIds.contains(r.id)) r,
    ];
    final Set<String> seen = <String>{...weekTitles};
    final List<Recipe> favLine = <Recipe>[for (final Recipe r in favs) if (seen.add(SearchText.fold(r.title))) r];
    final List<Recipe> newLine = <Recipe>[for (final Recipe r in fresh) if (seen.add(SearchText.fold(r.title))) r];
    final (int wantFav, int wantNew) = split(nights.length, favoritePercent);
    int fav = wantFav < favLine.length ? wantFav : favLine.length;
    int nu = wantNew < newLine.length ? wantNew : newLine.length;
    // One line short: the other fills the nights it can.
    int short = nights.length - fav - nu;
    final int moreFav = (favLine.length - fav) < short ? favLine.length - fav : short;
    fav += moreFav;
    short -= moreFav;
    nu += (newLine.length - nu) < short ? newLine.length - nu : short;
    final int total = fav + nu;
    final List<WeekPick> picks = <WeekPick>[];
    // Todd's change (1.0.20): the two lines as queues, so Mixed can take a later one of the same line (the
    // favorites/new counts stay exactly the slider's). Off, it always takes the first: the same picks as before.
    final List<Recipe> favQ = List<Recipe>.of(favLine);
    final List<Recipe> newQ = List<Recipe>.of(newLine);
    final _Neighbours? near = mixed ? _Neighbours(weekEntries, recipes) : null;
    int fi = 0, ni = 0;
    for (int i = 0; i < total; i++) {
      // Spread: the i-th night is a favorite when the running share of favorites falls behind.
      final bool takeFav = ni >= nu || (fi < fav && (fi * total) <= (i * fav));
      if (takeFav) {
        fi++;
      } else {
        ni++;
      }
      final List<Recipe> q = takeFav ? favQ : newQ;
      final Recipe r = q.removeAt(near == null ? 0 : near.bestIndex(q, nights[i]));
      near?.add(nights[i], r);
      picks.add(WeekPick(nights[i], r, slot: slot));
    }
    final List<Recipe> spare = <Recipe>[...favQ, ...newQ];
    return WeekDraft(
      favoritePercent >= 50 ? FillStyle.recentFavorites : FillStyle.somethingNew,
      List<WeekPick>.unmodifiable(picks),
      List<Recipe>.unmodifiable(spare),
      nights.length,
    );
  }

  /// Todd's change (1.0.20): how often [picks] repeat a main protein or a cuisine from one day to the next (every
  /// slot of both days counts). 0 = nothing back to back.
  static int clashes(List<WeekPick> picks) {
    int n = 0;
    for (final WeekPick a in picks) {
      for (final WeekPick b in picks) {
        if (b.epochDay == a.epochDay + 1) n += MealVariety.of(a.recipe).clash(MealVariety.of(b.recipe));
      }
    }
    return n;
  }

  static List<Recipe> _ordered(
    FillStyle style,
    List<Recipe> pool,
    Map<String, int> lastCooked,
    int now,
    KotlinRandom random,
  ) {
    switch (style) {
      case FillStyle.recentFavorites:
        return kotlinShuffled(
          pool.where((Recipe r) {
            final int? cooked = lastCooked[r.id];
            return r.favorite || (r.rating ?? 0) >= 4 || (cooked != null && now - cooked <= recentDays * _dayMs);
          }),
          random,
        );
      case FillStyle.somethingNew:
        final List<Recipe> fresh = <Recipe>[];
        final List<Recipe> cooked = <Recipe>[];
        for (final Recipe r in pool) {
          (r.cookedCount <= 0 && !lastCooked.containsKey(r.id) ? fresh : cooked).add(r);
        }
        final List<Recipe> sure = <Recipe>[];
        final List<Recipe> maybe = <Recipe>[];
        for (final Recipe r in kotlinShuffled(fresh, random)) {
          (_saysDinner(r) ? sure : maybe).add(r);
        }
        return <Recipe>[...sure, ...maybe, ...sortedBy(cooked, (Recipe r) => lastCooked[r.id] ?? 0)];
    }
  }

  static bool _saysDinner(Recipe r) =>
      r.courses.contains(Course.dinner) ||
      r.tags.any((String t) => SearchText.words(t).any(_dinner.contains));

  /// Dinner is one of its courses (or tags); or it has no course and neither a tag nor its name says it is clearly
  /// not one.
  static bool isDinner(Recipe r) {
    if (r.courses.isNotEmpty) return r.courses.contains(Course.dinner);
    if (_saysDinner(r)) return true;
    return !r.tags.any((String t) {
          final List<String> w = SearchText.words(t);
          return w.any(_notDinner.contains) || _iceCream(w);
        }) &&
        !_namesNoDinner(r.title);
  }

  /// What a name ends in is what it is: "Garlic Bread", not "Steak with Garlic Bread".
  static bool _namesNoDinner(String title) {
    final List<String> w = SearchText.words(title);
    if (w.any(_joiners.contains)) return false;
    return (w.isNotEmpty && _notDinnerNames.contains(w.last)) ||
        _iceCream(w) ||
        w.firstOrNull == 'pickled' ||
        const ListEquality<String>().equals(w.takeLast(2), const <String>['pie', 'crust']);
  }

  static bool _iceCream(List<String> w) {
    for (int i = 0; i + 1 < w.length; i++) {
      if (w[i] == 'ice' && w[i + 1] == 'cream') return true;
    }
    return false;
  }

  static const Set<String> _dinner = <String>{'dinner', 'dinners', 'supper', 'main', 'mains', 'entree', 'entrees'};
  static const Set<String> _joiners = <String>{'with', 'and', 'in', 'on', 'over'};
  static const Set<String> _notDinnerNames = <String>{
    'bread', 'breads', 'muffins', 'biscuits', 'rolls', 'cookies', 'brownies', 'cupcakes', 'cheesecake', 'fudge',
    'pudding', 'frosting', 'icing', 'dressing', 'vinaigrette', 'marinade', 'rub', 'seasoning', 'jam', 'jelly',
    'preserves', 'syrup', 'pickles', 'granola', 'oatmeal', 'pancakes', 'waffles', 'smoothie', 'cocktail',
    'lemonade', 'coffee', 'latte', 'margarita',
  };

  static const Set<String> _notDinner = <String>{
    'dessert', 'desserts', 'cake', 'cakes', 'cookie', 'cookies', 'candy', 'drink', 'drinks', 'beverage',
    'beverages', 'cocktail', 'cocktails', 'smoothie', 'smoothies', 'sauce', 'sauces', 'dressing', 'dressings',
    'condiment', 'condiments', 'breakfast', 'brunch', 'snack', 'snacks', 'dip', 'dips', 'side', 'sides', 'bread',
    'breads', 'appetizer', 'appetizers', 'starter', 'starters', 'salad', 'salads', 'baking', 'pie', 'pies', 'jam',
    'jams', 'preserves', 'marinade', 'marinades', 'rub', 'rubs', 'seasoning', 'seasonings', 'coffee', 'icing',
    'frosting',
  };
}

/// Todd's change (1.0.20): Mixed. What is already on each day of the week (planned meals and this fill's picks, in
/// every slot), so a pick can keep away from the main protein and cuisine of the day before and the day after.
final class _Neighbours {
  _Neighbours(List<PlanEntry> weekEntries, List<Recipe> recipes) {
    final Map<String, Recipe> byId = <String, Recipe>{for (final Recipe r in recipes) r.id: r};
    for (final PlanEntry e in weekEntries) {
      final Recipe? r = e.recipeId == null ? null : byId[e.recipeId];
      if (r != null) add(e.epochDay, r);
    }
  }

  final Map<int, List<MealKind>> _days = <int, List<MealKind>>{};
  final Map<String, MealKind> _kinds = <String, MealKind>{};

  MealKind _kind(Recipe r) => _kinds.putIfAbsent(r.id, () => MealVariety.of(r));

  void add(int epochDay, Recipe r) => (_days[epochDay] ??= <MealKind>[]).add(_kind(r));

  int _score(Recipe r, int epochDay) {
    final MealKind k = _kind(r);
    int n = 0;
    for (final MealKind o in <MealKind>[...?_days[epochDay - 1], ...?_days[epochDay + 1]]) {
      n += k.clash(o);
    }
    return n;
  }

  /// The first in [line] that repeats nothing next door; when every one does, the first that repeats least.
  int bestIndex(List<Recipe> line, int epochDay) {
    int best = 0;
    int bestScore = -1;
    for (int i = 0; i < line.length; i++) {
      final int s = _score(line[i], epochDay);
      if (s == 0) return i;
      if (bestScore < 0 || s < bestScore) {
        best = i;
        bestScore = s;
      }
    }
    return best;
  }
}
