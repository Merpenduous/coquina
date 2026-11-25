// Twin of the Kotlin OpenedFileIntentTest (in app/src/test/.../ui/importfile/ImportFileScreenTest.kt), 1 test. Kotlin
// launches MainActivity with an "Open with Coquina" ACTION_VIEW intent, then a second one through onNewIntent. The
// Android intake is not wired in Flutter yet; what it will call is PendingShare.zip, so this drives that: the same two
// files, the same expectations (the first is read, the second takes its place, nothing is imported).
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import 'import_files.dart';

void main() {
  testScreen('openWithCoquinaReadsTheFile_andASecondOneTakesItsPlace', (WidgetTester tester) async {
    phone(tester);
    final Directory dir = scratchDir();
    addTearDown(() => deleteQuietly(dir));
    final CloudServices c = await testCloud(tester, cacheDir: dir);
    await pumpApp(tester, c, start: Routes.library, filesDir: dir, cacheDir: dir);
    await tester.pump();
    final PendingShare share =
        ProviderScope.containerOf(tester.element(find.byType(CoquinaApp))).read(pendingShareProvider);
    share.zip = Uri.parse(fileUri(dir, Files.paprika(<String>['Test Bread']), 'a.paprikarecipes')).toFilePath();
    await waitForText(tester, 'Looks like Paprika, 1 recipe', substring: true);
    share.zip = Uri.parse(fileUri(dir, Files.copyMeThat, 'b.zip')).toFilePath();
    await waitForText(tester, 'Looks like Copy Me That, 1 recipe', substring: true);
    final List<Recipe> all = (await tester.runAsync(c.data.recipes.all))!;
    expect(all.where((Recipe it) => it.title.startsWith('Test Bread')), isEmpty);
  });
}
