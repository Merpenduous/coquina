// Todd's change (1.0.2): "Don't offer a timer for under 1 minute" (timersIn in recipe_text.dart, which feeds Cook mode's
// timer rows and time-phrase links). Kotlin offered a timer for every detected time.
import 'package:coquina/domain/contracts.dart';
import 'package:coquina/features/detail/recipe_text.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _seconds(String text) => timersIn(text).map((DetectedTimer t) => t.seconds).toList();

void main() {
  test('a time under a minute offers no timer', () {
    expect(_seconds('Stir for 30 seconds.'), isEmpty);
    expect(_seconds('Whisk 45 secs.'), isEmpty);
    expect(_seconds('Stir for 10-20 seconds.'), isEmpty);
  });

  test('a minute or more still offers one', () {
    expect(_seconds('Simmer 1 minute.'), <int>[60]);
    expect(_seconds('Simmer 60 seconds.'), <int>[60]);
    expect(_seconds('Roast for 35 minutes.'), <int>[35 * 60]);
  });

  test('a range keeps its existing behaviour (the upper end counts)', () {
    expect(_seconds('Cook 1-2 minutes.'), <int>[120]);
    expect(_seconds('Cook 45-60 seconds.'), <int>[60]);
  });

  test('only the short phrase of a step is dropped', () {
    expect(_seconds('Stir for 30 seconds, then bake 20 minutes.'), <int>[20 * 60]);
    expect(minTimerSeconds, 60);
  });
}
