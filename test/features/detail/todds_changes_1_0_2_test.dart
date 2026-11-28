// Todd's changes (1.0.2), the screen half: long-press an ingredient onto the grocery list, take back a star rating,
// sort the recipe box, and meal trains parked off the Groups screen. (Cook mode's are in cooking_mode_test.dart.)
import 'package:coquina/features/common/feature_flags.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/library_sort.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String soup = 'sample-tomato-soup';

void main() {
  Future<CloudServices> show(WidgetTester tester, String start) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: start);
    return c;
  }

  Future<Recipe> soupNow(WidgetTester tester, CloudServices c) async =>
      (await tester.runAsync(() => c.data.recipes.get(soup)))!;

  testScreen('long-pressing an ingredient adds it to the grocery list; a tap still ticks it', (WidgetTester tester) async {
    final CloudServices c = await show(tester, Routes.detail(soup));
    await waitForText(tester, 'ripe tomatoes', substring: true);
    final Finder row = find.byKey(const ValueKey<String>('ing-0'));
    await revealCentered(tester, row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await waitForText(tester, 'Added ripe tomatoes to your list');
    final List<GroceryItem> list = (await tester.runAsync(() => c.data.grocery.all()))!;
    expect(list.length, 1);
    expect(list.single.key, contains('tomato'));
    expect(list.single.amount, const Amount(3.0));
    // Not tagged with the recipe, so the whole recipe can still be added afterwards.
    expect(list.single.sources, isEmpty);
    // A tap ticks it off, as before, and adds nothing.
    await tester.tap(row);
    await tester.pump();
    expect((await tester.runAsync(() => c.data.grocery.all()))!.length, 1);
  });

  testScreen('long-pressing a row further down (kosher salt) adds that one', (WidgetTester tester) async {
    final CloudServices c = await show(tester, Routes.detail(soup));
    await waitForText(tester, 'ripe tomatoes', substring: true);
    final Finder row = find.byKey(const ValueKey<String>('ing-4'));
    await tester.scrollUntilVisible(row, 200,
        scrollable: find.descendant(of: find.byKey(const ValueKey<String>('detail-list')), matching: find.byType(Scrollable)));
    await revealCentered(tester, row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await waitForText(tester, 'Added kosher salt to your list');
    expect((await tester.runAsync(() => c.data.grocery.all()))!.single.name, 'Kosher salt');
  });

  testScreen('a rating can be cleared, with Clear or by tapping the given face again', (WidgetTester tester) async {
    final CloudServices c = await show(tester, Routes.detail(soup));
    await waitForText(tester, 'You: loved it');
    await tester.tap(find.byKey(const ValueKey<String>('clear-rating')));
    await waitForText(tester, 'Tap to rate');
    expect((await soupNow(tester, c)).rating, isNull);
    expect(find.byKey(const ValueKey<String>('clear-rating')), findsNothing);

    await tester.tap(find.bySemanticsLabel('3 of 5, it was OK').first);
    await waitForText(tester, 'You: it was OK');
    expect((await soupNow(tester, c)).rating, 3);
    await tester.tap(find.bySemanticsLabel('3 of 5, it was OK').first);
    await waitForText(tester, 'Tap to rate');
    expect((await soupNow(tester, c)).rating, isNull);
  });

  testScreen('the recipe box sorts A-Z, by stars or by cook time, and remembers it', (WidgetTester tester) async {
    final CloudServices c = await show(tester, Routes.library);
    await waitForText(tester, 'Roasted Tomato Basil Soup');
    expect(find.text('Sort'), findsOneWidget, reason: 'the default is unchanged (recently changed first)');

    bool before(String a, String b) {
      final Rect ra = tester.getRect(find.text(a).first);
      final Rect rb = tester.getRect(find.text(b).first);
      return ra.top < rb.top - 1 || ((ra.top - rb.top).abs() <= 1 && ra.left < rb.left);
    }

    // 1.0.39: the filter row scrolls sideways (Favorites, Ease, Time and Protein come first).
    await tester.ensureVisible(find.byKey(const ValueKey<String>('library-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('library-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('sort-az')));
    await waitForText(tester, 'A–Z');
    await tester.pumpAndSettle();
    expect(before('Brown Butter Banana Bread', 'Roasted Tomato Basil Soup'), isTrue);
    expect(before('Roasted Tomato Basil Soup', 'Weekend Shakshuka'), isTrue);
    expect(await tester.runAsync(() => c.data.settings.librarySort.first), LibrarySort.alphabetical);

    await tester.ensureVisible(find.byKey(const ValueKey<String>('library-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('library-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('sort-stars')));
    await waitForText(tester, 'Stars');
    await tester.pumpAndSettle();
    // Shakshuka has 4 stars, the other two 5.
    expect(before('Roasted Tomato Basil Soup', 'Weekend Shakshuka'), isTrue);
    expect(before('Brown Butter Banana Bread', 'Weekend Shakshuka'), isTrue);
    expect(await tester.runAsync(() => c.data.settings.librarySort.first), LibrarySort.stars);
  });

  testScreen('the box opens in the remembered order', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await tester.runAsync(() => c.data.settings.setLibrarySort(LibrarySort.cookTime));
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Time');
  });

  // Parked in 1.0.2, back in 1.0.33 (Todd, 2026-11-27: "a sign-up calendar where people pick a day to bring someone a
  // meal"): the Groups screen offers them again.
  testScreen('meal trains are back (1.0.33): the Groups screen offers them', (WidgetTester tester) async {
    expect(kMealTrainsEnabled, isTrue);
    await show(tester, Routes.groups);
    await waitForText(tester, 'Groups need you to sign in', substring: true, ignoreCase: true);
    await waitForText(tester, 'Meal trains', substring: true, ignoreCase: true);
  });
}
