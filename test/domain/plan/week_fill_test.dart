// Port of domain/src/test/.../plan/WeekFillTest.kt (9 tests), plus Dart-only checks marked "Dart:" below.
//
// The Kotlin tests draw with Random(1) but assert only order-independent properties (sets, counts, the never-cooked
// group before the cooked one), so the ports below hold whatever the shuffle does. The "Dart: Random(seed) picks the
// JVM's order" group additionally pins the exact orders kotlin-stdlib 2.4.21 draws on JDK 21.0.13 (WeekFill.kt
// compiled with kotlinc 2.4.21 and run in a scratchpad probe, 2026-11-24), which checks the KotlinRandom port.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/plan/week_fill.dart';
import 'package:test/test.dart';

const int day = 86400000;
const int now = 1000 * day;

Recipe r(
  String id, {
  bool fav = false,
  int? rating,
  int cooked = 0,
  String? title,
  List<Course> courses = const <Course>[],
  List<String> tags = const <String>[],
}) =>
    Recipe(id, title ?? 'Title $id', favorite: fav, rating: rating, cookedCount: cooked, courses: courses, tags: tags);

PlanEntry e(int d, MealSlot? slot, [String? recipe, PlanKind kind = PlanKind.recipe]) =>
    PlanEntry('e$d${kotlinToString(slot)}', d, kind, 'Entry ${kotlinToString(recipe)}', recipeId: recipe, course: slot);

WeekDraft draft(
  FillStyle style,
  List<Recipe> box, {
  List<int> nights = const <int>[0, 1, 2, 3, 4, 5, 6],
  List<PlanEntry> week = const <PlanEntry>[],
  Map<String, int> last = const <String, int>{},
  int seed = 1,
}) =>
    WeekFill.draft(style, nights, box, week, last, now, random: KotlinRandom(seed));

extension on WeekDraft {
  List<String> ids() => picks.map((WeekPick p) => p.recipe.id).toList();
}

