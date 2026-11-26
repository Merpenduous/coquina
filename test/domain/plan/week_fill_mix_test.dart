// Todd's change (1.0.7): the Fill my week slider, all new .. all favorites.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/plan/week_fill.dart';
import 'package:test/test.dart';

const int day = 86400000;
const int now = 20000 * day;

List<int> nights(int n) => <int>[for (int i = 0; i < n; i++) 20000 + i];

void main() {
  test('split rounds half up and always adds up', () {
    expect(WeekFill.split(7, 0), (0, 7));
    expect(WeekFill.split(7, 100), (7, 0));
    expect(WeekFill.split(7, 50), (4, 3)); // 3.5 rounds up
    expect(WeekFill.split(6, 50), (3, 3));
    expect(WeekFill.split(5, 43), (2, 3)); // 2.15
    expect(WeekFill.split(0, 70), (0, 0));
    expect(WeekFill.split(4, 150), (4, 0)); // clamped
    for (int n = 0; n <= 7; n++) {
      for (int p = 0; p <= 100; p += 5) {
        final (int f, int x) = WeekFill.split(n, p);
        expect(f + x, n);
        expect(f, inInclusiveRange(0, n));
      }
    }
  });

  test('the live label', () {
    expect(WeekFill.mixLabel(7, 43), '3 favorites, 4 new');
    expect(WeekFill.mixLabel(7, 100), 'All 7 favorites');
    expect(WeekFill.mixLabel(7, 0), 'All 7 new');
    expect(WeekFill.mixLabel(2, 50), '1 favorite, 1 new');
    expect(WeekFill.mixLabel(1, 100), '1 favorite');
    expect(WeekFill.mixLabel(0, 50), 'No empty nights');
  });

  final List<Recipe> box = <Recipe>[
    for (int i = 0; i < 6; i++) Recipe('f$i', 'Fave $i', favorite: true),
    for (int i = 0; i < 6; i++) Recipe('n$i', 'New $i'),
  ];

  test('the mix picks that many of each, spread through the week, no repeats', () {
    final WeekDraft d =
        WeekFill.draftMix(43, nights(7), box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(1));
    expect(d.picks, hasLength(7));
    final List<bool> fav = <bool>[for (final WeekPick p in d.picks) p.recipe.favorite];
    expect(fav.where((bool f) => f).length, 3);
    expect(d.picks.map((WeekPick p) => p.recipe.id).toSet(), hasLength(7));
    // Not bunched: never three favorites in a row when only 3 of 7 are favorites.
    for (int i = 0; i + 2 < fav.length; i++) {
      expect(fav[i] && fav[i + 1] && fav[i + 2], isFalse);
    }
    expect(d.style, FillStyle.somethingNew);
    expect(d.spare.length, 12 - 7);
  });

  test('all favorites and all new are the two ends', () {
    final WeekDraft all = WeekFill.draftMix(100, nights(5), box, const <PlanEntry>[], const <String, int>{}, now);
    expect(all.picks.every((WeekPick p) => p.recipe.favorite), isTrue);
    expect(all.style, FillStyle.recentFavorites);
    final WeekDraft none = WeekFill.draftMix(0, nights(5), box, const <PlanEntry>[], const <String, int>{}, now);
    expect(none.picks.every((WeekPick p) => !p.recipe.favorite), isTrue);
  });

  test('one side short: the other fills in; nothing at all leaves picks empty', () {
    final List<Recipe> fewFaves = <Recipe>[const Recipe('f', 'Only Fave', favorite: true), ...box.skip(6)];
    final WeekDraft d = WeekFill.draftMix(100, nights(4), fewFaves, const <PlanEntry>[], const <String, int>{}, now);
    expect(d.picks, hasLength(4));
    expect(d.picks.where((WeekPick p) => p.recipe.favorite), hasLength(1));
    final WeekDraft none =
        WeekFill.draftMix(50, nights(3), const <Recipe>[], const <PlanEntry>[], const <String, int>{}, now);
    expect(none.picks, isEmpty);
  });

  test('a recipe cooked lately counts as a favorite, not new; recipes already in the week are skipped', () {
    final List<Recipe> two = <Recipe>[const Recipe('a', 'Cooked Lately', cookedCount: 1), const Recipe('b', 'Never')];
    final WeekDraft d = WeekFill.draftMix(
      0,
      nights(2),
      two,
      const <PlanEntry>[PlanEntry('x', 20000, PlanKind.recipe, 'Never', recipeId: 'b')],
      <String, int>{'a': now - 3 * day},
      now,
    );
    expect(d.picks.map((WeekPick p) => p.recipe.id), <String>['a']); // the only one left, as a fill-in
  });
}
