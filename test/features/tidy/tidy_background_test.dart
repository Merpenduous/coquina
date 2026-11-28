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
  final Map<int, Completer<void>> _reached = <int, Completer<void>>{};

  /// Completes once [n] asks have been made.
  Future<void> reached(int n) => asked >= n ? Future<void>.value() : _reached.putIfAbsent(n, Completer<void>.new).future;

  @override
  Future<AiResult> ask(AiKind kind, String payload) {
    asked++;
    _reached.remove(asked)?.complete();
    return answers.isEmpty ? Completer<AiResult>().future : Future<AiResult>.value(answers.removeAt(0));
  }

  @override
  Future<AiQuota?> remaining() async => const AiQuota(0, 30, null, false);
}

AiResult _ok(String title) => AiResultOk('{"title":"$title","ingredients":["1 egg"],"steps":["Cook."],"changes":[]}', 5);

// No wall-clock polling here (it raced on Codemagic's Mac and GitHub's Linux): every wait is on something that
// happens - a state change, an ask, the save queue draining, the controller finishing its load. The timeout only turns
// a real hang into a failure instead of a stuck run.
const Duration _hang = Duration(seconds: 20);

/// Completes when [vm]'s state satisfies [done] (now or on a later change).
Future<void> _state<T>(AiTidyController<T> vm, bool Function(AiTidyState<T>) done) {
  if (done(vm.state.value)) return Future<void>.value();
  final Completer<void> c = Completer<void>();
  void listen() {
    if (!c.isCompleted && done(vm.state.value)) c.complete();
  }

  vm.state.addListener(listen);
  return c.future.timeout(_hang).whenComplete(() => vm.state.removeListener(listen));
}

/// The saved file once every queued save and clear has landed ('' when there is none).
Future<String> _saved(TidyRunFile f) async {
  await f.settled;
  return f.file!.existsSync() ? f.file!.readAsStringSync() : '';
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
    await vm.loading.timeout(_hang);
    await _state(vm, (AiTidyState<CleanedText> s) => s.readiness is AiReadinessReady);
    return vm;
  }

  test('killed mid-run: the answers already given come back as a review, and Apply forgets the saved run', () async {
    final CleanUpController first = await started();
    first.selectOnly(first.state.value.recipes);
    first.run();
    await gateway.reached(3).timeout(_hang); // two answered, the third never will
    expect(await _saved(first.runFile), contains('Bean soup'));
    expect(first.state.value.stage, AiStage.running);
    // The phone kills Coquina here: the first controller is simply never heard from again.

    final CleanUpController second = await started();
    expect(second.state.value.stage, AiStage.review);
    final AiTidyState<CleanedText> s = second.state.value;
    expect(s.rows.map((AiRow<CleanedText> r) => r.value.title).toList(), <String>['Apple pie', 'Bean soup']);
    expect(s.stopped, AiTidyController.interrupted);
    expect(s.used, 2);

    for (final AiRow<CleanedText> r in s.rows) {
      second.setAccepted(r.recipe.id, true);
    }
    second.applyAccepted();
    await _state(second, (AiTidyState<CleanedText> s) => s.stage == AiStage.done);
    expect(second.state.value.result!.changed, 2);
    expect(await _saved(second.runFile), '');
    expect((await cloud.data.recipes.all()).map((Recipe r) => r.title).toSet(), <String>{'Apple pie', 'Bean soup', 'carot cake'});

    final CleanUpController third = await started();
    expect(third.state.value.stage, AiStage.pick);
  });

  test('a finished run waits for review across a restart until it is thrown away', () async {
    gateway.answers.add(_ok('Carrot cake')); // fixes 'carot cake'
    final CleanUpController first = await started();
    first.selectOnly(first.state.value.recipes);
    first.run();
    await _state(first, (AiTidyState<CleanedText> s) => s.stage == AiStage.review);
    expect(await _saved(first.runFile), contains('"finished":true'));

    final CleanUpController again = await started();
    expect(again.state.value.stage, AiStage.review);
    expect(again.state.value.rows.length, 3);
    expect(again.state.value.stopped, isNull);
    again.reset();
    await again.loading.timeout(_hang);
    // Start over must not bring the thrown-away review back (the read used to race the clear).
    expect(again.state.value.stage, AiStage.pick);
    expect(again.state.value.loaded, isTrue);
    expect(await _saved(again.runFile), '');
  });

  test('a read waits for the saves and clears asked for before it (Start over used to bring the review back)', () async {
    final TidyRunFile f = TidyRunFile(file: file);
    await f.write(<String, Object?>{'finished': true});
    for (int i = 0; i < 20; i++) {
      unawaited(f.clear());
      expect(await f.read(), isNull);
      unawaited(f.write(<String, Object?>{'n': i}));
      expect((await f.read())?['n'], i);
    }
  });

  test('the saved file round-trips a cleaned recipe exactly', () {
    final CleanUpController vm = CleanUpController(cloud);
    const CleanedText t = CleanedText('Soup', <String>['1 egg'], <String>['Cook.'], <String>['Fixed a typo']);
    expect(vm.valueFromJson(vm.valueToJson(t)), t);
    expect(vm.valueFromJson(<String, Object?>{'title': 'x'}), isNull);
    vm.dispose();
  });
}
