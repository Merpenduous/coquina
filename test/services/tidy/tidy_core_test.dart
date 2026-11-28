// Port of core/src/test/.../tidy/TidyCoreTest.kt (Robolectric there): applying, undo, guards, AI runs, and recipe photos
// across sync. No network, no real AI. AppContainer.inMemory is CloudServices.inMemory; the sync service is separate,
// as in Kotlin.
import 'dart:io';

import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/tidy_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/domain/tidy/organize.dart';
import 'package:coquina/domain/tidy/pantry_tidy.dart';
import 'package:coquina/services/ai/ai_callable.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/sync/firestore_sync_service.dart';
import 'package:coquina/services/sync/sync_scheduler.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:coquina/services/tidy/tidy_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/part2.dart';
import '../sync/fake_sync_remote.dart';

class _Script implements AiGateway {
  _Script(this.quota, this.answers);

  final AiQuota? quota;
  final List<AiResult> answers;
  int asked = 0;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked++;
    return answers.removeAt(0);
  }

  @override
  Future<AiQuota?> remaining() async => quota;
}

/// Offline (no answer, no quota) for the first [offlineFor] asks, then answers [answer] with a quota.
class _Offline implements AiGateway {
  _Offline({required this.offlineFor, required this.answer, this.onAsk});

  final int offlineFor;
  final AiResult answer;
  final void Function()? onAsk;
  int asked = 0;

  bool get _down => asked <= offlineFor;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked++;
    onAsk?.call();
    return _down ? const AiResultError(FunctionsAiGateway.offlineMessage) : answer;
  }

  @override
  Future<AiQuota?> remaining() async => _down ? null : const AiQuota(0, 30, null, false);
}

class _Lost implements AiGateway {
  int count = 4;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    count++;
    return const AiResultError(FunctionsAiGateway.timeoutMessage);
  }

  @override
  Future<AiQuota?> remaining() async => AiQuota(count, 30, null, false);
}

