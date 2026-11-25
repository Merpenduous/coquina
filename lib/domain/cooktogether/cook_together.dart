// Port of domain/cooktogether/CookTogether.kt.
//
// Cook Together: the group's host (the group owner, the person who invites people) picks a recipe and starts a
// session; the group's cooks join it and cook from the same copy while the host watches everyone's step.
//
// Firestore layout, shared with Claude/firebase/firestore.rules (section "Cook Together"):
//
//   groups/{groupId}/cookSessions/{sessionId}
//       {recipeId, recipe: {title, servings, ingredients: [line], steps: [text]}, hostUid, hostName,
//        startedAt (server time), endsAt (about startedAt + 6 h), status: 'open' | 'ended'}
//       read: group members. create: the group owner only. update: the host, 'open' -> 'ended' only.
//   groups/{groupId}/cookSessions/{sessionId}/progress/{uid}
//       {name, step, totalSteps, done, updatedAt (server time)}
//       written only by that cook (a group member) while the session is open and not past its end;
//       read by that cook and the host.
//
// Only Firestore listeners: no Cloud Functions. "One open session per group" is an app rule; the server allows more.
//
// Names: Kotlin `const val`s are lowerCamel (the Dart lints refuse SCREAMING_CAPS), so CookTogetherLimits.SESSION_MILLIS
// is [CookTogetherLimits.sessionMillis]. The nested Kotlin card types are `<Outer><Inner>`: CookTogetherCard.HostRunning
// is [CookTogetherCardHostRunning]. Kotlin Int and Long are Dart `int` (epoch milliseconds stay int); the one Kotlin
// Float, [CookProgress.fraction], is a double rounded to float32 at every step, exactly like the Kotlin arithmetic.
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart' show IngredientParser;

const ListEquality<String> _strings = ListEquality<String>();

/// Kotlin `object CookTogetherLimits`. Every value is shared with firestore.rules (cookRecipeOk, cookSessionCreateOk,
/// cookSessionLive, cookProgressOk); old and new phones write the same documents.
abstract final class CookTogetherLimits {
  /// Kotlin `SESSION_HOURS` (a Long).
  static const int sessionHours = 6;

  /// Kotlin `SESSION_MILLIS` (a Long): 21,600,000.
  static const int sessionMillis = sessionHours * 60 * 60 * 1000;

  /// Kotlin `STUCK_MILLIS` (a Long). A cook whose last update is older than this (and who isn't done) is shown as
  /// stuck.
  static const int stuckMillis = 5 * 60 * 1000;

  /// Kotlin `DEBOUNCE_MILLIS` (a Long). Step changes are coalesced for this long before one progress write.
  static const int debounceMillis = 1000;

  /// Kotlin `MAX_STEPS`.
  static const int maxSteps = 200;

  /// Kotlin `MAX_INGREDIENTS`.
  static const int maxIngredients = 150;

  /// Kotlin `TITLE_MAX`.
  static const int titleMax = 200;

  /// Kotlin `LINE_MAX`. Per ingredient line / step text. The rules cap list sizes; the app caps each line.
  static const int lineMax = 1000;

  /// Kotlin `NAME_MAX`.
  static const int nameMax = 60;

  /// Kotlin `RECIPE_ID_MAX`.
  static const int recipeIdMax = 100;

  /// Kotlin `SERVINGS_MAX`.
  static const int servingsMax = 1000;
}

/// Kotlin `enum class CookSessionStatus(val wire: String)`. [wire] is Kotlin's own property: the value stored in the
/// session document ('open' / 'ended'). [toString] returns the Kotlin enum name ('OPEN' / 'ENDED').
enum CookSessionStatus {
  open('open'),
  ended('ended');

  const CookSessionStatus(this.wire);

  /// The value firestore.rules checks (`d.status == 'open'`, `request.resource.data.status == 'ended'`).
  final String wire;

  /// Kotlin `fromWire(s)`: null for anything else (including null).
  static CookSessionStatus? fromWire(String? s) {
    for (final CookSessionStatus v in values) {
      if (v.wire == s) return v;
    }
    return null;
  }

