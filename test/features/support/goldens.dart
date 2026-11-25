// Golden setup for Phase 5 (HANDOVER "Phase 5a"):
//  * fonts: call `setUpAll(loadAppFonts)` (harness.dart) so text draws in Anton / Nunito Sans / Material Icons;
//  * size: `phone(tester)` = the Roborazzi qualifiers w360dp-h780dp-xxhdpi (1080 x 2340 px);
//  * images: [shot] decodes every Image on screen first (real I/O needs runAsync), then compares;
//  * files: test/goldens/<Kotlin shot name>.png, never Recipe/Outputs/screenshots. Generated on Windows only:
//    `powershell -NoProfile -File tools\test-locked.ps1 flutter test --update-goldens <paths>`.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Resolves and decodes every [Image] on screen (asset, file and memory images load through real I/O, which a widget
/// test only runs inside runAsync), then pumps so the decoded frames are drawn.
Future<void> decodeImages(WidgetTester tester) async {
  final List<Element> images = find.byType(Image).evaluate().toList();
  await tester.runAsync(() async {
    for (final Element e in images) {
      final Image image = e.widget as Image;
      await precacheImage(image.image, e);
    }
  });
  await tester.pump();
  await tester.pump();
}

/// Records / compares the whole screen as test/goldens/[name].png. [goldens] is that folder relative to the calling
/// test file (matchesGoldenFile resolves against it): the default fits test/features/<area>/.
Future<void> shot(WidgetTester tester, String name, {String goldens = '../../goldens'}) async {
  await decodeImages(tester);
  // flutter_test draws elevation shadows as solid black outlines unless they are switched back on.
  debugDisableShadows = false;
  try {
    for (final Element e in tester.allElements) {
      e.renderObject?.markNeedsPaint();
    }
    await tester.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('$goldens/$name.png'));
  } finally {
    debugDisableShadows = true;
  }
}
