// Security review (1.0.38): a shared import format whose pattern backtracks forever must not keep the import busy.
import 'package:coquina/features/importfile/import_file_controller.dart';
import 'package:coquina/importer/learned/learned_format.dart';
import 'package:flutter_test/flutter_test.dart';

LearnedFormat _text(String recordStart) => LearnedFormat.fromJson(<String, Object?>{
      'formatName': 'Cards',
      'container': 'text',
      'extensions': <String>['txt'],
      'mustContain': <String>['Recipe:'],
      'recordStart': recordStart,
      'ingredientsHeading': '^Ingredients',
      'stepsHeading': '^Method',
      'fields': <String, Object?>{'title': r'^Recipe:\s*(.+)'},
    })!;

void main() {
  const String file = 'Recipe: Toast\nIngredients\n1 slice bread\nMethod\nToast it.\n';

  test('an ordinary format reads the file as before', () async {
    final List<LearnedRecipe> got = await readLearnedBounded(_text('^Recipe:'), file);
    expect(got.map((LearnedRecipe r) => r.title).toList(), <String>['Toast']);
  });

  test('a pattern that backtracks forever is stopped at the limit and reads nothing', () async {
    final String evil = '${'a' * 40}!\n$file';
    final Stopwatch w = Stopwatch()..start();
    final List<LearnedRecipe> got =
        await readLearnedBounded(_text(r'^(a+)+$'), evil, limit: const Duration(seconds: 2));
    expect(got, isEmpty);
    expect(w.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