void main() {
  test('onlyNightsWithoutADinner_fromToday', () {
    final List<PlanEntry> entries = <PlanEntry>[
      e(11, MealSlot.dinner, 'a'),
      e(12, MealSlot.lunch, 'b'),
      e(13, MealSlot.dinner, null, PlanKind.note),
      e(14, null, 'c'),
    ];
    expect(WeekFill.openNights(10, 11, entries), <int>[12, 15, 16]);
    expect(WeekFill.openNights(10, 17, const <PlanEntry>[]), <int>[]);
  });

  test('favorites_areHeartedRated4OrCookedLately', () {
    final List<Recipe> box = <Recipe>[
      r('heart', fav: true),
      r('four', rating: 4),
      r('three', rating: 3),
      r('lately', cooked: 1),
      r('long', cooked: 5),
      r('plain'),
    ];
    final WeekDraft d = draft(
      FillStyle.recentFavorites,
      box,
      last: <String, int>{'lately': now - 10 * day, 'long': now - 61 * day},
    );
    expect(d.ids().toSet(), <String>{'heart', 'four', 'lately'});
    expect(d.short, 4);
  });

  test('somethingNew_neverCookedFirst_thenLongestAgo', () {
    final List<Recipe> box = <Recipe>[
      r('recent', cooked: 1),
      r('old', cooked: 2),
      r('otherPhone', cooked: 1),
      r('n1'),
      r('n2'),
    ];
    final WeekDraft d = draft(
      FillStyle.somethingNew,
      box,
      last: <String, int>{'recent': now - day, 'old': now - 90 * day},
    );
    expect(d.ids().take(2).toSet(), <String>{'n1', 'n2'});
    expect(d.ids().skip(2).toList(), <String>['otherPhone', 'old', 'recent']);
  });

  test('neverRepeatsInTheWeek_byRecipeOrTitle', () {
    final List<Recipe> box = <Recipe>[
      ...List<Recipe>.generate(5, (int it) => r('a$it', fav: true)),
      r('copy', fav: true, title: 'TITLE  a1'),
      r('planned', fav: true),
    ];
    final WeekDraft d = draft(FillStyle.recentFavorites, box, week: <PlanEntry>[e(0, MealSlot.lunch, 'planned')]);
    expect(d.picks.length, 5);
    expect(d.ids().contains('planned'), isFalse);
    expect(
      d.picks.map((WeekPick p) => p.recipe.title.kotlinLowercase().replaceAll('  ', ' ')).toSet().length,
      d.picks.length,
    );
  });

  test('dinnersOnly', () {
    expect(WeekFill.isDinner(r('a')), isTrue);
    expect(
      WeekFill.isDinner(r('a', courses: <Course>[Course.lunch, Course.dinner], tags: <String>['dessert'])),
      isTrue,
    );
    expect(WeekFill.isDinner(r('a', courses: <Course>[Course.breakfast])), isFalse);
    expect(WeekFill.isDinner(r('a', tags: <String>['Holiday Desserts'])), isFalse);
  });

  test('swapAndRemove_neverDuplicate', () {
    final WeekDraft d =
        draft(FillStyle.somethingNew, List<Recipe>.generate(4, (int it) => r('a$it')), nights: <int>[1, 2, 3]);
    final WeekDraft swapped = d.swap(2);
    expect(swapped.picks[1].recipe.id, d.spare.first.id);
    expect(swapped.spare.last.id, d.picks[1].recipe.id);
    WeekDraft x = d;
    for (int it = 0; it < 9; it++) {
      x = x.swap(1 + it % 3);
    }
    expect(x.ids().toSet().length, 3);
    expect(<String>{...x.ids(), ...x.spare.map((Recipe r) => r.id)}.length, 4);
    final WeekDraft removed = d.remove(2);
    expect(removed.picks.map((WeekPick p) => p.epochDay).toList(), <int>[1, 3]);
    expect(removed.short, 0);
    expect(removed.swap(2), removed);
  });

  // Todd's bug (1.0.28): "Fill my week, refresh grabbed 4 things at once, should just refresh one meal".
  test('swap refreshes only the one meal tapped, and keeps its slot', () {
    final WeekDraft d = WeekDraft(FillStyle.somethingNew, <WeekPick>[
      WeekPick(5, r('b'), slot: MealSlot.breakfast),
      WeekPick(5, r('l'), slot: MealSlot.lunch),
      WeekPick(5, r('d')),
      WeekPick(6, r('d2')),
    ], <Recipe>[r('s1'), r('s2')], 2);
    final WeekDraft lunch = d.swap(d.picks[1].key);
    expect(lunch.picks.map((WeekPick p) => p.recipe.id).toList(), <String>['b', 's1', 'd', 'd2']);
    expect(lunch.picks[1].slot, MealSlot.lunch);
    final WeekDraft dinner = d.swap(5);
    expect(dinner.picks.map((WeekPick p) => p.recipe.id).toList(), <String>['b', 'l', 's1', 'd2']);
    expect(dinner.picks[2].slot, MealSlot.dinner);
  });

  test('nothingToPick', () {
    final WeekDraft d = draft(FillStyle.recentFavorites, <Recipe>[r('plain')]);
    expect(d.picks.isEmpty, isTrue);
    expect(d.canSwap, isFalse);
  });

  test('sidesBreadsAndTheLikeAreNotDinner_byTagOrName', () {
    for (final String t in <String>[
      'Side Dish',
      'Breads',
      'Appetizers',
      'Salad',
      'Baking',
      'Coffee',
      'Ice Cream',
      'Jam',
    ]) {
      expect(WeekFill.isDinner(r('a', tags: <String>[t])), isFalse, reason: t);
    }
    for (final String t in <String>[
      'Vanilla Frosting',
      'Garlic Bread',
      'Pickled Onions',
      'Pie Crust',
      'Strawberry Jam',
      'Ice Cream',
      'Dry Rub',
    ]) {
      expect(WeekFill.isDinner(r('a', title: t)), isFalse, reason: t);
    }
    for (final String t in <String>[
      'Chicken Pot Pie',
      'Steak with Garlic Bread',
      'Crab Cakes',
      'Taco Salad',
      'French Bread Pizza',
      'Creamed Chicken',
    ]) {
      expect(WeekFill.isDinner(r('a', title: t)), isTrue, reason: t);
    }
    expect(WeekFill.isDinner(r('a', tags: <String>['Main dish', 'Pie'])), isTrue);
  });

  test('somethingNew_knownDinnersBeforeRecipesThatSayNothing_beforeCookedOnes', () {
    final List<Recipe> box = <Recipe>[
      ...List<Recipe>.generate(30, (int it) => r('plain$it')),
      r('d1', courses: <Course>[Course.dinner]),
      r('d2', tags: <String>['Dinner']),
      r('cooked', cooked: 1, courses: <Course>[Course.dinner]),
    ];
    final WeekDraft d = draft(FillStyle.somethingNew, box);
    expect(d.ids().take(2).toSet(), <String>{'d1', 'd2'});
    expect(d.spare.last.id, 'cooked');
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Dart: checks the Kotlin test class does not make. Expected values from the JVM probe described at the top.
  // ---------------------------------------------------------------------------------------------------------------

  String show(WeekDraft d) => 'picks=${kotlinToString(d.picks.map((WeekPick p) => '${p.epochDay}:${p.recipe.id}'))} '
      'spare=${kotlinToString(d.spare.map((Recipe r) => r.id))} open=${d.openNights} short=${d.short}';

  group('Dart: Random(seed) picks the JVM\'s order', () {
    test('the drafts of the Kotlin tests (Random(1))', () {
      expect(
        show(draft(
          FillStyle.recentFavorites,
          <Recipe>[
            r('heart', fav: true),
            r('four', rating: 4),
            r('three', rating: 3),
            r('lately', cooked: 1),
            r('long', cooked: 5),
            r('plain'),
          ],
          last: <String, int>{'lately': now - 10 * day, 'long': now - 61 * day},
        )),
        'picks=[0:lately, 1:four, 2:heart] spare=[] open=7 short=4',
      );
      expect(
        show(draft(
          FillStyle.somethingNew,
          <Recipe>[r('recent', cooked: 1), r('old', cooked: 2), r('otherPhone', cooked: 1), r('n1'), r('n2')],
          last: <String, int>{'recent': now - day, 'old': now - 90 * day},
        )),
        'picks=[0:n2, 1:n1, 2:otherPhone, 3:old, 4:recent] spare=[] open=7 short=2',
      );
      expect(
        show(draft(
          FillStyle.recentFavorites,
          <Recipe>[
            ...List<Recipe>.generate(5, (int it) => r('a$it', fav: true)),
            r('copy', fav: true, title: 'TITLE  a1'),
            r('planned', fav: true),
          ],
          week: <PlanEntry>[e(0, MealSlot.lunch, 'planned')],
        )),
        'picks=[0:a2, 1:a4, 2:a0, 3:copy, 4:a3] spare=[] open=7 short=2',
      );
      final WeekDraft d =
          draft(FillStyle.somethingNew, List<Recipe>.generate(4, (int it) => r('a$it')), nights: <int>[1, 2, 3]);
      expect(show(d), 'picks=[1:a2, 2:a1, 3:a3] spare=[a0] open=3 short=0');
      expect(show(d.swap(2)), 'picks=[1:a2, 2:a0, 3:a3] spare=[a1] open=3 short=0');
      WeekDraft x = d;
      for (int it = 0; it < 9; it++) {
        x = x.swap(1 + it % 3);
      }
      expect(show(x), 'picks=[1:a1, 2:a3, 3:a0] spare=[a2] open=3 short=0');
      expect(show(d.remove(2)), 'picks=[1:a2, 3:a3] spare=[a0, a1] open=3 short=0');
      expect(
        show(draft(FillStyle.recentFavorites, <Recipe>[r('plain')])),
        'picks=[] spare=[] open=7 short=7',
      );
      expect(
        show(draft(FillStyle.somethingNew, <Recipe>[
          ...List<Recipe>.generate(30, (int it) => r('plain$it')),
          r('d1', courses: <Course>[Course.dinner]),
          r('d2', tags: <String>['Dinner']),
          r('cooked', cooked: 1, courses: <Course>[Course.dinner]),
        ])),
        'picks=[0:d2, 1:d1, 2:plain6, 3:plain24, 4:plain12, 5:plain18, 6:plain3] spare=[plain29, plain23, plain7, '
        'plain26, plain0, plain11, plain21, plain15, plain5, plain1, plain19, plain2, plain14, plain13, plain9, '
        'plain10, plain20, plain27, plain28, plain8, plain25, plain17, plain22, plain16, plain4, cooked] open=7 '
        'short=0',
      );
    });

    test('wider shuffles, other seeds', () {
      const Map<int, (String, String)> expected = <int, (String, String)>{
        42: (
          'picks=[0:f15, 1:f0, 2:f6, 3:f16, 4:f3, 5:f8, 6:f11] spare=[f19, f18, f2, f10, f1, f17, f9, f12, f4, f14, '
              'f5, f7, f13] open=7 short=0',
          'picks=[0:n15, 1:n0, 2:n6, 3:n3, 4:n18, 5:n9, 6:n12] spare=[n16, n8, n11, n19, n2, n10, n1, n17, n4, n14, '
              'n5, n7, n13, c1, c3, c2, c0] open=7 short=0',
        ),
        0: (
          'picks=[0:f1, 1:f11, 2:f15, 3:f7, 4:f17, 5:f12, 6:f0] spare=[f4, f19, f8, f9, f6, f16, f13, f2, f18, f5, '
              'f3, f10, f14] open=7 short=0',
          'picks=[0:n15, 1:n12, 2:n0, 3:n9, 4:n6, 5:n18, 6:n3] spare=[n1, n11, n7, n17, n4, n19, n8, n16, n13, n2, '
              'n5, n10, n14, c1, c3, c2, c0] open=7 short=0',
        ),
        -1: (
          'picks=[0:f15, 1:f0, 2:f3, 3:f2, 4:f19, 5:f7, 6:f4] spare=[f12, f1, f18, f11, f8, f10, f13, f17, f16, f5, '
              'f9, f14, f6] open=7 short=0',
          'picks=[0:n15, 1:n0, 2:n3, 3:n12, 4:n18, 5:n9, 6:n6] spare=[n2, n19, n7, n4, n1, n11, n8, n10, n13, n17, '
              'n16, n5, n14, c1, c3, c2, c0] open=7 short=0',
        ),
        123456789: (
          'picks=[0:f16, 1:f15, 2:f8, 3:f19, 4:f5, 5:f2, 6:f7] spare=[f11, f17, f9, f1, f13, f0, f12, f18, f3, f6, '
              'f14, f4, f10] open=7 short=0',
          'picks=[0:n15, 1:n9, 2:n0, 3:n12, 4:n18, 5:n3, 6:n6] spare=[n16, n8, n19, n5, n2, n7, n11, n17, n1, n13, '
              'n14, n4, n10, c1, c3, c2, c0] open=7 short=0',
        ),
        -2147483648: (
          'picks=[0:f10, 1:f7, 2:f14, 3:f17, 4:f5, 5:f9, 6:f11] spare=[f1, f6, f18, f2, f16, f8, f0, f4, f3, f15, '
              'f19, f12, f13] open=7 short=0',
          'picks=[0:n9, 1:n6, 2:n18, 3:n0, 4:n3, 5:n15, 6:n12] spare=[n10, n7, n14, n17, n5, n11, n1, n2, n16, n8, '
              'n4, n19, n13, c1, c3, c2, c0] open=7 short=0',
        ),
      };
      expected.forEach((int seed, (String, String) want) {
        expect(
          show(draft(
            FillStyle.recentFavorites,
            List<Recipe>.generate(20, (int it) => r('f$it', fav: true)),
            seed: seed,
          )),
          want.$1,
          reason: 'fav20/$seed',
        );
        expect(
          show(draft(
            FillStyle.somethingNew,
            <Recipe>[
              ...List<Recipe>.generate(20, (int it) => r('n$it', tags: it % 3 == 0 ? <String>['Supper'] : <String>[])),
              ...List<Recipe>.generate(4, (int it) => r('c$it', cooked: it + 1)),
            ],
            last: <String, int>{'c0': 5, 'c2': 3},
            seed: seed,
          )),
          want.$2,
          reason: 'new20/$seed',
        );
      });
    });
  });

  group('Dart: parity', () {
    test('isDinner matches the JVM', () {
      const Map<String, bool> titles = <String, bool>{
        'Ice Cream Sandwich': false,
        'Pie Crust Pizza': true,
        'Pickled Herring with Rice': true,
        'Sweet Rolls': false,
        'Roast and Gravy': true,
        "Shepherd's Pie": true,
        'Banana Bread Pudding': false,
        'Pickled': false,
        'Ice': true,
        'crust': true,
        'Chocolate Ice  Cream!': false,
        'Crème Brûlée': true,
        'Pot Roast': true,
        'Sloppy Joes': true,
        'Dinner Rolls': false,
        'Main Rolls': false,
      };
      titles.forEach((String t, bool want) => expect(WeekFill.isDinner(r('a', title: t)), want, reason: 'title $t'));
      const Map<String, bool> tags = <String, bool>{
        'Main course': true,
        'Entrées': true,
        'Side Dish': false,
        'ice-cream': false,
        'Ice Cream Cake': false,
        'SUPPER CLUB': true,
        'Dessért': false,
        'Drinks & More': false,
        'Holiday': true,
      };
      tags.forEach(
        (String t, bool want) => expect(WeekFill.isDinner(r('a', tags: <String>[t])), want, reason: 'tag $t'),
      );
    });

    test('toString matches the JVM', () {
      final WeekDraft d =
          draft(FillStyle.somethingNew, List<Recipe>.generate(4, (int it) => r('a$it')), nights: <int>[1, 2, 3]);
      final WeekDraft one = d.copyWith(
        picks: <WeekPick>[d.picks.first.copyWith(recipe: Recipe(d.picks.first.recipe.id, 'T'))],
        spare: <Recipe>[],
      );
      expect(
        one.toString(),
        'WeekDraft(style=SOMETHING_NEW, picks=[WeekPick(epochDay=1, recipe=Recipe(id=a2, title=T, description=, '
        'photo=null, photoRef=null, prepMinutes=null, cookMinutes=null, totalMinutes=null, servings=null, '
        'yieldText=null, sourceUrl=null, sourceName=null, ingredients=[], steps=[], simplifiedSteps=null, tags=[], '
        'courses=[], favorite=false, rating=null, notes=, boxId=my-box, cookedCount=0, createdAt=0, updatedAt=0))], '
        'spare=[], openNights=3, short=0)',
      );
    });

    test('short is kept by copyWith, as Kotlin copy keeps it', () {
      final WeekDraft d = WeekDraft(FillStyle.recentFavorites, const <WeekPick>[], const <Recipe>[], 7);
      expect(d.short, 7);
      expect(d.copyWith(openNights: 3).short, 7);
      expect(WeekDraft(FillStyle.recentFavorites, const <WeekPick>[], const <Recipe>[], 7, short: 2).short, 2);
    });
  });
}
