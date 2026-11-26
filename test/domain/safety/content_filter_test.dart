// 1.0.13 (UGC): the word filter on ideas and group names. Plain Dart (also runs under `dart test test/domain`).
import 'package:coquina/domain/safety/content_filter.dart';
import 'package:test/test.dart';

void main() {
  test('refuses strong words, with endings, any case, and look-alike digits', () {
    for (final String s in <String>['this is shit', 'FUCKING slow', 'what a b1tch', 'sh1tty app', 'you are a whore',
        'go to porn sites', 'kys']) {
      expect(ContentFilter.flags(s), isTrue, reason: s);
    }
  });

  test('ambiguous words only on their own', () {
    expect(ContentFilter.flags('nice dick'), isTrue);
    expect(ContentFilter.flags('Dickens style stew'), isFalse);
    expect(ContentFilter.flags('Cocktail hour menu'), isFalse);
    expect(ContentFilter.flags('Scunthorpe pudding'), isFalse);
    expect(ContentFilter.flags('assassin bug'), isFalse);
  });

  test('kitchen words are fine', () {
    for (final String s in <String>[
      'Spotted dick with custard', 'Cock-a-leekie soup', 'Faggots and peas', 'rapeseed oil', 'Cumin and cucumber',
      'Shitake mushroom risotto', 'Retard the dough overnight in the fridge', 'Dark mode for Cook mode',
      'Let me scale recipes by servings', '',
    ]) {
      expect(ContentFilter.flags(s), isFalse, reason: s);
    }
  });

  test('normalize: lower case, look-alikes, one space between words', () {
    expect(ContentFilter.normalize('Sh1t!  Happens'), ' shiti happens ');
  });
}