void main() {
  int now = 1000;
  late FakeAuthService auth;
  late CloudServices c;
  late FakeSyncRemote remote;
  late FirestoreSyncService sync;
  const String path = 'users/u1/recipes';
  final List<Directory> temps = <Directory>[];

  setUp(() {
    now = 1000;
    auth = FakeAuthService();
    c = CloudServices.inMemory(clock: () => now++, auth: auth);
    remote = FakeSyncRemote();
    sync = FirestoreSyncService(
      db: c.data.db,
      settings: c.data.settings,
      auth: auth,
      clock: () => now++,
      remote: () => remote,
      scheduler: SyncScheduler.of(() {}),
      observeAuth: false,
    );
  });

  tearDown(() async {
    await sync.dispose();
    await c.close();
    for (final Directory d in temps) {
      deleteQuietly(d);
    }
    temps.clear();
  });

  Future<void> signIn() async {
    const AuthUser u = AuthUser('u1', null, 'Cook', null);
    auth.setUser(u);
    await sync.onUserChanged(u.uid);
  }

  Future<Recipe> save(String title, List<String> lines) => c.data.recipes.save(Recipe('', title,
      ingredients: lines.map(IngredientParser.parse).toList(), steps: const <Step>[Step('Mix it.')]));

  String photoFile() {
    final Directory d = tempDir('photo');
    temps.add(d);
    final File f = File('${d.path}${Platform.pathSeparator}photo${temps.length}.jpg')..writeAsBytesSync(<int>[1]);
    return f.absolute.path;
  }

  // ---- organize / clean up ----

  test('organize_appliesUndoesAndSkipsStale', () async {
    final Recipe a = await save('Chili', <String>['1 lb beef']);
    final Recipe b = await save('Cake', <String>['2 eggs']);
    // Another phone (or screen) tagged b after the review was made.
    await c.data.recipes.update(b.id, (Recipe it) => it.copyWith(tags: <String>['Sweet']));
    (Recipe, OrganizeSuggestion) s(Recipe r) =>
        (r, OrganizeSuggestion(r.id, const <Course>[Course.dinner], const <String>['Beef'], 'Texan'));
    final ApplyResult r = await c.tidy.applyOrganize(<(Recipe, OrganizeSuggestion)>[s(a), s(b)], replace: false);
    expect(r.changed, 1);
    expect(r.stale, <String>['Cake']);
    expect((await c.data.recipes.get(a.id))!.tags, <String>['Beef', 'Texan']);
    expect((await c.data.recipes.get(b.id))!.tags, <String>['Sweet']);
    // Tags edited since: Undo leaves those and still puts the course back.
    await c.data.recipes.update(a.id, (Recipe it) => it.copyWith(tags: <String>[...it.tags, 'Mine']));
    final UndoResult u = await c.tidy.undo(r.batchId!);
    expect(u.leftAlone, 1);
    expect((await c.data.recipes.get(a.id))!.tags, <String>['Beef', 'Texan', 'Mine']);
    expect((await c.data.recipes.get(a.id))!.courses, <Course>[]);
    expect(await c.tidy.undoable(), isEmpty);
  });

  test('cleanUp_originalComesBackAfterARestart_andOnlyChangedFieldsSync', () async {
    await signIn();
    final Recipe a = await save('chili', <String>['1 lb beef']);
    await sync.drainOnce();
    final int stamp = remote.doc(path, a.id)!.tsOf('notes');
    final ApplyResult r = await c.tidy.applyCleanUp(<(Recipe, CleanedText)>[
      (a, const CleanedText('Chili', <String>['1 lb beef'], <String>['Mix it.'], <String>[])),
    ]);
    expect((await c.data.recipes.get(a.id))!.title, 'Chili');
    await sync.drainOnce();
    expect(remote.doc(path, a.id)!.tsOf('notes'), stamp);
    expect(remote.doc(path, a.id)!.tsOf('title') > stamp, isTrue);
    await c.tidy.undo(r.batchId!);
    expect((await c.data.recipes.get(a.id))!.title, 'chili');
    // A removed recipe, or one edited meanwhile, is never written.
    await c.data.recipes.delete(a.id);
    expect(
        (await c.tidy.applyCleanUp(<(Recipe, CleanedText)>[
          (a, const CleanedText('X', <String>['1 lb beef'], <String>['Mix it.'], <String>[])),
        ]))
            .stale,
        <String>['chili']);
    expect(await c.data.recipes.get(a.id), isNull);
  });

  test('staleRecipeIsNotEvenTouched', () async {
    final Recipe a = await save('Chili', <String>['1 lb beef']);
    final Recipe edited = (await c.data.recipes.update(a.id, (Recipe it) => it.copyWith(title: 'Edited')))!;
    await c.tidy.applyCleanUp(<(Recipe, CleanedText)>[
      (a, const CleanedText('New', <String>['1 lb beef'], <String>['Mix it.'], <String>[])),
    ]);
    expect(await c.data.recipes.get(a.id), edited);
  });

  test('storeSurvivesOnDisk_andBelongsToOneAccount', () async {
    final Directory d = tempDir('tidy');
    temps.add(d);
    final File file = File('${d.path}${Platform.pathSeparator}tidy.json');
    const UndoBatch batch = UndoBatch('b1', TidyTool.pantry, 'x', 1, uid: 'u1', removed: <Recipe>[Recipe('r', 'R')]);
    await TidyStore(file).update((TidyData it) => it.copyWith(batches: <UndoBatch>[batch], notDuplicates: <String>{'a|b'}));
    final TidyStore again = TidyStore(file);
    expect((await again.load()).batches, <UndoBatch>[batch]);
    expect((await again.load()).notDuplicates, <String>{'a|b'});
    final TidyRepository repo = TidyRepository(
      db: c.data.db,
      recipes: c.data.recipes,
      pantry: c.data.pantry,
      plan: c.data.plan,
      grocery: c.data.grocery,
      store: again,
      clock: () => 1,
      uid: () => 'someone-else',
    );
    expect(await repo.undoable(), isEmpty);
    expect(await repo.undo('b1'), const UndoResult(0, 0));
    expect(await c.data.recipes.get('r'), isNull);
    await again.clear();
    expect(file.existsSync(), isFalse);
  });

  // ---- duplicates ----

  test('merge_repointsEverythingAndUndoes', () async {
    await signIn();
    final Recipe keep = await save('Chili', <String>['1 lb beef', '1 onion']);
    final Recipe other = await save('Chili', <String>['1 lb beef']);
    await c.data.plan.upsert(PlanEntry('p1', 100, PlanKind.recipe, 'Chili', recipeId: other.id));
    await c.data.plan.upsert(const PlanEntry('p2', 101, PlanKind.recipe, 'Soup', recipeId: 'else'));
    await c.data.recipes.logCook(CookLog('l1', other.id, 5, rating: 4, note: 'good'));
    await c.data.grocery.addItems(<GroceryItem>[
      GroceryItem('g1', 'beef', 'Beef', sources: <String>[GroceryMerger.recipeSource(other.id), 'plan:p1']),
    ]);
    final Recipe k = (await c.data.recipes.get(keep.id))!;
    final Recipe o = (await c.data.recipes.get(other.id))!;

    final ApplyResult r = await c.tidy.mergeDuplicates(k, <Recipe>[o]);
    expect(r.changed, 1);
    expect(await c.data.recipes.get(other.id), isNull);
    final Recipe merged = (await c.data.recipes.get(keep.id))!;
    expect(merged.rating, 4);
    expect(merged.cookedCount, 1);
    expect((await c.data.plan.range(100, 100)).single.recipeId, keep.id);
    expect((await c.data.plan.range(101, 101)).single.recipeId, 'else');
    expect((await c.data.db.cookLogDao().observeFor(keep.id).first).single.id, 'l1');
    expect((await c.data.grocery.all()).single.sources, <String>[GroceryMerger.recipeSource(keep.id), 'plan:p1']);
    await sync.drainOnce();
    expect(remote.doc(path, other.id)!.isDeleted, isTrue);
    expect(remote.doc('users/u1/plan', 'p1')!.fields['recipeId'], JsonPrimitive(keep.id));

    final UndoResult u = await c.tidy.undo(r.batchId!);
    expect(u.leftAlone, 0);
    expect((await c.data.recipes.get(other.id))!.copyWith(updatedAt: 0), o.copyWith(updatedAt: 0));
    expect((await c.data.recipes.get(keep.id))!.copyWith(updatedAt: 0), k.copyWith(updatedAt: 0));
    expect((await c.data.plan.range(100, 100)).single.recipeId, other.id);
    expect((await c.data.db.cookLogDao().observeFor(other.id).first).single.id, 'l1');
    expect((await c.data.grocery.all()).single.sources, <String>[GroceryMerger.recipeSource(other.id), 'plan:p1']);
    await sync.drainOnce();
    expect(remote.doc(path, other.id)!.isDeleted, isFalse);
  });

  test('merge_refusesWhenACopyChangedMeanwhile', () async {
    final Recipe keep = await save('Chili', <String>['1 lb beef']);
    final Recipe other = await save('Chili', <String>['1 lb beef']);
    await c.data.recipes.setRating(other.id, 5);
    final ApplyResult r = await c.tidy.mergeDuplicates(keep, <Recipe>[other]);
    expect(r.changed, 0);
    expect(r.stale, <String>['Chili']);
    expect(await c.data.recipes.get(other.id), isNotNull);
    await c.tidy.markNotDuplicates(<Recipe>[keep, other]);
    expect((await c.tidy.notDuplicates()).length, 1);
  });

  // ---- pantry ----

  test('pantry_mergeUndoAndStale', () async {
    final PantryItem a = PantryItem('a', 'Egg', category: PantryCategory.fridge).withFraction(0.2);
    final PantryItem b = PantryItem('b', 'eggs', category: PantryCategory.fridge).withFraction(0.9);
    await c.data.pantry.upsert(<PantryItem>[a, b]);
    final List<PantryMerge> review = PantryTidy.merges(await c.data.pantry.all());
    final ApplyResult r = await c.tidy.mergePantry(review);
    expect(r.changed, 1);
    expect((await c.data.pantry.all()).single.fraction, closeTo(0.9, 1e-9));
    expect((await c.tidy.undo(r.batchId!)).leftAlone, 0);
    expect(<String, double>{for (final PantryItem it in await c.data.pantry.all()) it.id: it.fraction},
        <String, double>{'a': 0.2, 'b': 0.9});
    // Someone used an egg since the review: nothing is merged.
    await c.data.pantry.setLevel((await c.data.pantry.all()).firstWhere((PantryItem it) => it.id == 'a'), PantryLevel.out);
    expect((await c.tidy.mergePantry(review)).changed, 0);
    expect((await c.data.pantry.all()).length, 2);
  });

  // ---- AI runs ----

  const AiQuota quota = AiQuota(0, 30, null, false);
  AiResult organizeOk(int n) => AiResultOk(
      '{"recipes":[${List<String>.generate(n, (int i) => '{"id":"${i + 1}","courses":["Dinner"],"tags":["Quick"],"cuisine":""}').join(',')}]}',
      5);
  AiResult tidyOk(String title) => AiResultOk('{"title":"$title","ingredients":["1 egg"],"steps":["Cook."],"changes":[]}', 5);
  List<Recipe> box(int n) => List<Recipe>.generate(
      n,
      (int i) => Recipe('r${i + 1}', 'R',
          ingredients: <Ingredient>[IngredientParser.parse('1 egg')], steps: const <Step>[Step('Cook.')]));

  // 1.0.36 (Todd's iPhone, 2026-11-28 05:18Z): the connection went after 28 recipes and the run stopped.
  test('cleanUpRun_offline_waitsForTheConnection_andCarriesOnWithTheSameRecipe', () async {
    final _Offline g = _Offline(offlineFor: 3, answer: tidyOk('R'));
    final AiRun<CleanedText> run = await TidyAi(g, () => true,
            offlineWaits: const <Duration>[Duration.zero, Duration.zero, Duration.zero, Duration.zero])
        .cleanUp(box(3));
    expect(run.stopped, isNull);
    expect(run.results.length, 3);
    expect(g.asked, 3 + 3); // three lost tries for the first recipe, then one each
  });

  test('cleanUpRun_offlineLongerThanTheWaits_stopsAsBefore', () async {
    final _Offline g = _Offline(offlineFor: 99, answer: tidyOk('R'));
    final AiRun<CleanedText> run =
        await TidyAi(g, () => true, offlineWaits: const <Duration>[Duration.zero, Duration.zero]).cleanUp(box(2));
    expect(run.stopped, '${FunctionsAiGateway.offlineMessage} ${TidyAi.mayCount}');
    expect(g.asked, 3);
  });

  test('cleanUpRun_stoppedWhileWaiting_stopsThere', () async {
    bool going = true;
    final _Offline g = _Offline(offlineFor: 99, answer: tidyOk('R'), onAsk: () => going = false);
    final AiRun<CleanedText> run =
        await TidyAi(g, () => true, offlineWaits: const <Duration>[Duration.zero]).cleanUp(box(2), keepGoing: () => going);
    expect(run.stopped, TidyAi.stopped);
  });

  test('theServersCountedFalse_reachesTheResult_andAnOlderServerReadsAsCounted', () {
    expect((AiResponses.toResult(<String, Object?>{'ok': true, 'text': '{}', 'counted': false}) as AiResultOk).counted,
        isFalse);
    expect((AiResponses.toResult(<String, Object?>{'ok': true, 'text': '{}'}) as AiResultOk).counted, isTrue);
  });

  test('cleanUpRun_anAnswerTheServerGaveBack_isNotCountedAsUsed', () async {
    final _Script g = _Script(quota, <AiResult>[
      AiResultOk('{"title":"R","ingredients":["1 egg"],"steps":["Cook."],"changes":[],"unchanged":true}', 5, counted: false),
      tidyOk('R'),
    ]);
    final AiRun<CleanedText> run = await TidyAi(g, () => true).cleanUp(box(2));
    expect(run.results.length, 2);
    expect(run.used, 1);
  });

  test('organizeRun_stopsCleanlyAtTheLimit_keepingWhatCame', () async {
    final _Script g = _Script(quota, <AiResult>[organizeOk(20), const AiResultLimitReached('No more this month.', null)]);
    final AiRun<OrganizeSuggestion> run = await TidyAi(g, () => true).organize(box(45));
    expect(g.asked, 2);
    expect(run.results.length, 20);
    expect(run.used, 1);
    expect(run.stopped, 'No more this month.');
  });

  test('runs_neverAskWhenSignedOut_andTellStubAndOldServerApart', () async {
    final _Script g = _Script(quota, <AiResult>[]);
    expect((await TidyAi(g, () => false).organize(box(1))).stopped, FunctionsAiGateway.signInMessage);
    expect(g.asked, 0);
    expect(await TidyAi(g, () => false).readiness(), AiReadiness.signedOut);
    final AiRun<OrganizeSuggestion> stub =
        await TidyAi(_Script(quota, <AiResult>[const AiResultOk('{"stub":true,"recipes":[]}', 5)]), () => true).organize(box(1));
    expect(stub.results, isEmpty);
    expect(stub.stopped, FunctionsAiGateway.notOnYetMessage);
    // The server counts a stand-in answer, so it is not reported as free.
    expect(stub.used, 1);
    // An older server refuses the kind (INVALID_ARGUMENT); another kind keeps the plain message.
    final FunctionsAiGateway old = FunctionsAiGateway(
      callable: (String name, Map<String, Object?>? _, int _) async {
        if (name == FunctionsAiGateway.getQuota) return <String, Object?>{'used': 0, 'limit': 30};
        throw AiCallException(AiCallError.invalidArgument);
      },
      signedIn: () => true,
    );
    expect((await TidyAi(old, () => true).organize(box(1))).stopped, FunctionsAiGateway.notOnYetMessage);
    expect((await TidyAi(old, () => true).cleanUp(box(1))).stopped, FunctionsAiGateway.notOnYetMessage);
    expect(((await old.ask(AiKind.ask, '{}')) as AiResultError).message, FunctionsAiGateway.genericMessage);
  });

  test('cleanUpRun_skipsARefusedRecipe_stopsOffline_andNeverRetries', () async {
    const AiResult offline = AiResultError(FunctionsAiGateway.offlineMessage);
    final _Script g = _Script(quota, <AiResult>[offline, tidyOk('R'), tidyOk('Vegan R'), tidyOk('R')]);
    final AiRun<CleanedText> run = await TidyAi(g, () => true).cleanUp(box(4));
    expect(g.asked, 4);
    expect(run.results.length, 2);
    expect(run.skipped.map(((String, String) it) => it.$2).toList(), <String>[TidyAi.notAnswered, TidyAi.notSafe]);
    expect(run.used, 3);
    expect(run.stopped, isNull);
    final _Script down = _Script(null, <AiResult>[offline]);
    expect((await TidyAi(down, () => true).cleanUp(box(3))).stopped, '${FunctionsAiGateway.offlineMessage} ${TidyAi.mayCount}');
    expect(await TidyAi(down, () => true).readiness(), AiReadiness.offline);
    final _Script bad = _Script(quota, <AiResult>[tidyOk('Vegan'), tidyOk('Vegan'), tidyOk('R')]);
    expect((await TidyAi(bad, () => true).cleanUp(box(3))).stopped, TidyAi.keepsFailing);
    expect(bad.asked, 2);
    final _Script timeout = _Script(quota, <AiResult>[const AiResultError(FunctionsAiGateway.timeoutMessage)]);
    expect((await TidyAi(timeout, () => true).cleanUp(box(2))).stopped,
        '${FunctionsAiGateway.timeoutMessage} ${TidyAi.mayCount}');
  });

  // 1.0.12: Todd's 1.0.11 run. The server refused an answer, the quota read could not answer in time (the app was
  // frozen), and Clean up told him to check his connection on working Wi-Fi. A 1.0.12 server says "refused" itself.
  test('cleanUpRun_serverSaysRefused_skipsWithoutAQuotaRead_andModelDownIsNotBlamedOnTheConnection', () async {
    const AiResult refused = AiResultError(FunctionsAiGateway.refusedMessage);
    final _Script g = _Script(null, <AiResult>[tidyOk('R'), refused, tidyOk('R'), tidyOk('R')]);
    final AiRun<CleanedText> run = await TidyAi(g, () => true).cleanUp(box(4));
    expect(g.asked, 4);
    expect(run.stopped, isNull);
    expect(run.skipped.map(((String, String) it) => it.$2).toList(), <String>[TidyAi.notAnswered]);
    final _Script twice = _Script(null, <AiResult>[refused, refused, tidyOk('R')]);
    expect((await TidyAi(twice, () => true).cleanUp(box(3))).stopped, TidyAi.keepsFailing);
    final _Script down = _Script(null, <AiResult>[const AiResultError(FunctionsAiGateway.modelDownMessage)]);
    final String? stopped = (await TidyAi(down, () => true).cleanUp(box(2))).stopped;
    expect(stopped, FunctionsAiGateway.modelDownMessage);
    expect(stopped, isNot(contains('connection.')));
  });

  /// The server counted a help whose answer never came: the screen shows the server's count.
  test('run_lostAnswerIsReportedAsUsed', () async {
    expect((await TidyAi(_Lost(), () => true).organize(box(2))).used, 1);
  });

  // ---- cut short / undo slots ----

  // Kotlin cancels the screen's coroutine as soon as the undo list is written and checks the write still finished
  // (NonCancellable). A Dart future cannot be cancelled: "leaving" here is the caller no longer waiting once the undo
  // list is written; the write must still run to its end and stay undoable.
  test('applyRunsToTheEndAndStaysUndoable_whenTheScreenIsLeft', () async {
    final List<Recipe> all = <Recipe>[for (int i = 1; i <= 5; i++) await save('R$i', <String>['1 egg'])];
    final Future<ApplyResult> apply = c.tidy.applyOrganize(<(Recipe, OrganizeSuggestion)>[
      for (final Recipe it in all) (it, OrganizeSuggestion(it.id, const <Course>[Course.dinner], const <String>['Quick'] /* 1.0.25: one letter is a junk tag */, '')),
    ], replace: false);
    // Left in the middle: the undo list is written before the first recipe is, and leaving stops nothing.
    await c.data.tidyStore.data.stream.firstWhere((TidyData it) => it.batches.isNotEmpty);
    await apply;
    for (final Recipe it in all) {
      expect((await c.data.recipes.get(it.id))!.tags, <String>['Quick']);
    }
    final UndoBatch batch = (await c.tidy.undoable()).single;
    expect(batch.recipes.length, 5);
    expect(await c.tidy.undo(batch.id), const UndoResult(5, 0));
    for (final Recipe it in all) {
      expect((await c.data.recipes.get(it.id))!.tags, isEmpty);
    }
  });

  /// The app died after the undo list was written but before all of it was applied.
  test('undoOfACutShortBatch_putsBackWhatWasWrittenAndLeavesTheRest', () async {
    final Recipe a = await save('A', <String>['1 egg']);
    final Recipe b = await save('B', <String>['1 egg']);
    final Recipe x = await save('X', <String>['1 egg']);
    await c.data.recipes.update(a.id, (Recipe it) => it.copyWith(tags: <String>['T']));
    final List<RecipeChange> changes = <RecipeChange>[
      for (final Recipe it in <Recipe>[a, b]) RecipeChange(it, it.copyWith(tags: <String>['T'])),
    ];
    await c.data.tidyStore.update((TidyData it) => it.copyWith(
        batches: <UndoBatch>[UndoBatch('cut', TidyTool.organize, 'x', 1, recipes: changes, removed: <Recipe>[x])]));
    expect((await c.tidy.undo('cut')).leftAlone, 0);
    for (final Recipe it in <Recipe>[a, b]) {
      expect((await c.data.recipes.get(it.id))!.tags, isEmpty);
    }
    expect(await c.data.recipes.get(x.id), isNotNull);
  });

  test('mergesNeverPushOutACleanUp', () async {
    final TidyStore store = TidyStore(null);
    UndoBatch add(String id, TidyTool tool, [String? uid = 'u1']) => UndoBatch(id, tool, 'x', 1, uid: uid);
    await store.update((TidyData it) => it.copyWith(batches: <UndoBatch>[add('clean', TidyTool.cleanUp)]));
    for (int n = 0; n < 60; n++) {
      await store.update((TidyData it) => it.copyWith(batches: <UndoBatch>[add('d$n', TidyTool.duplicates), ...it.batches]));
    }
    final List<UndoBatch> left = (await store.load()).batches;
    expect(left.any((UndoBatch it) => it.id == 'clean'), isTrue);
    expect(left.where((UndoBatch it) => it.tool == TidyTool.duplicates).length, TidyStore.maxBatches);
    expect(left.any((UndoBatch it) => it.id == 'd59'), isTrue);
    expect(left.any((UndoBatch it) => it.id == 'd0'), isFalse);
  });

  /// Another account signs in and the first comes back: its photo files on this phone come back with it.
  test('switchingAccountsAndBackKeepsThisPhonesPhotos', () async {
    await signIn();
    final String p = photoFile();
    final Recipe r = await c.data.recipes.save(Recipe('', 'Mine', photo: p));
    await sync.drainOnce();
    await sync.onUserChanged(null);
    auth.setUser(const AuthUser('u2', null, 'Other', null));
    await sync.onUserChanged('u2');
    expect(await c.data.recipes.get(r.id), isNull);
    // The same recipe id in the other account does not get it.
    remote.remoteWrite('users/u2/recipes', r.id, StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Theirs')}, 9000));
    await sync.pullAll();
    expect((await c.data.recipes.get(r.id))!.photo, isNull);
    await sync.onUserChanged(null);
    await signIn();
    await sync.pullAll();
    expect((await c.data.recipes.get(r.id))!.title, 'Mine');
    expect((await c.data.recipes.get(r.id))!.photo, p);
  });

  test('cleanUpRun_leavesOutHugeAndEmptyRecipesBeforeSpending_andStopsOnRequest', () async {
    final _Script g = _Script(quota, <AiResult>[tidyOk('R')]);
    final Recipe huge = box(1).single.copyWith(id: 'h', steps: <Step>[Step('x' * 13000)]);
    final AiRun<CleanedText> run =
        await TidyAi(g, () => true).cleanUp(<Recipe>[huge, const Recipe('e', 'Empty'), ...box(1)]);
    expect(g.asked, 1);
    expect(run.skipped.map(((String, String) it) => it.$2).toList(), <String>[TidyAi.tooLong, TidyAi.nothingToTidy]);
    final _Script g2 = _Script(quota, <AiResult>[tidyOk('R'), tidyOk('R')]);
    expect((await TidyAi(g2, () => true).cleanUp(box(2), keepGoing: () => g2.asked < 1)).stopped, TidyAi.stopped);
    expect(g2.asked, 1);
  });

  test('usesLeft_isTheSmallerOfMonthAndDay', () {
    expect(const AiReadinessReady(AiQuota(0, 30, null, false, usedToday: 13, dailyLimit: 15)).usesLeft, 2);
  });

  // ---- photos and sync ----

  test('localPhotoPathIsNeverUploaded_andAWebPhotoStays', () async {
    await signIn();
    final String p = photoFile();
    final Recipe r = await c.data.recipes.save(Recipe('', 'Photo', photo: p));
    await sync.drainOnce();
    expect(remote.doc(path, r.id)!.fields.containsKey('photo'), isFalse);
    expect((await c.data.recipes.get(r.id))!.photo, p);
    final Recipe web = await c.data.recipes.save(const Recipe('', 'Web', photo: 'https://a/x.jpg'));
    await sync.drainOnce();
    expect(remote.doc(path, web.id)!.fields['photo'], JsonPrimitive('https://a/x.jpg'));
    // Replaced by a file on this phone: others keep the web photo, this phone keeps its file after a pull.
    await c.data.recipes.update(web.id, (Recipe it) => it.copyWith(photo: p));
    await sync.drainOnce();
    await sync.pullAll();
    expect(remote.doc(path, web.id)!.fields['photo'], JsonPrimitive('https://a/x.jpg'));
    expect((await c.data.recipes.get(web.id))!.photo, p);
  });

  test('wholeRowUploadAtFirstSignInDropsThePathToo', () async {
    final String p = photoFile();
    final Recipe r = await c.data.recipes.save(Recipe('', 'Made signed out', photo: p));
    await signIn();
    await sync.drainOnce();
    expect(remote.doc(path, r.id)!.fields['title'], JsonPrimitive('Made signed out'));
    expect(remote.doc(path, r.id)!.fields.containsKey('photo'), isFalse);
    expect((await c.data.recipes.get(r.id))!.photo, p);
  });

  test('queuedByAnOlderVersion_pathIsDroppedAtPush', () async {
    await signIn();
    await c.data.db.syncOutboxDao().enqueue(
        const SyncOutboxEntity(collection: path, docId: 'old', fieldsJson: '{"title":"Old","photo":"/data/x.jpg"}', createdAt: 5));
    await c.data.db.syncOutboxDao().enqueue(
        const SyncOutboxEntity(collection: path, docId: 'only', fieldsJson: '{"photo":"/data/x.jpg"}', createdAt: 5));
    expect(await sync.drainOnce(), isTrue);
    expect(remote.doc(path, 'old')!.fields.keys.toSet(), <String>{'title'});
    expect(remote.doc(path, 'only'), isNull);
    expect(await c.data.db.syncOutboxDao().count(), 0);
  });

  test('anotherPhonesPathNeverReplacesAPhotoHere', () async {
    await signIn();
    final String p = photoFile();
    final Recipe mine = await c.data.recipes.save(Recipe('', 'Mine', photo: p));
    final Recipe web = await c.data.recipes.save(const Recipe('', 'Web', photo: 'https://a/x.jpg'));
    final Recipe none = await c.data.recipes.save(const Recipe('', 'None'));
    await sync.drainOnce();
    for (final Recipe r in <Recipe>[mine, web, none]) {
      final StampedDoc change = StampedDoc.stamped(
          <String, JsonElement>{'photo': JsonPrimitive('/other/phone.jpg'), 'notes': JsonPrimitive('hi')}, 9000000);
      remote.remoteWrite(path, r.id, change);
    }
    await sync.pullAll();
    expect((await c.data.recipes.get(mine.id))!.photo, p);
    expect((await c.data.recipes.get(web.id))!.photo, 'https://a/x.jpg');
    expect((await c.data.recipes.get(mine.id))!.notes, 'hi');
    // A dead path that is already there stays as it is (shown as no photo) and is not written back as "none".
    expect((await c.data.recipes.get(none.id))!.photo, '/other/phone.jpg');
    expect(await c.data.db.syncOutboxDao().count(), 0);
  });

  test('restorePhoto_setsOnlyThePhoto_neverOverwrites_andQueuesNothing', () async {
    await signIn();
    final Recipe lost = await c.data.recipes.save(const Recipe('', 'Lost', photo: '/gone.jpg'));
    final Recipe web = await c.data.recipes.save(const Recipe('', 'Web', photo: 'https://a/x.jpg'));
    await sync.drainOnce();
    final String p = photoFile();
    expect(await c.data.recipes.restorePhoto(lost.id, p), isTrue);
    expect(await c.data.recipes.get(lost.id), lost.copyWith(photo: p));
    expect(await c.data.recipes.restorePhoto(lost.id, photoFile()), isFalse);
    expect(await c.data.recipes.restorePhoto(web.id, p), isFalse);
    expect(await c.data.db.syncOutboxDao().count(), 0);
    // And the old server copy (dead path) coming down again does not take it away.
    remote.remoteWrite(path, lost.id, StampedDoc.stamped(<String, JsonElement>{'photo': JsonPrimitive('/gone.jpg')}, 9000000));
    await sync.pullAll();
    expect((await c.data.recipes.get(lost.id))!.photo, p);
  });
}
