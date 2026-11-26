// Todd's change (1.0.15): "toggle off advanced feature button in settings". The switch is on by default; off hides
// every advanced features button, prompt and use count (recipe page, Tidy up, Snap, Import, Settings), nothing is
// sent, and the free tools on the phone stay.
import 'dart:io';

import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/add/snap/snap_photos.dart';
import 'package:coquina/features/add/snap/snap_screen.dart';
import 'package:coquina/features/common/advanced_features.dart';
import 'package:coquina/features/detail/detail_screen.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/importfile/learned_formats.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/fakes.dart';
import '../support/harness.dart';

const AuthUser _user = AuthUser('u1', 'cook@example.com', 'Cook', null);
const String _quotaWords = 'advanced feature uses left';

Future<(CloudServices, FakeAiGateway)> _cloud(WidgetTester tester, {required bool on, bool signedIn = true}) async {
  final FakeAiGateway ai = FakeAiGateway(limit: 30);
  final CloudServices c =
      await testCloud(tester, auth: FakeAuthService(initialUser: signedIn ? _user : null), aiGateway: ai);
  await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(on));
  return (c, ai);
}

void main() {
  testScreen('Settings: the switch is on by default; off hides the packs row and is remembered', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final FakeAiGateway ai = FakeAiGateway(limit: 30);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: ai);
    expect(await tester.runAsync(() => c.data.settings.advancedFeaturesEnabled.first), isTrue);
    await pumpApp(tester, c, start: Routes.account);
    await waitForText(tester, advancedSwitchOn);
    expect(shown('See an example and the packs', substring: true), isTrue);
    Switch tile() =>
        tester.widget<Switch>(find.descendant(of: find.byType(AdvancedFeaturesSwitch), matching: find.byType(Switch)));
    expect(tile().value, isTrue);

    await tester.tap(find.text(advancedSwitchOn));
    await waitForText(tester, advancedSwitchOff);
    expect(tile().value, isFalse);
    expect(await tester.runAsync(() => c.data.settings.advancedFeaturesEnabled.first), isFalse);
    expect(shown('See an example and the packs', substring: true), isFalse);
    expect(shown('Find duplicates, tidy the pantry, restore photos', substring: true), isTrue);

    await tester.tap(find.text(advancedSwitchOff));
    await waitForText(tester, advancedSwitchOn);
    expect(await tester.runAsync(() => c.data.settings.advancedFeaturesEnabled.first), isTrue);
    expect(ai.asked, isEmpty);
  });

  testScreen('Tidy up, on: Organize, Clean up and the use count are offered', (WidgetTester tester) async {
    phone(tester, height: 1600);
    final (CloudServices c, _) = await _cloud(tester, on: true);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, _quotaWords, substring: true);
    expect(shown('Organize recipes'), isTrue);
    expect(shown('Clean up recipes'), isTrue);
  });

  testScreen('Tidy up, off: only the free tools on the phone, no use count', (WidgetTester tester) async {
    phone(tester, height: 1600);
    final (CloudServices c, FakeAiGateway ai) = await _cloud(tester, on: false);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, 'Find duplicates');
    await tester.pump(const Duration(milliseconds: 200));
    expect(shown('Organize recipes'), isFalse);
    expect(shown('Clean up recipes'), isFalse);
    expect(shown('Advanced features'), isFalse);
    expect(shown(_quotaWords, substring: true), isFalse);
    expect(shown('Tidy pantry'), isTrue);
    expect(shown('Restore missing photos'), isTrue);
    expect(ai.asked, isEmpty);
  });

  // Todd's change (1.0.16): Simplify and standardize goes away with the switch off (was: kept, on the kitchen rules).
  // More in test/features/detail/simplify_advanced_off_test.dart.
  testScreen('recipe page, off: no use count and no Simplify card', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final (CloudServices c, FakeAiGateway ai) = await _cloud(tester, on: false);
    final Recipe recipe = SampleRecipes.all().first;
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
    await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
    await waitForText(tester, 'Start cooking');
    await tester.pump(const Duration(milliseconds: 200));
    expect(shown(_quotaWords, substring: true), isFalse);
    expect(find.text('Simplify and standardize', skipOffstage: false), findsNothing);
    expect(ai.asked, isEmpty);
  });

  testScreen('recipe page, on: the use count shows (control)', (WidgetTester tester) async {
    phone(tester, height: 3000);
    final (CloudServices c, _) = await _cloud(tester, on: true);
    final Recipe recipe = SampleRecipes.all().first;
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[recipe]));
    await pumpScreen(tester, c, DetailScreen(recipeId: recipe.id, onBack: () {}, onStartCooking: (_, _) {}));
    await waitForText(tester, _quotaWords, substring: true);
  });

  testScreen('Snap, off: no handwritten card, and a page the phone cannot lay out is not sent', (WidgetTester tester) async {
    phone(tester, height: 1000);
    final Directory d = Directory.systemTemp.createTempSync('snap-off');
    addTearDown(() => d.deleteSync(recursive: true));
    final File photo = File('${d.path}${Platform.pathSeparator}page.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 300, height: 200)));
    final (CloudServices c, FakeAiGateway ai) = await _cloud(tester, on: false);
    await pumpApp(tester, c,
        start: Routes.snap('handwritten'),
        platform: FakePlatformActions(photo: photo.path),
        overrides: <Override>[
          textReaderProvider.overrideWithValue(FakeTextReader('L3m0n ~~ b@rs\n%%% ^^ !!\n1 c fl#ur\n\$\$ 2 eg')),
        ]);
    await waitForText(tester, 'Read it');
    await waitForText(tester, snapOfflineHint);
    expect(shown('Handwritten card'), isFalse);
    expect(shown('counts as 2 uses', substring: true), isFalse);

    await tester.tap(find.text('From photos'));
    await tester.pump();
    await waitUntil(tester, () => find.bySemanticsLabel('Turn photo 1').evaluate().isNotEmpty, what: 'photo added');
    await tester.tap(find.text('Read it'));
    await waitForText(tester, snapOfflineUnclear);
    expect(ai.asked, isEmpty);
  });

  testScreen('Import, off: no "Learn this layout" for an unknown file, nothing sent', (WidgetTester tester) async {
    phone(tester, height: 1100);
    final Directory dir = Directory.systemTemp.createTempSync('learn-off');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File f = File('${dir.path}${Platform.pathSeparator}box.ckb')
      ..writeAsStringSync('{"cookbookPro": 3, "recipeList": [{"name": "Soup", "items": ["1 onion"], "method": "Cook."}]}');
    final FakeAiGateway ai = FakeAiGateway(limit: 30);
    final CloudServices c =
        await testCloud(tester, auth: FakeAuthService(initialUser: _user), aiGateway: ai, cacheDir: dir);
    await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(false));
    await pumpApp(tester, c,
        start: Routes.importFile(Uri.file(f.path).toString()),
        filesDir: dir,
        cacheDir: dir,
        overrides: <Override>[
          learnedFormatBookProvider.overrideWithValue(LearnedFormatBook(remote: InMemoryLearnedFormatsRemote())),
        ]);
    await waitForText(tester, "Can't import this.", substring: true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(shown('Learn this layout'), isFalse);
    expect(shown('Choose another file'), isTrue);
    expect(ai.asked, isEmpty);
  });

  testScreen('Add a recipe, off: no handwritten card; the cookbook page stays', (WidgetTester tester) async {
    phone(tester);
    final (CloudServices c, _) = await _cloud(tester, on: false);
    await pumpApp(tester, c);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.bySemanticsLabel('Add a recipe'));
    await waitForText(tester, 'Write my own');
    expect(shown('Snap a cookbook page'), isTrue);
    expect(shown('Scan a handwritten card'), isFalse);
  });

  testScreen('the switch flips screens that are open (provider stream)', (WidgetTester tester) async {
    phone(tester, height: 1600);
    final (CloudServices c, _) = await _cloud(tester, on: true);
    await pumpApp(tester, c, start: Routes.tidyUp);
    await waitForText(tester, 'Organize recipes');
    await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(false));
    await waitGone(tester, 'Organize recipes');
    await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(true));
    await waitForText(tester, 'Organize recipes');
  });
}
