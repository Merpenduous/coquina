// Todd's change (1.0.7): "Give a you might also like that suggests recipes that are liked like yours." Scored here, on
// the phone, with no AI: how much a candidate looks like the recipes you rate highly or cook often (ingredients, tags
// and cuisine, courses, cook time), plus a nudge when people in your groups who liked what you liked also liked it.
//
// Candidates are only recipes you can already see: your own box (not cooked lately, not already a favorite), recipes
// shared into your groups, and the starter recipes you don't have. Never anyone's private box.
import 'package:meta/meta.dart';

import '../model/course.dart';
import '../model/models.dart';

/// Where a suggestion lives, so the screen knows how to open it.
enum SuggestionSource { mine, group, starter }

@immutable
final class Suggestion {
  const Suggestion(this.recipe, this.source, this.score, this.reason, {this.groupId});

  final Recipe recipe;
  final SuggestionSource source;
  final double score;

  /// "Because you liked Shakshuka"
  final String reason;

  /// Set for [SuggestionSource.group].
  final String? groupId;

  /// The key "Not interested" remembers (stable across boxes: a group copy keeps the recipe's id).
  String get key => '${source.name}:${recipe.id}';

  @override
  String toString() => 'Suggestion(${recipe.title}, ${source.name}, ${score.toStringAsFixed(3)}, $reason)';
}

/// A recipe shared into one of your groups, with who voted what (uid -> stars).
@immutable
final class GroupCandidate {
  const GroupCandidate(this.groupId, this.groupName, this.recipe, this.votes);

  final String groupId;
  final String groupName;
  final Recipe recipe;
  final Map<String, int> votes;
}

/// What [Suggestions.similarity] compares, read once per recipe.
@immutable
final class SuggestFeatures {
  const SuggestFeatures(this.ingredients, this.tags, this.courses, this.minutes);

  factory SuggestFeatures.of(Recipe r) => SuggestFeatures(
        Suggestions.ingredientWords(r),
        Suggestions._tags(r),
        <String>{for (final Course c in r.courses) c.wire},
        Suggestions._minutes(r),
      );

  final Set<String> ingredients;
  final Set<String> tags;
  final Set<String> courses;
  final int? minutes;
}

abstract final class Suggestions {
  /// Not suggested again within this long of cooking it.
  static const Duration cookedLately = Duration(days: 21);
  static const double minimum = 0.18;

  static const Set<String> _stop = <String>{
    'salt', 'pepper', 'water', 'oil', 'olive', 'black', 'kosher', 'fresh', 'ground', 'large', 'small', 'cup', 'cups',
    'and', 'or', 'of', 'to', 'taste', 'the', 'a', 'chopped', 'minced', 'diced', 'sliced', 'whole', 'divided',
  };

  static final RegExp _notWord = RegExp(r'[^a-z0-9 ]');
  static final RegExp _spaces = RegExp(r'\s+');

  static String _norm(String s) => s.toLowerCase().replaceAll(_notWord, ' ').trim();

  static String _singular(String w) =>
      w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.substring(0, w.length - 1) : w;

  static Set<String> ingredientWords(Recipe r) => <String>{
        for (final Ingredient i in r.ingredients)
          for (final String w in _norm(i.name).split(_spaces))
            if (w.length > 2 && !_stop.contains(w)) _singular(w),
      };

