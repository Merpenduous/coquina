// Twins of the Kotlin FeedbackEverywhereTest (app/src/test/.../FeedbackEverywhereTest.kt, 19 tests): 0.2.8 (Todd: "a
// button on the far right of every screen for people to give feedback (not the lightbulb)"): a labelled Feedback
// button on main tabs AND sub-screens, sending the real screen's name. Narrow phone (360 dp). Kotlin's
// LocalFeedbackSender is the feedbackSenderProvider override.
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/meal_train_repository.dart';
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/fakes/fake_feedback_sender.dart';
import 'package:coquina/domain/feedback/feedback.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/mealtrain/meal_train_common.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/feedback.dart';
import '../support/harness.dart';
import '../support/meal_trains.dart';

final Recipe _recipe = SampleRecipes.all().firstWhere((Recipe it) => it.steps.length > 2);

Future<CloudServices> _container(WidgetTester tester, {bool firstRunDone = true}) async {
  final CloudServices c = await testCloud(tester, firstRunDone: firstRunDone);
  await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[_recipe]));
  return c;
}

const double _w = 360;

/// The one Feedback button: labelled (not an icon), a button; its bounds.
Rect _button(WidgetTester tester) {
  expect(feedbackButtons(), findsOneWidget, reason: 'Expected exactly one Feedback button');
  expect(find.descendant(of: find.byKey(const ValueKey<String>(feedbackButtonTag)), matching: find.text(feedbackLabel)),
      findsOneWidget);
  expect(tester.getSemantics(feedbackButtons()), matchesSemantics(label: feedbackIconDescription, isButton: true, hasTapAction: true));
  return tester.getRect(feedbackButtons());
}

Future<void> _waitButton(WidgetTester tester) =>
    waitUntil(tester, () => feedbackButtons().evaluate().length == 1, what: 'exactly one Feedback button');

/// Opens [start], checks the button sits fully on screen at the right, opens the sheet and sends.
Future<void> _sendFrom(WidgetTester tester, String start, String expected, {bool firstRunDone = true}) async {
  phone(tester);
  final FakeFeedbackSender sender = FakeFeedbackSender();
  final CloudServices c = await _container(tester, firstRunDone: firstRunDone);
  await pumpApp(tester, c, start: start, overrides: <Override>[feedbackSenderProvider.overrideWithValue(sender)]);
  await _waitButton(tester);
  final Rect b = _button(tester);
  expect(b.right <= _w + 0.5, isTrue, reason: 'button off the right edge: $b of $_w');
  expect(b.right >= _w * 0.85, isTrue, reason: 'button not at the far right: $b of $_w');
  expect(b.top < _w * 0.6, isTrue, reason: 'button not near the top: $b');
  await openFeedbackSheet(tester);
  await waitForText(tester, 'Include screen name ($expected)', substring: true);
  await typeFeedback(tester, 'Test from $expected');
  await tapSend(tester);
  await waitForText(tester, FeedbackMessages.thanks, substring: true);
  expect(sender.sent.single.screen, expected);
}

