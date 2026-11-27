// Todd's change (1.0.20): Fill my week "Mixed": no main protein or cuisine on back-to-back days where it can be helped.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/plan/meal_variety.dart';
import 'package:coquina/domain/plan/week_fill.dart';
import 'package:test/test.dart';

const int day = 86400000;
const int week = 20000; // a Monday's epoch day
const int now = (week + 7) * day;

const List<String> proteins = <String>[
  'chicken thighs', 'ground beef', 'pork chops', 'ground turkey', 'lamb shoulder', 'salmon fillets', 'firm tofu',
  'black beans',
];
const List<String> cuisines = <String>['Italian', 'Mexican', 'Chinese', 'Thai', 'Indian', 'Japanese', 'Greek', 'French'];

/// Every protein with every cuisine: [count] recipes, half of them favorites.
List<Recipe> varied(String prefix, Course course, {int count = 64}) => <Recipe>[
      for (int i = 0; i < count; i++)
        Recipe(
          '$prefix$i',
          '$prefix dish $i',
          courses: <Course>[course],
          favorite: i.isEven,
          tags: <String>['weeknight', cuisines[(i ~/ proteins.length) % cuisines.length]],
          ingredients: <Ingredient>[
            const Ingredient('2 tbsp olive oil', name: 'olive oil'),
            Ingredient('1 lb ${proteins[i % proteins.length]}', name: proteins[i % proteins.length]),
            const Ingredient('1 onion', name: 'onion'),
          ],
        ),
    ];

