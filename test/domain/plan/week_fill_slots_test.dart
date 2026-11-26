// Todd's change (1.0.12): Fill my week course chips (Breakfast / Lunch / Dinner / Snack), with the slider.
import 'package:coquina/data/settings/settings_store.dart' show fillSlotsOf;
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/plan/week_fill.dart';
import 'package:test/test.dart';

const int day = 86400000;
const int week = 20000; // a Monday's epoch day
const int now = (week + 7) * day;

void main() {
  final List<Recipe> box = <Recipe>[
    for (int i = 0; i < 8; i++) Recipe('b$i', 'Breakfast $i', courses: const <Course>[Course.breakfast], favorite: i.isEven),
    for (int i = 0; i < 8; i++) Recipe('l$i', 'Lunch $i', courses: const <Course>[Course.lunch]),
    for (int i = 0; i < 8; i++) Recipe('d$i', 'Dinner $i', courses: const <Course>[Course.dinner], favorite: i.isOdd),
    for (int i = 0; i < 3; i++) Recipe('s$i', 'Snack $i', courses: const <Course>[Course.snacks]),
    const Recipe('both', 'Brunch bake', courses: <Course>[Course.breakfast, Course.lunch]),
  ];

  test('a recipe fits a slot by its courses; dinner keeps the old dinner rule', () {
    expect(WeekFill.fitsSlot(box.first, MealSlot.breakfast), isTrue);
    expect(WeekFill.fitsSlot(box.first, MealSlot.dinner), isFalse);
    expect(WeekFill.fitsSlot(box.last, MealSlot.lunch), isTrue);
    expect(WeekFill.fitsSlot(const Recipe('x', 'Beef stew'), MealSlot.dinner), WeekFill.isDinner(const Recipe('x', 'Beef stew')));
    expect(WeekFill.fitsSlot(const Recipe('x', 'Beef stew'), MealSlot.snack), isFalse);
  });

  test('open days are per slot: a planned lunch does not close that day for dinner', () {
    final List<PlanEntry> entries = <PlanEntry>[
      const PlanEntry('a', week + 1, PlanKind.recipe, 'Soup', course: MealSlot.lunch),
      const PlanEntry('b', week + 2, PlanKind.recipe, 'Stew'), // no course = dinner
    ];
    expect(WeekFill.openDays(week, week, entries, MealSlot.lunch), <int>[for (int d = week; d <= week + 6; d++) if (d != week + 1) d]);
    expect(WeekFill.openDays(week, week, entries, MealSlot.dinner), <int>[for (int d = week; d <= week + 6; d++) if (d != week + 2) d]);
    expect(WeekFill.openDays(week, week + 5, entries, MealSlot.snack), <int>[week + 5, week + 6]); // nothing in the past
  });

  test('several slots: each day gets one of each chosen slot, matching courses, never one recipe twice', () {
    final Map<MealSlot, List<int>> open = <MealSlot, List<int>>{
      MealSlot.breakfast: <int>[for (int d = week; d < week + 5; d++) d],
      MealSlot.dinner: <int>[for (int d = week; d < week + 7; d++) d],
    };
    final WeekDraft d = WeekFill.draftMixSlots(50, open, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(7));
    expect(d.openNights, 12);
    expect(d.picks.length, 12);
    expect(d.picks.where((WeekPick p) => p.slot == MealSlot.breakfast).length, 5);
    expect(d.picks.where((WeekPick p) => p.slot == MealSlot.dinner).length, 7);
    for (final WeekPick p in d.picks) {
      expect(WeekFill.fitsSlot(p.recipe, p.slot), isTrue, reason: '${p.recipe.title} as ${p.slot.label}');
    }
    expect(d.picks.map((WeekPick p) => p.recipe.id).toSet().length, d.picks.length);
    // Keys tell a day's breakfast from its dinner; a dinner's key is its day (as Kotlin's swap/remove expect).
    expect(d.picks.map((WeekPick p) => p.key).toSet().length, d.picks.length);
    for (final WeekPick p in d.picks.where((WeekPick p) => p.slot == MealSlot.dinner)) {
      expect(p.key, p.epochDay);
    }
    // In day order, then slot order.
    for (int i = 1; i < d.picks.length; i++) {
      final WeekPick a = d.picks[i - 1], b = d.picks[i];
      expect(a.epochDay < b.epochDay || (a.epochDay == b.epochDay && a.slot.index < b.slot.index), isTrue);
    }
  });

  test('too few recipes for a slot leaves the rest open instead of using another course', () {
    final WeekDraft d = WeekFill.draftMixSlots(
        50, <MealSlot, List<int>>{MealSlot.snack: <int>[for (int i = 0; i < 7; i++) week + i]}, box, const <PlanEntry>[],
        const <String, int>{}, now, random: KotlinRandom(1));
    expect(d.openNights, 7);
    expect(d.picks.length, 3);
    expect(d.picks.every((WeekPick p) => p.recipe.courses.contains(Course.snacks)), isTrue);
  });

  test('the chosen slots are remembered as text; nothing valid means dinner only', () {
    expect(fillSlotsOf('BREAKFAST,DINNER'), <MealSlot>{MealSlot.breakfast, MealSlot.dinner});
    expect(fillSlotsOf(' SNACK '), <MealSlot>{MealSlot.snack});
    expect(fillSlotsOf(null), <MealSlot>{MealSlot.dinner});
    expect(fillSlotsOf('nonsense'), <MealSlot>{MealSlot.dinner});
  });
}