void main() {
  setUpAll(loadAppFonts);

  test('screenNames_fitTheRules', () {
    expect(FeedbackScreens.all.toSet().length, FeedbackScreens.all.length);
    for (final String it in FeedbackScreens.all) {
      expect(it.trim().isNotEmpty && it.length <= FeedbackLimits.screenMax, isTrue, reason: it);
      // Wording rule: never these words in the app.
      for (final String w in <String>['class', 'teacher', 'student']) {
        expect(it.toLowerCase().contains(w), isFalse, reason: it);
      }
    }
  });

  testScreen('recipePage', (WidgetTester t) => _sendFrom(t, Routes.detail(_recipe.id), FeedbackScreens.recipe));
  testScreen('cookMode', (WidgetTester t) => _sendFrom(t, Routes.cooking(_recipe.id), FeedbackScreens.cookMode));
  testScreen('settings', (WidgetTester t) => _sendFrom(t, Routes.account, FeedbackScreens.settings));
  testScreen('importer', (WidgetTester t) => _sendFrom(t, Routes.importLink(), FeedbackScreens.importLink));
  testScreen('importFile', (WidgetTester t) => _sendFrom(t, Routes.importFile(), FeedbackScreens.importFile));
  testScreen('writeOwn', (WidgetTester t) => _sendFrom(t, Routes.writeOwn, FeedbackScreens.writeOwn));
  testScreen('pantryStarter', (WidgetTester t) => _sendFrom(t, Routes.starter, FeedbackScreens.pantryStarter));
  testScreen('shopMode', (WidgetTester t) => _sendFrom(t, Routes.shopMode, FeedbackScreens.shopMode));
  testScreen('mealTrains', (WidgetTester t) => _sendFrom(t, Routes.mealTrains, FeedbackScreens.mealTrains));
  testScreen('plus', (WidgetTester t) => _sendFrom(t, Routes.plus, FeedbackScreens.plus));
  testScreen('group', (WidgetTester t) => _sendFrom(t, Routes.groupDetail('g-missing'), FeedbackScreens.group));
  testScreen('cookTogetherHost',
      (WidgetTester t) => _sendFrom(t, Routes.cookTogetherHost('g-missing', 's-missing'), FeedbackScreens.cookTogetherHost));
  testScreen('plan', (WidgetTester t) => _sendFrom(t, Routes.plan, FeedbackScreens.plan));
  testScreen('welcome', (WidgetTester t) => _sendFrom(t, Routes.firstRun, FeedbackScreens.welcome, firstRunDone: false));

  /// At 360 dp with the bigger text: every tab's title stays left of the Feedback button, which stays on screen.
  testScreen('tabTopBars_fitAt360dp', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await _container(tester);
    await pumpApp(tester, c, overrides: <Override>[feedbackSenderProvider.overrideWithValue(FakeFeedbackSender())]);
    const Map<String, String> titles = <String, String>{
      'Recipes': 'Recipes',
      'Plan': 'Plan',
      'Pantry': 'Pantry',
      'List': 'Grocery list',
      'Groups': 'Groups',
    };
    for (final MapEntry<String, String> e in titles.entries) {
      await tapTab(tester, e.key);
      await waitUntil(tester, () => described(e.value) && feedbackButtons().evaluate().length == 1, what: e.value);
      final Rect b = _button(tester);
      final Rect t = tester.getRect(find.bySemanticsLabel(e.value).first);
      expect(b.right <= _w + 0.5, isTrue, reason: '${e.value}: button off screen $b of $_w');
      expect(t.right <= b.left + 0.5, isTrue, reason: '${e.value}: title $t runs under the button $b');
      expect(t.width >= _w * 0.15, isTrue, reason: '${e.value}: title squeezed to ${t.width}px');
    }
  });

  /// Bottom navigation labels stay on one line, uncut, with the bigger text.
  testScreen('bottomNavLabels_singleLineAt360dp', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await pumpApp(tester, c);
    for (final String label in <String>['Recipes', 'Plan', 'Pantry', 'List', 'Groups']) {
      await waitForText(tester, label);
      final Finder text = find.text(label);
      final List<RenderParagraph> layouts = <RenderParagraph>[
        for (final Element e in find.descendant(of: text, matching: find.byType(RichText)).evaluate())
          e.renderObject! as RenderParagraph,
      ];
      expect(layouts, isNotEmpty, reason: 'no layout for $label');
      for (final RenderParagraph p in layouts) {
        final TextPainter painter =
            TextPainter(text: p.text, textDirection: TextDirection.ltr, textScaler: p.textScaler)
              ..layout(maxWidth: p.size.width);
        final List<LineMetrics> lines = painter.computeLineMetrics();
        painter.dispose();
        expect(lines.length, 1, reason: '$label wraps');
        expect(p.didExceedMaxLines, isFalse, reason: '$label is ellipsized');
        final double need = p.getMaxIntrinsicWidth(double.infinity);
        expect(need <= p.size.width + 1, isTrue, reason: '$label needs $need px but has ${p.size.width}');
        expect(p.text.style?.fontSize ?? (p.text as TextSpan).style?.fontSize, 12.5); // 11 sp x 1.12
      }
    }
  });

  /// Review fix: each first-run step sends its own name, so sign-in trouble is reported as the sign-in step.
  testScreen('welcomeSignInStep_sendsItsOwnName', (WidgetTester tester) async {
    phone(tester);
    final FakeFeedbackSender sender = FakeFeedbackSender();
    final CloudServices c = await _container(tester, firstRunDone: false);
    await pumpApp(tester, c, start: Routes.firstRun, overrides: <Override>[feedbackSenderProvider.overrideWithValue(sender)]);
    await waitForText(tester, 'Get started');
    await tester.ensureVisible(find.text('Get started'));
    await tester.tap(find.text('Get started'));
    await waitForText(tester, 'Skip', substring: true);
    await _waitButton(tester);
    final Rect b = _button(tester);
    expect(b.right >= _w * 0.85, isTrue, reason: 'button not at the far right: $b');
    await openFeedbackSheet(tester);
    await waitForText(tester, 'Include screen name (${FeedbackScreens.welcomeSignIn})', substring: true);
    await typeFeedback(tester, 'Sign-in trouble');
    await tapSend(tester);
    await waitForText(tester, FeedbackMessages.thanks, substring: true);
    expect(sender.sent.single.screen, FeedbackScreens.welcomeSignIn);
  });

  /// Review fix: a meal-train calendar day fills its grid column, so "Open" / "Takeout" at the bigger size are not cut
  /// by the day's border (the cell used to wrap to its text).
  testScreen('mealTrainCalendarCells_fillTheirColumnAt360dp', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final LocalDate today = todayOf(c);
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t1', 'group-family', MealTrainRepository.localUid, 'The Parkers', '12 Elm Street', '5-6 pm', 4,
          'No peanuts', '', today.toEpochDay(), today.plusDays(6).toEpochDay(), 127, true, 1, 1),
    );
    await upsertSlots(tester, c, openSlots('t1', today, <int>[0, 1, 2, 3, 4, 5, 6]));
    await pumpApp(tester, c,
        start: Routes.mealTrainDetail('t1'),
        overrides: <Override>[feedbackSenderProvider.overrideWithValue(FakeFeedbackSender())]);
    final Finder cells = find.byKey(const ValueKey<String>(calendarCellTag));
    await waitUntil(tester, () => cells.evaluate().length == 7, what: '7 calendar days');
    for (final Element e in cells.evaluate()) {
      final Rect r = tester.getRect(find.byWidget(e.widget));
      // Seven columns across the content width (360 dp less the side padding and six 4 dp gaps): well over w / 9 each.
      expect(r.width >= _w / 9, isTrue, reason: 'calendar day only ${r.width}px wide of $_w');
    }
    // And the label inside fits on one line without being cut.
    final List<RenderParagraph> labels = <RenderParagraph>[
      for (final Element e in find.descendant(of: find.text('Open'), matching: find.byType(RichText)).evaluate())
        e.renderObject! as RenderParagraph,
    ];
    expect(labels.length >= 7, isTrue, reason: 'no calendar labels');
    for (final RenderParagraph p in labels) {
      expect(p.didExceedMaxLines, isFalse, reason: 'Open is ellipsized');
    }
  });
}
