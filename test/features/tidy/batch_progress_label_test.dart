// Todd's change (1.0.25): "1 of 47" should say "recipes 1-20", then "21-40", with the real batch size.
import 'package:coquina/features/tidy/ai_tidy_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Organize: recipe ranges of 20, the last one clamped', () {
    expect(batchProgressLabel(0, 47, 20, 940), 'Recipes 1\u201320 of 940');
    expect(batchProgressLabel(1, 47, 20, 940), 'Recipes 21\u201340 of 940');
    expect(batchProgressLabel(46, 47, 20, 940), 'Recipes 921\u2013940 of 940');
    expect(batchProgressLabel(46, 47, 20, 930), 'Recipes 921\u2013930 of 930');
    expect(batchProgressLabel(47, 47, 20, 930), 'Recipes 921\u2013930 of 930', reason: 'finished: stays on the last');
    expect(batchProgressLabel(0, 4, 20, 79), 'Recipes 1\u201320 of 79');
    expect(batchProgressLabel(3, 4, 20, 79), 'Recipes 61\u201379 of 79');
  });

  test('Clean up: one recipe per use', () {
    expect(batchProgressLabel(0, 12, 1, 12), 'Recipe 1 of 12');
    expect(batchProgressLabel(11, 12, 1, 15), 'Recipe 12 of 12', reason: 'recipes too long to send are not counted');
  });

  test('one use or nothing: no label (the screen says it is asking)', () {
    expect(batchProgressLabel(0, 1, 20, 12), isNull);
    expect(batchProgressLabel(0, 0, 20, 0), isNull);
  });

  test('the size of the run before it starts', () {
    expect(runSizeLabel(940, 47), '940 recipes, about 47 uses');
    expect(runSizeLabel(1, 1), '1 recipe, about 1 use');
  });

  // Todd's change (1.0.25): "Advanced features can take several minutes on a large number of recipes".
  test('time left: the average of finished uses, 20 s each before the first', () {
    expect(timeLeftLabel(0, 1, Duration.zero), isNull, reason: 'one use keeps "can take up to a minute"');
    expect(timeLeftLabel(0, 47, Duration.zero), 'About 16 minutes left', reason: '47 x 20 s');
    expect(timeLeftLabel(10, 47, const Duration(seconds: 80)), 'About 5 minutes left', reason: '37 x 8 s = 296 s');
    expect(timeLeftLabel(45, 47, const Duration(seconds: 360)), 'Less than a minute left');
    expect(timeLeftLabel(47, 47, const Duration(seconds: 400)), 'Almost done');
    expect(timeLeftLabel(1, 4, const Duration(seconds: 20)), 'About 1 minute left');
    expect(manyBatchesMessage, contains('several minutes'));
  });
}
