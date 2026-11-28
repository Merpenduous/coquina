// Todd's change (1.0.38): batch Clean up (`tidybatch`, up to 6 recipes per call). The run, the per-recipe checks, what
// it counts, and the fall-back to one recipe at a time on a server from before 1.0.38.
import 'dart:convert';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers each ask with [answer]`(kind, payload)`; remembers every ask.
class _Server implements AiGateway {
  _Server(this.answer);

  final AiResult Function(AiKind kind, Map<String, Object?> payload) answer;
  final List<(AiKind, Map<String, Object?>)> asks = <(AiKind, Map<String, Object?>)>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    final Map<String, Object?> p = (jsonDecode(payload) as Map).cast<String, Object?>();
    asks.add((kind, p));
    return answer(kind, p);
  }

  @override
  Future<AiQuota?> remaining() async => const AiQuota(0, 100, null, false);
}

Recipe _r(int i, {String ingredient = '2 eggs', String step = 'Cook untill done.'}) => Recipe('id$i', 'Recipe $i',
    ingredients: <Ingredient>[IngredientParser.parse(ingredient)], steps: <Step>[Step(step)]);

/// The server's answer for a batch: each recipe echoed, with [edit] applied to its first step.
AiResult _batchAnswer(Map<String, Object?> p,
    {String Function(String id, String line)? edit, Set<String> refused = const <String>{}, int givenBack = 0}) {
  final List<Object?> out = <Object?>[];
  for (final Object? e in p['recipes']! as List<Object?>) {
    final Map<String, Object?> r = (e! as Map).cast<String, Object?>();
    final String id = r['id']! as String;
    final List<String> st = (r['steps']! as List<Object?>).cast<String>();
    final List<String> changed = edit == null ? st : <String>[edit(id, st.first), ...st.skip(1)];
    out.add(<String, Object?>{
      'id': id,
      'title': r['title'],
      'ingredients': r['ingredients'],
      'steps': refused.contains(id) ? st : changed,
      'changes': <String>[],
      if (refused.contains(id)) 'refused': true,
      if (refused.contains(id) || edit == null) 'unchanged': true,
    });
  }
  return AiResultOk(jsonEncode(<String, Object?>{'kind': 'tidybatch', 'recipes': out}), 90, givenBack: givenBack);
}

