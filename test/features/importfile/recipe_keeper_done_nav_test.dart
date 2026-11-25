// Twin of the Kotlin RecipeKeeperDoneNavTest (app/src/test/.../RecipeKeeperDoneNavTest.kt), 1 test. Kotlin drives
// its own NavHostController; here the app's GoRouter is reached from the tree.
import 'dart:async';
import 'dart:io';

import 'package:coquina/features/library/library_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../support/harness.dart';
import 'import_files.dart';

void main() {
  testScreen('doneAfterImportReturnsToTheRecipeBox', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'rk-done.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));

    final CloudServices c = await testCloud(tester, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.library, filesDir: dir, cacheDir: dir);
    await tester.pump();
    final GoRouter nav = GoRouter.of(tester.element(find.byType(LibraryScreen)));
    unawaited(nav.push(Routes.account));
    await tester.pumpAndSettle();
    unawaited(nav.push(Routes.importRecipeKeeper(Uri.file(zip.path).toString())));
    await tester.pump();

    await waitForText(tester, 'Import 3 recipes', substring: true);
    await tester.tap(find.text('Import 3 recipes'));
    await waitForText(tester, 'Done', substring: true);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final List<String> stack = <String>[
      for (final RouteMatchBase m in nav.routerDelegate.currentConfiguration.matches) m.matchedLocation,
    ];
    expect(nav.routerDelegate.currentConfiguration.uri.path, Routes.library, reason: 'not on the recipe box');
    expect(stack.any((String it) => it.contains('import-recipe-keeper')), isFalse,
        reason: 'import screen still on the stack: $stack');
    expect(stack.any((String it) => it.contains('account')), isFalse, reason: 'settings still on the stack: $stack');
  });
}
