// Todd's change (1.0.2): "Give ability to sort by stars or cook time or alphabetical" (library_sort.dart).
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/search/library_sort.dart';
import 'package:test/test.dart';

Recipe _r(String id, String title, {int? rating, int? total}) => Recipe(id, title, rating: rating, totalMinutes: total);

List<String> _ids(List<Recipe> rs) => rs.map((Recipe it) => it.id).toList();

void main() {
  final List<Recipe> box = <Recipe>[
    _r('1', 'banana bread', rating: 3, total: 70),
    _r('2', 'Apple pie', total: 90),
    _r('3', 'chili', rating: 5),
    _r('4', 'Biscuits', rating: 5, total: 25),
    _r('5', 'Zucchini fritters', rating: 3, total: 0),
  ];

  test('recent keeps the box order (the default, unchanged from Kotlin)', () {
    expect(identical(sortRecipes(box, LibrarySort.recent), box), isTrue);
    expect(LibrarySort.fromWire(null), LibrarySort.recent);
    expect(LibrarySort.fromWire('nonsense'), LibrarySort.recent);
  });

  test('A-Z ignores case', () {
    expect(_ids(sortRecipes(box, LibrarySort.alphabetical)), <String>['2', '1', '4', '3', '5']);
  });

  test('stars high to low, unrated last, ties keep the box order', () {
    expect(_ids(sortRecipes(box, LibrarySort.stars)), <String>['3', '4', '1', '5', '2']);
  });

  test('stars can come from elsewhere (a group box passes its average)', () {
    final Map<String, double> avg = <String, double>{'2': 4.5};
    expect(_ids(sortRecipes(box, LibrarySort.stars, starsOf: (Recipe r) => avg[r.id])).first, '2');
  });

  test('cook time short to long, no time (or 0) last', () {
    expect(_ids(sortRecipes(box, LibrarySort.cookTime)), <String>['4', '1', '2', '3', '5']);
  });

  test('wire names round-trip', () {
    for (final LibrarySort s in LibrarySort.values) {
      expect(LibrarySort.fromWire(s.wire), s);
    }
  });
}
