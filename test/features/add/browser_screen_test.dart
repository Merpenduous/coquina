// Todd's change (1.0.17): the in-app browser ("Add to recipe box"), with a fake web view (a platform web view does not
// run under flutter test). Covers: Browse on Import a recipe, the button lit or muted by detection, the import handoff
// from the loaded HTML (no second fetch), Check then Saved, the no-recipe message, and the advanced fallback gate.
import 'package:coquina/design/theme.dart';
import 'package:coquina/features/add/browser/browser_logic.dart';
import 'package:coquina/features/add/browser/browser_screen.dart';
import 'package:coquina/features/add/browser/browser_view.dart';
import 'package:coquina/features/add/drafts.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/page_has_recipe.dart';
import 'package:coquina/importer/recipe_importer.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fakes.dart';
import '../support/harness.dart';

const String recipeUrl = 'https://example.test/onion-soup';
const String plainUrl = 'https://example.test/about';

const String recipePage = '<!doctype html><html><head><title>Onion soup</title>'
    '<script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"WebSite"},'
    '{"@type":"Recipe","name":"Browser onion soup","recipeIngredient":["1 onion","2 cups stock"],'
    '"recipeInstructions":["Chop the onion.","Simmer in the stock."]}]}</script>'
    '</head><body><h1>Onion soup</h1></body></html>';

const String plainPage = '<!doctype html><html><head><title>About us</title></head>'
    '<body><h1>About us</h1><p>We like food.</p></body></html>';

/// The web view, faked: [load] plays the page events at once and [pageHtml] answers from [pages].
class FakeBrowserView implements BrowserView {
  FakeBrowserView(this.events, this.pages);

  final BrowserEvents events;
  final Map<String, String> pages;
  final List<String> loads = <String>[];
  String? current;
  int htmlReads = 0;

  @override
  Widget build(BuildContext context) => const ColoredBox(key: ValueKey<String>('fake-web'), color: Colors.white);

  @override
  Future<void> load(String url) async {
    loads.add(url);
    current = url;
    events.onPageStarted(url);
    events.onProgress(60);
    events.onPageFinished(url);
  }

  @override
  Future<void> back() async {}

  @override
  Future<void> forward() async {}

  @override
  Future<void> reload() async {
    if (current != null) await load(current!);
  }

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<bool> canGoForward() async => false;

  @override
  Future<String?> pageHtml() async {
    htmlReads++;
    return pages[current];
  }

  @override
  void dispose() {}
}

/// A client that fails the test if anything is fetched.
class _NoNetwork extends http.BaseClient {
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    calls++;
    throw StateError('the browser import must not fetch the page again');
  }
}

class _Harness {
  FakeBrowserView? view;
  final _NoNetwork network = _NoNetwork();
  final Map<String, String> pages = <String, String>{recipeUrl: recipePage, plainUrl: plainPage};

  BrowserView create(BrowserEvents events) => view = FakeBrowserView(events, pages);
}

Future<bool> _detectInline(String html) async => pageHasRecipe(html);

/// One BrowserScreen with the real importer (on a client that refuses to fetch) and the fake view.
Future<void> _pumpBrowser(
  WidgetTester tester,
  CloudServices cloud,
  _Harness h, {
  String? initialUrl,
  required Future<String?> Function(String key) onReview,
  List<String>? log,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        cloudServicesProvider.overrideWithValue(cloud),
        recipeImporterProvider.overrideWithValue(WebRecipeImporter(client: WebClient(inner: h.network))),
        platformActionsProvider.overrideWithValue(FakePlatformActions()),
        browserViewFactoryProvider.overrideWithValue(h.create),
      ],
      child: MaterialApp(
        theme: coquinaTheme(Brightness.light),
        debugShowCheckedModeBanner: false,
        builder: (BuildContext context, Widget? child) => withCoquinaTextBehavior(child!),
        home: BrowserScreen(
          initialUrl: initialUrl,
          onClose: () => log?.add('close'),
          onReview: onReview,
          onOpenRecipe: (String id) => log?.add('open $id'),
          onWriteOwn: () => log?.add('write'),
          onSnap: () => log?.add('snap'),
          detectRecipe: _detectInline,
        ),
      ),
    ),
  );
  await tester.pump();
}

AddToRecipeBoxButton _button(WidgetTester tester) => tester.widget<AddToRecipeBoxButton>(find.byType(AddToRecipeBoxButton));

Future<void> _waitHighlighted(WidgetTester tester, bool on) =>
    waitUntil(tester, () => find.byType(AddToRecipeBoxButton).evaluate().isNotEmpty && _button(tester).highlighted == on,
        what: 'button highlighted=$on');

