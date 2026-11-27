// Twins of the Kotlin Release026Test (app/src/test/.../Release026Test.kt, 3 tests): simplifyShowsWorkingWhileTheAiThinks
// (5b), longPressOnVersionOpensSignInDetailsAndCopiesIt and welcomeTaglineIsLatinForKitchenInItalics (5e). Kotlin's
// qualifiers were w360dp-h3000dp.
import 'dart:async';
import 'dart:io';

import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/account/sign_in_details.dart';
import 'package:coquina/features/firstrun/welcome_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/auth/sign_in_diagnostics.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:coquina/features/detail/detail_screen.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';
import '../support/harness.dart';

/// Kotlin's `slowAi`: FakeRecipeAi whose simplify waits for [gate].
class _SlowAi implements RecipeAi {
  _SlowAi(this.gate);

  final Completer<void> gate;
  final FakeRecipeAi _local = const FakeRecipeAi();

  @override
  Future<List<Step>> simplify(Recipe recipe) async {
    await gate.future;
    return _local.simplify(recipe);
  }

  @override
  Future<List<Step>?> simplifyFurther(Recipe recipe, List<Step> current, int pass) async => null;

  @override
  Future<CleanUpResult> cleanUp(Recipe recipe) => _local.cleanUp(recipe);

  @override
  Future<List<String>> suggestTags(Recipe recipe) => _local.suggestTags(recipe);

  @override
  Future<String?> substitute(String ingredientName) => _local.substitute(ingredientName);
}

void main() {
  /// Simplify through a slow AI: the card says it is working until the answer comes.
  testScreen('simplifyShowsWorkingWhileTheAiThinks', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final Completer<void> gate = Completer<void>();
    final CloudServices c = await testCloud(tester, ai: _SlowAi(gate));
    final Recipe recipe = SampleRecipes.all().firstWhere((Recipe it) => it.steps.length > 3);
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
    await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
    await waitForText(tester, 'Simplify and standardize', substring: true, ignoreCase: true);
    expect(shown(simplifyWorking, substring: true, ignoreCase: true), isFalse);
    await tester.ensureVisible(find.text('Simplify and standardize'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simplify and standardize'));
    await waitForText(tester, simplifyWorking, substring: true, ignoreCase: true);
    expect(simplifyWorking, FunctionsAiGateway.workingMessage);
    expect(find.bySemanticsLabel('Simplifying'), findsOneWidget);

    gate.complete();
    await waitUntil(tester, () => !shown(simplifyWorking, substring: true, ignoreCase: true), what: 'working gone');
    await waitForText(tester, 'Fewest steps, same result', substring: true, ignoreCase: true);
  });

  testScreen('longPressOnVersionOpensSignInDetailsAndCopiesIt', (WidgetTester tester) async {
    // A recorded failure, as the real sign-in would have left it (Kotlin SignInDiagnostics.Store(context)).
    final Directory dir = Directory.systemTemp.createTempSync('coquina-sign-in-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // Windows may still hold it; the temp folder is cleaned later.
      }
    });
    final File attempts = File(p.join(dir.path, SignInDiagnostics.fileName));
    SignInRecorder(SignInDiagnosticsStore(attempts), 1763930000000)
      ..step(SignInDiagnostics.failed(
          'signInWithGoogle', const ThrowableInfo('java.lang.IllegalStateException', '16: Account reauth failed.'), 250))
      ..finish("Error: Sign-in didn't finish.");
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester);
    final FakePlatformActions platform = FakePlatformActions();
    await pumpApp(tester, c,
        start: Routes.account,
        platform: platform,
        overrides: <Override>[diagnosticsFilesProvider.overrideWithValue(DiagnosticsFiles(signIn: attempts))]);
    await waitForText(tester, 'Settings', substring: true, ignoreCase: true);
    final Finder version = find.byKey(const ValueKey<String>(settingsVersionTag));
    await tester.ensureVisible(version);
    await tester.pump();
    await tester.tap(version); // a plain tap does nothing
    await tester.pump();
    expect(shown(signInDetailsTitle, ignoreCase: true), isFalse);
    await tester.longPress(version);
    await tester.pump();

    await waitForText(tester, 'Last sign-in attempt', substring: true);
    String text() => tester.widget<SelectableText>(find.byKey(const ValueKey<String>(signInDetailsTextTag))).data ?? '';
    for (final String it in <String>[
      '1. signInWithGoogle: FAILED after 250 ms',
      'message: 16: Account reauth failed.',
      "Result: Error: Sign-in didn't finish.",
      'App: digital.bluegrass.coquina',
      'Server client id:',
      'Google Play services:',
    ]) {
      expect(text().contains(it), isTrue, reason: 'missing: $it\n${text()}');
    }

    await tester.pump(const Duration(milliseconds: 500)); // the sheet's slide-in
    await tester.tap(find.text('Copy'));
    await waitForText(tester, 'Copied');
    expect(platform.copied.single, text());
  });

  testScreen('welcomeTaglineIsLatinForKitchenInItalics', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final CloudServices c = await testCloud(tester, starterDone: false, firstRunDone: false);
    await pumpScreen(tester, c, WelcomeScreen(onDone: () {}));
    await waitForText(tester, 'Latin for kitchen');
    expect(shown('ready at the stove', substring: true), isFalse);
    final RenderParagraph para =
        tester.renderObject<RenderParagraph>(find.descendant(of: find.text('Latin for kitchen'), matching: find.byType(RichText)));
    expect(para.text.style?.fontStyle, FontStyle.italic);
  });
}
