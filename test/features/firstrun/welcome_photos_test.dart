// Twins of the Kotlin WelcomePhotosTest (app/src/test/.../ui/firstrun/WelcomePhotosTest.kt, 7 tests): the Welcome
// photo-card picker (own local photos at random, one recipe per card, bundled samples as the fill). Kotlin's
// kotlin.random.Random(seed: Long) is KotlinRandom.ofLong(seed) (Phase 6 prep; it was Dart's Random in 5e). The Kotlin
// tests pin "stable for a seed"; the extra at the end pins WHICH cards, against a draw recorded from Kotlin.
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/firstrun/welcome_photos.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final List<WelcomeCard> fallback = <WelcomeCard>[
    WelcomeCard('Soup', SamplePhotos.uri('sample_tomato_soup')),
    WelcomeCard('Shakshuka', SamplePhotos.uri('sample_shakshuka')),
    WelcomeCard('Banana bread', SamplePhotos.uri('sample_banana_bread')),
  ];

  Recipe r(String id, String? photo) => Recipe(id, 'Recipe $id', photo: photo);

  final List<Recipe> own = <Recipe>[for (int it = 1; it <= 8; it++) r('r$it', '/data/user/0/app/files/recipe-photos/$it.jpg')];

  test('onlyLocalPhotosCount', () {
    expect(isLocalPhoto('/data/files/recipe-photos/a.jpg'), isTrue);
    expect(isLocalPhoto('file:///data/files/a.jpg'), isTrue);
    expect(isLocalPhoto('content://media/external/images/1'), isTrue);
    expect(isLocalPhoto('https://example.com/a.jpg'), isFalse);
    expect(isLocalPhoto(null), isFalse);
    expect(isLocalPhoto('  '), isFalse);
    expect(isLocalPhoto(SamplePhotos.uri('sample_shakshuka')), isFalse,
        reason: "bundled samples are the fallback, not the person's photos");
  });

  test('picksDistinctOwnRecipesAndIsStableForASeed', () {
    final List<WelcomeCard> a = pickWelcomeCards(own, KotlinRandom.ofLong(42), fallback: fallback);
    final List<WelcomeCard> b = pickWelcomeCards(own, KotlinRandom.ofLong(42), fallback: fallback);
    expect(a.length, welcomeCardCount);
    expect(a, b);
    expect(a.map((WelcomeCard it) => it.title).toSet().length, a.length, reason: 'a different recipe per card');
    expect(a.every((WelcomeCard c) => own.any((Recipe it) => it.photo == c.photo)), isTrue);
  });

  test('differentSeedsRePick', () {
    final Set<String> picks = <String>{
      for (int it = 1; it <= 20; it++) pickWelcomeCards(own, KotlinRandom.ofLong(it), fallback: fallback).join('|'),
    };
    expect(picks.length > 1, isTrue, reason: 're-picked across launches');
    expect(pickWelcomeCards(own, KotlinRandom.ofLong(1), fallback: fallback), isNot(pickWelcomeCards(own, KotlinRandom.ofLong(2), fallback: fallback)));
  });

  test('webPhotosNoPhotosAndMissingFilesAreSkipped', () {
    final List<Recipe> recipes = <Recipe>[
      r('web', 'https://example.com/pie.jpg'),
      r('none', null),
      r('gone', '/data/files/gone.jpg'),
      r('ok', '/data/files/ok.jpg'),
    ];
    final List<WelcomeCard> cards =
        pickWelcomeCards(recipes, KotlinRandom.ofLong(7), fallback: fallback, photoExists: (String it) => it != '/data/files/gone.jpg');
    expect(cards.map((WelcomeCard it) => it.title).toList(), <String>['Recipe ok', 'Soup', 'Shakshuka']);
  });

  test('noRecipesMeansAllBundledSamples', () {
    expect(pickWelcomeCards(const <Recipe>[], KotlinRandom.ofLong(3), fallback: fallback), fallback);
  });

  test('sameRecipeOrSamePhotoIsNeverShownTwice', () {
    final List<Recipe> dupes = <Recipe>[r('a', '/p/1.jpg'), r('a', '/p/1.jpg'), r('b', '/p/1.jpg'), r('c', '/p/2.jpg')];
    final List<WelcomeCard> cards = pickWelcomeCards(dupes, KotlinRandom.ofLong(5), fallback: fallback);
    expect(cards.length, 3);
    expect(cards.map((WelcomeCard it) => it.photo).toSet().length, 3);
    expect(cards.where((WelcomeCard it) => it.photo.startsWith('/p/')).length, 2);
  });

  test('defaultFallbackIsTheThreeBundledSamplePhotos', () {
    final List<WelcomeCard> bundled = bundledWelcomeCards();
    expect(bundled.length, 3);
    expect(bundled.every((WelcomeCard it) => SamplePhotos.isSample(it.photo)), isTrue);
  });

  // ---- extra (Phase 6 prep) ----

  /// The same seed picks the same cards as Kotlin. Kotlin's `Random(42L)` is `XorWowRandom(42, 42L shr 32 = 0)`, the
  /// generator `Random(42)` builds (`42 shr 31 = 0`), whose `shuffled` of 0..9 was recorded from kotlin-stdlib 2.4.21 as
  /// [5, 0, 4, 9, 2, 8, 1, 7, 6, 3] (kotlin_compat_test.dart); Random(1) gave [1, 4, 0, 6, 2, 8, 9, 7, 3, 5].
  test('aSeedPicksTheCardsKotlinPicked', () {
    final List<Recipe> ten = <Recipe>[for (int it = 0; it < 10; it++) r('x$it', '/data/files/recipe-photos/x$it.jpg')];
    List<String> titles(int seed) =>
        <String>[for (final WelcomeCard c in pickWelcomeCards(ten, KotlinRandom.ofLong(seed), fallback: fallback)) c.title];
    expect(titles(42), <String>['Recipe x5', 'Recipe x0', 'Recipe x4']);
    expect(titles(1), <String>['Recipe x1', 'Recipe x4', 'Recipe x0']);
    // A Long seed's high half counts, as in Kotlin (KotlinRandom.ofLong was checked against 80 Kotlin Long seeds).
    final List<int> digits = List<int>.generate(10, (int i) => i);
    expect(kotlinShuffled(digits, KotlinRandom.ofLong(42)), kotlinShuffled(digits, KotlinRandom(42)));
    expect(kotlinShuffled(digits, KotlinRandom.ofLong((1 << 32) + 42)), isNot(kotlinShuffled(digits, KotlinRandom(42))));
  });
}
