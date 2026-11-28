// Todd's change (1.0.34): "Clean up and Organize: one tap runs all recipes in the background with one review at the
// end, and remember which recipes were already done so later runs skip them unless edited."
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/features/tidy/ai_tidy_controller.dart';
import 'package:coquina/features/tidy/tidy_done.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fixes the typo in whatever title it is sent; counts the asks.
class _Fixer implements AiGateway {
  int asked = 0;

  /// Offline (no answer, no quota) after this many asks; null = always online.
  int? offlineAfter;

  bool get _offline => offlineAfter != null && asked >= offlineAfter!;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    if (_offline) {
      asked++;
      return const AiResultError(FunctionsAiGateway.offlineMessage);
    }
    asked++;
    final String title = RegExp(r'"title":"([^"]*)"').firstMatch(payload)?.group(1) ?? '';
    final String fixed = title.replaceAll('aple', 'apple').replaceAll('sop', 'soup');
    return AiResultOk('{"title":"$fixed","ingredients":["1 egg"],"steps":["Cook."],"changes":[]}', 5);
  }

  @override
  Future<AiQuota?> remaining() async => _offline && asked > offlineAfter! ? null : const AiQuota(0, 30, null, false);
}

Future<void> _until(bool Function() done) async {
  for (int i = 0; i < 5000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(done(), isTrue);
}

void main() {
  late CloudServices cloud;
  late _Fixer gateway;
  late TidyDoneStore done;

  setUp(() async {
    final FakeAuthService auth = FakeAuthService()..setUser(const AuthUser('u1', null, 'Cook', null));
    gateway = _Fixer();
    int now = 1000;
    cloud = CloudServices.inMemory(clock: () => now++, auth: auth, aiGateway: gateway);
    done = TidyDoneStore(withTags: false);
    for (final String t in <String>['aple pie', 'bean sop', 'carrot cake']) {
      await cloud.data.recipes.save(
          Recipe('', t, ingredients: <Ingredient>[IngredientParser.parse('1 egg')], steps: const <Step>[Step('Cook.')]));
    }
  });
  tearDown(() => cloud.close());

  Future<CleanUpController> started() async {
    final CleanUpController vm = CleanUpController(cloud, done: done);
    await _until(() => vm.state.value.loaded && vm.state.value.readiness is AiReadinessReady);
    await _until(() => vm.doneCounts.value.$1 + vm.doneCounts.value.$2 == 3);
    return vm;
  }

  test('one tap runs every recipe; the next tap skips the done ones until one is edited', () async {
    final CleanUpController first = await started();
    expect(first.doneCounts.value, (3, 0));
    await first.runAllNew();
    await _until(() => first.state.value.stage == AiStage.review);
    expect(gateway.asked, 3, reason: 'all three, in one run');
    final AiTidyState<CleanedText> s = first.state.value;
    expect(s.rows.map((AiRow<CleanedText> r) => r.value.title).toSet(), <String>{'apple pie', 'bean soup'});
    // Accept one, turn the other down; carrot cake had nothing to change.
    first.setAccepted(s.rows.firstWhere((AiRow<CleanedText> r) => r.value.title == 'apple pie').recipe.id, true);
    first.setAccepted(s.rows.firstWhere((AiRow<CleanedText> r) => r.value.title == 'bean soup').recipe.id, false);
    first.applyAccepted();
    await _until(() => first.state.value.stage == AiStage.done);
    await _until(() => first.doneCounts.value == (0, 3));

    // A new screen: nothing new, the button has nothing to do.
    final CleanUpController second = await started();
    expect(second.doneCounts.value, (0, 3));
    await second.runAllNew();
    expect(second.state.value.stage, AiStage.pick);
    expect(gateway.asked, 3);

    // Editing one makes it new again; only that one is sent.
    final Recipe carrot = (await cloud.data.recipes.all()).firstWhere((Recipe r) => r.title == 'carrot cake');
    await cloud.data.recipes.save(carrot.copyWith(steps: const <Step>[Step('Cook.'), Step('Cool.')]));
    final CleanUpController third = await started();
    expect(third.doneCounts.value, (1, 2));
    await third.runAllNew();
    await _until(() => third.state.value.stage == AiStage.review);
    expect(gateway.asked, 4);

    // Start over: everything counts as new again.
    await third.forgetDone();
    expect(third.doneCounts.value.$2, 0);
  });

  // 1.0.36 (Todd: "they don't remember recipes they've already done"): done as soon as each answer is in.
  test('a run that stops early still remembers every recipe it got an answer for, changed or not', () async {
    gateway.offlineAfter = 2;
    final CleanUpController first = await started();
    await first.runAllNew();
    await _until(() => first.state.value.stage == AiStage.review);
    expect(first.state.value.stopped, isNotNull, reason: 'the connection went after two');
    // The review is never applied, and the app is closed: the two answered recipes are still done.
    await _until(() => first.doneCounts.value == (1, 2));
    gateway.offlineAfter = null;
    final CleanUpController second = await started();
    expect(second.doneCounts.value, (1, 2));
    await second.runAllNew();
    await _until(() => second.state.value.stage == AiStage.review);
    expect(gateway.asked, 2 + 1 + 1, reason: 'two answers, the lost ask, then only the one left');
  });

  test('the fingerprint follows content; Clean up ignores tags, Organize does not', () {
    const Recipe r = Recipe('r', 'Pie', steps: <Step>[Step('Bake.')]);
    final Recipe tagged = r.copyWith(tags: <String>['Dessert']);
    expect(TidyDoneStore.fingerprintOf(r, withTags: false), TidyDoneStore.fingerprintOf(tagged, withTags: false));
    expect(TidyDoneStore.fingerprintOf(r), isNot(TidyDoneStore.fingerprintOf(tagged)));
    expect(TidyDoneStore.fingerprintOf(r), isNot(TidyDoneStore.fingerprintOf(r.copyWith(title: 'Pies'))));
  });
}
