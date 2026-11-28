// Shared helpers for Phase 5 screen tests: the Kotlin `TestRecipeApp` / `testContainer` and compose-rule helpers.
//
//  * [testCloud]       Kotlin testContainer(...): CloudServices.inMemory with in-memory settings (first run done).
//  * [pumpApp]         Kotlin RecipeNavHost(container, startDestination = ...) inside RecipeTheme.
//  * [pumpScreen]      a single screen inside the theme (Kotlin `rule.setContent { RecipeTheme { Screen(...) } }`).
//  * [phone]           Kotlin @Config(qualifiers = "w360dp-h780dp-xxhdpi").
//  * [waitUntil]       Kotlin rule.waitUntil(10_000) { ... }: real time passes (drift, streams), frames are pumped.
//  * [loadAppFonts]    the real fonts (Anton, Nunito Sans, Material Icons) instead of Ahem, for goldens.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/family/family.dart';
import 'package:coquina/app.dart';
import 'package:coquina/app_version.dart';
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/design/theme.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/domain/cooktogether/cook_together.dart' show CookTogetherRemote;
import 'package:coquina/domain/feedback/feedback.dart' show DeviceInfo;
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/groups/groups.dart' show GroupsRemote;
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/features/common/platform_actions.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:meta/meta.dart';

import 'fakes.dart';

/// A screen test: [body], then the tree is taken down while time can still pass, so the database's stream clean-up
/// timers (drift closes a query on a zero timer) run before flutter_test checks that no timer is left. Use this, not
/// testWidgets, for anything that pumps a screen reading the database.
@isTest
void testScreen(String description, Future<void> Function(WidgetTester tester) body, {bool? skip}) {
  testWidgets(description, (WidgetTester tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      final List<CloudServices> open = List<CloudServices>.of(_openClouds);
      _openClouds.clear();
      for (final CloudServices c in open) {
        await tester.runAsync(() => c.close().timeout(const Duration(seconds: 5), onTimeout: () {}));
      }
    }
  }, skip: skip);
}

final List<CloudServices> _openClouds = <CloudServices>[];

/// Kotlin `testContainer(context, starterDone, firstRunDone)` (first run already done by default, so tests start on
/// Library). [seed] = Kotlin TestRecipeApp's `seedIfNeeded()` at start: the three sample recipes.
Future<CloudServices> testCloud(
  WidgetTester tester, {
  bool starterDone = true,
  bool firstRunDone = true,
  bool seed = false,
  AuthService? auth,
  PhotoStore? photoStore,
  String? syncOwner,
  Directory? cacheDir,
  AiGateway? aiGateway,
  RecipeAi? ai,
  // Phase 5d: Kotlin AppContainer.inMemory(groupsRemote = ..., cookTogetherRemote = ...).
  GroupsRemote? groupsRemote,
  CookTogetherRemote? cookTogetherRemote,
  // Phase 5e: Kotlin AppContainer.inMemory(sync = ..., entitlements = ..., billing = ...).
  SyncService? sync,
  EntitlementService? entitlements,
  BillingGateway? billing,
  FamilyRemote? familyRemote,
}) async {
  final DataContainer data = DataContainer.inMemory(
    settings: InMemorySettings(starterDone: starterDone, firstRunDone: firstRunDone, syncOwner: syncOwner),
    auth: auth ?? FakeAuthService(),
  );
  final CloudServices cloud =
      CloudServices.inMemory(
        data: data,
        photoStore: photoStore,
        filesDir: cacheDir,
        cacheDir: cacheDir,
        aiGateway: aiGateway,
        ai: ai,
        groupsRemote: groupsRemote,
        cookTogetherRemote: cookTogetherRemote,
        sync: sync,
        entitlements: entitlements,
        billing: billing,
        familyRemote: familyRemote,
      );
  _openClouds.add(cloud);
  if (seed) await tester.runAsync(data.seedIfNeeded);
  return cloud;
}

/// Kotlin `@Config(qualifiers = "w<w>dp-h<h>dp-xxhdpi")`: a phone of [width] x [height] dp at 3x.
void phone(WidgetTester tester, {double width = 360, double height = 780, double textScale = 1}) {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// The whole app (router, tabs, theme) on [cloud], starting at [start].
Future<void> pumpApp(
  WidgetTester tester,
  CloudServices cloud, {
  String start = Routes.library,
  Brightness brightness = Brightness.light,
  List<Override> overrides = const <Override>[],
  PlatformActions? platform,
  TimerManager? timers,
  Directory? filesDir,
  Directory? cacheDir,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        cloudServicesProvider.overrideWithValue(cloud),
        ..._testSeams(platform: platform, timers: timers, filesDir: filesDir, cacheDir: cacheDir),
        ...overrides,
      ],
      child: CoquinaApp(
        initialLocation: start,
        themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      ),
    ),
  );
  await tester.pump();
}

/// One screen in the Coquina theme with [cloud] provided (no router).
Future<void> pumpScreen(
  WidgetTester tester,
  CloudServices cloud,
  Widget screen, {
  Brightness brightness = Brightness.light,
  PlatformActions? platform,
  TimerManager? timers,
  Directory? filesDir,
  Directory? cacheDir,
  List<Override> overrides = const <Override>[],
  String? restorationScopeId,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        cloudServicesProvider.overrideWithValue(cloud),
        ..._testSeams(platform: platform, timers: timers, filesDir: filesDir, cacheDir: cacheDir),
        ...overrides,
      ],
      child: MaterialApp(
        restorationScopeId: restorationScopeId,
        theme: coquinaTheme(brightness),
        debugShowCheckedModeBanner: false,
        builder: (BuildContext context, Widget? child) => withCoquinaTextBehavior(child!),
        home: screen,
      ),
    ),
  );
  await tester.pump();
}

