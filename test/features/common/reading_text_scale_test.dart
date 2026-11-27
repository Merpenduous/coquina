// Todd's change (1.0.25): "Pinch and zoom font size" on the recipe page and in Cook mode.
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/features/common/reading_text_scale.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pinchPercent: spread grows, pinch shrinks, clamped to 80..200', () {
    expect(pinchPercent(100, 1.5), 150);
    expect(pinchPercent(100, 0.5), readingTextMin);
    expect(pinchPercent(150, 3), readingTextMax);
    expect(pinchPercent(120, 1), 120);
    expect(pinchPercent(100, double.nan), 100);
    expect(pinchPercent(100, 0), 100);
  });

  testWidgets('two fingers spread the text, one finger still scrolls, and the size is kept', (WidgetTester tester) async {
    final CloudServices cloud = CloudServices.inMemory();
    final ScrollController scroll = ScrollController();
    await tester.pumpWidget(ProviderScope(
      overrides: [cloudServicesProvider.overrideWithValue(cloud)],
      child: MaterialApp(
        home: Scaffold(
          body: PinchTextScale(
            child: ListView(
              controller: scroll,
              children: <Widget>[
                const ReadingText(child: Text('2 cups flour', key: ValueKey<String>('line'))),
                const Text('Heading stays', key: ValueKey<String>('heading')),
                for (int i = 0; i < 60; i++) Text('filler $i'),
              ],
            ),
          ),
        ),
      ),
    ));
    double size(String key) => tester.getSize(find.byKey(ValueKey<String>(key))).height;
    final double lineBefore = size('line');
    final double headingBefore = size('heading');

    // One finger: an ordinary scroll, no size change.
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 500));
    expect(scroll.offset, greaterThan(0));
    scroll.jumpTo(0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(size('line'), lineBefore);

    // Two fingers spread to twice their distance.
    final Offset c = tester.getCenter(find.byType(ListView));
    final TestGesture a = await tester.startGesture(c - const Offset(50, 0), pointer: 1);
    final TestGesture b = await tester.startGesture(c + const Offset(50, 0), pointer: 2);
    await a.moveTo(c - const Offset(100, 0));
    await b.moveTo(c + const Offset(100, 0));
    await tester.pump();
    expect(size('line'), greaterThan(lineBefore * 1.5));
    expect(size('heading'), headingBefore, reason: 'only ReadingText follows the size');
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 500));
    final int? kept = await tester.runAsync(() => cloud.data.settings.readingTextPercent.first);
    await tester.runAsync(cloud.close);
    expect(kept, 200);
  });
}