  static Set<String> _tags(Recipe r) => <String>{for (final String t in r.tags) _norm(t)}..remove('');

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final int inter = a.intersection(b).length;
    return inter / (a.length + b.length - inter);
  }

  static int? _minutes(Recipe r) =>
      r.totalMinutes ?? ((r.prepMinutes ?? 0) + (r.cookMinutes ?? 0) == 0 ? null : (r.prepMinutes ?? 0) + (r.cookMinutes ?? 0));

  /// 0..1: ingredients count most, then tags (cuisine is a tag), courses, and how long it takes.
  static double similarity(Recipe a, Recipe b) => _similar(SuggestFeatures.of(a), SuggestFeatures.of(b));

  static double _similar(SuggestFeatures a, SuggestFeatures b) {
    final double ing = _jaccard(a.ingredients, b.ingredients);
    final double tags = _jaccard(a.tags, b.tags);
    final double courses = _jaccard(a.courses, b.courses);
    final int? ta = a.minutes, tb = b.minutes;
    final double time = ta == null || tb == null ? 0 : 1 - ((ta - tb).abs() / 60).clamp(0, 1).toDouble();
    return 0.55 * ing + 0.2 * tags + 0.15 * courses + 0.1 * time;
  }

  /// How much a liked recipe counts: 5 stars > 4 stars > cooked often.
  static double likeWeight(Recipe r) {
    final int? stars = r.rating;
    if (stars != null && stars >= 5) return 1;
    if (stars != null && stars >= 4) return 0.85;
    return r.cookedCount >= 3 ? 0.7 : 0;
  }

  static bool liked(Recipe r) => likeWeight(r) > 0 && (r.rating == null || r.rating! >= 4);

  static String _titleKey(Recipe r) => _norm(r.title).replaceAll(_spaces, ' ');

  /// The suggestions, best first, at most [limit]. [seed] (the recipe page's recipe) is never suggested and also
  /// counts as liked, so the page suggests things like it ("Similar to ..."). [lastCooked]: recipe id -> epoch ms.
  static List<Suggestion> rank({
    required List<Recipe> mine,
    required Map<String, int> lastCooked,
    required int now,
    List<GroupCandidate> group = const <GroupCandidate>[],
    List<Recipe> starters = const <Recipe>[],
    String? myUid,
    Set<String> notInterested = const <String>{},
    Recipe? seed,
    int limit = 8,
  }) {
    final List<Recipe> likes = <Recipe>[
      ...mine.where(liked),
      if (seed != null && !mine.where(liked).any((Recipe r) => r.id == seed.id)) seed,
    ];
    if (likes.isEmpty) return const <Suggestion>[];
    final Set<String> myIds = <String>{for (final Recipe r in mine) r.id};
    final Set<String> myTitles = <String>{for (final Recipe r in mine) _titleKey(r)};
    final Set<String> likedKeys = <String>{for (final Recipe r in likes) r.id, for (final Recipe r in likes) _titleKey(r)};

    // People in my groups whose votes agree with mine: they rated 4+ something I like.
    final Set<String> kindred = <String>{};
    for (final GroupCandidate g in group) {
      if (!likedKeys.contains(g.recipe.id) && !likedKeys.contains(_titleKey(g.recipe))) continue;
      g.votes.forEach((String uid, int stars) {
        if (uid != myUid && stars >= 4) kindred.add(uid);
      });
    }

    // 1.0.12 (the 1.0.11 freeze): each recipe's words are worked out ONCE per pass. They used to be re-read with
    // regexes for every candidate x liked pair, which on a few hundred recipes held the main thread for seconds.
    final Map<Recipe, SuggestFeatures> features = Map<Recipe, SuggestFeatures>.identity();
    SuggestFeatures f(Recipe r) => features[r] ??= SuggestFeatures.of(r);
    final List<(Recipe, SuggestFeatures, double)> likeFeatures = <(Recipe, SuggestFeatures, double)>[
      for (final Recipe l in likes) (l, f(l), identical(l, seed) ? 1 : likeWeight(l)),
    ];

    (double, String)? best(Recipe c) {
      double top = 0;
      String? why;
      final SuggestFeatures fc = f(c);
      for (final (Recipe l, SuggestFeatures fl, double weight) in likeFeatures) {
        if (l.id == c.id || weight == 0) continue;
        final double s = _similar(fc, fl) * weight;
        if (s > top) {
          top = s;
          why = identical(l, seed) ? 'Similar to ${l.title}' : 'Because you liked ${l.title}';
        }
      }
      return why == null ? null : (top, why);
    }

    final Map<String, Suggestion> out = <String, Suggestion>{};
    void offer(Suggestion s) {
      if (notInterested.contains(s.key) || s.score < minimum) return;
      final String k = _titleKey(s.recipe);
      final Suggestion? there = out[k];
      if (there == null || there.score < s.score) out[k] = s;
    }

    for (final Recipe c in mine) {
      // On the recipe page your own favorites may come up too; on the box they are not "also".
      if (c.id == seed?.id || (seed == null && liked(c)) || (c.rating != null && c.rating! <= 2)) continue;
      final int? at = lastCooked[c.id];
      if (at != null && now - at < cookedLately.inMilliseconds) continue;
      final (double, String)? b = best(c);
      if (b != null) offer(Suggestion(c, SuggestionSource.mine, b.$1, b.$2));
    }
    for (final GroupCandidate g in group) {
      final Recipe c = g.recipe;
      if (myIds.contains(c.id) || myTitles.contains(_titleKey(c)) || c.id == seed?.id) continue;
      final (double, String)? b = best(c);
      final int agree = kindred.where((String uid) => (g.votes[uid] ?? 0) >= 4).length;
      final double boost = kindred.isEmpty ? 0 : 0.3 * agree / kindred.length;
      final double score = (b?.$1 ?? 0) + boost;
      final String reason = b != null && b.$1 >= boost
          ? b.$2
          : 'Liked in ${g.groupName} by people who like what you like';
      offer(Suggestion(c, SuggestionSource.group, score, reason, groupId: g.groupId));
    }
    for (final Recipe c in starters) {
      if (myIds.contains(c.id) || myTitles.contains(_titleKey(c)) || c.id == seed?.id) continue;
      final (double, String)? b = best(c);
      if (b != null) offer(Suggestion(c, SuggestionSource.starter, b.$1 * 0.9, b.$2));
    }
    final List<Suggestion> list = out.values.toList()
      ..sort((Suggestion a, Suggestion b) {
        final int byScore = b.score.compareTo(a.score);
        return byScore != 0 ? byScore : a.recipe.title.toLowerCase().compareTo(b.recipe.title.toLowerCase());
      });
    return List<Suggestion>.unmodifiable(list.take(limit));
  }
}
