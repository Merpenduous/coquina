// Twin of the Kotlin SharedZipIntentTest (in app/src/test/.../RecipeKeeperWiringTest.kt), 1 test. Kotlin launches
// MainActivity with an ACTION_SEND application/zip intent. The Android intake is not wired in Flutter yet; what it will
// call is PendingShare.zip, so this drives that with the same zip and the same expectations (the preview, and a
// private .zip copy in the cache's file-import folder rather than the shared file itself).
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/importfile/file_imports.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/harness.dart';
import 'import_files.dart';

void main() {
  testScreen('aSharedZipIntentLandsOnThePreview', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final File zip = File(p.join(dir.path, 'shared-export.zip'))
      ..writeAsBytesSync(Files.zip(<(String, List<int>)>[('recipes.html', Files.recipeKeeperHtml())]));
    final CloudServices c = await testCloud(tester, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.library, filesDir: dir, cacheDir: dir);
    await tester.pump();
    ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider).zip = zip.path;
    await waitUntil(tester, () => shown('Test Garden Frittata', substring: true),
        what: 'Test Garden Frittata', timeout: const Duration(seconds: 20));
    await waitForText(tester, 'Looks like Recipe Keeper, 3 recipes', substring: true);
    // A copy in the cache was opened, not the shared file itself.
    final Directory copies = Directory(p.join(dir.path, FileImports.cacheDirName));
    expect(copies.listSync().any((FileSystemEntity it) => it.path.endsWith('.zip')), isTrue);
  });
}
