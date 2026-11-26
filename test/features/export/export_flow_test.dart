// Todd's change (1.0.15): Settings > Export my recipes: the sheet, "Exporting n of m" with Cancel, then the finished
// file offered to the share sheet.
import 'dart:io';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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

  setUp(() => cache = Directory.systemTemp.createTempSync('coquina_export_ui'));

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

  Future<(CloudServices, _SharePlatform)> show(WidgetTester tester, int recipes) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      for (int i = 0; i < recipes; i++) {
        await c.data.recipes.save(Recipe('r$i', 'Recipe $i', rating: i % 5 + 1, notes: 'Note $i'));
      }
    });
    final _SharePlatform platform = _SharePlatform();
    await pumpApp(tester, c, start: Routes.account, platform: platform, cacheDir: cache);
    final Finder tile = find.byKey(const ValueKey<String>('settings-export'));
    await waitUntil(tester, () => tile.evaluate().isNotEmpty, what: 'the export tile');
    await tester.ensureVisible(tile);
    await tester.pump();
    expect(find.text('Export my recipes'), findsOneWidget);
    await tester.tap(tile);
    await waitForText(tester, 'Also include:', substring: true);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in
    return (c, platform);
  }

  testScreen('settingsExportShowsProgressThenOffersTheShareSheet', (WidgetTester tester) async {
    final (_, _SharePlatform platform) = await show(tester, 40);
    expect(find.text('Meal plan'), findsOneWidget);
    expect(find.text('Pantry'), findsOneWidget);
    expect(find.text('Grocery list and stores'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey<String>('export-pantry')));
    await tapVisible(tester, find.byKey(const ValueKey<String>('export-go')));
    await waitForText(tester, ' of 40', substring: true);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cancel')), findsOneWidget);
    await waitForText(tester, 'Export ready');
    expect(find.textContaining('40 recipes, 0 photos, 0 cooks.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('export-share')));
    await tester.pump();
    expect(platform.files.length, 1);
    final (String path, String mime) = platform.files.single;
    expect(p.basename(path), matches(RegExp(r'^Coquina-\d{4}-\d{2}-\d{2}\.coquina$')));
    expect(mime, 'application/zip');
    expect(File(path).existsSync(), isTrue);
    await tester.tap(find.text('Done'));
    await waitGone(tester, 'Export ready');
  });

  testScreen('cancelStopsTheExportAndLeavesNoFile', (WidgetTester tester) async {
    await show(tester, 400);
    await tapVisible(tester, find.byKey(const ValueKey<String>('export-go')));
    await waitForText(tester, ' of 400', substring: true);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cancel')));
    await waitGone(tester, 'Exporting');
    await tester.pump(const Duration(milliseconds: 100));
    final Directory out = Directory(p.join(cache.path, 'exports'));
    expect(out.existsSync() ? out.listSync().whereType<File>().toList() : const <File>[], isEmpty);
  });
}