void main() {
  testScreen('Browse is on Import a recipe and opens the browser', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    await pumpApp(tester, c,
        start: Routes.importLink(), overrides: <Override>[browserViewFactoryProvider.overrideWithValue(h.create)]);
    await waitForText(tester, 'IMPORT A RECIPE');
    expect(shown('Browse'), isTrue);
    await tester.tap(find.text('Browse'));
    await waitForText(tester, 'BROWSE');
    expect(shown(BrowserText.start), isTrue);
    expect(h.view, isNotNull);
    expect(h.view!.loads, isEmpty);
  });

  testScreen('a link typed on Import a recipe opens in the browser', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    await pumpApp(tester, c,
        start: Routes.importLink(), overrides: <Override>[browserViewFactoryProvider.overrideWithValue(h.create)]);
    await waitForText(tester, 'IMPORT A RECIPE');
    await tester.enterText(find.byType(TextField).first, recipeUrl);
    await tester.pump();
    await tester.tap(find.text('Browse'));
    await waitForText(tester, 'BROWSE');
    await waitUntil(tester, () => h.view?.loads.isNotEmpty ?? false, what: 'a page load');
    expect(h.view!.loads, <String>[recipeUrl]);
  });

  testScreen('the button is lit on a recipe page and muted elsewhere', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    await _pumpBrowser(tester, c, h, initialUrl: plainUrl, onReview: (String _) async => null);
    await waitUntil(tester, () => (h.view?.htmlReads ?? 0) > 0, what: 'page read');
    await _waitHighlighted(tester, false);
    expect(find.text(BrowserText.add), findsOneWidget);

    // Typed into the address bar: a web address loads as it is.
    await tester.enterText(find.byKey(const ValueKey<String>('browser-address')), recipeUrl);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await _waitHighlighted(tester, true);
    expect(h.view!.loads.last, recipeUrl);

    // Other text searches the default engine.
    await tester.enterText(find.byKey(const ValueKey<String>('browser-address')), 'onion soup');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(h.view!.loads.last, '${browserSearchUrl}onion+soup');
    await _waitHighlighted(tester, false);
  });

  testScreen('Add to recipe box imports the loaded HTML (no second fetch) and opens Check', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    final List<String> reviewed = <String>[];
    await _pumpBrowser(tester, c, h, initialUrl: recipeUrl, onReview: (String key) async {
      reviewed.add(key);
      return null;
    });
    await _waitHighlighted(tester, true);
    await tester.tap(find.text(BrowserText.add));
    await waitUntil(tester, () => reviewed.isNotEmpty, what: 'the Check screen handoff');
    expect(h.network.calls, 0);
    final PendingRecipe? draft = DraftStore.get(reviewed.single);
    expect(draft, isNotNull);
    expect(draft!.recipe.title, 'Browser onion soup');
    expect(draft.recipe.sourceUrl, recipeUrl);
    expect(draft.origin, DraftOrigin.link);
    expect(draft.method, ParseMethod.jsonLd);
    DraftStore.remove(reviewed.single);
    // Closed without saving: back to the button.
    expect(find.byType(AddToRecipeBoxButton), findsOneWidget);
  });

  testScreen('saved from Check: Saved, Open recipe / Keep browsing', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    final List<String> log = <String>[];
    await _pumpBrowser(tester, c, h, initialUrl: recipeUrl, log: log, onReview: (String key) async => 'recipe-1');
    await _waitHighlighted(tester, true);
    await tester.tap(find.text(BrowserText.add));
    await waitForText(tester, BrowserText.openRecipe);
    expect(shown(BrowserText.saved, substring: true), isTrue);
    expect(shown(BrowserText.keepBrowsing), isTrue);
    await tester.tap(find.text(BrowserText.openRecipe));
    await tester.pump();
    expect(log, <String>['open recipe-1']);

    await tester.tap(find.text(BrowserText.add));
    await waitForText(tester, BrowserText.keepBrowsing);
    await tester.tap(find.text(BrowserText.keepBrowsing));
    await tester.pump();
    expect(find.byType(AddToRecipeBoxButton), findsOneWidget);
  });

  testScreen('no recipe: says so plainly and offers Write it in; Snap only with Advanced features on',
      (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    final List<String> log = <String>[];
    await _pumpBrowser(tester, c, h, initialUrl: plainUrl, log: log, onReview: (String _) async => 'x');
    await _waitHighlighted(tester, false);
    await tester.tap(find.text(BrowserText.add));
    await waitForText(tester, BrowserText.noRecipe, substring: true);
    expect(shown(BrowserText.writeIt), isTrue);
    expect(shown(BrowserText.snapIt), isTrue); // Advanced features default on
    await tester.tap(find.text(BrowserText.writeIt));
    await tester.pump();
    expect(log, <String>['write']);

    await tester.runAsync(() => c.data.settings.setAdvancedFeaturesEnabled(false));
    await waitGone(tester, BrowserText.snapIt);
    expect(shown(BrowserText.noRecipe, substring: true), isTrue);
    expect(shown(BrowserText.writeIt), isTrue);
    expect(h.network.calls, 0);
  });

  testScreen('whole app: Browse, Add to recipe box, Check, Save, Saved', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final _Harness h = _Harness();
    await pumpApp(tester, c,
        start: Routes.browse(recipeUrl), overrides: <Override>[browserViewFactoryProvider.overrideWithValue(h.create)]);
    await waitForText(tester, 'BROWSE');
    await _waitHighlighted(tester, true);
    await tester.tap(find.text(BrowserText.add));
    // The test harness's importer has no HTML entry point, so this goes the fallback way (the URL importer).
    await waitForText(tester, 'CHECK THE RECIPE');
    await tester.tap(find.text('Save to My box'));
    await waitForText(tester, BrowserText.openRecipe);
    expect(shown('BROWSE'), isTrue);
    expect((await tester.runAsync(c.data.recipes.all))!.length, 1);
  });
}
