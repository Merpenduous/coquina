// Port of core/cooktogether/CookTogetherRepository.kt: the group's host (its owner) starts a session from a recipe in
// their box; cooks join and their step goes to `progress/{uid}` through a debounced ProgressWriter; the host watches
// [progress]. Listeners only; nothing here runs on a server.
//
// Dart differences: Kotlin's callbackFlow is a Stream that attaches the remote listener on listen and closes it on
// cancel; the repository scope (so flushes on leave still land) is not needed, a Dart future always runs to its end.
import 'dart:async';

import 'package:meta/meta.dart';

import '../../data/repositories.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/cooktogether/cook_together.dart';
import '../../domain/cooktogether/progress_writer.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../groups/groups_repository.dart';

/// Outcome of a Cook Together action, in words a person can read.
sealed class CookTogetherResult {
  const CookTogetherResult();
}

@immutable
final class CookTogetherResultOk extends CookTogetherResult {
  const CookTogetherResultOk([this.sessionId]);

  final String? sessionId;

  @override
  bool operator ==(Object other) => other is CookTogetherResultOk && other.sessionId == sessionId;

  @override
  int get hashCode => sessionId.hashCode;

  @override
  String toString() => 'Ok(sessionId=$sessionId)';
}

@immutable
final class CookTogetherResultFailed extends CookTogetherResult {
  const CookTogetherResultFailed(this.message);

  final String message;

  @override
  bool operator ==(Object other) => other is CookTogetherResultFailed && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Failed(message=$message)';
}

/// "Save to my recipes": saved now, or this session's copy was already in the box (nothing duplicated).
sealed class SaveOutcome {
  const SaveOutcome(this.recipeId);

  final String recipeId;
}

final class SaveOutcomeSaved extends SaveOutcome {
  const SaveOutcomeSaved(super.recipeId);

  @override
  bool operator ==(Object other) => other is SaveOutcomeSaved && other.recipeId == recipeId;

  @override
  int get hashCode => recipeId.hashCode;

  @override
  String toString() => 'Saved(recipeId=$recipeId)';
}

final class SaveOutcomeAlreadySaved extends SaveOutcome {
  const SaveOutcomeAlreadySaved(super.recipeId);

  @override
  bool operator ==(Object other) => other is SaveOutcomeAlreadySaved && other.recipeId == recipeId;

  @override
  int get hashCode => recipeId.hashCode;

  @override
  String toString() => 'AlreadySaved(recipeId=$recipeId)';
}

class CookTogetherRepository {
  CookTogetherRepository({
    required this._auth,
    required this._remote,
    required this._groups,
    required this._recipes,
    required this._clock,
  });

  final AuthService _auth;
  final CookTogetherRemote? Function() _remote;
  final GroupsRepository _groups;
  final RecipeRepository _recipes;
  final Clock _clock;

  String? get uid => _auth.signedInUser.value?.uid;

  static Stream<T> _listening<T>(AutoCloseable Function(void Function(T) send) attach) {
    late StreamController<T> out;
    AutoCloseable? handle;
    out = StreamController<T>(
      onListen: () {
        try {
          handle = attach((T v) {
            if (!out.isClosed) out.add(v);
          });
        } on Object {
          handle = null;
        }
      },
      onCancel: () => handle?.close(),
    );
    return out.stream;
  }

  /// The newest session still marked open in [groupId] (callers also check CookSession.isOpen with a clock).
  Stream<CookSession?> openSession(String groupId) {
    final CookTogetherRemote? r = _remote();
    if (r == null) return Stream<CookSession?>.value(null);
    return _listening<CookSession?>((void Function(CookSession?) send) => r.listenOpenSessions(
          groupId,
          (List<CookSession> list) =>
              send(newestOpen(list, _clock()) ?? maxByOrNull(list, (CookSession it) => it.startedAt)),
          (Exception _) => send(null),
        ));
  }

  Stream<CookSession?> session(String groupId, String sessionId) {
    final CookTogetherRemote? r = _remote();
    if (r == null) return Stream<CookSession?>.value(null);
    return _listening<CookSession?>(
        (void Function(CookSession?) send) => r.listenSession(groupId, sessionId, send, (Exception _) => send(null)));
  }

