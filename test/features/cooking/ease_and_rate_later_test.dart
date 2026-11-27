// Todd's change (1.0.5): "How easy was this to make, frown in red to smile in green. Save as a make it rating. Ask
// about rating the meal but 30 minutes later."
import 'dart:io';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/cooking/rate_later.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const Recipe _toast = Recipe('toast', 'Cinnamon Toast', steps: <Step>[Step('Toast the bread and butter it.')]);

void main() {
  group('RateLater', () {
    test('asks half an hour after the cook, once, and cancels its notification when done', () async {
      int now = 1000;
      final InProcessRateLaterNotifier n = InProcessRateLaterNotifier();
      final RateLater r = RateLater(notifier: n, now: () => now);
      await r.ask(_toast);
      final int due = 1000 + const Duration(minutes: 30).inMilliseconds;
      expect(n.scheduled['rate-toast'], (due, 'How was Cinnamon Toast?', 'Tap to rate it.'));
      expect(await r.due(), isNull);
      expect(await r.next(), due);
      now = due;
      expect((await r.due())!.recipeId, 'toast');
      await r.done('toast');
      expect(await r.due(), isNull);
      expect(await r.next(), isNull);
      expect(n.scheduled, isEmpty);
    });

    test('cooking it again moves the time, and the oldest waiting meal comes first', () async {
      int now = 0;
      final RateLater r = RateLater(now: () => now);
      await r.ask(_toast);
      now = 10;
      await r.ask(const Recipe('soup', 'Soup'));
      now = 20;
      await r.ask(_toast);
      now = 1 << 40;
      expect((await r.due())!.recipeId, 'soup');
      expect((await r.pending()).length, 2);
    });

    test('survives a restart in its file; a broken file means nothing waits', () async {
      final Directory dir = await Directory.systemTemp.createTemp('rate-later');
      addTearDown(() => dir.delete(recursive: true));
      int now = 0;
      await RateLater(file: rateLaterFile(dir), now: () => now).ask(_toast);
      now = 1 << 40;
      expect((await RateLater(file: rateLaterFile(dir), now: () => now).due())!.recipeId, 'toast');
      await rateLaterFile(dir)!.writeAsString('{not json');
      expect(await RateLater(file: rateLaterFile(dir), now: () => now).due(), isNull);
    });
  });

  group('Recipe.easeRating', () {
    test('is written only when set, defaults included, and reads back', () {
      expect(_toast.toJson(encodeDefaults: true).containsKey('easeRating'), isFalse);
      final Recipe easy = _toast.copyWith(easeRating: 5);
      expect(easy.toJson()['easeRating'], 5);
      expect(Recipe.fromJson(easy.toJson()), easy);
      expect(easy == _toast, isFalse);
      expect(easy.copyWith(easeRating: null), _toast);
    });
  });

  testScreen('the made-it page asks how easy it was, saves it on the recipe, and asks about the meal later',
      (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(_toast));
    final RateLater later = RateLater();
    await pumpApp(tester, c,
        start: Routes.cooking('toast'), overrides: <Override>[rateLaterProvider.overrideWithValue(later)]);
    await waitForText(tester, 'I made this');
    await tester.tap(find.text('I made this'));
    await tester.pumpAndSettle();
    await waitForText(tester, 'How easy was Cinnamon Toast to make?');
    expect(find.bySemanticsLabel('5 of 5, loved it'), findsNothing); // the meal rating waits half an hour
    await tester.tap(find.byKey(const ValueKey<String>('ease-5')));
    await tester.pump();
    await waitForText(tester, 'Very easy to make');
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await waitUntilAsync(tester, () async => (await c.data.recipes.get('toast'))?.easeRating == 5, what: 'ease saved');
    await waitUntilAsync(tester, () async => (await later.pending()).containsKey('toast'), what: 'meal asked later');
    expect((later.notifier as InProcessRateLaterNotifier).scheduled.containsKey('rate-toast'), isTrue);
  });

  testScreen('when the time has come the app asks for the stars; Save rates the meal', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(_toast));
    int now = 0;
    final RateLater later = RateLater(now: () => now);
    await tester.runAsync(() => later.ask(_toast));
    now = 1 << 40;
    await pumpApp(tester, c, overrides: <Override>[rateLaterProvider.overrideWithValue(later)]);
    await waitForText(tester, 'How was Cinnamon Toast?');
    await tester.pumpAndSettle();
    // Todd's change (1.0.29): faces, not stars.
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.bySemanticsLabel('4 of 5, liked it')));
    await tester.pump();
    await tester.tap(find.text('Save').last);
    await waitUntilAsync(tester, () async => (await c.data.recipes.get('toast'))?.rating == 4, what: 'rated');
    await waitUntilAsync(tester, () async => (await later.pending()).isEmpty, what: 'asked once');
  });

  testScreen('Not now drops it without rating', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(_toast));
    int now = 0;
    final RateLater later = RateLater(now: () => now);
    await tester.runAsync(() => later.ask(_toast));
    now = 1 << 40;
    await pumpApp(tester, c, overrides: <Override>[rateLaterProvider.overrideWithValue(later)]);
    await waitForText(tester, 'How was Cinnamon Toast?');
    await tester.tap(find.text('Not now'));
    await waitUntilAsync(tester, () async => (await later.pending()).isEmpty, what: 'dropped');
    expect((await tester.runAsync(() => c.data.recipes.get('toast')))!.rating, isNull);
  });
}
