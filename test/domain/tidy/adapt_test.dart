// Todd's change (1.0.21): "Adapt to my preferences". The payload, the app's own check (swaps allowed, diet / allergy
// claims refused), the review lines and the copy it is saved as. Plain Dart (runs under `dart test test/domain`).
import 'dart:convert';

import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/adapt.dart';
import 'package:coquina/domain/tidy/clean_up.dart';
import 'package:coquina/domain/tidy/organize.dart';
import 'package:test/test.dart';

Recipe chili({String title = 'Beef Chili', List<String> tags = const <String>['Dinner', 'Gluten free'], String notes = ''}) =>
    Recipe(
      'r1',
      title,
      photo: '/files/chili.jpg',
      servings: 4,
      sourceUrl: 'https://example.org/chili',
      ingredients: <Ingredient>[
        for (final String it in <String>['1 lb ground beef', '1 cup shredded cheddar', '2 tsp chili powder'])
          IngredientParser.parse(it),
      ],
      steps: const <Step>[Step('Brown the beef.'), Step('Simmer 20 minutes.'), Step('Top with the cheese.')],
      tags: tags,
      courses: const <Course>[Course.dinner],
      favorite: true,
      rating: 5,
      cookedCount: 3,
      simplifiedSteps: const <Step>[Step('Cook it all.')],
      notes: notes,
      createdAt: 10,
      updatedAt: 20,
    );

String answer({
  String title = 'Chicken Chili',
  List<String> ingredients = const <String>['1.5 lb ground chicken', '1 tsp chili powder', '1 avocado'],
  List<String> steps = const <String>['Brown the chicken until it reaches 165°F.', 'Simmer 25 minutes.'],
  List<String> changes = const <String>['Swapped the beef for chicken.', 'Left out the cheese and added avocado.'],
}) =>
    jsonEncode(<String, Object?>{'kind': 'adapt', 'title': title, 'ingredients': ingredients, 'steps': steps, 'changes': changes});

CleanedText ok(AiAnswer<AdaptAnswer> a) => (a as AiAnswerOk<AdaptAnswer>).value.text;

AdaptAnswer full(AiAnswer<AdaptAnswer> a) => (a as AiAnswerOk<AdaptAnswer>).value;

