// Todd's change (1.0.22): "the buttons at the top of the screen in a recipe should move to the bottom of the image
// (they overlap the battery and status stuff)". On a tall phone with a status bar / cutout inset (top 48dp, bottom
// 24dp): the recipe page's header buttons sit on the image's bottom edge, below the status area; once the image
// scrolls away a compact bar (back, share, favourite, Feedback) shows below the status bar; back works both ways; and
// no tappable control on the audited full-bleed screens lies within the top inset.
import 'package:coquina/features/add/browser/browser_view.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

const double topInset = 48;
const double bottomInset = 24;
const String soup = 'sample-tomato-soup';
const String soupTitle = 'Roasted Tomato Basil Soup';

/// The photo's own height on the recipe page (it also runs up under the status bar).
const double photoHeight = 240;

/// A tall phone (360 x 800 dp, 3x) with a status bar / cutout of [topInset] and a gesture bar of [bottomInset].
void tallPhone(WidgetTester tester) {
  phone(tester, height: 800);
  tester.view.padding = const FakeViewPadding(top: topInset * 3, bottom: bottomInset * 3);
  tester.view.viewPadding = const FakeViewPadding(top: topInset * 3, bottom: bottomInset * 3);
}

/// The browser's web view, faked (a platform web view does not run under flutter test).
class _NoWebView implements BrowserView {
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.white);
  @override
  Future<void> load(String url) async {}
  @override
  Future<void> back() async {}
  @override
  Future<void> forward() async {}
  @override
  Future<void> reload() async {}
  @override
  Future<bool> canGoBack() async => false;
  @override
  Future<bool> canGoForward() async => false;
  @override
  Future<String?> pageHtml() async => null;
  @override
  void dispose() {}
}

/// Every control a finger can reach right now (topmost at its centre): ink buttons with a tap, and text fields.
List<(Widget, Rect)> reachableControls() {
  final Finder f = find.byWidgetPredicate((Widget w) =>
      (w is InkResponse && (w.onTap != null || w.onLongPress != null)) || w is EditableText).hitTestable();
  return <(Widget, Rect)>[
    for (final Element e in f.evaluate())
      if (e.renderObject case final RenderBox box when box.hasSize)
        (e.widget, box.localToGlobal(Offset.zero) & box.size),
  ];
}

/// The reachable controls that reach up into the status bar / cutout.
List<String> controlsUnderStatusBar() => <String>[
      for (final (Widget w, Rect r) in reachableControls())
        if (r.top < topInset - 0.5 && r.bottom > 0) '${w.runtimeType} at $r',
    ];

Finder byKey(String key) => find.byKey(ValueKey<String>(key));

Future<CloudServices> openDetail(WidgetTester tester, {Brightness brightness = Brightness.light}) async {
  tallPhone(tester);
  final CloudServices c = await testCloud(tester, seed: true);
  await pumpApp(tester, c, start: Routes.detail(soup), brightness: brightness);
  await waitForText(tester, 'Start cooking');
  await waitForText(tester, '3 lb ripe tomatoes', substring: true);
  return c;
}

