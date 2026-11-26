// Twin of the Kotlin CookingModeTest (app/src/test/.../CookingModeTest.kt): one-tap timers with +1/+5 min, the
// "You made it!" last page, and the big-type step drawer. Every Kotlin @Test has a same-name test with the same inputs
// and expectations. Todd's change 2 (timers only at the bottom) moves the step's own timer row from under the step
// text to the bottom, above Back / Next step; the two timer tests still find "Add 1/5 minute(s) to the roast timer"
// and "Start the roast timer" there, so their expectations are unchanged (see the comments in each).
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/cooking/cooking_screen.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/goldens.dart';
import '../support/harness.dart';

const String soup = 'sample-tomato-soup';

/// Kotlin `performFirstLinkClick()` on the text node containing [text].
void tapFirstLink(WidgetTester tester, String text) {
  final Text t = tester.widget<Text>(textOnScreen(text, substring: true).first);
  GestureRecognizer? link;
  t.textSpan!.visitChildren((InlineSpan s) {
    // Todd's change (1.0.18): written-in amounts now carry a long-press recognizer; a link is a tap one.
    if (s is TextSpan && s.recognizer is TapGestureRecognizer) {
      link = s.recognizer;
      return false;
    }
    return true;
  });
  (link! as TapGestureRecognizer).onTap!();
}

/// The name row of the running timer [id] (Todd's change 1.0.2: name on its own row, countdown below).
Finder chipName(String id, String name) =>
    find.descendant(of: find.byKey(ValueKey<String>('timer-$id')), matching: find.text(name));

Future<void> tapLabel(WidgetTester tester, String label) async {
  await tester.tap(find.bySemanticsLabel(label).first);
  await tester.pump();
}