  @override
  String toString() => name.toUpperCase();
}

/// The recipe copy a session carries: just what Cook mode needs, size-bounded.
@immutable
final class SessionRecipe {
  const SessionRecipe(this.title, this.servings, this.ingredients, this.steps);

  /// Kotlin `SessionRecipe.from(recipe)`: the bounded snapshot of [recipe]: title, servings, ingredient lines and step
  /// texts (original steps, never the simplified ones).
  factory SessionRecipe.from(Recipe recipe) {
    final String title = recipe.title.kotlinTrim();
    final int? servings = recipe.servings;
    return SessionRecipe(
      (title.kotlinIsBlank ? 'Recipe' : title).take(CookTogetherLimits.titleMax),
      servings != null && servings >= 1 && servings <= CookTogetherLimits.servingsMax ? servings : null,
      List<String>.unmodifiable(
        recipe.ingredients
            .map((Ingredient it) => it.raw.kotlinTrim())
            .where((String it) => it.isNotEmpty)
            .take(CookTogetherLimits.maxIngredients)
            .map((String it) => it.take(CookTogetherLimits.lineMax)),
      ),
      List<String>.unmodifiable(
        recipe.steps
            .map((Step it) => it.text.kotlinTrim())
            .where((String it) => it.isNotEmpty)
            .take(CookTogetherLimits.maxSteps)
            .map((String it) => it.take(CookTogetherLimits.lineMax)),
      ),
    );
  }

  final String title;
  final int? servings;
  final List<String> ingredients;
  final List<String> steps;

  /// As a [Recipe] for Cook mode / saving, under [id]. Ingredient lines are parsed again (amounts still scale).
  Recipe toRecipe(String id) => Recipe(
        id,
        title,
        servings: servings,
        ingredients: List<Ingredient>.unmodifiable(ingredients.map(_parseLine)),
        steps: List<Step>.unmodifiable(steps.map((String it) => Step(it))),
      );

  /// Kotlin `runCatching { IngredientParser.parse(line) }.getOrElse { Ingredient(raw = line) }`. runCatching catches
  /// every Throwable, so this catches every Object (parse never throws anyway).
  static Ingredient _parseLine(String line) {
    try {
      return IngredientParser.parse(line);
    } on Object {
      return Ingredient(line);
    }
  }

  SessionRecipe copyWith({String? title, Object? servings = unset, List<String>? ingredients, List<String>? steps}) =>
      SessionRecipe(
        title ?? this.title,
        copyArg<int?>(servings, this.servings),
        ingredients ?? this.ingredients,
        steps ?? this.steps,
      );

  @override
  bool operator ==(Object other) =>
      other is SessionRecipe &&
      other.title == title &&
      other.servings == servings &&
      _strings.equals(other.ingredients, ingredients) &&
      _strings.equals(other.steps, steps);

  @override
  int get hashCode => Object.hash(title, servings, _strings.hash(ingredients), _strings.hash(steps));

  @override
  String toString() => 'SessionRecipe(title=$title, servings=${kotlinToString(servings)}, '
      'ingredients=${kotlinToString(ingredients)}, steps=${kotlinToString(steps)})';
}

@immutable
final class CookSession {
  const CookSession(
    this.id,
    this.groupId,
    this.recipeId,
    this.recipe,
    this.hostUid,
    this.hostName,
    this.startedAt,
    this.endsAt,
    this.status,
  );

  final String id;
  final String groupId;
  final String recipeId;
  final SessionRecipe recipe;
  final String hostUid;
  final String hostName;

  /// Epoch milliseconds (Kotlin Long).
  final int startedAt;

  /// Epoch milliseconds (Kotlin Long).
  final int endsAt;
  final CookSessionStatus status;

  /// The server stops progress writes at the earlier of endsAt and startedAt + 6 h; so does the app.
  int get closesAt => math.min(endsAt, startedAt + CookTogetherLimits.sessionMillis);

  bool isOpen(int now) => status == CookSessionStatus.open && now < closesAt;

  bool isHost(String? uid) => uid != null && uid == hostUid;

