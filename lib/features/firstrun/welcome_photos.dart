// Port of ui/firstrun/WelcomePhotos.kt: the Welcome hero's photo cards. Own local photos at random (one recipe per
// card), the bundled samples as the fill.
import 'package:flutter/foundation.dart';

import '../../data/sample_recipes.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';

/// One photo card on the opening (Welcome) screen. [photo] is whatever RecipeImage takes.
@immutable
final class WelcomeCard {
  const WelcomeCard(this.title, this.photo);

  final String title;
  final String photo;

  @override
  bool operator ==(Object other) => other is WelcomeCard && other.title == title && other.photo == photo;

  @override
  int get hashCode => Object.hash(title, photo);

  @override
  String toString() => 'WelcomeCard(title=$title, photo=$photo)';
}

/// How many photo cards the Welcome hero shows.
const int welcomeCardCount = 3;

/// The bundled sample photos, used when the person has fewer than [welcomeCardCount] recipes with a local photo.
List<WelcomeCard> bundledWelcomeCards() => <WelcomeCard>[
      for (final Recipe r in SampleRecipes.starters())
        if (r.photo != null) WelcomeCard(r.title, r.photo!),
    ];

/// True for a photo stored on this phone (an absolute file path, file:// or content:// uri), which loads offline. Web
/// photos (http/https) and the bundled samples are not "the person's own local photo". Phase 5e: a Windows drive path
/// (C:\...) counts as an absolute path too, for the desktop test host.
bool isLocalPhoto(String? photo) {
  if (photo == null || photo.trim().isEmpty) return false;
  if (SamplePhotos.isSample(photo)) return false;
  final String p = photo.trim();
  final String lower = p.toLowerCase();
  return p.startsWith('/') ||
      lower.startsWith('file://') ||
      lower.startsWith('content://') ||
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(p);
}

/// Picks the Welcome cards: up to [count] of the person's own recipes that have a local photo, chosen at random (a
/// different recipe per card), then filled from [fallback] (skipping any photo already used) when there are not
/// enough. Same [random] seed and inputs give the same cards. [photoExists] lets the caller drop files that have gone
/// missing (defaults to trusting the path).
///
/// Phase 6 prep: [random] is lib/domain's KotlinRandom (Kotlin's XorWow; the screen builds it with
/// [KotlinRandom.ofLong], as WelcomeScreen.kt calls `Random(seed: Long)`), and the shuffle is Kotlin's
/// `shuffled(random)`, so a given seed picks exactly the cards the Kotlin app picked.
List<WelcomeCard> pickWelcomeCards(
  List<Recipe> recipes,
  KotlinRandom random, {
  int count = welcomeCardCount,
  List<WelcomeCard>? fallback,
  bool Function(String photo)? photoExists,
}) {
  if (count <= 0) return const <WelcomeCard>[];
  final bool Function(String) exists = photoExists ?? (String _) => true;
  final Set<String> ids = <String>{};
  final Set<String> photos = <String>{};
  final List<Recipe> candidates = kotlinShuffled(<Recipe>[
    for (final Recipe r in recipes)
      if (isLocalPhoto(r.photo) && exists(r.photo!.trim()) && ids.add(r.id) && photos.add(r.photo!.trim())) r,
  ], random);
  final List<WelcomeCard> own = <WelcomeCard>[
    for (final Recipe r in candidates.take(count)) WelcomeCard(r.title, r.photo!.trim()),
  ];
  if (own.length >= count) return own;
  final Set<String> used = <String>{for (final WelcomeCard c in own) c.photo};
  final List<WelcomeCard> fill = <WelcomeCard>[
    for (final WelcomeCard c in fallback ?? bundledWelcomeCards())
      if (used.add(c.photo)) c,
  ].take(count - own.length).toList();
  return <WelcomeCard>[...own, ...fill];
}
