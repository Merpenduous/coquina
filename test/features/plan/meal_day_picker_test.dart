// Todd's change (1.0.16): "When adding to a day, have the calendar show what meals are planned already for the day or
// at a minimum have something." The planner-aware picker (plan/meal_day_picker.dart): slot letters on planned days,
// the picked day's meals, taken chips naming what is there, "Add alongside" / "Replace", the next empty slot by
// default. Long-press > Add to a day uses the calendar sheet; Plan's add sheet uses the same chips.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/library/quick_actions.dart';
import 'package:coquina/features/plan/meal_day_picker.dart';
import 'package:coquina/features/plan/plan_controller.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const Recipe _pancakes = Recipe('pancakes', 'Pancakes');
final LocalDate _day = LocalDate.of(2026, 11, 10); // a Tuesday
final LocalDate _next = _day.plusDays(1);

PlanEntry _e(String id, LocalDate d, String title, MealSlot slot) =>
    PlanEntry(id, d.toEpochDay(), PlanKind.recipe, title, recipeId: id, course: slot);

Future<CloudServices> _cloud(WidgetTester tester, List<PlanEntry> plan) async {
  phone(tester, height: 1100);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() async {
    await c.data.recipes.save(_pancakes);
    if (plan.isNotEmpty) await c.data.plan.upsertAll(plan);
  });
  return c;
}

