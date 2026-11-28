// Twins of the Kotlin PlanPickerTest (app/src/test/.../PlanPickerTest.kt), 14 tests, same names, inputs and
// expectations. 5a: the recipe-box search panel ones (recipesPanelStaysPut_andTheGridKeepsItsPlace,
// smallScreen_panelAtMost40Percent, largeFont_ticksCollapse_andStillWork, panelLayoutSteps,
// searchInMenu_staysOpenWhenTheRoomChanges). 5c: double tap a date, the add-meal picker, fill my week and
// pickerPanelRoom_doesNotMoveWhenTheKeyboardOpens. Two record goldens, as Kotlin records 40-library-pinned and
// 41-library-short-large-font.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:coquina/features/library/library_screen.dart';
import 'package:coquina/features/plan/plan_controller.dart';
import 'package:coquina/features/plan/plan_screen.dart';
import 'package:coquina/features/search/filters_panel.dart';
import 'package:coquina/features/search/recipe_search_panel.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<CloudServices> manyRecipes(WidgetTester tester) async {
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[
          for (int i = 0; i < 40; i++)
            Recipe('m$i', 'Meal ${i.toString().padLeft(2, '0')}', tags: <String>['Tag ${i % 6}']),
        ]));
    return c;
  }

  bool shownSub(String text) => shown(text, substring: true);

  double panelShareOfScreen(WidgetTester tester) =>
      tester.getSize(find.byKey(SearchPanelKeys.panel)).height / tester.getSize(find.byType(MaterialApp)).height;

  bool displayed(Finder f) => f.hitTestable().evaluate().isNotEmpty;

  // Todd's change (1.0.19): the filter chips moved into the Filters panel; these open and close it.
  Future<void> openFilters(WidgetTester tester) async {
    await tester.tap(find.byKey(SearchPanelKeys.filters));
    await tester.pumpAndSettle();
    expect(find.byKey(FiltersPanelKeys.panel), findsOneWidget);
  }

  Future<void> closeFilters(WidgetTester tester) async {
    await tester.tap(find.byKey(FiltersPanelKeys.close));
    await tester.pumpAndSettle();
  }

  testScreen('recipesPanelStaysPut_andTheGridKeepsItsPlace', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await manyRecipes(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitUntil(tester, () => shownSub('Meal 0'), what: 'Meal 0');
    expect(displayed(find.byKey(SearchPanelKeys.tick(SearchField.name))), isTrue);
    final ScrollableState grid = tester.state<ScrollableState>(
      find.descendant(of: find.byKey(LibraryKeys.grid), matching: find.byType(Scrollable)),
    );
    // Kotlin performScrollToIndex(30): item 30 (Meal 29, in the row of Meals 28 and 29) at the top of the grid. Rows
    // here hold two cards: padding 8, the header row 48, then rows of card height + 14.
    final double rowH = tester.getSize(find.byKey(const ValueKey<String>('row-m0'))).height;
    grid.position.jumpTo(8 + 48 + 14 + 14 * (rowH + 14));
    await tester.pump();
    expect(displayed(find.byType(TextField)), isTrue);
    expect(displayed(find.byKey(SearchPanelKeys.filters)), isTrue);
    await shot(tester, '40-library-pinned');
    List<String> titles() => <String>[
          for (int i = 0; i < 40; i++)
            if (displayed(find.text('Meal ${i.toString().padLeft(2, '0')}'))) 'Meal ${i.toString().padLeft(2, '0')}',
        ];
    final List<String> before = titles();
    // Another tab and back: same place.
    await tester.tap(find.text('Plan'));
    await waitUntil(tester, () => shownSub('Add a meal'), what: 'Add a meal');
    await tester.tap(find.text('Recipes'));
    await waitUntil(tester, () => find.byKey(LibraryKeys.grid).evaluate().isNotEmpty && _same(titles(), before),
        what: 'back');
    // A filter starts at the top.
    await openFilters(tester);
    await tester.tap(find.byKey(FiltersPanelKeys.tag('Tag 0')));
    await tester.pump();
    await closeFilters(tester);
    await waitUntil(
      tester,
      () => (tester.widget<CustomScrollView>(find.byKey(LibraryKeys.grid)).controller?.offset ?? 0) == 0 && textOnScreen('Meal', substring: true).evaluate().length <= 7,
      what: 'top',
    );
    expect(displayed(find.byKey(SearchPanelKeys.panel)), isTrue);
  });

  testScreen('smallScreen_panelAtMost40Percent', (WidgetTester tester) async {
    phone(tester, height: 640);
    final CloudServices c = await manyRecipes(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitUntil(tester, () => shownSub('Meal'), what: 'Meal');
    expect(panelShareOfScreen(tester) <= 0.4, isTrue, reason: '${panelShareOfScreen(tester)}');
  });

  // Todd's change (1.0.19): with one filter row instead of two, the ticks still fit at 520 high, so the twin runs on
  // a shorter screen (Kotlin: 520).
  testScreen('largeFont_ticksCollapse_andStillWork', (WidgetTester tester) async {
    phone(tester, height: 460, textScale: 2);
    final CloudServices c = await manyRecipes(tester);
    await pumpApp(tester, c, start: Routes.library);
    await waitUntil(tester, () => shownSub('Meal'), what: 'Meal');
    await waitUntil(tester, () => find.byKey(SearchPanelKeys.searchIn).evaluate().isNotEmpty, what: 'collapsed');
    await shot(tester, '41-library-short-large-font');
    expect(find.byKey(SearchPanelKeys.tick(SearchField.name)), findsNothing);
    expect(panelShareOfScreen(tester) <= 0.4, isTrue, reason: '${panelShareOfScreen(tester)}');
    await tester.tap(find.byKey(SearchPanelKeys.searchIn));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meal name'));
    await waitForText(tester, 'Search: Meal name');
  });

  // Todd's change (1.0.19): one filter row (the Filters button), so Kotlin's ONE_ROW step is gone.
  test('panelLayoutSteps', () {
    expect(panelLayout(140, 48, 44, 48), PanelLayout.full);
    expect(panelLayout(139, 48, 44, 48), PanelLayout.noTicks);
    expect(panelLayout(96, 48, 44, 48), PanelLayout.noTicks);
    expect(panelLayout(95, 48, 44, 48), PanelLayout.beside);
  });

  testScreen('searchInMenu_staysOpenWhenTheRoomChanges', (WidgetTester tester) async {
    phone(tester, height: 520);
    final CloudServices c = await testCloud(tester);
    double max = 100;
    late StateSetter setMax;
    final TextEditingController text = TextEditingController();
    addTearDown(text.dispose);
    await pumpScreen(
      tester,
      c,
      Material(
        child: StatefulBuilder(
          builder: (BuildContext context, StateSetter set) {
            setMax = set;
            return Align(
              alignment: Alignment.topCenter,
              child: RecipeSearchPanel(
                result: const RecipeSearchResult(),
                controller: text,
                onSearchText: (_) {},
                onToggle: (_) {},
                onToggleField: (_) {},
                maxHeight: max,
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SearchPanelKeys.searchIn));
    await tester.pumpAndSettle();
    expect(find.text('Meal name'), findsOneWidget);
    setMax(() => max = 400); // the keyboard went away
    await tester.pumpAndSettle();
    expect(find.byKey(SearchPanelKeys.searchIn), findsOneWidget);
    expect(find.text('Meal name'), findsOneWidget);
    expect(find.byKey(SearchPanelKeys.tick(SearchField.name)), findsNothing);
  });

  // ---- 5c: the Plan's add-meal picker and fill my week ----

  final LocalDate monday = startOfWeek(LocalDate.now());
  final LocalDate nextMonday = monday.plusDays(7);
  String name(LocalDate d) => d.dayOfWeek.fullName;

  Future<List<PlanEntry>> entries(WidgetTester tester, CloudServices c) async =>
      (await tester.runAsync(() => c.data.plan.range(longMinValue, longMaxValue)))!;

  Finder dateCell() => find.bySemanticsLabel(RegExp('^${name(monday)} ${monday.dayOfMonth}(, today)?\$'));

  Future<void> doubleTap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<CloudServices> showPlan(WidgetTester tester, List<Recipe> recipes) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    if (recipes.isNotEmpty) await tester.runAsync(() => c.data.recipes.saveAll(recipes));
    await pumpApp(tester, c, start: Routes.plan);
    await waitUntil(tester, () => shownSub('Add a meal'), what: 'Add a meal');
    return c;
  }

  List<Recipe> mealRecipes() => <Recipe>[
        for (int i = 0; i < 40; i++)
          Recipe('m$i', 'Meal ${i.toString().padLeft(2, '0')}', tags: <String>['Tag ${i % 6}']),
      ];

  Future<void> until(WidgetTester tester, String what, bool Function() check) => waitUntil(tester, check, what: what);

  testScreen('doubleTapOnADateOpensThePicker_aSingleTapDoesNot', (WidgetTester tester) async {
    final CloudServices c = await showPlan(tester, <Recipe>[
      const Recipe('a', 'Tomato Soup', courses: <Course>[Course.dinner]),
    ]);
    await tester.tap(dateCell());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shownSub('ADD TO ${name(monday).toUpperCase()}'), isFalse);
    await doubleTap(tester, dateCell());
    await until(tester, 'Tomato Soup', () => shownSub('Tomato Soup'));
    await tester.tap(find.text('Tomato Soup').last);
    await tester.pumpAndSettle();
    await until(tester, 'Which meal?', () => shownSub('Which meal?'));
    await tester.tap(find.text('Add to ${name(monday)}'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.plan.range(longMinValue, longMaxValue)).length == 1,
        what: 'saved');
    expect((await entries(tester, c)).single.epochDay, monday.toEpochDay());
  });

  testScreen('talkBackHasAnAddAMealAction', (WidgetTester tester) async {
    await showPlan(tester, const <Recipe>[]);
    final SemanticsNode node = tester.getSemantics(dateCell());
    final List<int> actions = node.getSemanticsData().customSemanticsActionIds ?? const <int>[];
    expect(actions.length, 1);
    expect(CustomSemanticsAction.getAction(actions.single)!.label, 'Add a meal');
    node.owner!.performAction(node.id, SemanticsAction.customAction, actions.single);
    await tester.pumpAndSettle();
    await until(tester, 'picker', () => find.byKey(PlanKeys.pickerList).evaluate().isNotEmpty);
  });

  testScreen('pickerHasTheBoxsSearchTicksAndFilters', (WidgetTester tester) async {
    await showPlan(tester, <Recipe>[
      const Recipe('a', 'Beef Stew',
          courses: <Course>[Course.dinner], favorite: true, ingredients: <Ingredient>[Ingredient('1 onion', name: 'onion')]),
      const Recipe('b', 'Onion Pie', courses: <Course>[Course.lunch], tags: <String>['Winter']),
      const Recipe('c', 'Pancakes', courses: <Course>[Course.breakfast], notes: 'no onion here'),
    ]);
    await doubleTap(tester, dateCell());
    await until(tester, 'Pancakes', () => shownSub('Pancakes'));
    await openFilters(tester);
    for (final Course course in Course.values) {
      expect(find.byKey(SearchPanelKeys.course(course.label)), findsOneWidget);
    }
    for (final String it in <String>['Winter', 'Under 30']) {
      expect(find.text(it), findsOneWidget);
    }
    // 1.0.39: Favorites is in the panel and on the main row behind it.
    expect(find.text('Favorites'), findsNWidgets(2));
    await tester.tap(find.byKey(SearchPanelKeys.course('Lunch')));
    await closeFilters(tester);
    await until(tester, 'lunch only', () => shownSub('Onion Pie') && !shownSub('Beef Stew') && !shownSub('Pancakes'));
    // The picked course shows beside the Filters button; a tap there takes it off.
    expect(shownSub('Filters · 1'), isTrue);
    await tester.ensureVisible(find.byKey(SearchPanelKeys.active(RecipeFilter.byCourse(Course.lunch))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SearchPanelKeys.active(RecipeFilter.byCourse(Course.lunch))));
    await tester.enterText(find.byType(TextField), 'ONÍON');
    await until(tester, 'everything', () => shownSub('Onion Pie') && shownSub('Beef Stew') && shownSub('Pancakes'));
    await tester.tap(find.byKey(SearchPanelKeys.tick(SearchField.ingredients)));
    await until(tester, 'ingredients', () => shownSub('Beef Stew') && !shownSub('Onion Pie') && !shownSub('Pancakes'));
    await tester.tap(find.byKey(SearchPanelKeys.tick(SearchField.name)));
    await until(tester, 'both', () => shownSub('Beef Stew') && shownSub('Onion Pie') && !shownSub('Pancakes'));
    await tester.enterText(find.byType(TextField), 'zzz');
    await until(tester, 'no match', () => shownSub('No recipes match "zzz".'));
    await tester.tap(find.text('Clear search'));
    await until(tester, 'Pancakes', () => shownSub('Pancakes'));
  });

  testScreen('pickerPanelStaysPut', (WidgetTester tester) async {
    await showPlan(tester, mealRecipes());
    await doubleTap(tester, dateCell());
    await until(tester, 'Meal 00', () => shownSub('Meal 00'));
    // Kotlin performScrollToIndex(38): Leftovers, Just a note and the line come first, so item 38 is Meal 35.
    await tester.scrollUntilVisible(
      find.text('Meal 36'),
      300,
      scrollable: find.descendant(of: find.byKey(PlanKeys.pickerList), matching: find.byType(Scrollable)),
    );
    await tester.pumpAndSettle();
    await until(tester, 'scrolled', () => shownSub('Meal 36') && !shownSub('Meal 00'));
    expect(displayed(find.byKey(SearchPanelKeys.panel)), isTrue);
    expect(displayed(find.byKey(SearchPanelKeys.filters)), isTrue);
  });

  Future<void> openFill(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Next week'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const ValueKey<String>('actions')), 200);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fill my week'));
    await tester.pumpAndSettle();
    await until(tester, 'Show dinners', () => shownSub('Show dinners'));
  }

  // Todd's change (1.0.7): a slider from all new to all favorites replaced Kotlin's two options ("Recent favorites" /
  // "Something new"); the twins slide it to the matching end, then tap Show dinners.
  Future<void> mix(WidgetTester tester, {required bool favorites}) async {
    final Finder slider = find.byKey(const ValueKey<String>('fill-mix'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final Rect r = tester.getRect(slider);
    await tester.tapAt(Offset(favorites ? r.right - 4 : r.left + 4, r.center.dy));
    await tester.pumpAndSettle();
    await until(tester, 'label', () => shownSub(favorites ? 'favorite' : 'new'));
    await tester.ensureVisible(find.text('Show dinners'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show dinners'));
  }

  testScreen('fillMyWeek_previewSwapRemoveSaveUndo', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[
          for (int i = 0; i < 9; i++) Recipe('f$i', 'Fave $i', favorite: true),
          const Recipe('n', 'Never tried'),
        ]));
    await tester.runAsync(() => c.data.plan.upsert(
          PlanEntry('mine', nextMonday.toEpochDay(), PlanKind.note, 'Pizza night', course: MealSlot.dinner),
        ));
    await pumpApp(tester, c, start: Routes.plan);
    await until(tester, 'Add a meal', () => shownSub('Add a meal'));
    await openFill(tester);
    await until(tester, '6 empty nights', () => shownSub('6 empty nights'));
    await mix(tester, favorites: true);
    await tester.pump();
    await until(tester, 'Add to plan', () => shownSub('Add to plan'));
    await tester.pumpAndSettle();
    expect(shownSub('Never tried'), isFalse);
    expect((await entries(tester, c)).length, 1, reason: 'nothing saved by the preview');
    final String tuesday = name(nextMonday.plusDays(1));
    await tester.tap(find.bySemanticsLabel("Swap $tuesday's dinner"));
    await tester.pump();
    final String wednesday = name(nextMonday.plusDays(2));
    await tester.tap(find.bySemanticsLabel('Leave $wednesday empty'));
    await tester.pump();
    await until(tester, 'removed', () => find.bySemanticsLabel('Leave $wednesday empty').evaluate().isEmpty);
    await tester.tap(find.text('Add to plan'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.plan.range(longMinValue, longMaxValue)).length == 6,
        what: 'saved');
    final List<PlanEntry> added = (await entries(tester, c)).where((PlanEntry it) => it.id != 'mine').toList();
    expect(added.map((PlanEntry it) => it.recipeId).toSet().length, 5);
    expect(added.map((PlanEntry it) => it.epochDay - nextMonday.toEpochDay()).toList()..sort(), <int>[1, 3, 4, 5, 6]);
    expect(added.every((PlanEntry it) => it.course == MealSlot.dinner), isTrue);
    await until(tester, 'Filled 5 nights.', () => shownSub('Filled 5 nights.'));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await waitUntilAsync(
      tester,
      () async => _same(
        (await c.data.plan.range(longMinValue, longMaxValue)).map((PlanEntry it) => it.id).toList(),
        <String>['mine'],
      ),
      what: 'undone',
    );
  });

  // Todd's change (1.0.12): course chips. Breakfast on as well: counts follow, picks match the course, it's remembered.
  testScreen('fillMyWeek_courseChips_fillBreakfastToo_andAreRemembered', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[
          for (int i = 0; i < 8; i++) Recipe('b$i', 'Oats $i', courses: const <Course>[Course.breakfast]),
          for (int i = 0; i < 8; i++) Recipe('d$i', 'Stew $i', courses: const <Course>[Course.dinner]),
        ]));
    await pumpApp(tester, c, start: Routes.plan);
    await until(tester, 'Add a meal', () => shownSub('Add a meal'));
    await openFill(tester);
    await until(tester, '7 empty nights', () => shownSub('7 empty nights'));
    final Finder breakfast = find.byKey(const ValueKey<String>('fill-slot-BREAKFAST'));
    await tester.ensureVisible(breakfast);
    await tester.pumpAndSettle();
    await tester.tap(breakfast);
    await tester.pumpAndSettle();
    await until(tester, '14 empty meals', () => shownSub('Fills 14 empty meals'));
    expect(await tester.runAsync(() => c.data.settings.fillSlots.first), <MealSlot>{MealSlot.breakfast, MealSlot.dinner});
    await tester.ensureVisible(find.text('Show meals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show meals'));
    await tester.pump();
    await until(tester, 'Add to plan', () => shownSub('Add to plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to plan'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.plan.range(longMinValue, longMaxValue)).length == 14,
        what: 'saved');
    final List<PlanEntry> added = await entries(tester, c);
    final List<PlanEntry> breakfasts = added.where((PlanEntry e) => e.course == MealSlot.breakfast).toList();
    expect(breakfasts.length, 7);
    expect(breakfasts.every((PlanEntry e) => e.recipeId!.startsWith('b')), isTrue);
    expect(added.where((PlanEntry e) => e.course == MealSlot.dinner).every((PlanEntry e) => e.recipeId!.startsWith('d')),
        isTrue);
  });

  // Todd's change (1.0.20): "Mixed". The switch is remembered and the preview keeps proteins apart day to day.
  testScreen('fillMyWeek_mixed_isRemembered_andSpreadsProteins', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    const List<String> meats = <String>['Chicken', 'Beef', 'Pork', 'Salmon'];
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[
          for (int i = 0; i < 12; i++)
            Recipe('m$i', '${meats[i % 4]} supper $i', courses: const <Course>[Course.dinner], favorite: i.isEven),
        ]));
    expect(await tester.runAsync(() => c.data.settings.fillMixed.first), isFalse);
    await pumpApp(tester, c, start: Routes.plan);
    await until(tester, 'Add a meal', () => shownSub('Add a meal'));
    await openFill(tester);
    await until(tester, '7 empty nights', () => shownSub('7 empty nights'));
    final Finder mixed = find.byKey(const ValueKey<String>('fill-mixed'));
    await tester.ensureVisible(mixed);
    await tester.pumpAndSettle();
    await tester.tap(mixed);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => c.data.settings.fillMixed.first), isTrue);
    expect(tester.widget<SwitchListTile>(mixed).value, isTrue);
    await tester.ensureVisible(find.text('Show dinners'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show dinners'));
    await tester.pump();
    await until(tester, 'Add to plan', () => shownSub('Add to plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to plan'));
    await tester.pumpAndSettle();
    await waitUntilAsync(tester, () async => (await c.data.plan.range(longMinValue, longMaxValue)).length == 7,
        what: 'saved');
    final List<PlanEntry> added = (await entries(tester, c))..sort((PlanEntry a, PlanEntry b) => a.epochDay.compareTo(b.epochDay));
    for (int i = 1; i < added.length; i++) {
      expect(added[i].title.split(' ').first, isNot(added[i - 1].title.split(' ').first), reason: '${added[i - 1].title} then ${added[i].title}');
    }
  });

  testScreen('fillMyWeek_saysWhenThereIsTooLittle', (WidgetTester tester) async {
    final CloudServices c = await showPlan(tester, <Recipe>[const Recipe('n', 'Never tried')]);
    await openFill(tester);
    await mix(tester, favorites: true);
    await tester.pump();
    // All favorites with none: the one new recipe fills in (the slider mixes; Kotlin's option said "none").
    await until(tester, 'only 1', () => shownSub('Only 1 recipe fits, so 6 nights stay empty.'));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    await mix(tester, favorites: false);
    await tester.pump();
    await until(tester, 'only 1', () => shownSub('Only 1 recipe fits, so 6 nights stay empty.'));
    expect(shownSub('Never tried'), isTrue);
    expect(await entries(tester, c), isEmpty);
  });

  testScreen('picker_recipesComeFirstWhileSearching', (WidgetTester tester) async {
    await showPlan(tester, mealRecipes());
    await doubleTap(tester, dateCell());
    await until(tester, 'Meal 00', () => shownSub('Meal 00'));
    double top(String text) => tester.getTopLeft(find.text(text).last).dy;
    expect(top('Leftovers') < top('Meal 00'), isTrue);
    await tester.enterText(find.byType(TextField), 'meal 07');
    await until(tester, 'filtered', () => !shownSub('Meal 00') && shownSub('Meal 07'));
    expect(top('Meal 07') < top('Leftovers'), isTrue);
    expect(find.text('Just a note'), findsOneWidget);
  });

  testScreen('picker_afterARotation_theFieldAndTheListAgree', (WidgetTester tester) async {
    final CloudServices c = await showPlan(tester, mealRecipes());
    await doubleTap(tester, dateCell());
    await until(tester, 'Meal 00', () => shownSub('Meal 00'));
    await tester.enterText(find.byType(TextField), 'meal 07');
    await until(tester, 'filtered', () => !shownSub('Meal 00'));
    // Kotlin StateRestorationTester: the activity is recreated. Here the app is built again on the same data.
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpApp(tester, c, start: Routes.plan);
    await until(tester, 'Add a meal', () => shownSub('Add a meal'));
    await doubleTap(tester, dateCell());
    await until(tester, 'Meal 00', () => shownSub('Meal 00'));
    await until(tester, 'Search recipes', () => shownSub('Search recipes'));
  });

  test('pickerPanelRoom_doesNotMoveWhenTheKeyboardOpens', () {
    int room(int now, int tallest) => pickerPanelRoom(now.toDouble(), tallest.toDouble(), 40).toInt();
    PanelLayout layout(int room) => panelLayout(room.toDouble(), 48, 44, 48);
    // 360x780 and 411x891: the same layout with the keyboard up; 360x640: the field keeps its full width.
    expect(layout(room(700, 700)), PanelLayout.full);
    expect(layout(room(405, 700)), PanelLayout.full);
    expect(layout(room(497, 810)), PanelLayout.full);
    expect(layout(room(295, 560)), PanelLayout.noTicks);
    expect(room(405, 700) <= 405 * 0.6, isTrue);
  });
}

bool _same(List<String> a, List<String> b) => a.length == b.length && <bool>[
      for (int i = 0; i < a.length; i++) a[i] == b[i],
    ].every((bool x) => x);
