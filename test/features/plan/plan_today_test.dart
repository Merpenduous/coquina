// Phase 5c extra (no Kotlin twin): the Fable-pass fix that makes the Plan's "today" roll over at local midnight while
// the app stays open (Kotlin took it once, when the view-model was made).
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:coquina/features/plan/plan_controller.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  test('untilMidnight counts to the next local midnight', () {
    expect(untilMidnight(DateTime(2026, 11, 29, 23, 59, 30)), const Duration(seconds: 30));
    expect(untilMidnight(DateTime(2026, 11, 30)), const Duration(days: 1));
    expect(untilMidnight(DateTime(2026, 12, 31, 12)), const Duration(hours: 12));
  });

  test('startOfWeek is the Monday on or before', () {
    expect(startOfWeek(LocalDate.of(2026, 11, 29)), LocalDate.of(2026, 11, 23)); // a Sunday
    expect(startOfWeek(LocalDate.of(2026, 11, 30)), LocalDate.of(2026, 11, 30)); // a Monday
  });

  testScreen('Fable-pass fix: today rolls over at midnight, and the current week follows it', (WidgetTester tester) async {
    final CloudServices c = await testCloud(tester);
    const Recipe chicken = Recipe(
      'r1',
      'Roast Chicken',
      ingredients: <Ingredient>[Ingredient('1 whole chicken', name: 'whole chicken')],
    );
    await tester.runAsync(() async {
      await c.data.recipes.save(chicken);
      // Monday 30 November: the chicken needs thawing on Sunday night.
      await c.data.plan.upsert(PlanEntry('p1', LocalDate.of(2026, 11, 30).toEpochDay(), PlanKind.recipe, 'Roast Chicken',
          recipeId: 'r1', course: MealSlot.dinner));
    });
    DateTime now = DateTime(2026, 11, 28, 23, 59); // Saturday
    final PlanController vm = PlanController(c, RecipeSearchIndex(), now: () => now);
    try {
      await waitUntil(tester, () => vm.state.value.loaded, what: 'loaded');
      expect(vm.state.value.today, LocalDate.of(2026, 11, 28));
      expect(vm.state.value.weekStart, LocalDate.of(2026, 11, 23));
      expect(vm.state.value.days.singleWhere((PlanDay d) => d.isToday).date, LocalDate.of(2026, 11, 28));
      expect(vm.state.value.thaw, isNull);

      // Past midnight: Sunday. Same week; the highlight moves and tomorrow's (Monday's) chicken needs thawing tonight.
      now = DateTime(2026, 11, 29, 0, 0, 1);
      vm.checkToday();
      await waitUntil(tester, () => vm.state.value.thaw != null, what: 'thaw reminder');
      expect(vm.state.value.today, LocalDate.of(2026, 11, 29));
      expect(vm.state.value.days.singleWhere((PlanDay d) => d.isToday).date, LocalDate.of(2026, 11, 29));
      expect(vm.state.value.thaw, const ThawReminder('whole chicken', 'Monday'));

      // Monday: the shown (current) week moves to the new current week.
      now = DateTime(2026, 11, 30, 0, 0, 1);
      vm.checkToday();
      await waitUntil(tester, () => vm.state.value.weekStart == LocalDate.of(2026, 11, 30), what: 'new week');
      await waitUntil(tester, () => vm.state.value.thaw == null && vm.state.value.loaded, what: 'thaw gone');
      expect(vm.state.value.isCurrentWeek, isTrue);
      expect(vm.state.value.days.first.entries.single.title, 'Roast Chicken');

      // A week the cook moved to stays shown over midnight.
      vm.nextWeek();
      now = DateTime(2026, 12, 1, 0, 0, 1);
      vm.checkToday();
      await tester.pump();
      expect(vm.state.value.weekStart, LocalDate.of(2026, 12, 7));
      expect(vm.state.value.today, LocalDate.of(2026, 12, 1));
    } finally {
      vm.dispose();
    }
  });
}
