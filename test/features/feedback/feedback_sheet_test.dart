// Twins of the Kotlin FeedbackSheetTest (app/src/test/.../FeedbackSheetTest.kt, 7 tests): the Feedback button on the
// main tabs and its sheet, with a fake sender (never Firebase). Kotlin's LocalFeedbackSender is the
// feedbackSenderProvider override; Robolectric's Build values are the harness's testDeviceInfo.
import 'package:coquina/app_version.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_feedback_sender.dart';
import 'package:coquina/domain/feedback/feedback.dart';
import 'package:coquina/features/feedback/feedback_button.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/design/components.dart';
import 'package:coquina/services/agreements/agreements.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/ideas/ideas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/feedback.dart';
import '../support/harness.dart';

const AuthUser _ada = AuthUser('u-ada', 'ada@example.com', 'Ada Lovelace', null);

/// [sender] null = no test sender: the app's own, which has no Firebase under tests.
Future<CloudServices> _show(WidgetTester tester, FeedbackSender? sender,
    {String start = Routes.library, AuthService? auth, IdeasRemote? ideas}) async {
  phone(tester);
  final CloudServices c = await testCloud(tester, auth: auth);
  await pumpApp(tester, c, start: start, overrides: <Override>[
    if (sender != null) feedbackSenderProvider.overrideWithValue(sender),
    if (ideas != null) ideasRemoteProvider.overrideWithValue(ideas),
  ]);
  return c;
}

/// Todd's change (1.0.22): the "Also post this to the Ideas board" box.
Finder _alsoPost() => find.byKey(const ValueKey<String>(feedbackAlsoPostTag));

