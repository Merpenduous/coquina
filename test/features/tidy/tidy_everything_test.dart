// Todd's change (1.0.39): "Tidy everything": Clean up + Organize + Simplify at a level, estimate first, background,
// one review, nothing changes until applied, undo, done recipes skipped next time.
import 'dart:convert';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/tidy/tidy_everything.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:flutter_test/flutter_test.dart';

/// Clean up fixes "aple" and "untill"; Organize adds the first course and a "quick" tag; Simplify drops the last step
/// while there are more than 2.
class _Server implements AiGateway {
  final Map<AiKind, int> asks = <AiKind, int>{};
  final List<Map<String, Object?>> simplifyPayloads = <Map<String, Object?>>[];

  /// Simplify answers "limit reached" after this many.
  int? simplifyLimit;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asks[kind] = (asks[kind] ?? 0) + 1;
    final Map<String, Object?> p = (jsonDecode(payload) as Map).cast<String, Object?>();
    switch (kind) {
      case AiKind.tidy:
        String fix(String s) => s.replaceAll('aple', 'apple').replaceAll('untill', 'until');
        return AiResultOk(
            jsonEncode(<String, Object?>{
              'title': fix(p['title']! as String),
              'ingredients': p['ingredients'],
              'steps': <String>[for (final Object? s in p['steps']! as List<Object?>) fix(s! as String)],
              'changes': <String>[],
            }),
            50);
      case AiKind.organize:
        return AiResultOk(
            jsonEncode(<String, Object?>{
              'recipes': <Object?>[
                for (final Object? r in p['recipes']! as List<Object?>)
                  <String, Object?>{
                    'id': (r! as Map)['id'],
                    'courses': <String>[Course.values.first.label],
                    'tags': <String>['quick'],
                    'cuisine': '',
                  },
              ],
            }),
            50);
      case AiKind.simplify:
        simplifyPayloads.add(p);
        if (simplifyLimit != null && simplifyPayloads.length > simplifyLimit!) {
          return const AiResultLimitReached('You have used all your advanced feature uses.', null);
        }
        final List<String> steps = <String>[for (final Object? s in p['steps']! as List<Object?>) s! as String];
        final List<String> out = steps.length > 2 ? steps.sublist(0, steps.length - 1) : steps;
        return AiResultOk(jsonEncode(<String, Object?>{'steps': out}), 50, counted: out.length != steps.length);
      default:
        return const AiResultError('not in this test');
    }
  }

  @override
  Future<AiQuota?> remaining() async => const AiQuota(0, 100, null, false);
}