void main() {
  final List<int> seven = <int>[for (int d = week; d < week + 7; d++) d];

  group('main protein and cuisine', () {
    test('the name first, then the first ingredient that is one; broth and sauce are not', () {
      expect(MealVariety.mainProtein(const Recipe('a', 'Chicken in Peanut Sauce')), 'chicken');
      expect(
        MealVariety.mainProtein(const Recipe('a', 'Weeknight stew', ingredients: <Ingredient>[
          Ingredient('4 cups chicken broth', name: 'chicken broth'),
          Ingredient('2 lb beef chuck', name: 'beef chuck'),
          Ingredient('1 lb bacon', name: 'bacon'),
        ])),
        'beef',
      );
      expect(MealVariety.mainProtein(const Recipe('a', 'Shrimp tacos')), 'seafood');
      expect(MealVariety.mainProtein(const Recipe('a', 'Falafel', ingredients: <Ingredient>[Ingredient('chickpeas')])), 'beans');
    });

    test('eggs count only when nothing else does', () {
      const Recipe meatballs = Recipe('a', 'Meatballs', ingredients: <Ingredient>[
        Ingredient('1 egg', name: 'egg'),
        Ingredient('1 lb ground pork', name: 'ground pork'),
      ]);
      expect(MealVariety.mainProtein(meatballs), 'pork');
      expect(MealVariety.mainProtein(const Recipe('a', 'Frittata', ingredients: <Ingredient>[Ingredient('8 eggs', name: 'eggs')])), 'eggs');
      expect(MealVariety.mainProtein(const Recipe('a', 'Pasta primavera')), isNull);
    });

    test('a cuisine is a tag', () {
      expect(MealVariety.cuisine(const Recipe('a', 'x', tags: <String>['quick', 'Italian'])), 'italian');
      expect(MealVariety.cuisine(const Recipe('a', 'x', tags: <String>['Tex-Mex'])), 'mexican');
      expect(MealVariety.cuisine(const Recipe('a', 'x', tags: <String>['Middle Eastern'])), 'middle eastern');
      expect(MealVariety.cuisine(const Recipe('a', 'x', tags: <String>['quick'])), isNull);
    });
  });

  test('with enough variety no two days running share a protein or a cuisine, at any slider position', () {
    final List<Recipe> box = varied('d', Course.dinner);
    for (final int percent in <int>[0, 30, 50, 100]) {
      for (int seed = 0; seed < 25; seed++) {
        final WeekDraft d = WeekFill.draftMix(percent, seven, box, const <PlanEntry>[], const <String, int>{}, now,
            random: KotlinRandom(seed), mixed: true);
        expect(d.picks.length, 7);
        expect(WeekFill.clashes(d.picks), 0, reason: 'seed $seed at $percent%');
      }
    }
  });

  test('Mixed keeps the slider counts: the same favorites and new as with it off', () {
    final List<Recipe> box = varied('d', Course.dinner);
    for (int seed = 0; seed < 10; seed++) {
      final WeekDraft off = WeekFill.draftMix(30, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(seed));
      final WeekDraft on =
          WeekFill.draftMix(30, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(seed), mixed: true);
      int favs(WeekDraft d) => d.picks.where((WeekPick p) => p.recipe.favorite).length;
      expect(favs(on), favs(off));
      // Nothing is lost: picks + spare are the same recipes either way.
      Set<String> all(WeekDraft d) => <String>{for (final WeekPick p in d.picks) p.recipe.id, for (final Recipe r in d.spare) r.id};
      expect(all(on), all(off));
    }
  });

  test('every slot of the day before and after counts, planned meals too', () {
    final List<Recipe> box = <Recipe>[...varied('l', Course.lunch), ...varied('d', Course.dinner)];
    final Map<MealSlot, List<int>> open = <MealSlot, List<int>>{MealSlot.lunch: seven, MealSlot.dinner: seven};
    for (int seed = 0; seed < 25; seed++) {
      final WeekDraft d = WeekFill.draftMixSlots(50, open, box, const <PlanEntry>[], const <String, int>{}, now,
          random: KotlinRandom(seed), mixed: true);
      expect(d.picks.length, 14);
      expect(WeekFill.clashes(d.picks), 0, reason: 'seed $seed');
    }
    // A dinner already planned on Tuesday: Monday and Wednesday keep away from it.
    final Recipe planned = box.firstWhere((Recipe r) => r.id == 'd0'); // chicken, Italian
    final List<PlanEntry> entries = <PlanEntry>[PlanEntry('p', week + 1, PlanKind.recipe, planned.title, recipeId: planned.id)];
    for (int seed = 0; seed < 25; seed++) {
      final WeekDraft d = WeekFill.draftMix(50, <int>[week, week + 2], box.where((Recipe r) => r.id.startsWith('d')).toList(), entries,
          const <String, int>{}, now, random: KotlinRandom(seed), mixed: true);
      for (final WeekPick p in d.picks) {
        expect(MealVariety.of(p.recipe).clash(MealVariety.of(planned)), 0, reason: 'seed $seed ${p.recipe.title}');
      }
    }
  });

  test('too little variety still fills every night (best effort)', () {
    final List<Recipe> box = <Recipe>[
      for (int i = 0; i < 9; i++)
        Recipe('c$i', 'Chicken dish $i', courses: const <Course>[Course.dinner], favorite: i.isEven, tags: const <String>['Italian']),
    ];
    final WeekDraft d =
        WeekFill.draftMix(50, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(3), mixed: true);
    expect(d.picks.length, 7);
    expect(d.short, 0);
    expect(d.picks.map((WeekPick p) => p.recipe.id).toSet().length, 7);
  });

  test('some variety: repeats only where it cannot be helped', () {
    // Two proteins, no cuisine: alternate chicken and beef.
    final List<Recipe> box = <Recipe>[
      for (int i = 0; i < 8; i++)
        Recipe('r$i', i < 6 ? 'Chicken $i' : 'Beef $i', courses: const <Course>[Course.dinner], favorite: true),
    ];
    final WeekDraft d =
        WeekFill.draftMix(100, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(5), mixed: true);
    expect(d.picks.length, 7);
    // Two beef nights break up the chicken (greedy, day by day: at worst B C B C C C C, 3 chicken pairs; off, it can
    // be up to 5).
    expect(WeekFill.clashes(d.picks), lessThanOrEqualTo(3));
    expect(d.picks.where((WeekPick p) => p.recipe.title.startsWith('Beef')).length, 2);
  });

  test('off: the same draft as before, seed for seed', () {
    final List<Recipe> box = varied('d', Course.dinner, count: 20);
    for (int seed = 0; seed < 5; seed++) {
      final WeekDraft a = WeekFill.draftMix(50, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(seed));
      final WeekDraft b =
          WeekFill.draftMix(50, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(seed), mixed: false);
      expect(b, a);
    }
  });

  test('Mixed is deterministic for a seed', () {
    final List<Recipe> box = varied('d', Course.dinner);
    WeekDraft run() =>
        WeekFill.draftMix(50, seven, box, const <PlanEntry>[], const <String, int>{}, now, random: KotlinRandom(11), mixed: true);
    expect(run(), run());
  });
}