  int get totalSteps => recipe.steps.length;

  CookSession copyWith({
    String? id,
    String? groupId,
    String? recipeId,
    SessionRecipe? recipe,
    String? hostUid,
    String? hostName,
    int? startedAt,
    int? endsAt,
    CookSessionStatus? status,
  }) =>
      CookSession(
        id ?? this.id,
        groupId ?? this.groupId,
        recipeId ?? this.recipeId,
        recipe ?? this.recipe,
        hostUid ?? this.hostUid,
        hostName ?? this.hostName,
        startedAt ?? this.startedAt,
        endsAt ?? this.endsAt,
        status ?? this.status,
      );

  @override
  bool operator ==(Object other) =>
      other is CookSession &&
      other.id == id &&
      other.groupId == groupId &&
      other.recipeId == recipeId &&
      other.recipe == recipe &&
      other.hostUid == hostUid &&
      other.hostName == hostName &&
      other.startedAt == startedAt &&
      other.endsAt == endsAt &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, groupId, recipeId, recipe, hostUid, hostName, startedAt, endsAt, status);

  @override
  String toString() => 'CookSession(id=$id, groupId=$groupId, recipeId=$recipeId, recipe=$recipe, hostUid=$hostUid, '
      'hostName=$hostName, startedAt=$startedAt, endsAt=$endsAt, status=$status)';
}

/// One cook's place in the recipe. [step] counts finished steps' position: 0-based page index (0..totalSteps).
@immutable
final class CookProgress {
  const CookProgress(this.uid, this.name, this.step, this.totalSteps, this.done, this.updatedAt);

  final String uid;
  final String name;

  /// Kotlin Int.
  final int step;

  /// Kotlin Int.
  final int totalSteps;
  final bool done;

  /// Epoch milliseconds (Kotlin Long); 0 when the server has not stamped it yet.
  final int updatedAt;

  /// "Step 3 of 9" (1-based for people); "Done" once they made it. `step + 1` wraps at 32 bits like Kotlin Int.
  String get label {
    if (done) return 'Done';
    if (totalSteps <= 0) return 'Getting started';
    return 'Step ${toInt32(step + 1).coerceAtMost(totalSteps)} of $totalSteps';
  }

  /// 0..1 for the progress bar. Kotlin computes this in Float (`Int.toFloat() / Int`, then `coerceIn(0f, 1f)`), so the
  /// value is rounded to float32 exactly as on the JVM: 2 of 5 is 0.4f = 0.4000000059604645, not 0.4. (A float32
  /// division equals the float32 rounding of the double quotient of two float32 values, so no precision is lost.)
  double get fraction {
    if (done) return 1.0;
    if (totalSteps <= 0) return 0.0;
    final double numerator = toFloat32(toInt32(step + 1).coerceAtMost(totalSteps).toDouble());
    return toFloat32(numerator / toFloat32(totalSteps.toDouble())).coerceIn(0.0, 1.0);
  }

  CookProgress copyWith({String? uid, String? name, int? step, int? totalSteps, bool? done, int? updatedAt}) =>
      CookProgress(
        uid ?? this.uid,
        name ?? this.name,
        step ?? this.step,
        totalSteps ?? this.totalSteps,
        done ?? this.done,
        updatedAt ?? this.updatedAt,
      );

  @override
  bool operator ==(Object other) =>
      other is CookProgress &&
      other.uid == uid &&
      other.name == name &&
      other.step == step &&
      other.totalSteps == totalSteps &&
      other.done == done &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(uid, name, step, totalSteps, done, updatedAt);

  @override
  String toString() =>
      'CookProgress(uid=$uid, name=$name, step=$step, totalSteps=$totalSteps, done=$done, updatedAt=$updatedAt)';
}

/// Kotlin `object Stuck`.
abstract final class Stuck {
  /// Not done and no update for [CookTogetherLimits.stuckMillis] or more. Kotlin's default `after` is named here.
  static bool isStuck(CookProgress progress, int now, {int after = CookTogetherLimits.stuckMillis}) =>
      !progress.done && progress.updatedAt > 0 && now - progress.updatedAt >= after;
}

