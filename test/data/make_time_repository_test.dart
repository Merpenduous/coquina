// Todd's change (1.0.29): each timed cook adds to the recipe's running total; untimed cooks leave it alone.
import 'package:coquina/data/data_container.dart';
import 'package:coquina/domain/cooking/make_time.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

void main() {
  late DataContainer c;

  setUp(() => c = DataContainer.inMemory());
  tearDown(() => c.db.close());

  test('logCook adds a timed cook to the average; an untimed one only counts the cook', () async {
    final Recipe r = await c.recipes.save(const Recipe('', 'Stew'));
    await c.recipes.logCook(CookLog('', r.id, 5), makeSeconds: 40 * 60);
    await c.recipes.logCook(CookLog('', r.id, 9), makeSeconds: 50 * 60);
    await c.recipes.logCook(CookLog('', r.id, 12)); // too short / never reached You made it
    final Recipe got = (await c.recipes.get(r.id))!;
    expect(got.cookedCount, 3);
    expect(got.makeTimedCount, 2);
    expect(got.makeSecondsTotal, 90 * 60);
    expect(MakeTime.averageMinutes(got), 45);
    expect(MakeTime.summary(got), 'Your average time to make it: 45 min (2 times)');
  });
}
