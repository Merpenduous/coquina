// Todd's change (1.0.21): "Adapt to my preferences". From the recipe page (only with Advanced features on): pick or
// type preferences, one `adapt` request with the recipe and the preferences, the review (before / after per line and
// the allergy note), then Save as a NEW copy "<title> (adapted)" carrying the note. A claim is refused and nothing is
// saved; the server's stand-in (or an older server) says it isn't switched on yet.
//
// Todd's change (1.0.22): the one-time disclaimer (record written before the first call, then remembered on the phone,
// also offline), the review's disclaimer box, the banner on the saved copy (a marker line in its notes), the verdict
// (adaptable / partly / not), the phone's pre-check ("Probably not adaptable. Try anyway?") and Cancel = no charge.
import 'dart:convert';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/tidy/adapt.dart';
import 'package:coquina/features/detail/adapt_controller.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/consents/adapt_consent.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String soup = 'sample-tomato-soup';
const String uid = 'adapt-uid';

class _Script implements AiGateway {
  _Script(this.answers);

  final List<AiResult> answers;
  final List<(AiKind, String)> asked = <(AiKind, String)>[];

  /// Todd's change (1.0.22): what the server record looked like when each request went out.
  final List<bool> recordAtAsk = <bool>[];
  InMemoryConsentRemote? remote;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add((kind, payload));
    recordAtAsk.add(remote?.docs.containsKey('users/$uid/consents/adapt_v1') ?? false);
    return answers.removeAt(0);
  }

  @override
  Future<AiQuota?> remaining() async => null;
}

String _answer({
  String title = 'Tomato Soup',
  List<String> changes = const <String>['Swapped the cream for oat milk.'],
  Map<String, Object?> extra = const <String, Object?>{},
}) =>
    jsonEncode(<String, Object?>{
      'kind': 'adapt',
      'title': title,
      'ingredients': <String>['2 cans crushed tomatoes', '1 cup oat milk'],
      'steps': <String>['Simmer the tomatoes 20 minutes.', 'Blend with the oat milk.'],
      'changes': changes,
      ...extra,
    });

/// Signed in by default (the disclaimer is per account); [accepted] = the disclaimer was already accepted.
Future<CloudServices> _seeded(WidgetTester tester, _Script ai,
    {bool advanced = true, bool signedIn = true, bool accepted = true}) async {
  phone(tester, height: 3000);
  final CloudServices c = await testCloud(tester,
      seed: true,
      aiGateway: ai,
      auth: FakeAuthService(initialUser: signedIn ? const AuthUser(uid, 'cook@example.com', 'Cook', null) : null));
  await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(advanced));
  if (accepted && signedIn) await tester.runAsync(() => c.adaptConsent.accept(uid));
  return c;
}

/// CloudServices.inMemory's default store keeps its server record in memory.
InMemoryConsentRemote _storeRemote(CloudServices c) => c.adaptConsent.remote! as InMemoryConsentRemote;

Future<void> _openAdapt(WidgetTester tester) async {
  await waitForText(tester, AdaptWords.button);
  await tester.tap(find.text(AdaptWords.button));
  await waitForText(tester, AdaptWords.intro);
}

Future<void> _pick(WidgetTester tester, String chip) async {
  await tester.tap(find.byKey(ValueKey<String>('adapt-chip-$chip')));
  await tester.pump();
}

Future<List<Recipe>> _all(WidgetTester tester, CloudServices c) async => (await tester.runAsync(c.data.recipes.all))!;

