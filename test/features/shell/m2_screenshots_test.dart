// Twins of the Kotlin M2ScreenshotsTest (app/src/test/.../M2ScreenshotsTest.kt, 4 tests): goldens 26-settings,
// 27-plus, 28-meal-train-detail (5e) and 29-shop-at-meijer (5d). Also the privacy-policy path: Library > Settings >
// Delete account.
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/data/meal_train_repository.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';
import '../support/meal_trains.dart';

void main() {
  setUpAll(loadAppFonts);

  testScreen('libraryGearOpensSettingsWithDeleteAccount', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c =
        await testCloud(tester, auth: FakeAuthService(initialUser: const AuthUser('u1', 'cook@example.com', 'Sam Cook', null)));
    await pumpApp(tester, c, start: Routes.library);
    await waitForText(tester, 'Recipes', substring: true, ignoreCase: true);
    await waitForDescription(tester, 'Settings');
    await tester.tap(find.bySemanticsLabel('Settings').first);
    await tester.pump();
    await waitForText(tester, 'Settings', substring: true, ignoreCase: true);
    await waitForText(tester, 'Delete account', substring: true, ignoreCase: true);
    await shot(tester, '26-settings');
  });

  testScreen('plusScreen', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c =
        await testCloud(tester, entitlements: FakeEntitlementService()..grant(EntitlementSource.family));
    await pumpApp(tester, c, start: Routes.plus);
    await waitForText(tester, 'Advanced features', substring: true, ignoreCase: true);
    await shot(tester, '27-plus');
  });

  testScreen('mealTrainDetail', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    final LocalDate today = todayOf(c);
    // Organised by "You" (signed out = the local user), so the private details show as the organiser sees them.
    await upsertTrain(
      tester,
      c,
      MealTrainEntity('t1', 'group-family', MealTrainRepository.localUid, 'The Parkers', '12 Elm Street', '5-6 pm', 4,
          'No peanuts', 'Cooler on the porch', today.toEpochDay(), today.plusDays(6).toEpochDay(), 127, true, 1, 1),
    );
    await upsertSlots(tester, c, <MealTrainSlotEntity>[
      for (int it = 0; it <= 6; it++)
        MealTrainSlotEntity('s$it', 't1', today.plusDays(it).toEpochDay(), it == 1 ? 'friend' : null,
            it == 1 ? 'Jo' : null, it == 1 ? 'Lasagna' : null, null, false, null, 1),
    ]);
    await pumpApp(tester, c, start: Routes.mealTrainDetail('t1'));
    await waitForText(tester, 'For the Parkers', substring: true, ignoreCase: true);
    await shot(tester, '28-meal-train-detail');
  });

  // Todd's change (1.0.13): Shop the list is the list of stores now; the golden keeps its name for before / after.
  testScreen('shopAtMeijer', (WidgetTester tester) async {
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() async {
      await c.data.settings.setStorePreference(GroceryStorePreference.meijer);
      await c.data.grocery.addItems(const <GroceryItem>[
        GroceryItem('tom', 'roma tomatoes', 'Roma tomatoes',
            amount: Amount(4.0), category: AisleCategory.produce, manual: true, store: 'Meijer'),
        GroceryItem('milk', 'milk', 'Milk', category: AisleCategory.dairyEggs, manual: true, store: 'Meijer'),
        GroceryItem('flour', 'flour', 'Flour', category: AisleCategory.baking, manual: true),
      ]);
    });
    await pumpApp(tester, c, start: Routes.shopMode);
    await waitForText(tester, '2 to buy');
    await shot(tester, '29-shop-at-meijer');
  });
}