void main() {
  setUpAll(loadAppFonts);

  late TimerManager timers;
  setUp(() => timers = testTimers());

  Future<CloudServices> show(WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.cooking(soup), timers: timers);
    return c;
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Next step'));
    await tester.pump();
  }

  test('pagerHasOneExtraPageForMadeIt', () {
    expect(cookingPageCount(5), 6);
    expect(cookingPageCount(0), 2);
  });

  testScreen('tapOnTimePhraseStartsAtOnce_secondTapDoesNotDuplicate_plusFiveExtends', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await next(tester);
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    tapFirstLink(tester, 'Roast for 35 minutes');
    await waitUntil(tester, () => timers.timers.value.length == 1, what: 'one timer');
    // No confirmation dialog: it is simply running.
    expect(shown('Start a timer', substring: true), isFalse);
    final KitchenTimer first = timers.timers.value.single;
    expect(first.totalSeconds, 35 * 60);

    tapFirstLink(tester, 'Roast for 35 minutes');
    await tester.pump();
    expect(timers.timers.value.length, 1);
    expect(timers.timers.value.single.id, first.id);

    // +5 min while running pushes the end out. Kotlin tapped the first of two (the step's own row and the chip);
    // with Todd's change 2 the running timer is only in the chip at the bottom.
    await tapLabel(tester, 'Add 5 minutes to the roast timer');
    expect(timers.timers.value.single.endsAtMillis, first.endsAtMillis + 5 * 60000);

    // A tap on the chip never cancels: it opens a menu. Todd's change (1.0.2): the chip's name is on its own row
    // ("Roast", where Kotlin's pill read "Roast · 34:59"), so the tap goes to that name.
    await tester.tap(chipName(first.id, 'Roast'));
    await waitForText(tester, 'Stop timer');
    expect(timers.timers.value.length, 1);
    await tester.tap(find.text('Stop timer'));
    await waitUntil(tester, () => timers.timers.value.isEmpty, what: 'timer stopped');
  });

  testScreen('plusOneBeforeStartIsAddedWhenTheTimerStarts', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await next(tester);
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    // Todd's change 2: this row is at the bottom now (Kotlin drew it under the step text); same buttons, same result.
    await tapLabel(tester, 'Add 1 minute to the roast timer');
    await waitForText(tester, '36 min', substring: true);
    await tapLabel(tester, 'Start the roast timer');
    await waitUntil(tester, () => timers.timers.value.length == 1, what: 'one timer');
    expect(timers.timers.value.single.totalSeconds, 36 * 60);
  });

  // Todd's change (1.0.2): "Don't put ingredients at bottom, they are in the step". Kotlin's drawer (and its
  // 06b-cooking-drawer shot) is gone; this twin now checks that it stays gone and the amounts are in the step text.
  testScreen('expandedDrawerUsesStepSizedIngredients', (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await tester.pumpAndSettle();
    expect(shown('For this step'), isFalse);
    expect(shown('Nothing to measure'), isFalse);
  });

  testScreen('swipingPastTheLastStepOpensMadeIt_backReturnsToTheLastStep_saveLogsTheCook', (WidgetTester tester) async {
    final CloudServices c = await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    for (int i = 0; i < 4; i++) {
      await next(tester);
      await tester.pumpAndSettle();
    }
    await waitForText(tester, 'Step 5 of 5', substring: true);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    await waitForText(tester, 'You made it!', substring: true, ignoreCase: true);
    await waitForText(tester, 'Add a photo', substring: true);
    await shot(tester, '06c-cooking-made-it');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await waitForText(tester, 'Step 5 of 5', substring: true);
    await waitForText(tester, 'I made this', substring: true);

    // The button path lands on the same page.
    await tester.tap(find.text('I made this'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'You made it!', substring: true, ignoreCase: true);
    // Todd's change (1.0.5): the page asks how easy it was (Kotlin tapped "4 stars"; the stars come half an hour later).
    await tapLabel(tester, 'How easy: Easy');
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await waitUntilAsync(
      tester,
      () async => (await c.data.recipes.lastCooked()).containsKey(soup),
      what: 'cook logged',
    );
  });

  // 0.2.10 (Todd: "put the amount of the ingredients in the big text at the top in line with everything else").
  Future<void> showBaking(
    WidgetTester tester, {
    int servings = 0,
    List<String> steps = const <String>['Whisk in the flour and sugar.', 'Bake 25 minutes.'],
  }) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    final List<Ingredient> ingredients = <String>['2 cups all-purpose flour', '1/2 cup sugar', '2 large eggs', 'salt to taste']
        .map(IngredientParser.parse)
        .toList();
    await tester.runAsync(() => c.data.recipes.save(Recipe(
          'inline-cake',
          'Inline Cake',
          servings: 4,
          ingredients: ingredients,
          steps: StepLinker.link(ingredients, steps.map(Step.new).toList()),
        )));
    await pumpApp(tester, c, start: Routes.cooking('inline-cake', servings: servings), timers: timers);
  }

  testScreen('bigStepTextShowsTheAmountsInline', (WidgetTester tester) async {
    await showBaking(tester);
    await waitForText(tester, 'Whisk in 2 cups flour and ½ cup sugar.', substring: true);
    // The old wording is gone from the big text. Todd's change (1.0.2): there is no drawer to open any more (Kotlin
    // tapped "For this step" before the shot), so the shot shows the step with nothing under Back / Next step.
    expect(shown('Whisk in the flour', substring: true), isFalse);
    expect(shown('For this step'), isFalse);
    await tester.pumpAndSettle();
    await shot(tester, '06d-cooking-inline-amounts');
  });

  testScreen('inlineAmountsFollowTheServings', (WidgetTester tester) async {
    await showBaking(tester, servings: 8);
    await waitForText(tester, 'Whisk in 4 cups flour and 1 cup sugar.', substring: true);
  });

  testScreen('aLongStepWithAmountsWrapsAndScrollsAt360dp', (WidgetTester tester) async {
    const String long = 'Whisk in the flour and sugar a little at a time, then beat in the eggs one by one until the batter '
        'is smooth, glossy and falls from the whisk in thick ribbons, scraping down the sides of the bowl as you go '
        'so nothing is left behind, and season with salt.';
    await showBaking(tester, steps: <String>[long]);
    await waitForText(
      tester,
      'Whisk in 2 cups flour and ½ cup sugar a little at a time, then beat in 2 eggs one by one',
      substring: true,
    );
    final Finder node = textOnScreen('beat in 2 eggs', substring: true);
    final Rect bounds = tester.getRect(node);
    final Rect root = tester.getRect(find.byType(MaterialApp));
    expect(bounds.right <= root.right + 0.5 && bounds.left >= root.left, isTrue,
        reason: 'step text wraps inside the screen width');
    // The whole sentence is in the node TalkBack reads, so nothing is clipped from it.
    final String text = tester.widget<Text>(node).textSpan!.toPlainText();
    expect(text.endsWith('and season with salt.'), isTrue, reason: text);
    await tester.ensureVisible(node);
    await tester.pumpAndSettle();
    await shot(tester, '06e-cooking-long-inline-step');
  });

  // ------------------------------------------------------------------ Todd's changes (not in Kotlin) and extras

  testScreen("Todd's change 2: no timer row under the step text, only at the bottom above Next step",
      (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await next(tester);
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    final double stepTextBottom = tester.getRect(find.byKey(const ValueKey<String>('cook-step-text'))).bottom;
    final double nextTop = tester.getRect(find.text('Next step')).top;
    final Rect row = tester.getRect(find.bySemanticsLabel('Start the roast timer'));
    expect(row.top > stepTextBottom, isTrue);
    expect(row.bottom < nextTop, isTrue, reason: 'the pending timer sits just above Back / Next step');
    expect(find.bySemanticsLabel('Add 1 minute to the roast timer'), findsOneWidget, reason: 'drawn once, not twice');
    tapFirstLink(tester, 'Roast for 35 minutes');
    await waitUntil(tester, () => timers.timers.value.length == 1);
    await tester.pump();
    // Started: one chip at the bottom, and no second (inline) countdown.
    expect(find.bySemanticsLabel('Start the roast timer'), findsNothing);
    expect(chipName(timers.timers.value.single.id, 'Roast'), findsOneWidget);
    expect(find.bySemanticsLabel('Add 5 minutes to the roast timer'), findsOneWidget);
  });

  testScreen("Todd's change 1: -1 min beside +1 / +5, before start and while running", (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await next(tester);
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Take 1 minute off the roast timer');
    await waitForText(tester, '34 min', substring: true);
    await tapLabel(tester, 'Start the roast timer');
    await waitUntil(tester, () => timers.timers.value.length == 1);
    final KitchenTimer t = timers.timers.value.single;
    expect(t.totalSeconds, 34 * 60);
    await tapLabel(tester, 'Take 1 minute off the roast timer');
    expect(timers.timers.value.single.endsAtMillis, t.endsAtMillis - 60000);
  });

  testScreen('cook mode keeps the screen on while it is shown', (WidgetTester tester) async {
    phone(tester);
    final FakePlatformActions platform = FakePlatformActions();
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.cooking(soup), timers: timers, platform: platform);
    await waitForText(tester, 'Heat the oven', substring: true);
    expect(platform.screenOn, <bool>[true]);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(platform.screenOn, <bool>[true, false]);
  });

  // ------------------------------------------------------------------ Todd's changes (1.0.2)

  Future<void> showSteps(WidgetTester tester, List<String> steps) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    final List<Ingredient> ingredients = <String>['1 15-oz can black beans', '1 cup rice'].map(IngredientParser.parse).toList();
    await tester.runAsync(() => c.data.recipes.save(Recipe(
          'beans',
          'Beans and Rice',
          servings: 4,
          ingredients: ingredients,
          steps: StepLinker.link(ingredients, steps.map(Step.new).toList()),
        )));
    await pumpApp(tester, c, start: Routes.cooking('beans'), timers: timers);
  }

  testScreen("Todd's change (1.0.2): the timer name is on its own row, the time and buttons below it",
      (WidgetTester tester) async {
    await show(tester);
    await waitForText(tester, 'Heat the oven', substring: true);
    await next(tester);
    await waitForText(tester, 'Step 2 of 5', substring: true);
    await tester.pumpAndSettle();
    // Not started: "Roast" on one row, "35 min [-1] [+1] [+5] [Start]" beneath it.
    final Rect name = tester.getRect(find.text('Roast'));
    final Rect time = tester.getRect(find.text('35 min'));
    final Rect start = tester.getRect(find.bySemanticsLabel('Start the roast timer'));
    expect(time.top >= name.bottom, isTrue, reason: 'the time is below the name');
    expect(start.top < time.bottom && start.bottom > time.top, isTrue, reason: 'Start sits on the time row');
    await tapLabel(tester, 'Start the roast timer');
    await waitUntil(tester, () => timers.timers.value.length == 1);
    await tester.pump();
    // Running: the name row, then the countdown with -1 / +1 / +5.
    final String id = timers.timers.value.single.id;
    final Rect chipTitle = tester.getRect(chipName(id, 'Roast'));
    final Finder countdown =
        find.descendant(of: find.byKey(ValueKey<String>('timer-$id')), matching: find.textContaining(':'));
    expect(countdown, findsOneWidget);
    expect(tester.getRect(countdown).top >= chipTitle.bottom, isTrue, reason: 'the countdown is below the name');
    final Rect plus = tester.getRect(find.bySemanticsLabel('Add 5 minutes to the roast timer'));
    expect(plus.top >= chipTitle.bottom, isTrue, reason: 'the buttons are on the countdown row');
  });

  testScreen("Todd's change (1.0.2): no timer for a time under a minute", (WidgetTester tester) async {
    await showSteps(tester, <String>['Stir the rice for 30 seconds, then simmer 1 minute.']);
    await waitForText(tester, 'Stir', substring: true);
    await tester.pumpAndSettle();
    // "30 seconds" is neither a timer row nor a link; "1 minute" still is.
    expect(find.bySemanticsLabel(RegExp('^Start the .* timer\$')), findsOneWidget);
    expect(find.bySemanticsLabel('Start the simmer timer'), findsOneWidget);
    expect(find.text('30 sec'), findsNothing);
  });

  testScreen("Todd's change (1.0.2): a can goes into the step as a can, and no ingredient drawer at the bottom",
      (WidgetTester tester) async {
    await showSteps(tester, <String>['Add the black beans and the rice.']);
    await waitForText(tester, 'Add 1 can black beans and 1 cup rice.', substring: true);
    expect(shown('For this step'), isFalse);
  });
}
