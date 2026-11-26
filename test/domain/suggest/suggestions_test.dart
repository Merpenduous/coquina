// Todd's change (1.0.7): "You might also like", scored on the phone.
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/suggest/suggestions.dart';
import 'package:test/test.dart';

Recipe _r(String id, String title, List<String> lines,
        {int? rating, int cooked = 0, List<String> tags = const <String>[], int? minutes, List<Course> courses = const <Course>[]}) =>
    Recipe(id, title,
        ingredients: lines.map(IngredientParser.parse).toList(),
        rating: rating,
        cookedCount: cooked,
        tags: tags,
        totalMinutes: minutes,
        courses: courses);

const int day = 86400000;
const int now = 1000 * day;

final Recipe shakshuka = _r('s', 'Shakshuka', <String>['6 eggs', '1 can crushed tomatoes', '1 onion', '2 tsp cumin'],
    rating: 5, tags: <String>['Middle Eastern'], minutes: 30, courses: <Course>[Course.breakfast]);
final Recipe huevos = _r('h', 'Huevos Rancheros', <String>['4 eggs', '1 can tomatoes', '1 onion', '4 tortillas'],
    tags: <String>['Mexican'], minutes: 25, courses: <Course>[Course.breakfast]);
final Recipe brownies = _r('b', 'Brownies', <String>['1 cup sugar', '1/2 cup cocoa', '2 eggs', '1 cup flour'], minutes: 45);
final Recipe menemen = _r('m', 'Menemen', <String>['4 eggs', '2 tomatoes', '1 green pepper', '1 onion'],
    tags: <String>['Middle Eastern'], minutes: 20, courses: <Course>[Course.breakfast]);

void main() {
  test('similar recipes score higher, with the reason naming the liked one', () {
    final List<Suggestion> s =
        Suggestions.rank(mine: <Recipe>[shakshuka, huevos, brownies], lastCooked: const <String, int>{}, now: now);
    expect(s.first.recipe.title, 'Huevos Rancheros');
    expect(s.first.reason, 'Because you liked Shakshuka');
    expect(s.first.source, SuggestionSource.mine);
    expect(s.map((Suggestion it) => it.recipe.id), isNot(contains('s'))); // a favorite is not "also"
  });

  test('similarity weighs ingredients most, then tags, courses and time', () {
    expect(Suggestions.similarity(shakshuka, menemen), greaterThan(Suggestions.similarity(shakshuka, brownies)));
    expect(Suggestions.similarity(shakshuka, shakshuka), closeTo(1, 1e-9));
    expect(Suggestions.similarity(shakshuka, const Recipe('x', 'Empty')), 0);
  });

  test('nothing liked yet: nothing suggested', () {
    expect(Suggestions.rank(mine: <Recipe>[huevos, brownies], lastCooked: const <String, int>{}, now: now), isEmpty);
  });

  test('cooked lately, rated low, or Not interested: left out', () {
    final List<Recipe> mine = <Recipe>[shakshuka, huevos, menemen.copyWith(rating: 2)];
    expect(Suggestions.rank(mine: mine, lastCooked: <String, int>{'h': now - 3 * day}, now: now), isEmpty);
    expect(Suggestions.rank(mine: mine, lastCooked: <String, int>{'h': now - 40 * day}, now: now).single.recipe.id, 'h');
    expect(Suggestions.rank(mine: mine, lastCooked: const <String, int>{}, now: now, notInterested: <String>{'mine:h'}),
        isEmpty);
  });

  test('cooked often counts as liked even without stars', () {
    final List<Suggestion> s = Suggestions.rank(
        mine: <Recipe>[shakshuka.copyWith(rating: null, cookedCount: 4), huevos], lastCooked: const <String, int>{}, now: now);
    expect(s.single.recipe.id, 'h');
  });

  test('group recipes count, boosted when people who like what you like liked them; never ones already yours', () {
    final List<GroupCandidate> group = <GroupCandidate>[
      // Pat and Lee loved Shakshuka too.
      GroupCandidate('g', 'Family', shakshuka, const <String, int>{'pat': 5, 'lee': 4, 'me': 5}),
      GroupCandidate('g', 'Family', brownies.copyWith(id: 'gb', title: 'Fudge Brownies'), const <String, int>{'pat': 5, 'lee': 5}),
      GroupCandidate('g', 'Family', huevos, const <String, int>{}),
      GroupCandidate('g', 'Family', menemen, const <String, int>{'zed': 5}),
    ];
    final List<Suggestion> s = Suggestions.rank(
        mine: <Recipe>[shakshuka, huevos], lastCooked: const <String, int>{}, now: now, group: group, myUid: 'me');
    final Suggestion fudge = s.firstWhere((Suggestion it) => it.recipe.title == 'Fudge Brownies');
    expect(fudge.reason, 'Liked in Family by people who like what you like');
    expect(fudge.groupId, 'g');
    expect(s.where((Suggestion it) => it.source == SuggestionSource.group && it.recipe.id == 'h'), isEmpty);
    expect(s.firstWhere((Suggestion it) => it.recipe.id == 'm').source, SuggestionSource.group);
  });

  test("starter recipes you don't have can be suggested; ones you have are not", () {
    final List<Suggestion> s = Suggestions.rank(
        mine: <Recipe>[shakshuka], lastCooked: const <String, int>{}, now: now, starters: <Recipe>[menemen, shakshuka]);
    expect(s.single.recipe.id, 'm');
    expect(s.single.source, SuggestionSource.starter);
  });

  test('the recipe page seed is liked for the moment and never suggested itself', () {
    final List<Suggestion> s =
        Suggestions.rank(mine: <Recipe>[huevos, brownies, menemen], lastCooked: const <String, int>{}, now: now, seed: huevos);
    expect(s.first.recipe.id, 'm');
    expect(s.first.reason, 'Similar to Huevos Rancheros');
    expect(s.map((Suggestion it) => it.recipe.id), isNot(contains('h')));
  });

  test('best first, at most the limit', () {
    final List<Recipe> many = <Recipe>[
      shakshuka,
      for (int i = 0; i < 20; i++)
        _r('x$i', 'Egg Dish $i', <String>['3 eggs', '1 onion', i.isEven ? '1 can tomatoes' : '1 cup spinach']),
    ];
    final List<Suggestion> s = Suggestions.rank(mine: many, lastCooked: const <String, int>{}, now: now, limit: 5);
    expect(s, hasLength(5));
    for (int i = 1; i < s.length; i++) {
      expect(s[i - 1].score, greaterThanOrEqualTo(s[i].score));
    }
  });
}
