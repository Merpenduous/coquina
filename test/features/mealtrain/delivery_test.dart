// Todd's change (1.0.33): "the receiver adds notes about when and where to deliver". The person the meals are for
// (recipientUid) edits the when-and-where and a note on a day; a member who is neither organizer nor recipient sees
// day notes but cannot edit; the organizer picks the recipient.
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/mealtrain/meal_train_delivery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/meal_trains.dart';

void main() {
  Future<(CloudServices, FakeMealTrainDelivery)> setUpTrain(WidgetTester tester, {required String me}) async {
    phone(tester);
    final CloudServices c = await testCloud(tester, auth: FakeAuthService(initialUser: AuthUser(me, null, me, null)));
    final FakeMealTrainDelivery delivery = FakeMealTrainDelivery();
    c.mealTrainDelivery = delivery;
    final LocalDate today = todayOf(c);
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t1', 'group-friends', 'org', 'Rae', null, null, null, null, null, today.toEpochDay(),
          today.plusDays(3).toEpochDay(), 127, false, 1, 1),
    );
    await upsertSlots(tester, c, openSlots('t1', today, <int>[0, 1]));
    return (c, delivery);
  }

  testScreen('the person the meals are for adds when and where, and a note on a day', (WidgetTester tester) async {
    final (CloudServices c, FakeMealTrainDelivery delivery) = await setUpTrain(tester, me: 'rae');
    delivery.info = const DeliveryInfo(recipientUid: 'rae');
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t1'));
    await waitForText(tester, 'When and where');
    await waitForText(tester, 'These meals are for you', substring: true);

    await tester.tap(find.byKey(const ValueKey<String>('delivery-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey<String>('delivery-window')), 'Weekdays 5 to 6 pm');
    await tester.enterText(find.byKey(const ValueKey<String>('delivery-address')), '1 Elm St');
    await tester.enterText(find.byKey(const ValueKey<String>('delivery-notes')), 'Cooler by the door');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(delivery.info.window, 'Weekdays 5 to 6 pm');
    expect(delivery.info.address, '1 Elm St');
    await waitForText(tester, 'Notes: Cooler by the door');

    await revealCentered(tester, find.byKey(const ValueKey<String>('day-note-s0')));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey<String>('day-note-s0')), matching: find.text('Add note')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey<String>('day-note')), 'Back door tonight');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(delivery.info.dayNotes['s0'], 'Back door tonight');
    await waitForText(tester, 'Back door tonight');
  });

  testScreen('another member sees the day notes but cannot edit; no when-and-where card for them',
      (WidgetTester tester) async {
    final (CloudServices c, FakeMealTrainDelivery delivery) = await setUpTrain(tester, me: 'bob');
    delivery.info = const DeliveryInfo(recipientUid: 'rae', dayNotes: <String, String>{'s1': 'Leave it on the porch'});
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t1'));
    await waitForText(tester, 'Leave it on the porch');
    expect(find.byKey(const ValueKey<String>('delivery-section')), findsNothing);
    expect(find.text('Add note'), findsNothing);
  });

  testScreen('the organizer picks who the meals are for', (WidgetTester tester) async {
    final (CloudServices c, FakeMealTrainDelivery delivery) = await setUpTrain(tester, me: 'org');
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t1'));
    await waitForText(tester, 'Add the person you are cooking for', substring: true);
    expect(find.byKey(const ValueKey<String>('delivery-recipient')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('delivery-recipient')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not in the group'));
    await tester.pumpAndSettle();
    expect(delivery.info.recipientUid, isNull);
  });
}
