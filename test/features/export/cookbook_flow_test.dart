// Todd's change (1.0.37): Settings > Print a cookbook: the sheet (title, which recipes), then the PDF offered to the
// share sheet.
import 'dart:io';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

class _SharePlatform extends FakePlatformActions {
  final List<(String, String)> files = <(String, String)>[];

  @override
  Future<bool> shareFile({required String path, required String mimeType, required String subject}) async {
    files.add((path, mimeType));
    return true;
  }
}

void main() {
  setUpAll(loadAppFonts);

  late Directory cache;

  setUp(() => cache = Directory.systemTemp.createTempSync('coquina_cookbook_ui'));

  tearDown(() {
    try {
      cache.deleteSync(recursive: true);
    } on Object {
      // left for the OS temp cleanup
    }
  });

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump();
  }

  testScreen('settingsCookbook_picksFavorites_makesThePdf_andOffersTheShareSheet', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.recipes.save(const Recipe('r1', 'Soup', steps: <Step>[Step('Simmer.')]));
      await c.data.recipes.save(const Recipe('r2', 'Pie', favorite: true, steps: <Step>[Step('Bake.')]));
      await c.data.recipes.save(const Recipe('r3', 'Cake', favorite: true, tags: <String>['Dessert']));
    });
    final _SharePlatform platform = _SharePlatform();
    await pumpApp(tester, c, start: Routes.account, platform: platform, cacheDir: cache);
    final Finder tile = find.byKey(const ValueKey<String>('settings-cookbook'));
    await waitUntil(tester, () => tile.evaluate().isNotEmpty, what: 'the cookbook tile');
    await tapVisible(tester, tile);
    await waitForText(tester, 'Make the PDF (3 recipes)');
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in
    await tapVisible(tester, find.byKey(const ValueKey<String>('cookbook-favorites')));
    expect(find.text('Make the PDF (2 recipes)'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey<String>('cookbook-go')));
    await waitForText(tester, 'Cookbook ready');
    expect(find.text('2 recipes.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('cookbook-share')));
    await tester.pump();
    expect(platform.files.single.$2, 'application/pdf');
    final File pdf = File(platform.files.single.$1);
    expect(pdf.path, endsWith('Our-cookbook.pdf'));
    expect(String.fromCharCodes(pdf.readAsBytesSync().take(5)), '%PDF-');
  });
}