/// Who sees what on a group card. Pure, so the host/cook split is unit-tested.
///
/// Kotlin's `sealed interface CookTogetherCard` with nested types; here a sealed class with flat subclasses. The two
/// data objects are also [hostCanStart] and [cookWaiting], so Kotlin's `CookTogetherCard.HostCanStart` reads the same.
sealed class CookTogetherCard {
  const CookTogetherCard();

  /// Kotlin `CookTogetherCard.HostCanStart`.
  static const CookTogetherCardHostCanStart hostCanStart = CookTogetherCardHostCanStart();

  /// Kotlin `CookTogetherCard.CookWaiting`.
  static const CookTogetherCardCookWaiting cookWaiting = CookTogetherCardCookWaiting();

  /// Kotlin `CookTogetherCard.HostRunning(session)`.
  const factory CookTogetherCard.hostRunning(CookSession session) = CookTogetherCardHostRunning;

  /// Kotlin `CookTogetherCard.CookCanJoin(session)`.
  const factory CookTogetherCard.cookCanJoin(CookSession session) = CookTogetherCardCookCanJoin;

  /// Kotlin `CookTogetherCard.of(isHost, open, now)`.
  static CookTogetherCard of(bool isHost, CookSession? open, int now) {
    final CookSession? live = open != null && open.isOpen(now) ? open : null;
    if (isHost && live != null) return CookTogetherCardHostRunning(live);
    if (isHost) return hostCanStart;
    if (live != null) return CookTogetherCardCookCanJoin(live);
    return cookWaiting;
  }
}

/// Kotlin `data object CookTogetherCard.HostCanStart`: host, nothing running: "Cook Together" starts one.
@immutable
final class CookTogetherCardHostCanStart extends CookTogetherCard {
  const CookTogetherCardHostCanStart();

  @override
  bool operator ==(Object other) => other is CookTogetherCardHostCanStart;

  @override
  int get hashCode => 0x48435321;

  @override
  String toString() => 'HostCanStart';
}

/// Kotlin `CookTogetherCard.HostRunning`: host, a session is running: open the host screen.
@immutable
final class CookTogetherCardHostRunning extends CookTogetherCard {
  const CookTogetherCardHostRunning(this.session);

  final CookSession session;

  CookTogetherCardHostRunning copyWith({CookSession? session}) => CookTogetherCardHostRunning(session ?? this.session);

  @override
  bool operator ==(Object other) => other is CookTogetherCardHostRunning && other.session == session;

  @override
  int get hashCode => session.hashCode;

  @override
  String toString() => 'HostRunning(session=$session)';
}

/// Kotlin `CookTogetherCard.CookCanJoin`: a cook, a session is running: badge + "Join cooking".
@immutable
final class CookTogetherCardCookCanJoin extends CookTogetherCard {
  const CookTogetherCardCookCanJoin(this.session);

  final CookSession session;

  CookTogetherCardCookCanJoin copyWith({CookSession? session}) => CookTogetherCardCookCanJoin(session ?? this.session);

  @override
  bool operator ==(Object other) => other is CookTogetherCardCookCanJoin && other.session == session;

  @override
  int get hashCode => session.hashCode ^ 0x43434A21;

  @override
  String toString() => 'CookCanJoin(session=$session)';
}

/// Kotlin `data object CookTogetherCard.CookWaiting`: a cook, nothing running: a quiet line, no button.
@immutable
final class CookTogetherCardCookWaiting extends CookTogetherCard {
  const CookTogetherCardCookWaiting();

  @override
  bool operator ==(Object other) => other is CookTogetherCardCookWaiting;

  @override
  int get hashCode => 0x43575421;

  @override
  String toString() => 'CookWaiting';
}

/// What the Groups card listener keeps: sessions still marked open whose endsAt is in the future. Firestore queries
/// only `endsAt > now` (one range field, so no composite index): a session the host never ended stops being downloaded
/// once it is past endsAt. Status is filtered here. Input order is kept; the result is read-only.
List<CookSession> listedSessions(List<CookSession> sessions, int now) => List<CookSession>.unmodifiable(
      sessions.where((CookSession it) => it.status == CookSessionStatus.open && it.endsAt > now),
    );

