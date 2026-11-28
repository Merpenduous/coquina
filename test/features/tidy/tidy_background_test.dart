// 1.0.12 (Todd: "Can clean up work in background?"): an AI Tidy up run is saved after every answer, so a killed app
// comes back on the review of what was already answered; applying or throwing it away forgets it.
import 'dart:async';
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/features/tidy/ai_tidy_controller.dart';
import 'package:coquina/features/tidy/tidy_run_file.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers the first [answers] asks; every ask after that never comes back (the app is "killed" mid-run).
class _Hang implements AiGateway {
  _Hang(this.answers);

  final List<AiResult> answers;
  int asked = 0;

  @override
  Future<AiResult> ask(AiKind kind, String payload) {
    asked++;
    return answers.isEmpty ? Completer<AiResult>().future : Future<AiResult>.value(answers.removeAt(0));
  }

  @override
  Future<AiQuota?> remaining() async => const AiQuota(0, 30, null, false);
}

AiResult _ok(String title) => AiResultOk('{"title":"$title","ingredients":["1 egg"],"steps":["Cook."],"changes":[]}', 5);

/// The saved file as it is now ('' while missing or being swapped in: Windows locks it during the rename).
String _peek(File f) {
  try {
    return f.existsSync() ? f.readAsStringSync() : '';
  } on FileSystemException {
    return '';
  }
}

/// Waits for the saves to land (never reading the file while one is being swapped in), then checks [done].
Future<void> _settledUntil(TidyRunFile f, bool Function() done) async {
  for (int i = 0; i < 500 && !done(); i++) {
    await f.settled;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await f.settled;
  }
  expect(done(), isTrue);
}

Future<void> _until(bool Function() done) async {
  // Up to 30 s of wall time: under the full suite on this PC 1 s was not always enough (flaky in 1.0.15 runs), and
  // Codemagic's Mac ran out of a 5000-tick budget (iPhone build #11, 2026-11-28).
  final Stopwatch w = Stopwatch()..start();
  while (!done() && w.elapsed < const Duration(seconds: 30)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void main() {
  late Directory dir;
  late File file;
  late CloudServices cloud;
  late _Hang gateway;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tidy-run');
    file = File('${dir.path}${Platform.pathSeparator}tidy-run-cleanup.json');
    final FakeAuthService auth = FakeAuthService()..setUser(const AuthUser('u1', null, 'Cook', null));
    gateway = _Hang(<AiResult>[_ok('Apple pie'), _ok('Bean soup')]);
    int now = 1000;
    cloud = CloudServices.inMemory(clock: () => now++, auth: auth, aiGateway: gateway);
    // Misspelled on purpose: since 1.0.25 a capital letter alone is a trivial edit and is put back.
    for (final String t in <String>['aple pie', 'bean sop', 'carot cake']) {
      await cloud.data.recipes.save(
          Recipe('', t, ingredients: <Ingredient>[IngredientParser.parse('1 egg')], steps: const <Step>[Step('Cook.')]));
    }
  });

  tearDown(() async {
    await cloud.close();
    try {
      dir.deleteSync(recursive: true);
    } on Object {
      // temp
    }
  });

  Future<CleanUpController> started() async {
    final CleanUpController vm = CleanUpController(cloud, runFile: TidyRunFile(file: file));
    await _until(() => vm.state.value.loaded && vm.state.value.readiness is AiReadinessReady);
    return vm;
  }

  test('killed mid-run: the answers already given come back as a review, and Apply forgets the saved run', () async {
    final CleanUpController first = await started();
    first.selectOnly(first.state.value.recipes);
    first.run();
    await _until(() => gateway.asked == 3); // two answered, the third never will
    await _settledUntil(first.runFile, () => _peek(file).contains('Bean soup'));
    expect(first.state.value.stage, AiStage.running);
    // The phone kills Coquina here: the first controller is simply never heard from again.

    final CleanUpController second = await started();
    await _until(() => second.state.value.stage == AiStage.review);
    final AiTidyState<CleanedText> s = second.state.value;
    expect(s.rows.map((AiRow<CleanedText> r) => r.value.title).toList(), <String>['Apple pie', 'Bean soup']);
    expect(s.stopped, AiTidyController.interrupted);
    expect(s.used, 2);

    for (final AiRow<CleanedText> r in s.rows) {
      second.setAccepted(r.recipe.id, true);
    }
    second.applyAccepted();
    await _until(() => second.state.value.stage == AiStage.done);
    expect(second.state.value.result!.changed, 2);
    await _until(() => !file.existsSync());
    expect((await cloud.data.recipes.all()).map((Recipe r) => r.title).toSet(), <String>{'Apple pie', 'Bean soup', 'carot cake'});

    final CleanUpController third = await started();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(third.state.value.stage, AiStage.pick);
  });

  test('a finished run waits for review across a restart until it is thrown away', () async {
    gateway.answers.add(_ok('Carrot cake')); // fixes 'carot cake'
    final CleanUpController first = await started();
    first.selectOnly(first.state.value.recipes);
    first.run();
    await _until(() => first.state.value.stage == AiStage.review);
    await _settledUntil(first.runFile, () => _peek(file).contains('"finished":true'));

    final CleanUpController again = await started();
    await _until(() => again.state.value.stage == AiStage.review);
    expect(again.state.value.rows.length, 3);
    expect(again.state.value.stopped, isNull);
    again.reset();
    await _until(() => again.state.value.stage == AiStage.pick && again.state.value.loaded);
    await _until(() => !file.existsSync());
  });

  test('the saved file round-trips a cleaned recipe exactly', () {
    final CleanUpController vm = CleanUpController(cloud);
    const CleanedText t = CleanedText('Soup', <String>['1 egg'], <String>['Cook.'], <String>['Fixed a typo']);
    expect(vm.valueFromJson(vm.valueToJson(t)), t);
    expect(vm.valueFromJson(<String, Object?>{'title': 'x'}), isNull);
    vm.dispose();
  });
}