void main() {
  setUpAll(loadAppFonts);

  testScreen('Advanced features off: no Adapt button on the recipe page', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[]);
    final CloudServices c = await _seeded(tester, ai, advanced: false);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await waitForText(tester, 'Start cooking');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(AdaptWords.button, skipOffstage: false), findsNothing);
    expect(ai.asked, isEmpty);
  });

  testScreen('Advanced features off: the Adapt screen itself offers nothing and sends nothing', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[]);
    final CloudServices c = await _seeded(tester, ai, advanced: false);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.off);
    expect(find.text(AdaptWords.ask), findsNothing);
    expect(ai.asked, isEmpty);
  });

  testScreen('pick + type, review before / after with the disclaimer box, Save makes a NEW copy with the banner', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[AiResultOk(_answer(extra: <String, Object?>{'verdict': 'adaptable'}), 4)]);
    final CloudServices c = await _seeded(tester, ai);
    final Recipe original = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(soup)))!;
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.detail(soup));
    expect(find.byKey(const ValueKey<String>('adapted-banner'), skipOffstage: false), findsNothing);
    await _openAdapt(tester);

    expect(find.byKey(const ValueKey<String>('adapt-chip-Vegetarian swap')), findsOneWidget);
    await _pick(tester, 'No dairy');
    await tester.enterText(find.byKey(const ValueKey<String>('adapt-typed')), 'No onions');
    await tester.tap(find.byKey(const ValueKey<String>('adapt-add')));
    await tester.pump();
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.save);

    // One adapt request: the recipe and the preferences, in the order chosen.
    expect(ai.asked.single.$1, AiKind.adapt);
    final Map<String, Object?> sent = jsonDecode(ai.asked.single.$2) as Map<String, Object?>;
    expect(sent['title'], original.title);
    expect(sent['preferences'], <String>['No dairy', 'No onions']);
    expect((sent['steps']! as List<Object?>).length, original.steps.length);

    // The review: the full disclaimer in its box, nothing saved yet, before / after per line.
    expect(find.byKey(const ValueKey<String>('adapt-disclaimer-box')), findsOneWidget);
    expect(find.textContaining(AdaptLogic.disclaimerText), findsOneWidget);
    expect(shown(AdaptWords.savesCopy), isTrue);
    expect(shown('Tomato Soup (adapted)'), isTrue);
    expect(shown('Swapped the cream for oat milk.'), isTrue);
    expect(shown('1 cup oat milk'), isTrue);
    expect(shown('Now'), isTrue);
    expect(shown('New'), isTrue);
    expect(shown(AdaptWords.partlyHead), isFalse);
    expect((await _all(tester, c)).length, before, reason: 'nothing saved before Save');

    await tester.tap(find.text(AdaptWords.save));
    await waitForText(tester, 'Tomato Soup (adapted)');
    await waitForText(tester, 'Start cooking');

    final List<Recipe> all = await _all(tester, c);
    expect(all.length, before + 1);
    final Recipe copy = all.singleWhere((Recipe r) => r.title == 'Tomato Soup (adapted)');
    expect(copy.id, isNot(soup));
    expect(<String>[for (final Ingredient i in copy.ingredients) i.raw], <String>['2 cans crushed tomatoes', '1 cup oat milk']);
    // The banner travels in the notes' first line (no new synced field).
    expect(copy.notes.split('\n').first, AdaptLogic.bannerText);
    expect(copy.notes, contains('You asked for: No dairy, No onions.'));
    // The banner shows at the top of the saved copy's page, once; the notes leave the marker line out.
    expect(find.byKey(const ValueKey<String>('adapted-banner'), skipOffstage: false), findsOneWidget);
    expect(find.text(AdaptLogic.bannerText, skipOffstage: false), findsOneWidget);
    // Todd's change (1.0.28): the notes start closed; one tap opens them.
    expect(find.textContaining('You asked for: No dairy, No onions.', skipOffstage: false), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('detail-notes-toggle')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey<String>('detail-notes-toggle')));
    await tester.pump();
    expect(find.textContaining('You asked for: No dairy, No onions.', skipOffstage: false), findsOneWidget);
    // Only adaptable: nothing paid on Save.
    expect(ai.asked.length, 1);
    final Recipe still = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(soup)))!;
    expect(still.title, original.title);
    expect(still.ingredients, original.ingredients);
    expect(still.steps, original.steps);
    expect(still.notes, original.notes);
  });

  testScreen('the disclaimer: shown once, the record is written BEFORE the first call, then never again (also offline)', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      AiResultOk(_answer(), 4),
      AiResultOk(_answer(), 3),
    ]);
    final CloudServices c = await _seeded(tester, ai, accepted: false);
    ai.remote = _storeRemote(c);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'Less spicy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.understand);
    await tester.pump(const Duration(milliseconds: 600)); // the sheet slides in
    expect(find.text(AdaptLogic.disclaimerText), findsOneWidget);
    expect(ai.asked, isEmpty, reason: 'nothing sent before "I understand"');
    await tester.tap(find.byKey(const ValueKey<String>('adapt-understand')));
    await waitForText(tester, AdaptWords.save);
    expect(ai.recordAtAsk, <bool>[true], reason: 'the server record existed before the request went out');
    final Map<String, Object?> rec = ai.remote!.docs['users/$uid/consents/adapt_v1']!;
    expect(rec['textHash'], AdaptConsentStore.textHash);
    expect(rec['disclaimerVersion'], 1);
    expect(rec.keys.toSet(), <String>{'disclaimerVersion', 'textHash', 'appVersion', 'platform', 'acceptedAt'});

    // Again, offline: the phone copy answers; no sheet.
    ai.remote!.offline = true;
    await tester.tap(find.byKey(const ValueKey<String>('adapt-again')));
    await tester.pump();
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.save);
    await tester.pump(const Duration(milliseconds: 600)); // the first sheet has slid away
    expect(find.text(AdaptWords.understand), findsNothing);
    expect(ai.asked.length, 2);
    expect(ai.remote!.creates, 1);
  });

  testScreen('the disclaimer: closed without "I understand", or the record cannot be saved = nothing sent', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[]);
    final CloudServices c = await _seeded(tester, ai, accepted: false);
    final InMemoryConsentRemote remote = _storeRemote(c);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'Less spicy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.understand);
    await tester.pump(const Duration(milliseconds: 600)); // the sheet slides in
    await tester.tapAt(const Offset(10, 10)); // outside the sheet
    await waitUntil(tester, () => !shown(AdaptWords.understand), what: 'sheet closed');
    expect(ai.asked, isEmpty);
    expect(remote.docs, isEmpty);

    remote.offline = true;
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.understand);
    await tester.pump(const Duration(milliseconds: 600)); // the sheet slides in
    await tester.tap(find.byKey(const ValueKey<String>('adapt-understand')));
    await waitForText(tester, AdaptWords.disclaimerNotSaved);
    expect(ai.asked, isEmpty);
    expect(await tester.runAsync(() => c.adaptConsent.acceptedHere(uid)), isFalse);
  });

  testScreen('the server has no record (reason consent): the phone forgets its copy and asks next time', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      const AiResultError('Read and accept the note first.', reason: 'consent'),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'Less spicy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.consentAgain);
    expect(await tester.runAsync(() => c.adaptConsent.acceptedHere(uid)), isFalse);
  });

  testScreen('verdict "not": the reason, no use counted, nothing to review or save', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      const AiResultError("This recipe can't be adapted for that. It needs the cream. No use was counted.",
          reason: 'notAdaptable', detail: 'It needs the cream.'),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'No dairy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.notAdaptable);
    expect(shown('It needs the cream.'), isTrue);
    expect(shown(AdaptWords.noUse), isTrue);
    expect(find.text(AdaptWords.save), findsNothing);
    expect((await _all(tester, c)).length, before);
    // Changing the preferences clears it.
    await _pick(tester, 'Less spicy');
    expect(shown(AdaptWords.notAdaptable), isFalse);
  });

  testScreen('verdict "partly": the unmet preferences before Save; Save pays once (adaptSave) then saves', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      AiResultOk(_answer(extra: <String, Object?>{
        'verdict': 'partly', 'reason': 'The basil is the point.', 'unmetPreferences': <String>['No basil'],
        'saveToken': 'tok-1',
      }), 5),
      AiResultOk('{"kind":"adaptsave","saved":true}', 4),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'No dairy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.save);
    expect(shown(AdaptWords.partlyHead), isTrue);
    expect(shown(AdaptWords.notChanged(<String>['No basil'])), isTrue);
    expect(shown(AdaptWords.paysOnSave), isTrue);
    expect(ai.asked.length, 1);

    await tester.tap(find.text(AdaptWords.save));
    await waitForText(tester, 'Start cooking');
    expect(ai.asked.map(((AiKind, String) a) => a.$1).toList(), <AiKind>[AiKind.adapt, AiKind.adaptSave]);
    expect(jsonDecode(ai.asked.last.$2), <String, Object?>{'token': 'tok-1'});
    final List<Recipe> all = await _all(tester, c);
    expect(all.length, before + 1);
    expect(all.singleWhere((Recipe r) => r.title == 'Tomato Soup (adapted)').notes, contains('Not changed: No basil.'));
  });

  testScreen('verdict "partly": Cancel leaves without paying; a refused Save (no actions) saves nothing', (WidgetTester tester) async {
    AiResult partly() => AiResultOk(_answer(extra: <String, Object?>{
          'verdict': 'partly', 'reason': '', 'unmetPreferences': <String>['No basil'], 'saveToken': 'tok-2',
        }), 5);
    final _Script ai = _Script(<AiResult>[
      partly(),
      partly(),
      const AiResultLimitReached(FunctionsAiGateway.outOfActionsMessage, null, outOfActions: true),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.detail(soup));
    await _openAdapt(tester);
    await _pick(tester, 'No dairy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.save);
    await tester.tap(find.byKey(const ValueKey<String>('adapt-cancel')));
    await waitForText(tester, 'Start cooking');
    expect(ai.asked.map(((AiKind, String) a) => a.$1).toList(), <AiKind>[AiKind.adapt], reason: 'Cancel = no adaptSave');
    expect((await _all(tester, c)).length, before);

    await _openAdapt(tester);
    await _pick(tester, 'No dairy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.save);
    await tester.tap(find.text(AdaptWords.save));
    await waitForText(tester, FunctionsAiGateway.outOfActionsMessage);
    expect((await _all(tester, c)).length, before, reason: 'not paid = not saved');
  });

  testScreen('the pre-check: "Probably not adaptable. Try anyway?"; Cancel sends nothing, Try anyway asks', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      const AiResultError("This recipe can't be adapted for that.", reason: 'notAdaptable'),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    final Recipe pie = (await tester.runAsync(() => c.data.recipes.save(const Recipe('', 'Lemon Meringue Pie',
        ingredients: <Ingredient>[Ingredient('4 egg whites')], steps: <Step>[Step('Whip the egg whites.')]))))!;
    await pumpApp(tester, c, start: Routes.adapt(pie.id));
    await waitForText(tester, AdaptWords.intro);
    await tester.enterText(find.byKey(const ValueKey<String>('adapt-typed')), 'No eggs');
    await tester.tap(find.byKey(const ValueKey<String>('adapt-add')));
    await tester.pump();
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.probablyNot);
    expect(shown(AdaptWords.probablyNotWhy('No eggs')), isTrue);
    expect(ai.asked, isEmpty, reason: 'the pre-check is free');

    await tester.tap(find.byKey(const ValueKey<String>('adapt-precheck-cancel')));
    await tester.pump();
    expect(shown(AdaptWords.probablyNot), isFalse);
    expect(ai.asked, isEmpty);

    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.probablyNot);
    await tester.tap(find.byKey(const ValueKey<String>('adapt-precheck-anyway')));
    await waitForText(tester, AdaptWords.notAdaptable);
    expect(ai.asked.single.$1, AiKind.adapt);
  });

  testScreen('an answer that adds a diet or allergy claim is refused: nothing to review, nothing saved', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[AiResultOk(_answer(title: 'Dairy-Free Tomato Soup'), 4)]);
    final CloudServices c = await _seeded(tester, ai);
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.detail(soup));
    await _openAdapt(tester);
    await _pick(tester, 'No dairy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, AdaptWords.unsafe);
    expect(find.text(AdaptWords.save), findsNothing);
    expect((await _all(tester, c)).length, before);
  });

  testScreen('the stand-in answer, or an older server, says it is not switched on yet', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[
      const AiResultOk('{"stub":true,"kind":"adapt","title":"","ingredients":[],"steps":[],"changes":[]}', 4),
      const AiResultError(FunctionsAiGateway.notOnYetMessage),
    ]);
    final CloudServices c = await _seeded(tester, ai);
    await pumpApp(tester, c, start: Routes.detail(soup));
    await _openAdapt(tester);
    await _pick(tester, 'Less spicy');
    for (int i = 1; i <= 2; i++) {
      await tester.tap(find.text(AdaptWords.ask));
      await waitUntil(tester, () => ai.asked.length == i && shown(FunctionsAiGateway.notOnYetMessage), what: 'answer $i');
      expect(find.text(AdaptWords.save), findsNothing);
    }
  });

  testScreen('signed out: no disclaimer (nothing to record); the gateway answers', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[const AiResultError(FunctionsAiGateway.signInMessage)]);
    final CloudServices c = await _seeded(tester, ai, signedIn: false);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await _pick(tester, 'Less spicy');
    await tester.tap(find.text(AdaptWords.ask));
    await waitForText(tester, FunctionsAiGateway.signInMessage);
    expect(find.text(AdaptWords.understand), findsNothing);
  });

  testScreen('nothing picked: the button stays off and nothing is sent', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[]);
    final CloudServices c = await _seeded(tester, ai);
    await pumpApp(tester, c, start: Routes.adapt(soup));
    await waitForText(tester, AdaptWords.intro);
    await tester.tap(find.text(AdaptWords.ask));
    await tester.pump();
    expect(ai.asked, isEmpty);
  });
}
