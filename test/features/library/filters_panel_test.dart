// Todd's change (1.0.19): "Slide out for filters rather than a ton of buttons. Make high level course, diet,
// ingredient". One Filters button opens a panel from the right with Course, Diet and Ingredient; the picks are
// remembered; a recipe page can tag a diet.
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:coquina/features/search/filters_panel.dart';
import 'package:coquina/features/search/recipe_search_panel.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  Ingredient ing(String name) => Ingredient('1 $name', name: name);

  final List<Recipe> recipes = <Recipe>[
    Recipe('p', 'Fluffy Pancakes',
        courses: const <Course>[Course.breakfast],
        tags: const <String>['gluten free'],
        ingredients: <Ingredient>[ing('Large Eggs'), ing('milk')]),
    Recipe('s', 'Tomato Salad',
        courses: const <Course>[Course.lunch],
        tags: const <String>['Vegan', 'Gluten-Free'],
        ingredients: <Ingredient>[ing('ripe tomatoes'), ing('olive oil')]),
    Recipe('c', 'Beef Chili', courses: const <Course>[Course.dinner], ingredients: <Ingredient>[ing('beef'), ing('egg')]),
    const Recipe('t', 'Plain Toast'),
  ];

  Future<CloudServices> showBox(WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.saveAll(recipes));
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Plain Toast');
    return c;
  }

  Future<void> openFilters(WidgetTester tester) async {
    await tester.tap(find.byKey(SearchPanelKeys.filters));
    await tester.pumpAndSettle();
    expect(find.byKey(FiltersPanelKeys.panel), findsOneWidget);
  }

  Future<void> tapInPanel(WidgetTester tester, Key key) async {
    final Finder f = find.byKey(key);
    // The panel's list builds only what is near the screen.
    await tester.scrollUntilVisible(f, 120,
        scrollable: find.descendant(of: find.byKey(FiltersPanelKeys.panel), matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pump();
  }

  Future<void> closeFilters(WidgetTester tester) async {
    await tester.tap(find.byKey(FiltersPanelKeys.close));
    await tester.pumpAndSettle();
  }

  bool showsOnly(List<String> titles) =>
      <String>['Fluffy Pancakes', 'Tomato Salad', 'Beef Chili', 'Plain Toast']
          .every((String t) => shown(t) == titles.contains(t));

  testScreen('one Filters button opens the panel; course, diet and ingredient filter the box; Clear all',
      (WidgetTester tester) async {
    await showBox(tester);
    // No rows of chips under the search field any more: one button.
    expect(find.byKey(SearchPanelKeys.course('Lunch')), findsNothing);
    expect(shown('Filters'), isTrue);
    await openFilters(tester);
    for (final String s in <String>['SHOW ONLY', 'COURSE', 'LIFESTYLE', 'INGREDIENT']) {
      expect(shown(s), isTrue, reason: s);
    }
    expect(shown("Matches recipes you've tagged"), isTrue);

    // Course: breakfast or lunch.
    await tapInPanel(tester, SearchPanelKeys.course('Breakfast'));
    await tapInPanel(tester, SearchPanelKeys.course('Lunch'));
    await waitUntil(tester, () => showsOnly(<String>['Fluffy Pancakes', 'Tomato Salad']), what: 'two courses');
    await waitForText(tester, 'Show 2 recipes');

    // And a diet: only what is tagged with it (both are tagged gluten-free, in two spellings).
    await tapInPanel(tester, FiltersPanelKeys.diet('Gluten-free'));
    await waitForText(tester, 'Show 2 recipes');
    await tapInPanel(tester, FiltersPanelKeys.diet('Vegan'));
    await waitUntil(tester, () => showsOnly(<String>['Fluffy Pancakes', 'Tomato Salad']), what: 'either diet');
    await tapInPanel(tester, FiltersPanelKeys.diet('Gluten-free'));
    await waitUntil(tester, () => showsOnly(<String>['Tomato Salad']), what: 'vegan');
    await tapInPanel(tester, FiltersPanelKeys.diet('Vegan'));

    // And an ingredient, found with the panel's own search box ("Large Eggs" counts as egg).
    await tester.enterText(find.byKey(FiltersPanelKeys.ingredientSearch), 'EGG');
    await tester.pump();
    expect(find.byKey(FiltersPanelKeys.ingredient('tomato')), findsNothing);
    await tapInPanel(tester, FiltersPanelKeys.ingredient('egg'));
    await waitUntil(tester, () => showsOnly(<String>['Fluffy Pancakes']), what: 'breakfast or lunch, with egg');
    await waitForText(tester, 'Show 1 recipe');

    await closeFilters(tester);
    expect(find.byKey(FiltersPanelKeys.panel), findsNothing);
    await waitForText(tester, 'Filters · 3');
    expect(find.byKey(SearchPanelKeys.active(const RecipeFilter.ingredient('egg'))), findsOneWidget);

    await openFilters(tester);
    await tapInPanel(tester, FiltersPanelKeys.clearAll);
    await waitUntil(tester, () => showsOnly(<String>['Fluffy Pancakes', 'Tomato Salad', 'Beef Chili', 'Plain Toast']),
        what: 'everything');
    expect(find.byKey(FiltersPanelKeys.clearAll), findsNothing);
    await tester.tap(find.byKey(FiltersPanelKeys.show));
    await tester.pumpAndSettle();
    await waitForText(tester, 'Filters');
    expect(shown('Filters · 3'), isFalse);
  });

  testScreen('the picks are remembered when the box opens again', (WidgetTester tester) async {
    final CloudServices c = await showBox(tester);
    await openFilters(tester);
    await tapInPanel(tester, SearchPanelKeys.course('Dinner'));
    await tapInPanel(tester, const ValueKey<String>('chip-Favorites'));
    await tapInPanel(tester, const ValueKey<String>('chip-Favorites'));
    await tapInPanel(tester, FiltersPanelKeys.ingredient('beef'));
    await closeFilters(tester);
    await waitUntil(tester, () => showsOnly(<String>['Beef Chili']), what: 'dinner with beef');
    expect(await tester.runAsync(() => c.data.settings.libraryFilters.first),
        <RecipeFilter>{RecipeFilter.byCourse(Course.dinner), const RecipeFilter.ingredient('beef')});

    // The app again, on the same phone.
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Filters · 2');
    await waitUntil(tester, () => showsOnly(<String>['Beef Chili']), what: 'still dinner with beef');

    // A tap on a picked one beside the button takes it off, and that is remembered too.
    await tester.ensureVisible(find.byKey(SearchPanelKeys.active(RecipeFilter.byCourse(Course.dinner))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SearchPanelKeys.active(RecipeFilter.byCourse(Course.dinner))));
    await waitForText(tester, 'Filters · 1');
    await waitUntilAsync(
      tester,
      () async => (await c.data.settings.libraryFilters.first).length == 1,
      what: 'saved',
    );
  });

  testScreen('a recipe page tags a diet in its own tags, and the Diet filter then finds it', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.saveAll(recipes));
    await pumpApp(tester, c, start: Routes.detail('c'));
    await waitForText(tester, 'Beef Chili');
    final Finder dairy = find.byKey(const ValueKey<String>('detail-diet-dairyfree'));
    await tester.scrollUntilVisible(dairy, 200,
        scrollable: find.descendant(of: find.byKey(const ValueKey<String>('detail-list')), matching: find.byType(Scrollable)));
    await tester.pumpAndSettle();
    expect(shown('LIFESTYLE'), isTrue);
    await tester.tap(dairy);
    await waitUntilAsync(tester, () async => (await c.data.recipes.get('c'))!.tags.contains('Dairy-free'), what: 'tagged');
    expect((await tester.runAsync(() => c.data.recipes.get('c')))!.tags, <String>['Dairy-free']);

    // Off again: every spelling goes, the other tags stay.
    await tester.runAsync(() => c.data.recipes.update('c', (Recipe r) => r.copyWith(tags: <String>['Spicy', 'dairy free'])));
    await tester.pumpAndSettle();
    await tester.tap(dairy);
    await waitUntilAsync(tester, () async => (await c.data.recipes.get('c'))!.tags.length == 1, what: 'untagged');
    expect((await tester.runAsync(() => c.data.recipes.get('c')))!.tags, <String>['Spicy']);
    await tester.tap(dairy);
    await waitUntilAsync(tester, () async => (await c.data.recipes.get('c'))!.tags.length == 2, what: 'tagged again');

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Plain Toast');
    await openFilters(tester);
    await tapInPanel(tester, FiltersPanelKeys.diet('Dairy-free'));
    await waitUntil(tester, () => showsOnly(<String>['Beef Chili']), what: 'dairy-free');
  });
}
