// The app starts in the Coquina theme, light and dark (Phase 0's check, now on the real app shell: the Recipes tab).
import 'package:coquina/design/colors.dart';
import 'package:coquina/design/components.dart';
import 'package:coquina/design/type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'features/support/harness.dart';

void main() {
  for (final Brightness b in Brightness.values) {
    testScreen('app starts with the Coquina theme ($b)', (WidgetTester tester) async {
      phone(tester);
      await pumpApp(tester, await testCloud(tester), brightness: b);

      expect(find.text('RECIPES'), findsOneWidget);
      final BuildContext context = tester.element(find.text('RECIPES'));
      final ThemeData theme = Theme.of(context);
      expect(theme.brightness, b);
      expect(theme.colorScheme.primary, b == Brightness.dark ? const Color(0xFFFF8A7F) : const Color(0xFFD7382D));
      expect(CoquinaColors.of(context).dark, b == Brightness.dark);

      final Material bar = tester.widget(find.descendant(of: find.byType(BrandTopBar), matching: find.byType(Material)).first);
      expect(bar.color, brandColor);

      final Text title = tester.widget(find.text('RECIPES'));
      expect(title.style?.fontFamily, antonFamily);
      expect(theme.textTheme.bodyLarge?.fontFamily, nunitoSansFamily);
    });
  }
}