/// Phase 5b: Kotlin's TestRecipeApp importer (a canned page, never the network), a recorder for the phone's share
/// sheet / browser / photo picker / screen flag / clipboard, timers on recording alarms, and a files folder.
List<Override> _testSeams({PlatformActions? platform, TimerManager? timers, Directory? filesDir, Directory? cacheDir}) =>
    <Override>[
      recipeImporterProvider.overrideWithValue(const FakeImporter()),
      platformActionsProvider.overrideWithValue(platform ?? FakePlatformActions()),
      timerManagerProvider.overrideWithValue(timers ?? testTimers()),
      appFilesDirProvider.overrideWithValue(filesDir),
      appCacheDirProvider.overrideWithValue(cacheDir),
      // Phase 5e: Robolectric's Build values for the feedback payload.
      deviceInfoProvider.overrideWithValue(() async => testDeviceInfo),
    ];

/// Phase 5e: the phone feedback reports in tests (Kotlin read Robolectric's Build: "Android 15 (API 35)").
final DeviceInfo testDeviceInfo = DeviceInfo(appVersion, 'robolectric robolectric', 'Android 15 (API 35)');

/// Kotlin `rule.waitUntil(timeout) { condition }`: lets real time pass (database, streams, futures) and pumps frames
/// until [condition] holds; fails with [what] after [timeout].
Future<void> waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  String what = 'condition',
  Duration timeout = const Duration(seconds: 10),
}) async {
  final Stopwatch watch = Stopwatch()..start();
  while (true) {
    await tester.pump();
    if (condition()) return;
    if (watch.elapsed > timeout) fail('Timed out waiting for $what');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// [waitUntil] for a condition that reads the database (Kotlin `rule.waitUntil { runBlocking { ... } }`).
Future<void> waitUntilAsync(
  WidgetTester tester,
  Future<bool> Function() condition, {
  String what = 'condition',
  Duration timeout = const Duration(seconds: 10),
}) async {
  final Stopwatch watch = Stopwatch()..start();
  while (true) {
    await tester.pump();
    if (await tester.runAsync(condition) ?? false) return;
    if (watch.elapsed > timeout) fail('Timed out waiting for $what');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Text on screen, as Kotlin `onAllNodesWithText(text, substring, ignoreCase)` (plain and rich text).
Finder textOnScreen(String text, {bool substring = false, bool ignoreCase = false}) => find.byWidgetPredicate((Widget w) {
      String? s;
      if (w is Text) s = w.data ?? w.textSpan?.toPlainText();
      if (w is EditableText) s = w.controller.text;
      if (s == null) return false;
      final String a = ignoreCase ? s.toLowerCase() : s;
      final String b = ignoreCase ? text.toLowerCase() : text;
      return substring ? a.contains(b) : a == b;
    }, skipOffstage: true);

bool shown(String text, {bool substring = false, bool ignoreCase = false}) =>
    textOnScreen(text, substring: substring, ignoreCase: ignoreCase).evaluate().isNotEmpty;

Future<void> waitForText(WidgetTester tester, String text, {bool substring = false, bool ignoreCase = false}) =>
    waitUntil(tester, () => shown(text, substring: substring, ignoreCase: ignoreCase), what: 'text "$text"');

/// Todd's barcode pantry item: Pantry sections start folded. Waits for the pantry to draw its sections, then opens
/// every folded one (a test that seeds items before the screen opens taps these headings, as a person would).
Future<void> openPantrySections(WidgetTester tester) async {
  bool isSection(Widget w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('pantry-section-');
  await waitUntil(tester, () => find.byWidgetPredicate(isSection).evaluate().isNotEmpty, what: 'pantry sections');
  for (int i = 0; i < 40; i++) {
    final Finder headings = find.ancestor(of: find.byIcon(Icons.expand_more_rounded), matching: find.byWidgetPredicate(isSection));
    if (headings.evaluate().isEmpty) return;
    await tester.ensureVisible(headings.first);
    await tester.tap(headings.first);
    await tester.pump();
  }
}

Future<void> waitGone(WidgetTester tester, String text) =>
    waitUntil(tester, () => !shown(text), what: 'text "$text" to go');

/// Todd's change (1.0.22): `tester.ensureVisible` scrolls its target to the very top of the scroll view, where the
/// recipe page's compact bar (laid over the top once the photo has scrolled away) covers it. This centres it instead.
Future<void> revealCentered(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pump();
}

/// Kotlin `onAllNodesWithContentDescription(desc)`: a semantics label on screen.
bool described(String label) => find.bySemanticsLabel(label).hitTestable().evaluate().isNotEmpty ||
    find.bySemanticsLabel(label).evaluate().isNotEmpty;

Future<void> waitForDescription(WidgetTester tester, String label) =>
    waitUntil(tester, () => described(label), what: 'description "$label"');

bool _fontsLoaded = false;

/// Loads every font in the test asset bundle's FontManifest.json (Anton, Nunito Sans, Material Icons) so goldens draw
/// the real glyphs instead of Ahem boxes.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  final String manifest = await rootBundle.loadString('FontManifest.json');
  for (final Object? family in jsonDecode(manifest) as List<Object?>) {
    final Map<String, Object?> f = family! as Map<String, Object?>;
    final FontLoader loader = FontLoader(f['family']! as String);
    for (final Object? font in f['fonts']! as List<Object?>) {
      final String asset = (font! as Map<String, Object?>)['asset']! as String;
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }
  _fontsLoaded = true;
}
