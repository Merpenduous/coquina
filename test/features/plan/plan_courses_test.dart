// Twins of the Kotlin PlanCoursesTest (app/src/test/.../PlanCoursesTest.kt), 8 tests, same names, inputs and
// expectations. feedbackButton_isLabelled_withTheSameDescription is skipped: the Feedback button is the feedback
// chunk's. Plus the chunk's own checks: the course-offer bar's actions in inversePrimary (Phase 5 must-do 6).
import 'package:coquina/design/theme.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/plan/plan_controller.dart';
import 'package:coquina/features/plan/plan_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  late CloudServices container;
  final LocalDate monday = startOfWeek(LocalDate.now());
  final String mondayName = monday.dayOfWeek.fullName;

  Recipe recipe(String id, String title, List<Course> courses, {double cups = 2, String food = 'rice'}) => Recipe(
        id,
        title,
        courses: courses,
        servings: 2,
        ingredients: <Ingredient>[
          // Kotlin "$cups cups $food" with a Double: "2.0 cups rice".
          Ingredient('${cups.toStringAsFixed(1)} cups $food',
              amount: Amount(cups), unit: MeasureUnit.cup, name: food),
        ],
        steps: const <Step>[Step('Cook it.')],
      );

  Future<void> save(WidgetTester tester, Recipe r) => tester.runAsync(() => container.data.recipes.save(r));

  Future<void> show(WidgetTester tester, {String start = Routes.plan}) async {
    phone(tester);
    await pumpApp(tester, container, start: start);
  }

  Future<void> waitFor(WidgetTester tester, String text) => waitForText(tester, text, substring: true);

  Finder desc(String text) => find.bySemanticsLabel(RegExp(RegExp.escape(text)));

  Future<void> waitForDesc(WidgetTester tester, String text) =>
      waitUntil(tester, () => desc(text).evaluate().isNotEmpty, what: 'description "$text"');

  bool noText(String text) => !shown(text, substring: true);

  Future<List<PlanEntry>> entries(WidgetTester tester) async =>
      (await tester.runAsync(() => container.data.plan.range(longMinValue, longMaxValue)))!;

  Future<void> waitForEntries(WidgetTester tester, int n) => waitUntilAsync(
        tester,
        () async => (await container.data.plan.range(longMinValue, longMaxValue)).length == n,
        what: '$n entries',
      );

  Future<void> tapText(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// Opens Monday's add sheet and taps [title]: the "Which meal?" step.
  Future<void> pickOnMonday(WidgetTester tester, String title) async {
    await waitFor(tester, 'Add a meal');
    await tester.tap(find.text('Add a meal').first);
    await tester.pumpAndSettle();
    await waitFor(tester, title);
    await tapText(tester, find.text(title).last);
    await waitFor(tester, 'Which meal?');
  }

  Future<void> addOnMonday(WidgetTester tester) async {
    await tester.tap(find.text('Add to $mondayName'));
    await tester.pumpAndSettle();
  }

  testScreen('addFlow_defaultsToFirstCourse_andCanBeChanged', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-frit', 'Frittata', <Course>[Course.lunch, Course.dinner]));
    await show(tester);
    await pickOnMonday(tester, 'Frittata');
    await waitForDesc(tester, 'Meal: Lunch, selected');
    await tester.tap(desc('Meal: Breakfast'));
    await tester.pump();
    await waitForDesc(tester, 'Meal: Breakfast, selected');
    await addOnMonday(tester);
    await waitForEntries(tester, 1);
    final PlanEntry e = (await entries(tester)).single;
    expect(e.course, MealSlot.breakfast);
    expect(e.epochDay, monday.toEpochDay());
    // The day shows the slot it went into.
    await waitForDesc(tester, '$mondayName Breakfast');
  });

  testScreen('addFlow_noCourses_defaultsToDinner_andNoOfferForDinnerWhenItIsACourse', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-plain', 'Plain Rice', const <Course>[]));
    await save(tester, recipe('r-stew', 'Stew', <Course>[Course.dinner]));
    await show(tester);
    await pickOnMonday(tester, 'Plain Rice');
    await waitForDesc(tester, 'Meal: Dinner, selected');
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    await tapText(tester, find.text('Stew').last);
    await waitForDesc(tester, 'Meal: Dinner, selected');
    await addOnMonday(tester);
    await waitForEntries(tester, 1);
    expect((await entries(tester)).single.course, MealSlot.dinner);
    await tester.pump();
    expect(noText("to this recipe's courses?"), isTrue, reason: "no offer when the slot is one of the recipe's courses");
  });

  testScreen('offer_add_appendsTheCourse_keepingTheOthers', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-soup', 'Tomato Soup', <Course>[Course.dinner]));
    await show(tester);
    await pickOnMonday(tester, 'Tomato Soup');
    await tester.tap(desc('Meal: Lunch'));
    await tester.pump();
    await addOnMonday(tester);
    await waitFor(tester, "Add Lunch to this recipe's courses?");
    // Offer only: nothing changed yet.
    expect((await tester.runAsync(() => container.data.recipes.get('r-soup')))!.courses, <Course>[Course.dinner]);
    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    await waitUntilAsync(tester, () async => (await container.data.recipes.get('r-soup'))!.courses.length == 2,
        what: 'course added');
    expect((await tester.runAsync(() => container.data.recipes.get('r-soup')))!.courses, <Course>[Course.lunch, Course.dinner]);
    await waitUntil(tester, () => noText("to this recipe's courses?"), what: 'offer gone');
  });

  testScreen('offer_notNow_changesNothing_andIsNotOfferedAgainThisSession', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-soup', 'Tomato Soup', <Course>[Course.dinner]));
    await show(tester);
    await pickOnMonday(tester, 'Tomato Soup');
    await tester.tap(desc('Meal: Lunch'));
    await tester.pump();
    await addOnMonday(tester);
    await waitFor(tester, "Add Lunch to this recipe's courses?");
    await tester.tap(find.text('Not now'));
    await waitUntil(tester, () => noText("to this recipe's courses?"), what: 'offer gone');
    expect((await tester.runAsync(() => container.data.recipes.get('r-soup')))!.courses, <Course>[Course.dinner]);
    expect(container.courseOffers.isDeclined('r-soup', MealSlot.lunch), isTrue);

    // Same recipe, same slot again: no offer.
    await waitForDesc(tester, 'Options for Tomato Soup');
    await tester.tap(desc('Options for Tomato Soup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add another meal'));
    await tester.pumpAndSettle();
    await waitForDesc(tester, 'Search recipes');
    await tapText(tester, find.text('Tomato Soup').last);
    await waitFor(tester, 'Which meal?');
    await tester.tap(desc('Meal: Lunch'));
    await tester.pump();
    await addOnMonday(tester);
    // Todd's change (1.0.16): Lunch already has Tomato Soup, so the sheet asks first.
    await tester.tap(find.text('Add alongside'));
    await tester.pumpAndSettle();
    await waitForEntries(tester, 2);
    await tester.pump();
    expect(noText("Add Lunch to this recipe's courses?"), isTrue);
    expect(container.courseOffers.isDeclined('r-soup', MealSlot.breakfast), isFalse, reason: 'another slot is still offered');
  });

  testScreen('moveEntry_toAnotherSlot_savesAndOffers', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-soup', 'Tomato Soup', <Course>[Course.dinner]));
    await tester.runAsync(() => container.data.plan.upsert(
          PlanEntry('p1', monday.toEpochDay(), PlanKind.recipe, 'Tomato Soup', recipeId: 'r-soup', course: MealSlot.dinner),
        ));
    await show(tester);
    await waitForDesc(tester, 'Options for Tomato Soup');
    await tester.tap(desc('Options for Tomato Soup'));
    await tester.pumpAndSettle();
    await waitFor(tester, 'Move to Snack');
    expect(noText('Move to Dinner'), isTrue, reason: 'no move to the slot it is already in');
    await tester.tap(find.text('Move to Snack'));
    await tester.pumpAndSettle();
    await waitUntilAsync(
      tester,
      () async => (await container.data.plan.range(longMinValue, longMaxValue)).single.course == MealSlot.snack,
      what: 'moved',
    );
    await waitFor(tester, "Add Snacks to this recipe's courses?");
    await waitForDesc(tester, '$mondayName Snack');
  });

  testScreen('oldPhoneEntry_withoutCourse_showsInItsRecipesDefaultSlot', (WidgetTester tester) async {
    container = await testCloud(tester);
    await save(tester, recipe('r-oats', 'Overnight Oats', <Course>[Course.breakfast]));
    // What a 0.2.4 phone's entry looks like once synced down: no course.
    await tester.runAsync(() => container.data.plan.upsert(
          PlanEntry('p-old', monday.toEpochDay(), PlanKind.recipe, 'Overnight Oats', recipeId: 'r-oats'),
        ));
    expect((await entries(tester)).single.course, MealSlot.breakfast);
    await show(tester);
    await waitForDesc(tester, '$mondayName Breakfast');
  });

  testScreen('makeList_mergesEveryCourse', (WidgetTester tester) async {
    container = await testCloud(tester);
    final LocalDate today = LocalDate.now();
    await save(tester, recipe('r-a', 'Breakfast Rice', <Course>[Course.breakfast], cups: 2, food: 'rice'));
    await save(tester, recipe('r-b', 'Snack Rice', <Course>[Course.snacks], cups: 1, food: 'rice'));
    await save(tester, recipe('r-c', 'Lunch Beans', <Course>[Course.lunch], cups: 3, food: 'black beans'));
    await tester.runAsync(() => container.data.plan.upsertAll(<PlanEntry>[
          PlanEntry('pa', today.toEpochDay(), PlanKind.recipe, 'Breakfast Rice', recipeId: 'r-a', course: MealSlot.breakfast),
          PlanEntry('pb', today.toEpochDay(), PlanKind.recipe, 'Snack Rice', recipeId: 'r-b', course: MealSlot.snack),
          PlanEntry('pc', today.toEpochDay(), PlanKind.recipe, 'Lunch Beans', recipeId: 'r-c', course: MealSlot.lunch),
        ]));
    await show(tester);
    await waitFor(tester, 'Snack Rice');
    await tester.scrollUntilVisible(find.byKey(const ValueKey<String>('actions')), 200);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('actions')));
    await tester.pumpAndSettle();
    await waitFor(tester, 'Make list');
    await tester.tap(find.text('Make list'));
    await tester.pump();
    await waitUntilAsync(tester, () async => (await container.data.grocery.all()).length >= 2, what: 'list made');
    final List<GroceryItem> items = (await tester.runAsync(container.data.grocery.all))!;
    final GroceryItem rice = items.singleWhere((GroceryItem it) => it.key.contains('rice'));
    expect(rice.amount!.min, closeTo(3.0, 1e-9), reason: 'rice from two slots merges into one line');
    expect(items.any((GroceryItem it) => it.key.contains('bean')), isTrue);
    expect(<String>{for (final GroceryItem it in items) ...it.sources}, <String>{'plan:pa', 'plan:pb', 'plan:pc'});
  });

  testScreen("Todd's feedback (1.0.35): Make list works when the plan isn't full (next week's meals go on)",
      (WidgetTester tester) async {
    container = await testCloud(tester);
    final LocalDate today = LocalDate.now();
    await save(tester, recipe('r-a', 'Later Rice', <Course>[Course.dinner], cups: 2, food: 'rice'));
    // Nothing from today on in this week: only a meal eight days out.
    await tester.runAsync(() => container.data.plan.upsert(
          PlanEntry('pa', today.plusDays(8).toEpochDay(), PlanKind.recipe, 'Later Rice', recipeId: 'r-a'),
        ));
    await show(tester);
    await tester.scrollUntilVisible(find.byKey(const ValueKey<String>('actions')), 200);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make list'));
    await tester.pump();
    await waitUntilAsync(tester, () async => (await container.data.grocery.all()).isNotEmpty, what: 'list made');
    final List<GroceryItem> items = (await tester.runAsync(container.data.grocery.all))!;
    expect(items.single.key, contains('rice'));
  });

  testScreen('feedbackButton_isLabelled_withTheSameDescription', (WidgetTester tester) async {
    expect(feedbackLabel, 'Feedback');
    expect(feedbackIconDescription, 'Send feedback');
    container = await testCloud(tester);
    await show(tester, start: Routes.library);
    await waitForDesc(tester, feedbackIconDescription);
  });

  // ---- Phase 5 must-do 6 ----

  for (final Brightness b in Brightness.values) {
    testWidgets('must-do 6: the course-offer bar draws Add and Not now in inversePrimary (${b.name})',
        (WidgetTester tester) async {
      final ThemeData theme = coquinaTheme(b);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: CourseOfferBar(
            offer: const CourseOffer('r', 'Tomato Soup', MealSlot.lunch),
            onAdd: () {},
            onNotNow: () {},
          ),
        ),
      ));
      expect(find.text("Add Lunch to this recipe's courses?"), findsOneWidget);
      for (final String label in <String>['Add', 'Not now']) {
        final TextStyle style = tester.widget<RichText>(find.descendant(of: find.text(label), matching: find.byType(RichText))).text.style!;
        expect(style.color, theme.colorScheme.inversePrimary, reason: label);
      }
      final Material bar = tester.widget<Material>(
        find.ancestor(of: find.text("Add Lunch to this recipe's courses?"), matching: find.byType(Material)).first,
      );
      expect(bar.color, theme.colorScheme.inverseSurface);
    });
  }
}
