// Todd's change (1.0.29): "your average time to make it" (Cook mode start to "You made it!").
import 'package:coquina/domain/cooking/make_time.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

void main() {
  const Recipe toast = Recipe('toast', 'Toast');

  test('a cook counts from one minute to twelve hours', () {
    expect(MakeTime.secondsBetween(0, null), isNull, reason: 'never reached You made it');
    expect(MakeTime.secondsBetween(0, 59 * 1000), isNull, reason: 'a skim through the steps');
    expect(MakeTime.secondsBetween(0, 60 * 1000), 60);
    expect(MakeTime.secondsBetween(1000, 1000 + 45 * 60 * 1000), 45 * 60);
    expect(MakeTime.secondsBetween(0, 12 * 3600 * 1000), 12 * 3600);
    expect(MakeTime.secondsBetween(0, 12 * 3600 * 1000 + 1000), isNull, reason: 'left open overnight');
  });

  test('the average is total over count, in whole minutes', () {
    expect(MakeTime.averageMinutes(toast), isNull);
    expect(MakeTime.summary(toast), isNull);
    final Recipe once = MakeTime.add(toast, 30 * 60);
    expect(MakeTime.add(once, null), once);
    expect(MakeTime.summary(once), 'Your average time to make it: 30 min (once)');
    final Recipe twice = MakeTime.add(once, 100 * 60);
    expect(MakeTime.averageMinutes(twice), 65);
    expect(MakeTime.summary(twice), 'Your average time to make it: 1 hr 5 min (2 times)');
    expect(MakeTime.format(60), '1 hr');
    expect(MakeTime.averageMinutes(MakeTime.add(toast, 61)), 1);
  });

  test('the synced fields are additive: written only when set, defaults included, and read back', () {
    expect(toast.toJson(encodeDefaults: true).containsKey('makeSecondsTotal'), isFalse);
    expect(toast.toJson(encodeDefaults: true).containsKey('makeTimedCount'), isFalse);
    final Recipe timed = MakeTime.add(toast, 600);
    expect(timed.toJson()['makeSecondsTotal'], 600);
    expect(timed.toJson()['makeTimedCount'], 1);
    expect(Recipe.fromJson(timed.toJson()), timed);
    expect(timed == toast, isFalse);
    // A recipe written by an older app (no fields) reads as never timed.
    expect(Recipe.fromJson(toast.toJson()).makeTimedCount, 0);
  });
}