Future<void> _until(bool Function() done) async {
  final DateTime end = DateTime.now().add(const Duration(seconds: 30));
  while (!done() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(done(), isTrue);
}

List<Step> _steps(List<String> xs) => <Step>[for (final String s in xs) Step(s)];

void main() {
  late CloudServices cloud;
  late _Server server;

  setUp(() async {
    final FakeAuthService auth = FakeAuthService()..setUser(const AuthUser('u1', null, 'Cook', null));
    server = _Server();
    int now = 1000;
    cloud = CloudServices.inMemory(clock: () => now++, auth: auth, aiGateway: server);
    await cloud.data.recipes.save(Recipe('', 'aple pie',
        ingredients: <Ingredient>[IngredientParser.parse('2 apples')],
        steps: _steps(<String>['Peel.', 'Slice.', 'Bake untill golden.', 'Cool.'])));
    await cloud.data.recipes.save(Recipe('', 'bean soup',
        ingredients: <Ingredient>[IngredientParser.parse('1 can beans')],
        steps: _steps(<String>['Soak.', 'Boil.', 'Season.', 'Serve.'])));
    await cloud.data.recipes.save(Recipe('', 'toast',
        ingredients: <Ingredient>[IngredientParser.parse('1 slice bread')], steps: _steps(<String>['Toast it.'])));
  });
  tearDown(() => cloud.close());

  Future<TidyEverythingController> started() async {
    final TidyEverythingController vm = TidyEverythingController(cloud);
    await _until(() => vm.state.value.loaded && vm.state.value.readiness is AiReadinessReady);
    return vm;
  }

  Future<Recipe> byTitle(String start) async =>
      (await cloud.data.recipes.all()).firstWhere((Recipe r) => r.title.startsWith(start));

  test('the estimate: every recipe for Clean up and Organize, Simplify skips a one-step recipe', () async {
    final TidyEverythingController vm = await started();
    final EverythingPlan light = vm.state.value.plan;
    expect(light.cleanUp.length, 3);
    expect(light.organizeUses, 1, reason: '20 recipes per use');
    expect(light.simplifyNew.length, 2);
    expect(light.uses, 3 + 1 + 2);
    expect(server.asks, isEmpty, reason: 'nothing is sent for an estimate');

    vm.setLevel(SimplifyLevel.further);
    await _until(() => vm.state.value.plan.level == SimplifyLevel.further);
    expect(vm.state.value.plan.uses, 3 + 1 + 2 * 3);
    vm.setLevel(SimplifyLevel.off);
    await _until(() => vm.state.value.plan.level == SimplifyLevel.off);
    expect(vm.state.value.plan.uses, 3 + 1);
    vm.dispose();
  });

  test('Go further: one review of all three, nothing changed until Apply, Undo takes it all back', () async {
    final TidyEverythingController vm = await started();
    vm.setLevel(SimplifyLevel.further);
    await _until(() => vm.state.value.plan.level == SimplifyLevel.further);
    vm.run();
    await _until(() => vm.state.value.stage == EverythingStage.review);
    final EverythingState s = vm.state.value;
    expect(s.stopped, isNull);
    expect(server.asks[AiKind.tidy], 3);
    expect(server.asks[AiKind.organize], 1);
    // 4 steps -> 3 -> 2 -> (pass 3 cannot shorten 2): three passes each for the two recipes.
    expect(server.asks[AiKind.simplify], 6);
    expect(server.simplifyPayloads.where((Map<String, Object?> p) => p['pass'] == 3).length, 2);
    // Simplify read the cleaned-up steps.
    expect(jsonEncode(server.simplifyPayloads.first).contains('untill'), isFalse);

    expect(s.cleanRows.map((EvRow<Object?> r) => r.recipe.title), <String>['aple pie']);
    expect(s.organizeRows.length, 3);
    expect(s.simplifyRows.length, 2);
    expect(s.simplifyRows.every((EvRow<List<Step>> r) => r.value.length == 2), isTrue);
    expect(s.accepted, 6, reason: 'everything starts ticked');
    expect((await byTitle('aple')).tags, isEmpty, reason: 'nothing written before Apply');

    vm.applyAccepted();
    await _until(() => vm.state.value.stage == EverythingStage.done);
    final EverythingApplied a = vm.state.value.applied!;
    expect((a.cleaned, a.organized, a.simplified), (1, 3, 2));
    expect(a.stale, isEmpty);
    final Recipe pie = await byTitle('apple');
    expect(pie.tags, contains('quick'));
    expect(pie.steps.map((Step it) => it.text), <String>['Peel.', 'Slice.', 'Bake until golden.', 'Cool.'],
        reason: 'Simplify never replaces the steps');
    expect(pie.simplifiedSteps!.map((Step it) => it.text), <String>['Peel.', 'Slice.']);

    vm.undo();
    await _until(() => vm.state.value.undone != null);
    expect(vm.state.value.undone!.leftAlone, 0);
    final Recipe back = await byTitle('aple');
    expect(back.tags, isEmpty);
    expect(back.simplifiedSteps, isNull);
    expect(back.steps[2].text, 'Bake untill golden.');
    vm.dispose();
  });

  test('applied recipes are done: the next run has nothing to send until one is edited', () async {
    final TidyEverythingController vm = await started();
    vm.run();
    await _until(() => vm.state.value.stage == EverythingStage.review);
    vm.applyAccepted();
    await _until(() => vm.state.value.stage == EverythingStage.done);
    vm.reset();
    await _until(() => vm.state.value.stage == EverythingStage.pick && vm.state.value.loaded);
    await vm.replan();
    expect(vm.state.value.plan.recipes, 0);

    final Recipe soup = await byTitle('bean');
    await cloud.data.recipes.save(soup.copyWith(title: 'bean soup with ham'));
    await vm.replan();
    expect(vm.state.value.plan.cleanUp.map((Recipe r) => r.title), <String>['bean soup with ham']);
    vm.dispose();
  });

  test('Simplify still lands when its Clean up is unticked (it was read from the cleaned steps)', () async {
    final TidyEverythingController vm = await started();
    vm.run();
    await _until(() => vm.state.value.stage == EverythingStage.review);
    vm.setAll(EverythingPhase.cleanUp, false);
    vm.setAll(EverythingPhase.organize, false);
    vm.applyAccepted();
    await _until(() => vm.state.value.stage == EverythingStage.done);
    expect(vm.state.value.applied!.simplified, 2);
    final Recipe pie = await byTitle('aple');
    expect(pie.simplifiedSteps, isNotNull);
    expect(pie.tags, isEmpty);
    vm.dispose();
  });

  test('a run that hits the limit stops there and still offers what came before', () async {
    server.simplifyLimit = 1;
    final TidyEverythingController vm = await started();
    vm.run();
    await _until(() => vm.state.value.stage == EverythingStage.review);
    final EverythingState s = vm.state.value;
    expect(s.stopped, contains('used all'));
    expect(s.cleanRows.length, 1);
    expect(s.organizeRows.length, 3);
    expect(s.simplifyRows.length, 1);
    vm.dispose();
  });

  test('a run cut short (app closed) comes back as its review from the saved file', () async {
    final TidyEverythingController first = await started();
    first.run();
    await _until(() => first.state.value.stage == EverythingStage.review);
    await first.runFile.settled;
    final TidyEverythingController second = TidyEverythingController(cloud, runFile: first.runFile);
    await _until(() => second.state.value.stage == EverythingStage.review);
    expect(second.state.value.simplifyRows.length, 2);
    expect(second.state.value.cleanRows.single.value.title, 'apple pie');
    first.dispose();
    second.dispose();
  });

  test('pass payloads: pass 1 has no "pass", later passes say which', () {
    final Recipe r = Recipe('x', 'T', steps: _steps(<String>['a', 'b']));
    expect((jsonDecode(TidyAi.simplifyPayload(r, 1)) as Map).containsKey('pass'), isFalse);
    expect((jsonDecode(TidyAi.simplifyPayload(r, 2)) as Map)['pass'], 2);
  });
}