void main() {
  testScreen('icon_isOnEveryMainTab', (WidgetTester tester) async {
    await _show(tester, FakeFeedbackSender());
    await waitUntil(tester, () => feedbackButtons().evaluate().length == 1, what: 'one Feedback button');
    const Map<String, String> titles = <String, String>{
      'Plan': 'Plan',
      'Pantry': 'Pantry',
      'List': 'Grocery list',
      'Groups': 'Groups',
      'Recipes': 'Recipes',
    };
    for (final MapEntry<String, String> e in titles.entries) {
      await tapTab(tester, e.key);
      await waitUntil(
        tester,
        () => described(e.value) && feedbackButtons().evaluate().length == 1,
        what: '${e.value} with one Feedback button',
      );
    }
  });

  /// 0.2.8: sub-screens have it too (it was main tabs only up to 0.2.7), named for the real screen.
  testScreen('button_onASubScreen_namesThatScreen', (WidgetTester tester) async {
    await _show(tester, FakeFeedbackSender(), start: Routes.account);
    await openFeedbackSheet(tester);
    await waitForText(tester, 'Include screen name (Settings)', substring: true);
  });

  testScreen('validation_empty_2000_2001', (WidgetTester tester) async {
    await _show(tester, FakeFeedbackSender());
    await openFeedbackSheet(tester);
    expect(sendEnabled(tester), isFalse); // empty
    await typeFeedback(tester, '   ');
    expect(sendEnabled(tester), isFalse); // blank
    await typeFeedback(tester, 'a' * 2000);
    await waitForText(tester, '2000 / 2000', substring: true);
    expect(sendEnabled(tester), isTrue);
    await typeFeedback(tester, 'a' * 2001);
    await waitForText(tester, '2001 / 2000', substring: true);
    await waitForText(tester, FeedbackMessages.tooLong, substring: true);
    expect(sendEnabled(tester), isFalse);
  });

  testScreen('signedOut_send_showsThanks_andPayloadHasNullUidEmail', (WidgetTester tester) async {
    final FakeFeedbackSender sender = FakeFeedbackSender();
    await _show(tester, sender);
    await openFeedbackSheet(tester);
    await typeFeedback(tester, 'The timer stopped when I locked the phone.');
    await tapSend(tester);
    await waitForText(tester, FeedbackMessages.thanks, substring: true);
    expect(sender.sent.length, 1);
    final FeedbackPayload p = sender.sent.single;
    expect(p.uid, isNull);
    expect(p.email, isNull);
    expect(p.type, 'bug');
    expect(p.message, 'The timer stopped when I locked the phone.');
    expect(p.screen, 'Recipes');
    expect(p.status, 'new');
    // The build's own version, so a version bump does not break this test (0.2.4 review).
    expect(p.appVersion, appVersion);
    expect(p.os.startsWith('Android '), isTrue, reason: p.os);
    expect(p.device.trim().isNotEmpty, isTrue);
  });

  testScreen('signedIn_payload_fields_typeAndScreenToggle', (WidgetTester tester) async {
    final FakeFeedbackSender sender = FakeFeedbackSender();
    await _show(tester, sender, start: Routes.pantry, auth: FakeAuthService(initialUser: _ada));
    await openFeedbackSheet(tester);
    await tester.tap(find.text('Idea'));
    await tester.pump();
    await tester.tap(find.text('Include screen name (Pantry)')); // off
    await tester.pump();
    await typeFeedback(tester, 'Let me sort the pantry by expiry.');
    await tapSend(tester);
    await waitForText(tester, FeedbackMessages.thanks, substring: true);
    final FeedbackPayload p = sender.sent.single;
    expect(p.type, 'idea');
    expect(p.uid, 'u-ada');
    expect(p.email, 'ada@example.com');
    expect(p.screen, '');
    expect(p.toFields().keys.toList(),
        <String>['type', 'message', 'screen', 'appVersion', 'device', 'os', 'uid', 'email', 'status']);
  });

  testScreen('screenName_isAutoFilledFromTheTab', (WidgetTester tester) async {
    final FakeFeedbackSender sender = FakeFeedbackSender();
    await _show(tester, sender, start: Routes.grocery);
    await openFeedbackSheet(tester);
    await waitForText(tester, 'Include screen name (List)', substring: true);
    await typeFeedback(tester, 'Idea for the list');
    await tapSend(tester);
    await waitForText(tester, FeedbackMessages.thanks, substring: true);
    expect(sender.sent.single.screen, 'List');
  });

  testScreen('noFirebase_showsFriendlyMessage_noCrash', (WidgetTester tester) async {
    await _show(tester, null); // real path: CloudServices.inMemory has no Firebase
    await openFeedbackSheet(tester);
    await typeFeedback(tester, 'Hello');
    await tapSend(tester);
    await waitForText(tester, "Feedback can't be sent from this copy of the app yet", substring: true);
    expect(textOnScreen(FeedbackMessages.thanks).evaluate(), isEmpty);
  });

  // ---- extra ----

  // Todd's change (1.0.22): "Also post this to the Ideas board", default off.
  testScreen('alsoPost_isOffByDefault_sendingPostsNoIdea', (WidgetTester tester) async {
    final FakeFeedbackSender sender = FakeFeedbackSender();
    final InMemoryIdeasRemote ideas = InMemoryIdeasRemote();
    await _show(tester, sender, auth: FakeAuthService(initialUser: _ada), ideas: ideas);
    await openFeedbackSheet(tester);
    expect(_alsoPost(), findsOneWidget);
    expect(tester.widget<CoquinaCheckbox>(find.descendant(of: _alsoPost(), matching: find.byType(CoquinaCheckbox))).checked,
        isFalse);
    await typeFeedback(tester, 'Let me sort the pantry by expiry.');
    await tapSend(tester);
    await waitForText(tester, FeedbackMessages.thanks, substring: true);
    expect(sender.sent.length, 1);
    expect(ideas.ideas, isEmpty, reason: 'unticked: the feedback stays private, no idea');
    expect(shown('Ideas board', substring: true), isFalse);
  });

  testScreen('alsoPost_ticked_postsTheSameTextAsAnIdea_andStillSendsTheFeedback', (WidgetTester tester) async {
    final FakeFeedbackSender sender = FakeFeedbackSender();
    final InMemoryIdeasRemote ideas = InMemoryIdeasRemote();
    final CloudServices c = await _show(tester, sender, auth: FakeAuthService(initialUser: _ada), ideas: ideas);
    await tester.runAsync(() => c.agreements.record('u-ada', Agreement.terms));
    await openFeedbackSheet(tester);
    await typeFeedback(tester, 'Sort the pantry by expiry\nSo the old things get used first.');
    await tester.ensureVisible(_alsoPost());
    await tester.pump();
    await tester.tap(_alsoPost());
    await tester.pump();
    expect(tester.widget<CoquinaCheckbox>(find.descendant(of: _alsoPost(), matching: find.byType(CoquinaCheckbox))).checked,
        isTrue);
    await tapSend(tester);
    await waitForText(tester, 'Also posted to the Ideas board.');
    expect(sender.sent.single.message, 'Sort the pantry by expiry\nSo the old things get used first.');
    final Idea idea = ideas.ideas.values.single;
    expect(idea.title, 'Sort the pantry by expiry');
    expect(idea.detail, 'So the old things get used first.');
    expect(idea.uid, 'u-ada');
    expect(idea.firstName, 'Ada', reason: 'first name only, never the email');
    expect((idea.up, idea.down), (0, 0));
  });

  testScreen('alsoPost_asksForTheTermsFirst_andATooShortTextIsNotPosted', (WidgetTester tester) async {
    final InMemoryIdeasRemote ideas = InMemoryIdeasRemote();
    await _show(tester, FakeFeedbackSender(), auth: FakeAuthService(initialUser: _ada), ideas: ideas);
    await openFeedbackSheet(tester);
    await typeFeedback(tester, 'ok');
    await tester.ensureVisible(_alsoPost());
    await tester.tap(_alsoPost());
    await tester.pump();
    await tapSend(tester);
    await waitForText(tester, 'Not posted to the Ideas board', substring: true);
    expect(ideas.ideas, isEmpty);
    // a real one: the Terms of Use come up before the first post
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await openFeedbackSheet(tester);
    await typeFeedback(tester, 'Bigger cook timers');
    await tester.ensureVisible(_alsoPost());
    await tester.tap(_alsoPost());
    await tester.pump();
    await tapSend(tester);
    await waitForText(tester, 'I agree');
    await tester.tap(find.text('I agree'));
    await waitForText(tester, 'Also posted to the Ideas board.');
    expect(ideas.ideas.values.single.title, 'Bigger cook timers');
  });

  testScreen('alsoPost_notOfferedWhenSignedOut', (WidgetTester tester) async {
    await _show(tester, FakeFeedbackSender(), ideas: InMemoryIdeasRemote());
    await openFeedbackSheet(tester);
    expect(_alsoPost(), findsNothing);
  });

  testScreen('the button is labelled Feedback and announced as "Send feedback"', (WidgetTester tester) async {
    await _show(tester, FakeFeedbackSender());
    await waitUntil(tester, () => feedbackButtons().evaluate().length == 1, what: 'the Feedback button');
    expect(find.descendant(of: find.byKey(const ValueKey<String>(feedbackButtonTag)), matching: find.text(feedbackLabel)),
        findsOneWidget);
    expect(tester.getSemantics(feedbackButtons()),
        matchesSemantics(label: feedbackIconDescription, isButton: true, hasTapAction: true));
  });
}
