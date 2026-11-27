// Todd's change (1.0.25): "Alternating light background on plan, by day".
import 'package:coquina/design/theme.dart';
import 'package:coquina/features/plan/plan_screen.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

double _luminance(Color c) => c.computeLuminance();
double _contrast(Color a, Color b) {
  final double x = _luminance(a), y = _luminance(b);
  return (x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05));
}

void main() {
  test('the stripe is visible in light and dark, and text on it stays at AA contrast', () {
    for (final Brightness b in Brightness.values) {
      final ColorScheme s = coquinaTheme(b).colorScheme;
      final Color stripe = planDayStripe(s);
      expect(stripe, isNot(s.surface), reason: '$b: the stripe must differ from the page');
      expect(_contrast(stripe, s.surface), lessThan(1.25), reason: '$b: subtle, not a block of colour');
      expect(_contrast(s.onSurface, stripe), greaterThanOrEqualTo(4.5), reason: '$b: body text');
      expect(_contrast(s.onSurfaceVariant, stripe), greaterThanOrEqualTo(4.5), reason: '$b: muted labels');
    }
  });

  for (final Brightness b in Brightness.values) {
    testScreen('the week alternates plain and striped days ($b)', (WidgetTester tester) async {
      final CloudServices c = await testCloud(tester);
      await pumpApp(tester, c, start: Routes.plan, brightness: b);
      await waitUntil(tester, () => find.byKey(const ValueKey<String>('plan-day-striped')).evaluate().isNotEmpty);
      final List<Key?> keys = <Key?>[
        for (final Element e in find.byType(ColoredBox).evaluate())
          if (e.widget.key case final ValueKey<String> k when k.value.startsWith('plan-day-')) k,
      ];
      expect(keys.length, greaterThanOrEqualTo(5));
      for (int i = 0; i < keys.length; i++) {
        expect(keys[i], ValueKey<String>(i.isOdd ? 'plan-day-striped' : 'plan-day-plain'), reason: 'day $i');
      }
    });
  }
}