  /// Every cook's progress (host only; the rules refuse anyone else, which reads as an empty list).
  Stream<List<CookProgress>> progress(String groupId, String sessionId) {
    final CookTogetherRemote? r = _remote();
    if (r == null) return Stream<List<CookProgress>>.value(const <CookProgress>[]);
    return _listening<List<CookProgress>>((void Function(List<CookProgress>) send) => r.listenProgress(
          groupId,
          sessionId,
          (List<CookProgress> it) => send(sortedBy<CookProgress>(it, (CookProgress p) => p.name.kotlinLowercase())),
          (Exception _) => send(const <CookProgress>[]),
        ));
  }

  /// Host only: starts a session from [recipe]. One open session per group (an app rule).
  Future<CookTogetherResult> start(String groupId, Recipe recipe) async {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return const CookTogetherResultFailed(signIn);
    final CookTogetherRemote? r = _remote();
    if (r == null) return const CookTogetherResultFailed(signIn);
    final Group? group = _groups.group(groupId);
    if (group == null) return const CookTogetherResultFailed('That group is gone.');
    if (!group.isOwner(user.uid)) return const CookTogetherResultFailed(hostOnly);
    final SessionRecipe snapshot = SessionRecipe.from(recipe);
    if (snapshot.steps.isEmpty) return const CookTogetherResultFailed('That recipe has no steps to cook from.');
    CookSession? running;
    try {
      running = await openSession(groupId).first.timeout(const Duration(milliseconds: openCheckMs));
    } on TimeoutException {
      running = null;
    }
    if (running != null && running.isOpen(_clock())) return const CookTogetherResultFailed(alreadyRunning);
    final String name = group.member(user.uid)?.name ?? user.displayName ?? 'Host';
    try {
      final String id = await r.startSession(groupId, recipe.id.take(CookTogetherLimits.recipeIdMax), snapshot, user.uid,
          name.take(CookTogetherLimits.nameMax), _clock() + CookTogetherLimits.sessionMillis);
      return CookTogetherResultOk(id);
    } on CookTogetherException catch (e) {
      return CookTogetherResultFailed(e.message);
    } on Object {
      return const CookTogetherResultFailed(generic);
    }
  }

  Future<CookTogetherResult> end(String groupId, String sessionId) async {
    final CookTogetherRemote? r = _remote();
    if (r == null) return const CookTogetherResultFailed(signIn);
    try {
      await r.endSession(groupId, sessionId);
      return CookTogetherResultOk(sessionId);
    } on CookTogetherException catch (e) {
      return CookTogetherResultFailed(e.message);
    } on Object {
      return const CookTogetherResultFailed(generic);
    }
  }

  /// The signed-in cook's debounced progress writes for one session; null when signed out.
  ProgressWriter? progressWriter(String groupId, String sessionId) {
    final AuthUser? user = _auth.signedInUser.value;
    if (user == null) return null;
    final CookTogetherRemote? r = _remote();
    if (r == null) return null;
    final String name = _groups.group(groupId)?.member(user.uid)?.name ?? user.displayName ?? 'Cook';
    return ProgressWriter(name, (ProgressUpdate update) => r.writeProgress(groupId, sessionId, user.uid, update));
  }

  /// The session's recipe as it is saved in a cook's own box (one id per session).
  Recipe recipeFor(CookSession session) =>
      session.recipe.toRecipe(CookTogetherIds.savedRecipeId(session.groupId, session.id));

  Future<bool> isSaved(CookSession session) async =>
      await _recipes.get(CookTogetherIds.savedRecipeId(session.groupId, session.id)) != null;

  /// Copies the session's recipe into my box, once: a second tap finds the copy and saves nothing.
  Future<SaveOutcome> saveToMyRecipes(CookSession session) async {
    final String id = CookTogetherIds.savedRecipeId(session.groupId, session.id);
    if (await _recipes.get(id) != null) return SaveOutcomeAlreadySaved(id);
    final Recipe stored =
        await _recipes.save(session.recipe.toRecipe(id).copyWith(sourceName: 'Cook Together with ${session.hostName}'));
    return SaveOutcomeSaved(stored.id);
  }

  /// [saveToMyRecipes] run to its end even when the screen closes straight away.
  void saveToMyRecipesLater(CookSession session, {void Function(SaveOutcome)? onDone}) {
    unawaited(() async {
      try {
        final SaveOutcome o = await saveToMyRecipes(session);
        onDone?.call(o);
      } on Object {
        // Kotlin runCatching: a failure is dropped.
      }
    }());
  }

  static const int openCheckMs = 3000;
  static const String signIn = 'Sign in with Google to cook together.';
  static const String hostOnly = "Only the group's host can start Cook Together.";
  static const String alreadyRunning = 'A Cook Together session is already running in this group.';
  static const String generic = 'Something went wrong. Try again in a minute.';
}
