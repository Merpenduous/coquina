// Twin of the Library test in the Kotlin CoursesTest (app/src/test/.../CoursesTest.kt):
// libraryCourseChips_filterByAnySelectedMeal_andCombineWithOtherFilters (5a); checkScreen_courseSelectionIsSaved and
// writeOwnTypeItIn_carriesCoursesIntoTheDraft (5b, the add-recipe screens).
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/add/add_controllers.dart';
import 'package:coquina/features/add/drafts.dart';
import 'package:coquina/features/add/form_fields.dart';
import 'package:coquina/features/search/recipe_search_panel.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  testScreen('libraryCourseChips_filterByAnySelectedMeal_andCombineWithOtherFilters', (WidgetTester tester) async {
    phone(tester);
    // Kotlin's TestRecipeApp container: seeded at start.
    final CloudServices c = await testCloud(tester, seed: true);
    await tester.runAsync(() async {
      await c.data.recipes.save(const Recipe('', 'Fluffy Pancakes', courses: <Course>[Course.breakfast]));
      await c.data.recipes.save(
        const Recipe('', 'Garden Frittata', courses: <Course>[Course.breakfast, Course.lunch], favorite: true),
      );
      await c.data.recipes.save(const Recipe('', 'Beef Chili', courses: <Course>[Course.dinner]));
      await c.data.recipes.save(const Recipe('', 'Plain Toast'));
    });
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Beef Chili');
    // Todd's change (1.0.19): the course chips are in the Filters panel; it stays open while picking.
    await tester.tap(find.byKey(SearchPanelKeys.filters));
    await tester.pumpAndSettle();
    for (final Course course in Course.values) {
      expect(find.byKey(SearchPanelKeys.course(course.label)), findsOneWidget);
    }

    await tester.tap(find.byKey(SearchPanelKeys.course('Breakfast')));
    await waitGone(tester, 'Beef Chili');
    expect(shown('Fluffy Pancakes'), isTrue);
    expect(shown('Garden Frittata'), isTrue);
    expect(shown('Plain Toast'), isFalse);

    // A second meal widens the course filter (either meal) ...
    await tester.tap(find.byKey(SearchPanelKeys.course('Dinner')));
    await waitForText(tester, 'Beef Chili');
    expect(shown('Fluffy Pancakes'), isTrue);
    expect(shown('Plain Toast'), isFalse);

    // ... and other chips still narrow it (AND).
    await tester.tap(find.byKey(const ValueKey<String>('chip-Favorites')));
    await waitGone(tester, 'Beef Chili');
    expect(shown('Fluffy Pancakes'), isFalse);
    expect(shown('Garden Frittata'), isTrue);

    // Lunch alone: only the frittata, which is both breakfast and lunch.
    await tester.tap(find.byKey(const ValueKey<String>('chip-Favorites')));
    await tester.pump();
    await tester.tap(find.byKey(SearchPanelKeys.course('Breakfast')));
    await tester.pump();
    await tester.tap(find.byKey(SearchPanelKeys.course('Dinner')));
    await tester.pump();
    await tester.tap(find.byKey(SearchPanelKeys.course('Lunch')));
    await waitGone(tester, 'Fluffy Pancakes');
    expect(shown('Garden Frittata'), isTrue);
    expect(shown('Beef Chili'), isFalse);
  });

  testScreen('checkScreen_courseSelectionIsSaved', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.importLink('https://example.test/oatmeal-cookies'));
    await waitForText(tester, 'Save to My box');
    Future<void> chip(Course course) async {
      await tester.ensureVisible(find.byKey(courseChipKey(course)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(courseChipKey(course)));
      await tester.pump();
    }

    await chip(Course.snacks);
    await chip(Course.breakfast);
    await chip(Course.lunch);
    await chip(Course.lunch); // and off again
    await tester.tap(find.text('Save to My box'));
    await waitForText(tester, 'Start cooking');
    final Recipe saved = (await tester.runAsync(() => c.data.recipes.all()))!
        .firstWhere((Recipe it) => it.title == 'Oatmeal Chocolate Chip Cookies');
    expect(saved.courses, <Course>[Course.breakfast, Course.snacks]);
  });

  test('writeOwnTypeItIn_carriesCoursesIntoTheDraft', () {
    final WriteOwnController vm = WriteOwnController();
    vm.setTitle('Hummus');
    vm.setIngredients('1 can chickpeas');
    vm.toggleCourse(Course.snacks);
    vm.toggleCourse(Course.lunch);
    vm.submitTyped();
    final String key = vm.state.value.nextKey!;
    expect(DraftStore.get(key)!.recipe.courses, <Course>[Course.lunch, Course.snacks]);
    vm.dispose();
  });
}
