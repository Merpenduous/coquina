// Twin of the Kotlin SimplifiedStepsLineTest (app/src/test/.../ui/detail/SimplifiedStepsLineTest.kt): 0.2.9, the line
// under the Simplify card. "N steps, down from M" only when the count really went down.
import 'package:coquina/features/detail/detail_controller.dart';
import 'package:coquina/features/detail/detail_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('showsTheReductionWhenThereIsOne', () {
    expect(simplifiedStepsLine(6, 11), '6 steps, down from 11 \u00B7 Original is one tap away');
    expect(simplifiedStepsLine(2, 3), '2 steps, down from 3 \u00B7 Original is one tap away');
    expect(simplifiedStepsLine(1, 3), '1 step, down from 3 \u00B7 Original is one tap away');
  });

  test('noReductionSaysClearerSteps', () {
    expect(simplifiedStepsLine(3, 3), 'Clearer steps \u00B7 Original is one tap away');
    expect(simplifiedStepsLine(1, 1), 'Clearer steps \u00B7 Original is one tap away');
    // An older saved simplification with more steps than the original, or an empty one.
    expect(simplifiedStepsLine(5, 4), 'Clearer steps \u00B7 Original is one tap away');
    expect(simplifiedStepsLine(0, 4), 'Clearer steps \u00B7 Original is one tap away');
  });

  /// Review fix: a 1:1 simplification saved by 0.2.8 or earlier is redone once on 0.2.9.
  test('oldOneForOneSimplificationIsStale', () {
    expect(isStaleSimplification(11, 11), isTrue);
    expect(isStaleSimplification(4, 4), isTrue);
    expect(isStaleSimplification(5, 4), isTrue);
    expect(isStaleSimplification(6, 11), isFalse);
    expect(isStaleSimplification(3, 3), isFalse); // 3 steps: 3 -> 3 can be a real answer (long steps)
    expect(isStaleSimplification(1, 1), isFalse);
    expect(isStaleSimplification(0, 0), isFalse);
  });

  test('neverSaysDownFromTheSameCount', () {
    for (int m = 0; m <= 15; m++) {
      for (int n = 0; n <= 15; n++) {
        final String line = simplifiedStepsLine(m, n);
        if (m >= n) expect(line.contains('down from'), isFalse, reason: line);
        expect(line.toLowerCase().contains('kept'), isFalse, reason: line);
      }
    }
  });
}
