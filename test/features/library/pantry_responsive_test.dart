// Twins of the recipe-box tests in the Kotlin PantryResponsiveTest (app/src/test/.../PantryResponsiveTest.kt):
// recipeSearchIsNotWorkedOutOnTheMainThread, recipeSearchFieldKeepsEveryLetter_andClears (5a), and the six pantry
// tests (5d). lastCrashIsInSignInDetails came with the account chunk (5e).
import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/recipe_search.dart';
import 'package:coquina/features/account/sign_in_details.dart';
import 'package:coquina/features/library/library_controller.dart';
import 'package:coquina/features/library/library_screen.dart';
import 'package:coquina/features/pantry/pantry_controller.dart';
import 'package:coquina/features/pantry/pantry_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/diagnostics/crash_log.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';
import '../support/harness.dart';

Future<void> _setUp(CloudServices c) async {
  await c.data.pantry.upsert(<PantryItem>[
    PantryItem('e', 'Eggs', category: PantryCategory.fridge),
    PantryItem('b', 'Butter', category: PantryCategory.fridge),
  ]);
  await c.data.recipes.saveAll(const <Recipe>[
    Recipe('r', 'Omelette', ingredients: <Ingredient>[Ingredient('2 eggs', name: 'eggs')]),
  ]);
}

