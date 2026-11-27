// Todd's change (1.0.21): "Adapt to my preferences". From the recipe page (only with Advanced features on): pick or
// type preferences, one `adapt` request with the recipe and the preferences, the review (before / after per line and
// the allergy note), then Save as a NEW copy "<title> (adapted)" carrying the note. A claim is refused and nothing is
// saved; the server's stand-in (or an older server) says it isn't switched on yet.
import 'dart:convert';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/tidy/adapt.dart';
import 'package:coquina/features/detail/adapt_controller.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String soup = 'sample-tomato-soup';

class _Script implements AiGateway {
  _Script(this.answers);

  final List<AiResult> answers;
  final List<(AiKind, String)> asked = <(AiKind, String)>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add((kind, payload));
    return answers.removeAt(0);
  }

  @override
  Future<AiQuota?> remaining() async => null;
}

String _answer({String title = 'Tomato Soup', List<String> changes = const <String>['Swapped the cream for oat milk.']}) =>
    jsonEncode(<String, Object?>{
      'kind': 'adapt',
      'title': title,
      'ingredients': <String>['2 cans crushed tomatoes', '1 cup oat milk'],
      'steps': <String>['Simmer the tomatoes 20 minutes.', 'Blend with the oat milk.'],
      'changes': changes,
    });

Future<CloudServices> _seeded(WidgetTester tester, _Script ai, {bool advanced = true}) async {
  phone(tester, height: 3000);
  final CloudServices c = await testCloud(tester, seed: true, aiGateway: ai);
  await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(advanced));
  return c;
}

Future<void> _openAdapt(WidgetTester tester) async {
  await waitForText(tester, AdaptWords.button);
  await tester.tap(find.text(AdaptWords.button));
  await waitForText(tester, AdaptWords.intro);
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

  testScreen('pick + type, review before / after with the allergy note, Save makes a NEW copy with the note', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[AiResultOk(_answer(), 4)]);
    final CloudServices c = await _seeded(tester, ai);
    final Recipe original = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(soup)))!;
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.detail(soup));
    await _openAdapt(tester);

    expect(find.byKey(const ValueKey<String>('adapt-chip-Vegetarian swap')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('adapt-chip-No dairy')));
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

    // The review: the allergy note, nothing saved yet, before / after per line.
    expect(shown(AdaptLogic.allergyNote, substring: true), isTrue);
    expect(shown(AdaptWords.savesCopy), isTrue);
    expect(shown('Tomato Soup (adapted)'), isTrue);
    expect(shown('Swapped the cream for oat milk.'), isTrue);
    expect(shown('1 cup oat milk'), isTrue);
    expect(shown('Now'), isTrue);
    expect(shown('New'), isTrue);
    expect((await _all(tester, c)).length, before, reason: 'nothing saved before Save');

    await tester.tap(find.text(AdaptWords.save));
    await waitForText(tester, 'Tomato Soup (adapted)');
    await waitForText(tester, 'Start cooking');

    final List<Recipe> all = await _all(tester, c);
    expect(all.length, before + 1);
    final Recipe copy = all.singleWhere((Recipe r) => r.title == 'Tomato Soup (adapted)');
    expect(copy.id, isNot(soup));
    expect(<String>[for (final Ingredient i in copy.ingredients) i.raw], <String>['2 cans crushed tomatoes', '1 cup oat milk']);
    expect(copy.notes, contains(AdaptLogic.allergyNote));
    expect(copy.notes, contains('You asked for: No dairy, No onions.'));
    // The note shows on the saved copy's page; the original is untouched.
    expect(find.textContaining(AdaptLogic.allergyNote, skipOffstage: false), findsOneWidget);
    final Recipe still = (await tester.runAsync<Recipe?>(() => c.data.recipes.get(soup)))!;
    expect(still.title, original.title);
    expect(still.ingredients, original.ingredients);
    expect(still.steps, original.steps);
    expect(still.notes, original.notes);
  });

  testScreen('an answer that adds a diet or allergy claim is refused: nothing to review, nothing saved', (WidgetTester tester) async {
    final _Script ai = _Script(<AiResult>[AiResultOk(_answer(title: 'Dairy-Free Tomato Soup'), 4)]);
    final CloudServices c = await _seeded(tester, ai);
    final int before = (await _all(tester, c)).length;
    await pumpApp(tester, c, start: Routes.detail(soup));
    await _openAdapt(tester);
    await tester.tap(find.byKey(const ValueKey<String>('adapt-chip-No dairy')));
    await tester.pump();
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
    await tester.tap(find.byKey(const ValueKey<String>('adapt-chip-Less spicy')));
    await tester.pump();
    for (int i = 1; i <= 2; i++) {
      await tester.tap(find.text(AdaptWords.ask));
      await waitUntil(tester, () => ai.asked.length == i && shown(FunctionsAiGateway.notOnYetMessage), what: 'answer $i');
      expect(find.text(AdaptWords.save), findsNothing);
    }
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