Future<void> scrollPastPhoto(WidgetTester tester) async {
  await tester.drag(byKey('detail-list'), const Offset(0, -420));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('recipe page: the header buttons sit on the bottom edge of the photo, below the status bar',
      (WidgetTester tester) async {
    await openDetail(tester);
    await shot(tester, 'safe-area-detail-expanded');
    final double photoBottom = tester.getRect(byKey('detail-hero')).bottom;
    expect(photoBottom, moreOrLessEquals(topInset + photoHeight));
    for (final String label in <String>['Back', 'Share recipe', 'Remove from favorites', 'Send feedback']) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      final Rect r = tester.getRect(find.bySemanticsLabel(label));
      expect(r.top, greaterThanOrEqualTo(topInset), reason: '$label below the status bar');
      expect(r.bottom, lessThanOrEqualTo(photoBottom), reason: '$label on the photo');
      expect(r.bottom, greaterThan(photoBottom - 60), reason: '$label at the photo\'s bottom edge, not its top');
    }
    // 48dp targets.
    for (final String key in <String>['detail-back', 'detail-share', 'detail-favorite']) {
      final Size s = tester.getSize(byKey(key));
      expect(s.width, greaterThanOrEqualTo(48), reason: key);
      expect(s.height, greaterThanOrEqualTo(48), reason: key);
    }
    expect(byKey('detail-bar'), findsNothing, reason: 'no compact bar while the photo shows');
    expect(controlsUnderStatusBar(), isEmpty);
  });

  testScreen('recipe page, dark: the same', (WidgetTester tester) async {
    await openDetail(tester, brightness: Brightness.dark);
    await shot(tester, 'safe-area-detail-expanded-dark');
    expect(controlsUnderStatusBar(), isEmpty);
  });

  testScreen('scrolled: a compact bar with back, share and favourite shows below the status bar',
      (WidgetTester tester) async {
    await openDetail(tester);
    await scrollPastPhoto(tester);
    await shot(tester, 'safe-area-detail-collapsed');
    expect(byKey('detail-bar'), findsOneWidget);
    final Rect bar = tester.getRect(byKey('detail-bar'));
    expect(bar.top, 0, reason: 'the bar paints behind the status bar');
    for (final String key in <String>['detail-bar-back', 'detail-bar-share', 'detail-bar-favorite']) {
      final Rect r = tester.getRect(byKey(key));
      expect(r.top, greaterThanOrEqualTo(topInset), reason: '$key below the status bar');
      expect(r.height, greaterThanOrEqualTo(48), reason: key);
    }
    // One of each for a screen reader: the photo's own buttons (now under the bar) are left out.
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    expect(find.bySemanticsLabel('Share recipe'), findsOneWidget);
    expect(controlsUnderStatusBar(), isEmpty);

    // Favourite works from the bar (the sample soup starts as a favourite).
    expect(find.bySemanticsLabel('Remove from favorites'), findsOneWidget);
    await tester.tap(byKey('detail-bar-favorite'));
    await waitForDescription(tester, 'Add to favorites');

    // Back up to the top: the bar goes and the photo's buttons are back.
    await tester.drag(byKey('detail-list'), const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(byKey('detail-bar'), findsNothing);
    expect(find.bySemanticsLabel('Back').hitTestable(), findsOneWidget);
  });

  Future<void> openFromLibrary(WidgetTester tester) async {
    tallPhone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c);
    await waitForText(tester, soupTitle);
    await tester.tap(textOnScreen(soupTitle).first);
    await waitForText(tester, 'Start cooking');
  }

  testScreen('back works from the photo', (WidgetTester tester) async {
    await openFromLibrary(tester);
    await tester.tap(byKey('detail-back'));
    await waitGone(tester, 'Start cooking');
    expect(shown(soupTitle), isTrue);
  });

  testScreen('back works from the compact bar', (WidgetTester tester) async {
    await openFromLibrary(tester);
    await scrollPastPhoto(tester);
    expect(byKey('detail-bar'), findsOneWidget);
    await tester.tap(byKey('detail-bar-back'));
    await waitGone(tester, 'Start cooking');
    expect(shown(soupTitle), isTrue);
  });

  // The audit: nothing a finger can reach sits in the status bar / cutout on any full-bleed screen.
  final Map<String, (String, String?)> screens = <String, (String, String?)>{
    'Recipes': (Routes.library, soupTitle),
    'Plan': (Routes.plan, null),
    'Pantry': (Routes.pantry, null),
    'List': (Routes.grocery, null),
    'Groups': (Routes.groups, null),
    'Cook mode': (Routes.cooking(soup), 'Next step'),
    'Browser': (Routes.browse(), null),
    'Snap': (Routes.snap('cookbook'), 'Read it'),
    'Welcome': (Routes.firstRun, 'Get started'),
    'Settings': (Routes.account, null),
    'Ideas': (Routes.ideas, null),
    'Write my own': (Routes.writeOwn, null),
    'Import a recipe': (Routes.importLink(), null),
  };
  for (final MapEntry<String, (String, String?)> s in screens.entries) {
    testScreen('${s.key}: no control within the top inset', (WidgetTester tester) async {
      tallPhone(tester);
      final bool welcome = s.value.$1 == Routes.firstRun;
      final CloudServices c = await testCloud(tester, seed: !welcome, firstRunDone: !welcome, starterDone: !welcome);
      await pumpApp(tester, c, start: s.value.$1, overrides: <Override>[
        browserViewFactoryProvider.overrideWithValue((BrowserEvents e) => _NoWebView()),
      ]);
      final String? text = s.value.$2;
      if (text != null) {
        await waitForText(tester, text);
      } else {
        await waitUntil(tester, () => reachableControls().length >= 2, what: '${s.key} controls');
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reachableControls(), isNotEmpty);
      expect(controlsUnderStatusBar(), isEmpty, reason: s.key);
    });
  }
}