void main() {
  test('batches hold at most 6 recipes and stay in order', () {
    final List<Recipe> box = List<Recipe>.generate(14, _r);
    final List<List<Recipe>> b = TidyAi.cleanUpBatches(box);
    expect(b.map((List<Recipe> x) => x.length).toList(), <int>[6, 6, 2]);
    expect(b.expand((List<Recipe> x) => x).map((Recipe r) => r.id).toList(), box.map((Recipe r) => r.id).toList());
  });

  test('big recipes split a batch before the payload gets too long for the server', () {
    final String long = 'x' * 7000;
    final List<Recipe> box = List<Recipe>.generate(4, (int i) => _r(i, step: long));
    final List<List<Recipe>> b = TidyAi.cleanUpBatches(box);
    expect(b.every((List<Recipe> x) => CleanUpLogic.batchPayload(x).length <= 20000), isTrue);
    expect(b.length, 2);
  });

  test('the payload carries no recipe ids: the places r0, r1, ...', () {
    final Map<String, Object?> p = (jsonDecode(CleanUpLogic.batchPayload(<Recipe>[_r(1), _r(2)])) as Map).cast();
    final List<Object?> recipes = p['recipes']! as List<Object?>;
    expect(recipes.map((Object? e) => (e! as Map)['id']).toList(), <String>['r0', 'r1']);
    expect(jsonEncode(p).contains('id1'), isFalse);
  });

  test('one call per batch; every recipe is checked on its own; uses = recipes changed', () async {
    final _Server s = _Server((AiKind k, Map<String, Object?> p) => _batchAnswer(p,
        edit: (String id, String line) => id == 'r1' ? 'Cook until done.' : line, givenBack: 6 - 1));
    final AiRun<CleanedText> run =
        await TidyAi(s, () => true, batchCleanUp: true).cleanUp(List<Recipe>.generate(8, _r));
    expect(s.asks.map(((AiKind, Map<String, Object?>) a) => a.$1).toSet(), <AiKind>{AiKind.tidyBatch});
    expect(s.asks.length, 2); // 6 + 2
    expect(run.stopped, isNull);
    expect(run.results.length, 8);
    expect(run.results[1].$2.steps, <String>['Cook until done.']);
    expect(run.used, 1 + 1); // one changed recipe in each batch (the server gave the rest back)
  });

  test('a recipe the server refused is left as it was and listed; the rest of the batch lands', () async {
    final _Server s = _Server((AiKind k, Map<String, Object?> p) =>
        _batchAnswer(p, edit: (String id, String line) => 'Cook until done.', refused: <String>{'r0'}, givenBack: 1));
    final AiRun<CleanedText> run = await TidyAi(s, () => true, batchCleanUp: true).cleanUp(<Recipe>[_r(0), _r(1)]);
    expect(run.results.map(((Recipe, CleanedText) x) => x.$1.id).toList(), <String>['id1']);
    expect(run.skipped, <(String, String)>[('Recipe 0', TidyAi.notAnswered)]);
    expect(run.used, 1);
  });

  test("an answer that drops a line fails the phone's own check for that recipe only", () async {
    final _Server s = _Server((AiKind k, Map<String, Object?> p) {
      final AiResultOk ok = _batchAnswer(p) as AiResultOk;
      final Map<String, Object?> body = (jsonDecode(ok.text) as Map).cast();
      ((body['recipes']! as List<Object?>)[0]! as Map)['ingredients'] = <String>[];
      return AiResultOk(jsonEncode(body), 90);
    });
    final AiRun<CleanedText> run = await TidyAi(s, () => true, batchCleanUp: true).cleanUp(<Recipe>[_r(0), _r(1)]);
    expect(run.results.map(((Recipe, CleanedText) x) => x.$1.id).toList(), <String>['id1']);
    expect(run.skipped, <(String, String)>[('Recipe 0', TidyAi.notSafe)]);
  });

  test('a server from before 1.0.38 (nothing counted, "not switched on") falls back to one recipe at a time', () async {
    final _Server s = _Server((AiKind k, Map<String, Object?> p) => k == AiKind.tidyBatch
        ? const AiResultError(FunctionsAiGateway.notOnYetMessage)
        : AiResultOk(jsonEncode(<String, Object?>{
            'kind': 'tidy', 'title': p['title'], 'ingredients': p['ingredients'], 'steps': p['steps'],
            'changes': <String>[], //
          }), 90));
    final TidyAi ai = TidyAi(s, () => true, batchCleanUp: true);
    final AiRun<CleanedText> run = await ai.cleanUp(<Recipe>[_r(0), _r(1)]);
    expect(run.stopped, isNull);
    expect(run.results.length, 2);
    expect(s.asks.map(((AiKind, Map<String, Object?>) a) => a.$1).toList(), <AiKind>[AiKind.tidyBatch, AiKind.tidy, AiKind.tidy]);
    // and it remembers: the next run goes straight to single recipes
    await ai.cleanUp(<Recipe>[_r(2)]);
    expect(s.asks.last.$1, AiKind.tidy);
    expect(s.asks.length, 4);
  });

  test('the stand-in answer counts every recipe in the batch and stops, as a single one does', () async {
    final _Server s = _Server((AiKind k, Map<String, Object?> p) => const AiResultOk('{"stub":true,"kind":"tidybatch","recipes":[]}', 90));
    final AiRun<CleanedText> run = await TidyAi(s, () => true, batchCleanUp: true).cleanUp(<Recipe>[_r(0), _r(1), _r(2)]);
    expect(run.stopped, FunctionsAiGateway.notOnYetMessage);
    expect(run.used, 3);
  });

  test('givenBack reaches the result; other kinds read 0', () {
    expect((AiResponses.toResult(<String, Object?>{'ok': true, 'text': '{}', 'givenBack': 4}) as AiResultOk).givenBack, 4);
    expect((AiResponses.toResult(<String, Object?>{'ok': true, 'text': '{}'}) as AiResultOk).givenBack, 0);
    expect(FunctionsAiGateway.serverKind(AiKind.tidyBatch), 'tidybatch');
  });
}
