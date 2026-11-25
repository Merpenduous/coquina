// Twins of the Kotlin MealTrainScreensTest (app/src/test/.../MealTrainScreensTest.kt, 2 tests): create -> claim ->
// duplicate warning -> summary, and the address privacy check. Plus the Phase 5e Fable-pass fixes: the organiser's
// "Edit details" form with its slot-reconcile rule, and off days drawn at AA contrast.
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/meal_train_repository.dart';
import 'package:coquina/design/theme.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/mealtrain/meal_train.dart';
import 'package:coquina/features/common/feature_flags.dart';
import 'package:coquina/features/mealtrain/meal_train_common.dart';
import 'package:coquina/features/mealtrain/meal_train_edit_sheet.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/contrast.dart';
import '../support/harness.dart';
import '../support/meal_trains.dart';

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

bool _shown(String text) => shown(text, substring: true, ignoreCase: true);

Finder _field(String label) =>
    find.byWidgetPredicate((Widget w) => w is TextField && (w.decoration?.labelText?.contains(label) ?? false));

/// Kotlin `onNode(hasSetTextAction() and hasText(label, substring = true)).performScrollTo().performTextInput(text)`.
Future<void> _type(WidgetTester tester, String label, String text) async {
  final Finder f = _field(label).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<void> _sheetUp(WidgetTester tester) => tester.pump(const Duration(milliseconds: 400));

void main() {
  testScreen('createClaimDuplicateWarningAndSummary', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    // Todd's change (1.0.2): while meal trains are parked (kMealTrainsEnabled off) the Groups screen has no way in, so
    // this starts on the meal-train list itself (its route is still registered); the rest is Kotlin's test unchanged.
    await pumpApp(tester, c, start: kMealTrainsEnabled ? Routes.groups : Routes.mealTrains);
    await _wait(tester, 'Start a meal train');
    if (kMealTrainsEnabled) await _tap(tester, find.text('Start a meal train').first);
    await _wait(tester, 'Feed a friend');
    await _tap(tester, find.text('Start a meal train').last);

    await _wait(tester, 'Who needs meals?');
    await _type(tester, 'Recipient', 'The Parkers');
    await _type(tester, 'Allergies', 'No peanuts');
    await _type(tester, 'Address', '12 Elm Street');
    await _type(tester, 'Drop-off window', '5-6 pm');
    await _tap(tester, find.text('Start the meal train'));

    await _wait(tester, 'For the Parkers');
    await _wait(tester, '12 Elm Street'); // organiser sees the private details
    await _tap(tester, find.text('Bring a meal').first);
    await _sheetUp(tester);
    await _wait(tester, 'What are you bringing?');
    await _type(tester, 'What are you bringing?', 'Lasagna');
    await _tap(tester, find.text('Sign me up'));
    await _wait(tester, 'You: Lasagna');

    final String trainId = (await tester.runAsync(() => c.data.mealTrains.observeAll().first))!.single.id;
    final MealTrain train = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get(trainId)))!;
    expect(train.start, todayOf(c).plusDays(1));

    // Second day: "Beef lasagna" clashes with the claimed lasagna.
    await tester.pump(const Duration(milliseconds: 400)); // the first sheet's slide-out
    await _tap(tester, find.text('Bring a meal').first);
    await _sheetUp(tester);
    await _wait(tester, 'What are you bringing?');
    await _type(tester, 'What are you bringing?', 'Beef lasagna');
    await _wait(tester, 'Lasagna already on');
    await _tap(tester, find.text('Sign me up'));
    await _wait(tester, 'You: Beef lasagna');
    await tester.runAsync(() async {
      final List<Claim> claims = <Claim>[
        for (final MealTrainSlot s in await c.data.mealTrains.slots(trainId))
          if (s.claim != null) s.claim!,
      ];
      expect(claims.map((Claim it) => it.dishTitle).toList(), <String>['Lasagna', 'Beef lasagna']);
      expect(claims.every((Claim it) => it.kind == ClaimKind.meal), isTrue);
      expect(await c.data.db.syncOutboxDao().count(), 0); // signed out + local group: nothing queued
    });

    await tester.pump(const Duration(milliseconds: 400));
    await _tap(tester, find.text('Share summary for the family'));
    await _wait(tester, 'For the family');
    await _wait(tester, 'bringing Lasagna');
    expect(_shown('Elm'), isFalse);
    expect(_shown('5-6 pm'), isFalse);
  });

  testScreen('nonClaimerDoesNotSeeTheAddress', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final LocalDate today = todayOf(c);
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t9', 'group-family', 'someone-else', 'The Parkers', '12 Elm Street', '5-6 pm', 4, 'No peanuts',
          'Cooler on porch', today.toEpochDay(), today.plusDays(3).toEpochDay(), 127, true, 1, 1),
    );
    await upsertSlots(tester, c, openSlots('t9', today, <int>[0, 1, 2, 3]));
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t9'));
    await _wait(tester, 'For the Parkers');
    await _wait(tester, 'are shared with you once you sign up');
    expect(_shown('Elm'), isFalse);
    expect(_shown('Cooler on porch'), isFalse);
    expect(_shown('Nudge the group'), isFalse); // organiser only
    await _wait(tester, 'No peanuts'); // allergies are public to the group

    // Taking takeout for a day reveals the drop-off details (claimer).
    await _tap(tester, find.text('Bring a meal').first);
    await _sheetUp(tester);
    await _wait(tester, 'Takeout / gift card');
    await tester.tap(find.text('Takeout / gift card').first);
    await tester.pump();
    await _tap(tester, find.text('Sign me up'));
    await _wait(tester, '12 Elm Street');
    expect((await tester.runAsync(() => c.data.mealTrains.slots('t9')))!.first.claim!.kind, ClaimKind.takeout);
  });

  // ---- Fable-pass fix: Edit details and the slot-reconcile rule ----

  /// A 5-day train organised by this phone ("You"), day 2 claimed by Jo.
  Future<(CloudServices, LocalDate)> organised(WidgetTester tester, {AuthService? auth, String group = phoneGroupId}) async {
    final CloudServices c = await testCloud(tester, auth: auth);
    final LocalDate today = todayOf(c);
    final LocalDate start = today.plusDays(1);
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t1', group, MealTrainRepository.localUid, 'The Parkers', '12 Elm Street', '5-6 pm', 4, null, null,
          start.toEpochDay(), start.plusDays(4).toEpochDay(), 127, false, 1, 1),
    );
    await upsertSlots(tester, c, <MealTrainSlotEntity>[
      for (int it = 0; it <= 4; it++)
        MealTrainSlotEntity('t1-${start.plusDays(it).toEpochDay()}', 't1', start.plusDays(it).toEpochDay(),
            it == 1 ? 'friend' : null, it == 1 ? 'Jo Smith' : null, it == 1 ? 'Lasagna' : null, null, false, null, 1),
    ]);
    return (c, start);
  }

  Future<List<MealTrainSlot>> slots(WidgetTester tester, CloudServices c) async =>
      (await tester.runAsync(() => c.data.mealTrains.slots('t1')))!;

  testScreen('edit: a claimed day still in the dates stays, unclaimed days follow the new dates', (WidgetTester tester) async {
    final (CloudServices c, LocalDate start) = await organised(tester);
    final MealTrain train = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get('t1')))!;
    // Days 2..6 (one earlier day dropped, one new day at the end): Jo's day 2 is still in.
    final List<LocalDate> days = <LocalDate>[for (int it = 1; it <= 5; it++) start.plusDays(it)];
    final EditTrainResult r = (await tester.runAsync(() => c.data.mealTrains.updateDetails(
        't1', train.copyWith(recipientName: 'The Lees', start: start.plusDays(1), end: start.plusDays(5)), days)))!;
    expect(r, isA<EditTrainSaved>());
    final List<MealTrainSlot> now = await slots(tester, c);
    expect(now.map((MealTrainSlot it) => it.day).toList(), days);
    final MealTrainSlot jo = now.firstWhere((MealTrainSlot it) => it.day == start.plusDays(1));
    expect(jo.claim?.dishTitle, 'Lasagna', reason: 'the claimed day is kept as it was');
    expect(now.where((MealTrainSlot it) => it.claim != null).length, 1);
    final MealTrain after = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get('t1')))!;
    expect(after.recipientName, 'The Lees');
    expect(after.start, start.plusDays(1));
    expect(after.end, start.plusDays(5));
  });

  testScreen('edit: a claimed day that would go is never removed without asking', (WidgetTester tester) async {
    final (CloudServices c, LocalDate start) = await organised(tester);
    final MealTrain train = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get('t1')))!;
    final List<LocalDate> days = <LocalDate>[start, start.plusDays(2)]; // Jo's day (start + 1) left out
    final EditTrainResult ask = (await tester.runAsync(() => c.data.mealTrains.updateDetails('t1', train, days)))!;
    expect(ask, isA<EditTrainNeedsConfirm>());
    expect((ask as EditTrainNeedsConfirm).claimed.single.claim!.volunteerName, 'Jo Smith');
    expect((await slots(tester, c)).length, 5, reason: 'nothing written before the answer');

    final EditTrainResult done =
        (await tester.runAsync(() => c.data.mealTrains.updateDetails('t1', train, days, releaseClaimed: true)))!;
    expect(done, isA<EditTrainSaved>());
    expect((done as EditTrainSaved).removedSlotIds, contains('t1-${start.plusDays(1).toEpochDay()}'));
    final List<MealTrainSlot> now = await slots(tester, c);
    expect(now.map((MealTrainSlot it) => it.day).toList(), days);
    expect(now.every((MealTrainSlot it) => it.claim == null), isTrue);
  });

  testScreen('edit: only the organiser can change the train', (WidgetTester tester) async {
    final CloudServices c = await testCloud(tester);
    final LocalDate today = todayOf(c);
    await upsertTrain(tester, c,
        MealTrainEntity('t2', phoneGroupId, 'someone-else', 'The Parkers', null, null, 4, null, null, today.toEpochDay(),
            today.plusDays(2).toEpochDay(), 127, false, 1, 1));
    final MealTrain train = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get('t2')))!;
    expect(await tester.runAsync(() => c.data.mealTrains.updateDetails('t2', train, <LocalDate>[today])),
        isA<EditTrainNotAllowed>());
  });

  testScreen('edit: signed in on a shared group, the removed day, the train and the new day are queued in that order',
      (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: const AuthUser('me', 'me@example.com', 'Me', null));
    final (CloudServices c, LocalDate start) = await organised(tester, auth: auth, group: 'g1');
    final MealTrain train = (await tester.runAsync<MealTrain?>(() => c.data.mealTrains.get('t1')))!;
    await tester.runAsync(() => c.data.db.syncOutboxDao().clear());
    // Day 1 (unclaimed) goes, day 6 is new; Jo's day stays.
    final List<LocalDate> days = <LocalDate>[for (int it = 1; it <= 5; it++) start.plusDays(it)];
    await tester.runAsync(() => c.data.mealTrains
        .updateDetails('t1', train.copyWith(start: start.plusDays(1), end: start.plusDays(5)), days));
    final List<SyncOutboxEntity> rows = (await tester.runAsync(() => c.data.db.syncOutboxDao().next(20)))!;
    final List<String> docs = <String>[for (final SyncOutboxEntity r in rows) '${r.collection}/${r.docId}'];
    final String trainDoc = '${MealTrainRepository.trainCollection('g1')}/t1';
    final String removed = '$trainDoc/slots/t1-${start.toEpochDay()}';
    final String added = '$trainDoc/slots/t1-${start.plusDays(5).toEpochDay()}';
    expect(docs, contains(removed));
    expect(docs.indexOf(removed) < docs.indexOf(trainDoc), isTrue, reason: '$docs');
    expect(docs.indexOf(trainDoc) < docs.indexOf(added), isTrue, reason: '$docs');
    expect(rows.firstWhere((SyncOutboxEntity r) => '${r.collection}/${r.docId}' == removed).fieldsJson, contains('"isDeleted":true'));
    expect(docs.any((String d) => d.endsWith('t1-${start.plusDays(1).toEpochDay()}')), isFalse,
        reason: "Jo's day is not touched");
  });

  testScreen('edit: the form saves, and asks before taking out a signed-up day', (WidgetTester tester) async {
    phone(tester, height: 1600);
    final (CloudServices c, LocalDate start) = await organised(tester);
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t1'));
    await _wait(tester, 'For the Parkers');
    await _tap(tester, find.text(editDetailsLabel));
    await _sheetUp(tester);
    await _type(tester, 'Recipient', 'The Lees');
    // Two days off the end: Jo's day (start + 1) stays in, unclaimed days 4 and 5 go.
    for (int i = 0; i < 3; i++) {
      await _tap(tester, find.bySemanticsLabel('End a day earlier'));
    }
    await _tap(tester, find.text(editSaveLabel));
    await _wait(tester, 'For the Lees');
    expect((await slots(tester, c)).length, 2);

    // Now take Jo's day out: the form asks, "Keep them" puts it back, "Remove it" frees it.
    await tester.pump(const Duration(milliseconds: 400));
    await _tap(tester, find.text(editDetailsLabel));
    await _sheetUp(tester);
    await _tap(tester, find.bySemanticsLabel('End a day earlier'));
    await _tap(tester, find.text(editSaveLabel));
    await _wait(tester, 'Someone signed up for that day');
    await _wait(tester, 'Jo, Lasagna');
    await tester.tap(find.text('Keep them'));
    await tester.pump();
    await _wait(tester, 'The signed-up day stays.');
    expect((await slots(tester, c)).length, 2, reason: 'nothing changed before the answer');
    await _tap(tester, find.bySemanticsLabel('End a day earlier'));
    await _tap(tester, find.text(editSaveLabel));
    await _wait(tester, 'Someone signed up for that day');
    await tester.tap(find.text('Remove it'));
    await tester.pump();
    await waitUntilAsync(tester, () async => (await c.data.mealTrains.slots('t1')).length == 1, what: 'the day removed');
    expect((await slots(tester, c)).single.day, start);
  });

  // ---- Fable-pass fix: off days at AA contrast ----

  for (final Brightness b in Brightness.values) {
    test('off days read at AA contrast and still look unlike open and passed days (${b.name})', () {
      final ColorScheme scheme = coquinaTheme(b).colorScheme;
      final (Color offBg, Color offFg, Color offBorder) = dayCellColors(scheme, const DayCellOff());
      final (Color openBg, _, Color openBorder) = dayCellColors(scheme, const DayCellOpen());
      final (Color passedBg, _, Color passedBorder) = dayCellColors(scheme, const DayCellPassed());
      expect(offFg.a, 1.0, reason: 'no more 60% alpha');
      expect(contrastRatio(offFg, offBg), greaterThanOrEqualTo(4.5));
      expect(offBg, isNot(openBg));
      expect(offBorder, isNot(openBorder));
      expect(offBg, isNot(passedBg));
      expect(offBorder, isNot(passedBorder));
    });
  }
}