/// The newest live session in [sessions] (the app keeps one open per group, but the server allows more). Of equal
/// startedAt the first wins, like Kotlin's maxByOrNull.
CookSession? newestOpen(List<CookSession> sessions, int now) =>
    maxByOrNull(sessions.where((CookSession it) => it.isOpen(now)), (CookSession it) => it.startedAt);

/// Ids for a cook's own copy of a session's recipe: one per session, so saving twice never duplicates.
abstract final class CookTogetherIds {
  static String savedRecipeId(String groupId, String sessionId) => 'ct_${groupId}_$sessionId';
}

/// A progress write, before the server stamps updatedAt.
@immutable
final class ProgressUpdate {
  const ProgressUpdate(this.name, this.step, this.totalSteps, this.done);

  final String name;

  /// Kotlin Int.
  final int step;

  /// Kotlin Int.
  final int totalSteps;
  final bool done;

  /// Clamped into what the rules accept (0 <= step <= totalSteps <= 200, name <= 60).
  ProgressUpdate bounded() {
    final int total = totalSteps.coerceIn(0, CookTogetherLimits.maxSteps);
    final String trimmed = name.kotlinTrim();
    return copyWith(
      name: (trimmed.kotlinIsBlank ? 'Cook' : trimmed).take(CookTogetherLimits.nameMax),
      step: step.coerceIn(0, total),
      totalSteps: total,
    );
  }

  ProgressUpdate copyWith({String? name, int? step, int? totalSteps, bool? done}) => ProgressUpdate(
        name ?? this.name,
        step ?? this.step,
        totalSteps ?? this.totalSteps,
        done ?? this.done,
      );

  @override
  bool operator ==(Object other) =>
      other is ProgressUpdate &&
      other.name == name &&
      other.step == step &&
      other.totalSteps == totalSteps &&
      other.done == done;

  @override
  int get hashCode => Object.hash(name, step, totalSteps, done);

  @override
  String toString() => 'ProgressUpdate(name=$name, step=$step, totalSteps=$totalSteps, done=$done)';
}

/// Kotlin `class CookTogetherException(message) : Exception(message)`. An [Exception], so `on Exception` catches it as
/// Kotlin's `catch (e: Exception)` does.
class CookTogetherException implements Exception {
  CookTogetherException(this.message);

  final String message;

  @override
  String toString() => 'CookTogetherException: $message';
}

/// The server side. Firestore in the app (core FirestoreCookTogetherRemote), `FakeCookTogetherRemote` in tests.
/// Writes are fire-and-forget on Firestore (its offline cache queues them). Kotlin `suspend fun`s are Futures.
abstract interface class CookTogetherRemote {
  /// Open sessions of a group not yet past endsAt ([listedSessions]; any member may listen).
  AutoCloseable listenOpenSessions(
    String groupId,
    void Function(List<CookSession>) onSessions,
    void Function(Exception) onError,
  );

  /// One session (open or ended); null when it is gone.
  AutoCloseable listenSession(
    String groupId,
    String sessionId,
    void Function(CookSession?) onSession,
    void Function(Exception) onError,
  );

  /// Every cook's progress: the host only (the rules refuse anyone else).
  AutoCloseable listenProgress(
    String groupId,
    String sessionId,
    void Function(List<CookProgress>) onProgress,
    void Function(Exception) onError,
  );

  /// Creates the session; returns its id. [hostUid] must be the group owner. [endsAt] is epoch milliseconds.
  Future<String> startSession(
    String groupId,
    String recipeId,
    SessionRecipe recipe,
    String hostUid,
    String hostName,
    int endsAt,
  );

  /// Host: status 'open' -> 'ended'.
  Future<void> endSession(String groupId, String sessionId);

  /// The caller's own progress doc (server time stamped).
  Future<void> writeProgress(String groupId, String sessionId, String uid, ProgressUpdate update);
}
