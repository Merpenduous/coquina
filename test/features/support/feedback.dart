// Phase 5e helpers for the Feedback button and sheet (Kotlin FeedbackSheetTest / FeedbackEverywhereTest's private
// helpers): find the labelled button by its accessible name, open the sheet, type, send.
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/shell/tab_scaffold.dart' show RecipeBottomBar;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// Kotlin `onAllNodesWithContentDescription(FEEDBACK_ICON_DESCRIPTION)`: on-screen Feedback buttons only.
Finder feedbackButtons() => find.bySemanticsLabel(feedbackIconDescription);

Future<void> openFeedbackSheet(WidgetTester tester) async {
  await waitUntil(tester, () => feedbackButtons().evaluate().isNotEmpty, what: 'the Feedback button');
  await tester.tap(feedbackButtons().first);
  await tester.pump();
  await waitForText(tester, 'Include screen name', substring: true);
  await tester.pump(const Duration(milliseconds: 400)); // the sheet's slide-in
}

/// Kotlin `performTextReplacement`.
Future<void> typeFeedback(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey<String>(feedbackMessageTag)), text);
  await tester.pump();
}

FilledButton _send(WidgetTester tester) =>
    tester.widget<FilledButton>(find.ancestor(of: find.text(feedbackSend), matching: find.byType(FilledButton)));

bool sendEnabled(WidgetTester tester) => _send(tester).onPressed != null;

Future<void> tapSend(WidgetTester tester) async {
  final Finder f = find.text(feedbackSend);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

/// Taps the bottom-bar tab labelled [label] (Kotlin `hasText(label) and Role.Tab`).
Future<void> tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(RecipeBottomBar), matching: find.text(label)));
  await tester.pump();
}