void main() {
  test('preferences: trimmed, blanks and repeats (any case) left out, at most 8, each cut to 120', () {
    expect(AdaptLogic.preferences(<String>[' No dairy ', '', 'no DAIRY', 'Less   spicy', '  ']), <String>['No dairy', 'Less spicy']);
    expect(AdaptLogic.preferences(List<String>.generate(12, (int i) => 'p$i')).length, 8);
    expect(AdaptLogic.preferences(<String>['x' * 300]).single.length, 120);
  });

  test('suggestion chips and the note use plain words, never a promise', () {
    expect(AdaptLogic.suggestions,
        <String>['No dairy', 'No gluten', 'No eggs', 'Vegetarian swap', 'Vegan swap', 'Less spicy', 'No mushrooms', 'Use chicken instead of beef']);
    // Todd's change (1.0.22): his exact words (functions config.js ADAPT_DISCLAIMER holds the same text).
    expect(AdaptLogic.disclaimerText,
        'Adapted recipes are created automatically as a convenience. They may miss ingredients, substitutions or '
        'cross-contact. Do not rely on them for food allergies, intolerances or medical diets. Always check every '
        'label and ingredient yourself.');
    expect(AdaptLogic.disclaimerVersion, 1);
    expect(AdaptLogic.bannerText, 'Auto-adapted. Not for allergies or medical diets. Check every ingredient.');
  });

  test("Todd's change (1.0.22): the verdict; a 1.0.21 answer (no verdict) reads as adaptable", () {
    expect(full(AdaptLogic.parse(chili(), answer())).verdict, AdaptVerdict.adaptable);
    final AdaptAnswer no = full(AdaptLogic.parse(chili(),
        '{"kind":"adapt","verdict":"not","reason":" It is all about the beef. ","unmetPreferences":[],'
        '"title":"","ingredients":[],"steps":[],"changes":[]}'));
    expect((no.verdict, no.reason, no.text.title, no.paysOnSave), (AdaptVerdict.not, 'It is all about the beef.', '', false));
    final Map<String, Object?> partly = jsonDecode(answer()) as Map<String, Object?>
      ..['verdict'] = 'partly'
      ..['reason'] = 'The cheese is the point.'
      ..['unmetPreferences'] = <String>['No dairy', ' ']
      ..['saveToken'] = 'tok-123';
    final AdaptAnswer p = full(AdaptLogic.parse(chili(), jsonEncode(partly)));
    expect((p.verdict, p.saveToken, p.paysOnSave), (AdaptVerdict.partly, 'tok-123', true));
    expect(p.unmet, <String>['No dairy']);
    // A "partly" rewrite is still checked like any other.
    expect(AdaptLogic.parse(chili(), jsonEncode(partly..['title'] = 'Vegan Chili')), const AiAnswerRefused('diet or allergy word'));
    expect(AdaptLogic.savePayload('tok-123'), '{"token":"tok-123"}');
  });

  test("Todd's change (1.0.22): the banner is the first line of the notes; the page shows it apart", () {
    final String notes = '${AdaptLogic.bannerText}\n\nMade from "Beef Chili".';
    expect(AdaptLogic.hasBanner(notes), isTrue);
    expect(AdaptLogic.hasBanner('  \n${AdaptLogic.bannerText}\nx'), isTrue);
    expect(AdaptLogic.notesWithoutBanner(notes), 'Made from "Beef Chili".');
    expect(AdaptLogic.hasBanner('Grandma says: ${AdaptLogic.bannerText}'), isFalse);
    expect(AdaptLogic.notesWithoutBanner('Grandma likes it hot.'), 'Grandma likes it hot.');
    expect(AdaptLogic.notesWithoutBanner(AdaptLogic.bannerText), '');
  });

  test('payload: the recipe text plus the preferences, as the server reads it', () {
    final Map<String, Object?> p =
        jsonDecode(AdaptLogic.payload(chili(), <String>['No dairy', 'Use chicken instead of beef'])) as Map<String, Object?>;
    expect(p, <String, Object?>{
      'title': 'Beef Chili',
      'ingredients': <String>['1 lb ground beef', '1 cup shredded cheddar', '2 tsp chili powder'],
      'steps': <String>['Brown the beef.', 'Simmer 20 minutes.', 'Top with the cheese.'],
      'preferences': <String>['No dairy', 'Use chicken instead of beef'],
    });
    expect(AdaptLogic.tooLong(chili(), const <String>['No dairy']), isFalse);
  });

  test('swaps are allowed: new ingredients, new amounts, another number of lines', () {
    final CleanedText a = ok(AdaptLogic.parse(chili(), answer()));
    expect(a.title, 'Chicken Chili');
    expect(a.ingredients, <String>['1.5 lb ground chicken', '1 tsp chili powder', '1 avocado']);
    expect(a.steps.length, 2);
    // Blank lines are dropped; a claim the original already states may stay.
    final CleanedText b = ok(AdaptLogic.parse(chili(title: 'Vegan Chili'),
        answer(title: 'Vegan Chili', ingredients: <String>['2 cans black beans', '  '], changes: <String>[])));
    expect(b.ingredients, <String>['2 cans black beans']);
  });

  test('any new diet or allergy claim is refused, wherever it is (the preferences never count as the baseline)', () {
    for (final String bad in <String>[
      answer(title: 'Dairy-Free Chicken Chili'),
      answer(title: 'Vegetarian Chili'),
      answer(ingredients: <String>['1 cup dairy free cheese']),
      answer(ingredients: <String>['1 cup gluten-free flour']),
      answer(steps: <String>['Brown the chicken. Now it is keto friendly.']),
      answer(changes: <String>['Made it vegan.']),
      answer(changes: <String>['Safe for a nut allergy now.']),
      answer(changes: <String>['Now low carb.']),
      answer(changes: <String>['Free of dairy.']),
    ]) {
      expect(AdaptLogic.parse(chili(), bad), const AiAnswerRefused('diet or allergy word'), reason: bad);
    }
    // Words from two lines never join into one claim.
    expect(AdaptLogic.parse(chili(), answer(changes: <String>['Took out the dairy', 'Free time saved.'])),
        isA<AiAnswerOk<AdaptAnswer>>());
  });

  test('an empty, unreadable or stand-in answer is not a rewrite', () {
    expect(AdaptLogic.parse(chili(), answer(title: ' ')), const AiAnswerRefused('title'));
    expect(AdaptLogic.parse(chili(), answer(ingredients: <String>[''])), const AiAnswerRefused('ingredients'));
    expect(AdaptLogic.parse(chili(), answer(steps: <String>[])), const AiAnswerRefused('steps'));
    expect(AdaptLogic.parse(chili(), 'not json'), const AiAnswerRefused('unreadable'));
    expect(AdaptLogic.parse(chili(), '{"title":"x","ingredients":[],"steps":[]}'), const AiAnswerRefused('unreadable'));
    expect(AdaptLogic.parse(chili(), '{"stub":true,"kind":"adapt","title":"","ingredients":[],"steps":[],"changes":[]}'),
        AiAnswer.stub);
  });

  test('review: before / after per line, a line on one side only against nothing, unchanged lines left out', () {
    final CleanedText a = ok(AdaptLogic.parse(chili(), answer()));
    expect(AdaptLogic.diff(chili(), a), const <LineChange>[
      LineChange('Beef Chili', 'Chicken Chili'),
      LineChange('1 lb ground beef', '1.5 lb ground chicken'),
      LineChange('1 cup shredded cheddar', '1 tsp chili powder'),
      LineChange('2 tsp chili powder', '1 avocado'),
      LineChange('Brown the beef.', 'Brown the chicken until it reaches 165°F.'),
      LineChange('Simmer 20 minutes.', 'Simmer 25 minutes.'),
      LineChange('Top with the cheese.', ''),
    ]);
  });

  test('saved as a NEW copy "<title> (adapted)" with the note; the original is untouched', () {
    final Recipe original = chili(notes: 'Grandma likes it hot.');
    final CleanedText a = ok(AdaptLogic.parse(original, answer()));
    final Recipe copy = AdaptLogic.copy(original, const <String>['No dairy', 'Use chicken instead of beef'], a);
    expect(copy.id, '', reason: 'a blank id: the repository gives the copy its own');
    expect(copy.title, 'Chicken Chili (adapted)');
    expect(<String>[for (final Ingredient i in copy.ingredients) i.raw], a.ingredients);
    expect(<String>[for (final Step s in copy.steps) s.text], a.steps);
    // Todd's change (1.0.22): the banner line first (no new synced field), then the record of the request.
    expect(copy.notes, 'Auto-adapted. Not for allergies or medical diets. Check every ingredient.\n\n'
        'Made from "Beef Chili". You asked for: No dairy, Use chicken instead of beef.\n\n'
        'What changed:\n- Swapped the beef for chicken.\n- Left out the cheese and added avocado.\n\n'
        'Grandma likes it hot.');
    expect(AdaptLogic.hasBanner(copy.notes), isTrue);
    // A "partly" copy also says what was not changed; adapting a copy again keeps one banner.
    final Recipe again = AdaptLogic.copy(copy, const <String>['Less spicy'], a, unmet: const <String>['No dairy']);
    expect(again.notes.split(AdaptLogic.bannerText).length, 2);
    expect(again.notes, contains('You asked for: Less spicy.\nNot changed: No dairy.'));
    // The original's diet tag is not carried over; the rest of it is.
    expect(copy.tags, <String>['Dinner']);
    expect(copy.courses, const <Course>[Course.dinner]);
    expect((copy.photo, copy.servings, copy.sourceUrl), ('/files/chili.jpg', 4, 'https://example.org/chili'));
    // Its own rating, favorite, cook count, Simplify version and times start fresh.
    expect((copy.favorite, copy.rating, copy.cookedCount, copy.simplifiedSteps, copy.createdAt, copy.updatedAt),
        (false, null, 0, null, 0, 0));
    expect(AdaptLogic.copyTitle('Chili (adapted)'), 'Chili (adapted)');
    expect(original.title, 'Beef Chili');
  });
}