Future<void> _until(String what, bool Function() done) async {
  final Stopwatch w = Stopwatch()..start();
  while (!done()) {
    if (w.elapsed > const Duration(seconds: 10)) fail('timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  /// Filtering the box runs on LibraryController's worker: nothing is worked out while that is held up.
  testWidgets('recipeSearchIsNotWorkedOutOnTheMainThread', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = CloudServices.inMemory(
        data: DataContainer.inMemory(settings: InMemorySettings(starterDone: true, firstRunDone: true)),
      );
      await c.data.seedIfNeeded();
      await _setUp(c);
      final List<void Function()> held = <void Function()>[];
      bool release = false;
      Future<T> worker<T>(T Function() job) {
        if (release) return Future<T>(job);
        final Completer<T> done = Completer<T>();
        held.add(() {
          try {
            done.complete(job());
          } on Object catch (e, s) {
            done.completeError(e, s);
          }
        });
        return done.future;
      }

      final LibraryController vm = LibraryController(c, RecipeSearchIndex(), work: worker);
      vm.setQuery('zzz');
      for (int i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(vm.state.value.query, '');
      release = true;
      for (final void Function() job in List<void Function()>.of(held)) {
        unawaited(Future<void>(job));
      }
      await _until(
        'nothing matches',
        () =>
            vm.state.value.query == 'zzz' &&
            (vm.state.value.boxRecipes ?? const <Recipe>[]).any((Recipe r) => r.id == 'r') &&
            vm.state.value.visible.isEmpty,
      );
      vm.setQuery('OMEL');
      await _until('found', () => vm.state.value.visible.any((Recipe r) => r.id == 'r'));
      vm.dispose();
      await c.close();
    });
  });

  testScreen('recipeSearchFieldKeepsEveryLetter_andClears', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester, seed: true);
    await tester.runAsync(() => _setUp(c));
    await pumpScreen(tester, c, LibraryScreen(onOpenRecipe: (_) {}, onImportLink: () {}, onWriteOwn: () {}));
    bool omelette() => shown('Omelette');
    await waitUntil(tester, omelette, what: 'Omelette');
    String typed = '';
    for (final String letter in 'zebra'.split('')) {
      typed += letter;
      await tester.enterText(find.byType(TextField), typed);
      await tester.pump();
    }
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, contains('zebra'));
    await waitUntil(tester, () => !omelette(), what: 'filtered');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, contains('zebra'));
    await tester.tap(find.bySemanticsLabel('Clear search').first);
    await waitUntil(tester, omelette, what: 'cleared');
  });

  // ---------------------------------------------------------------------------------------------- 5d: the pantry

  /// Kotlin TestRecipeApp's container (first run and starter done, AppContainer.inMemory's fixed clock).
  Future<CloudServices> container() async {
    final CloudServices c = CloudServices.inMemory(
      data: DataContainer.inMemory(settings: InMemorySettings(starterDone: true, firstRunDone: true)),
    );
    await _setUp(c);
    return c;
  }

  List<String> names(PantryUiState s) => <String>[
        for (final (PantryCategory _, List<PantryItem> l) in s.groups)
          for (final PantryItem p in l) p.name,
      ];

  List<PantryItem> items(PantryUiState s) => <PantryItem>[
        for (final (PantryCategory _, List<PantryItem> l) in s.groups) ...l,
      ];

  testWidgets('listSearchAndTapsDoNotWaitForCanMake', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = await container();
      final Completer<void> gate = Completer<void>();
      final PantryController vm = PantryController(c, canMakeOf: (List<Recipe> r, List<PantryItem> p, CanMakeRun run) async {
        await gate.future;
        return canMakeCancellable(r, p, run);
      });
      await _until('list', () => names(vm.state.value).length == 2);
      expect(vm.state.value.canMake, isEmpty);
      vm.setQuery('egg');
      await _until('search', () => const ListEquality<String>().equals(names(vm.state.value), <String>['Eggs']));
      vm.setQuery('');
      await _until('cleared', () => names(vm.state.value).length == 2);
      vm.cycle(items(vm.state.value).firstWhere((PantryItem it) => it.id == 'b'));
      await _until('tap', () => items(vm.state.value).any((PantryItem it) => it.id == 'b' && it.level == PantryLevel.half));
      expect(vm.state.value.canMake, isEmpty);
      gate.complete();
      await _until('canMake fills in',
          () => const ListEquality<String>().equals(vm.state.value.canMake.map((Recipe it) => it.id).toList(), <String>['r']));
      vm.dispose();
      await c.close();
    });
  });

  testWidgets('anOutOfDateCanMakeIsDropped_andSearchStartsNone', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = await container();
      int started = 0;
      int cancelled = 0;
      final PantryController vm = PantryController(c, canMakeOf: (List<Recipe> r, List<PantryItem> p, CanMakeRun run) async {
        started++;
        if (started == 1) {
          // Kotlin awaitCancellation(): waits until a newer pantry makes this run out of date.
          await run.whenCancelled;
          cancelled++;
        }
        return canMakeCancellable(r, p, run);
      });
      await _until('first started', () => started == 1);
      vm.setQuery('e');
      vm.setQuery('eg');
      vm.setQuery('egg');
      await _until('search', () => vm.state.value.query == 'egg');
      expect(started, 1);
      vm.cycle(PantryItem('b', 'Butter', category: PantryCategory.fridge));
      await _until('restarted', () => cancelled == 1 && vm.state.value.canMake.length == 1);
      vm.dispose();
      await c.close();
    });
  });

  testWidgets('fiveFastTapsOnOneDrawnRow', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = await container();
      final PantryController vm = PantryController(c);
      await _until('list', () => names(vm.state.value).length == 2);
      final PantryItem drawn = items(vm.state.value).firstWhere((PantryItem it) => it.id == 'e');
      for (int i = 0; i < 5; i++) {
        vm.cycle(drawn); // FULL -> HALF -> LOW -> OUT -> FULL -> HALF
      }
      final Stopwatch w = Stopwatch()..start();
      while (true) {
        final PantryItem eggs = (await c.data.pantry.all()).firstWhere((PantryItem it) => it.id == 'e');
        if (eggs.level == PantryLevel.half && eggs.updatedAt >= 1700000000005) break;
        if (w.elapsed > const Duration(seconds: 10)) fail('timed out: five taps; now $eggs');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      vm.dispose();
      await c.close();
    });
  });

  testWidgets('aReadFailureIsAMessage_andTryAgainRecovers', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = await container();
      bool broken = true;
      final PantryController vm = PantryController(c,
          pantry: () => broken ? Stream<List<PantryItem>>.error(StateError('disk')) : c.data.pantry.observe());
      await _until('problem', () => vm.state.value.problem == PantryController.cantRead);
      broken = false;
      vm.retry();
      await _until('recovered', () => vm.state.value.problem == null && names(vm.state.value).length == 2);
      vm.dispose();
      await c.close();
    });
  });

  testWidgets('aFailingCanMakeLeavesThePantryWorking', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final CloudServices c = await container();
      final PantryController vm =
          PantryController(c, canMakeOf: (List<Recipe> r, List<PantryItem> p, CanMakeRun run) => throw StateError('x'));
      await _until('list', () => names(vm.state.value).length == 2);
      vm.setQuery('but');
      await _until('search', () => const ListEquality<String>().equals(names(vm.state.value), <String>['Butter']));
      vm.dispose();
      await c.close();
    });
  });

  testScreen('searchFieldKeepsEveryLetter_andTakesFocusOnce', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => _setUp(c));
    await pumpScreen(tester, c, PantryScreen(onOpenStarter: () {}));
    await openPantrySections(tester);
    await waitUntil(tester, () => shown('Eggs'), what: 'Eggs');
    await tester.tap(find.bySemanticsLabel('Search the pantry'));
    await tester.pump();
    final Finder field = find.byType(EditableText);
    // Kotlin assertIsFocused: the field took focus when the search button made it.
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    String typed = '';
    for (final String letter in 'butter'.split('')) {
      typed += letter;
      await tester.enterText(field, typed);
      await tester.pump();
    }
    expect(tester.widget<EditableText>(field).controller.text, contains('butter'));
    await waitUntil(tester, () => !shown('Eggs'), what: 'filtered');
    expect(tester.widget<EditableText>(field).controller.text, contains('butter'));
    await tester.tap(find.bySemanticsLabel('Close search'));
    await waitUntil(tester, () => shown('Eggs'), what: 'Eggs back');
    await waitUntil(tester, () => shown('You can make 1 recipe', substring: true), what: 'You can make');
  });

  testScreen('lastCrashIsInSignInDetails', (WidgetTester tester) async {
    // Kotlin CrashLog.Store(context): here the no-backup file the sheet is pointed at.
    final Directory dir = Directory.systemTemp.createTempSync('coquina-crash-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // Windows may still hold it; the temp folder is cleaned later.
      }
    });
    final File crashFile = File(p.join(dir.path, 'no_backup', CrashLog.fileName));
    CrashLogStore(crashFile).save(CrashLog.recordOf(
      const ThrowableInfo('java.lang.IllegalStateException', 'Pantry broke', null, <String>['androidx.room.X.y(X.kt:1)']),
      '0.2.11 (13)',
      1763930000000,
    ));
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    phone(tester, height: 3000);
    await pumpScreen(
      tester,
      c,
      Scaffold(body: SingleChildScrollView(child: SignInDetailsSheet(onClose: () {}))),
      platform: platform,
      overrides: <Override>[diagnosticsFilesProvider.overrideWithValue(DiagnosticsFiles(crash: crashFile))],
    );
    String text() => tester.widget<SelectableText>(find.byKey(const ValueKey<String>(signInDetailsTextTag))).data ?? '';
    await waitUntil(tester, () => text().contains('java.lang.IllegalStateException: Pantry broke'), what: 'the crash');
    expect(text().contains('Last crash'), isTrue);
    expect(text().contains('in 0.2.11 (13)'), isTrue);
    await tester.tap(find.text('Copy'));
    await waitForText(tester, 'Copied');
    final String clip = platform.copied.single;
    expect(clip.contains('Pantry broke'), isTrue);
    expect(clip.contains('@'), isFalse);
  });
}