/// Long-press menu > Add to a day, with "today" fixed at [_day].
Future<void> _openSheet(WidgetTester tester, CloudServices c) async {
  await pumpScreen(
    tester,
    c,
    Scaffold(
      body: Builder(
        builder: (BuildContext context) => Center(
          child: TextButton(
            onPressed: () => showRecipeQuickActions(context, c, _pancakes, today: () => _day),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add to a day'));
  await tester.pumpAndSettle();
  await waitForText(tester, 'Add Pancakes to');
  await waitUntil(
      tester,
      () => find.descendant(of: find.byKey(const ValueKey<String>('day-meals')), matching: find.byType(Text)).evaluate().isNotEmpty,
      what: 'plan read');
  await tester.pumpAndSettle();
}

String _letters(WidgetTester tester, LocalDate d) =>
    tester.widget<Text>(find.byKey(ValueKey<String>('day-slots-${d.toEpochDay()}'))).data!.trim();

Finder _desc(String text) => find.bySemanticsLabel(RegExp(RegExp.escape(text)));

Future<List<PlanEntry>> _all(WidgetTester tester, CloudServices c) async =>
    (await tester.runAsync(() => c.data.plan.range(longMinValue, longMaxValue)))!;

void main() {
  test('next empty slot: its own when free, else the next one round, else its own', () {
    expect(nextEmptySlot(MealSlot.dinner, const <PlanEntry>[]), MealSlot.dinner);
    expect(nextEmptySlot(MealSlot.dinner, <PlanEntry>[_e('a', _day, 'Tacos', MealSlot.dinner)]), MealSlot.snack);
    expect(
        nextEmptySlot(MealSlot.dinner, <PlanEntry>[
          _e('a', _day, 'Tacos', MealSlot.dinner),
          _e('b', _day, 'Chips', MealSlot.snack),
        ]),
        MealSlot.breakfast);
    expect(
        nextEmptySlot(MealSlot.lunch, <PlanEntry>[for (final MealSlot s in MealSlot.values) _e(s.wire, _day, 'X', s)]),
        MealSlot.lunch);
    expect(slotChipLabel(MealSlot.dinner, <PlanEntry>[_e('a', _day, 'Tacos', MealSlot.dinner)]), 'Dinner: Tacos');
    expect(
        slotChipLabel(MealSlot.dinner,
            <PlanEntry>[_e('a', _day, 'Tacos', MealSlot.dinner), _e('b', _day, 'Salad', MealSlot.dinner)]),
        'Dinner: Tacos +1');
    expect(MealSlot.values.map(slotLetter).join(), 'BLDS');
  });

  testScreen('planned days carry their slot letters; the picked day lists its meals by slot', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester, <PlanEntry>[
      _e('t', _day, 'Tacos', MealSlot.dinner),
      _e('o', _day, 'Oats', MealSlot.breakfast),
      _e('s', _next, 'Soup', MealSlot.lunch),
    ]);
    await _openSheet(tester, c);
    expect(_letters(tester, _day), 'BD');
    expect(_letters(tester, _next), 'L');
    expect(_letters(tester, _day.plusDays(2)), isEmpty);
    expect(find.bySemanticsLabel(RegExp('Tuesday November 10, today, planned: Breakfast, Dinner')), findsOneWidget);

    expect(shown('Planned for today'), isTrue);
    final Finder meals = find.byKey(const ValueKey<String>('day-meals'));
    expect(find.descendant(of: meals, matching: find.text('Tacos')), findsOneWidget);
    expect(find.descendant(of: meals, matching: find.text('Oats')), findsOneWidget);
    expect(find.descendant(of: meals, matching: find.text('Dinner')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey<String>('day-${_next.toEpochDay()}')));
    await tester.pumpAndSettle();
    expect(shown('Planned for tomorrow'), isTrue);
    expect(find.descendant(of: meals, matching: find.text('Soup')), findsOneWidget);
    expect(find.descendant(of: meals, matching: find.text('Tacos')), findsNothing);

    await tester.tap(find.byKey(ValueKey<String>('day-${_day.plusDays(3).toEpochDay()}')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: meals, matching: find.text('Nothing planned yet.')), findsOneWidget);
  });

  testScreen('taken chips name what is there; the default is the next empty slot', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester, <PlanEntry>[
      _e('t', _day, 'Tacos', MealSlot.dinner),
      _e('o', _day, 'Oats', MealSlot.breakfast),
    ]);
    await _openSheet(tester, c);
    expect(find.text('Dinner: Tacos'), findsOneWidget);
    expect(find.text('Breakfast: Oats'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    // Pancakes has no course, so its own slot is Dinner; Dinner is taken, so Snack.
    expect(_desc('Meal: Snack, selected'), findsOneWidget);
    expect(_desc('Meal: Dinner, planned: Tacos'), findsOneWidget);

    // An empty day goes back to Dinner.
    await tester.tap(find.byKey(ValueKey<String>('day-${_next.toEpochDay()}')));
    await tester.pumpAndSettle();
    expect(_desc('Meal: Dinner, selected'), findsOneWidget);
    expect(find.text('Dinner: Tacos'), findsNothing);

    await tester.tap(find.text('Add to tomorrow'));
    await waitForText(tester, 'Added to dinner on tomorrow');
    final List<PlanEntry> plan = await _all(tester, c);
    final PlanEntry added = plan.singleWhere((PlanEntry e) => e.recipeId == 'pancakes');
    expect(added.epochDay, _next.toEpochDay());
    expect(added.course, MealSlot.dinner);
  });

  testScreen('a taken slot: Add alongside keeps both', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester, <PlanEntry>[_e('t', _day, 'Tacos', MealSlot.dinner)]);
    await _openSheet(tester, c);
    await tester.tap(find.text('Dinner: Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    expect(find.text('Dinner is planned'), findsOneWidget);
    expect(find.text('Tacos is already there.'), findsOneWidget);
    await tester.tap(find.text('Add alongside'));
    await waitForText(tester, 'Added to dinner on today');
    final List<PlanEntry> plan = await _all(tester, c);
    expect(plan.map((PlanEntry e) => e.title).toSet(), <String>{'Tacos', 'Pancakes'});
    expect(plan.every((PlanEntry e) => e.course == MealSlot.dinner && e.epochDay == _day.toEpochDay()), isTrue);
  });

  testScreen('a taken slot: Replace takes the old meal off, and Undo puts it back', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester, <PlanEntry>[_e('t', _day, 'Tacos', MealSlot.dinner)]);
    await _openSheet(tester, c);
    await tester.tap(find.text('Dinner: Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace'));
    await waitForText(tester, 'Added to dinner on today');
    expect((await _all(tester, c)).map((PlanEntry e) => e.title).toList(), <String>['Pancakes']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await waitUntilAsync(tester, () async {
      final List<PlanEntry> p = await c.data.plan.range(longMinValue, longMaxValue);
      return p.length == 1 && p.single.title == 'Tacos';
    }, what: 'Tacos back');
  });

  testScreen('a taken slot: Cancel keeps the sheet and saves nothing', (WidgetTester tester) async {
    final CloudServices c = await _cloud(tester, <PlanEntry>[_e('t', _day, 'Tacos', MealSlot.dinner)]);
    await _openSheet(tester, c);
    await tester.tap(find.text('Dinner: Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(shown('Add Pancakes to'), isTrue);
    expect((await _all(tester, c)).length, 1);
  });

  // ---- Plan's own add sheet uses the same chips ----

  final LocalDate monday = startOfWeek(LocalDate.now());

  testScreen('Plan, Add another meal: the chips name what the day has, default next empty, Add alongside', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.saveAll(const <Recipe>[
        Recipe('r-tacos', 'Tacos', courses: <Course>[Course.dinner]),
        Recipe('r-stew', 'Stew', courses: <Course>[Course.dinner]),
      ]);
      await c.data.plan.upsert(
          PlanEntry('p1', monday.toEpochDay(), PlanKind.recipe, 'Tacos', recipeId: 'r-tacos', course: MealSlot.dinner));
    });
    await pumpApp(tester, c, start: Routes.plan);
    await waitUntil(tester, () => _desc('Options for Tacos').evaluate().isNotEmpty, what: 'Tacos on Monday');
    await tester.tap(_desc('Options for Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add another meal'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Stew');
    await tester.tap(find.text('Stew').last);
    await tester.pumpAndSettle();
    await waitForText(tester, 'Which meal?');
    expect(find.text('Dinner: Tacos'), findsOneWidget);
    expect(_desc('Meal: Snack, selected'), findsOneWidget);
    await tester.tap(find.text('Dinner: Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to ${monday.dayOfWeek.fullName}'));
    await tester.pumpAndSettle();
    expect(find.text('Dinner is planned'), findsOneWidget);
    await tester.tap(find.text('Add alongside'));
    await waitUntilAsync(tester, () async => (await c.data.plan.range(longMinValue, longMaxValue)).length == 2,
        what: 'both planned');
    expect((await _all(tester, c)).every((PlanEntry e) => e.course == MealSlot.dinner), isTrue);
  });

  testScreen('Plan, Add another meal: Replace takes the old one off the day', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.saveAll(const <Recipe>[
        Recipe('r-tacos', 'Tacos', courses: <Course>[Course.dinner]),
        Recipe('r-stew', 'Stew', courses: <Course>[Course.dinner]),
      ]);
      await c.data.plan.upsert(
          PlanEntry('p1', monday.toEpochDay(), PlanKind.recipe, 'Tacos', recipeId: 'r-tacos', course: MealSlot.dinner));
    });
    await pumpApp(tester, c, start: Routes.plan);
    await waitUntil(tester, () => _desc('Options for Tacos').evaluate().isNotEmpty, what: 'Tacos on Monday');
    await tester.tap(_desc('Options for Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add another meal'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Stew');
    await tester.tap(find.text('Stew').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dinner: Tacos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to ${monday.dayOfWeek.fullName}'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace'));
    await waitUntilAsync(tester, () async {
      final List<PlanEntry> p = await c.data.plan.range(longMinValue, longMaxValue);
      return p.length == 1 && p.single.title == 'Stew';
    }, what: 'Stew in place of Tacos');
  });
}
