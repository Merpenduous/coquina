// Phase 5e: rows written straight into the meal-train tables, as the Kotlin tests do with
// `c.db.mealTrains().upsert(MealTrainEntity(...))` / `upsertSlots(...)`.
import 'package:coquina/data/database/entities.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/features/mealtrain/meal_train_common.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Kotlin `Instant.ofEpochMilli(c.clock()).atZone(ZoneId.systemDefault()).toLocalDate()`.
LocalDate todayOf(CloudServices c) => todayFrom(c.data.clock());

Future<void> upsertTrain(WidgetTester tester, CloudServices c, MealTrainEntity train) async {
  await tester.runAsync(() => c.data.db.mealTrainsDao().upsert(train));
}

Future<void> upsertSlots(WidgetTester tester, CloudServices c, List<MealTrainSlotEntity> slots) async {
  await tester.runAsync(() => c.data.db.mealTrainsDao().upsertSlots(slots));
}

/// Kotlin `MealTrainSlotEntity("s$it", trainId, day, null, null, null, null, false, null, 1)` for each offset.
List<MealTrainSlotEntity> openSlots(String trainId, LocalDate from, Iterable<int> offsets) => <MealTrainSlotEntity>[
      for (final int it in offsets)
        MealTrainSlotEntity('s$it', trainId, from.plusDays(it).toEpochDay(), null, null, null, null, false, null, 1),
    ];
