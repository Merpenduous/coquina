// Port of domain/cooktogether/FakeCookTogetherRemote.kt.
import 'dart:math' as math;

import '../kotlin_compat.dart';
import 'cook_together.dart';

/// In-memory stand-in for the Cook Together Firestore docs, with the same rules as firestore.rules: only the group's
/// owner ([isGroupOwner]) starts a session, only its host ends it, a cook writes only their own progress while the
/// session is open, and only the host reads everyone's progress. [currentUid] says who is calling.
/// Listeners fire synchronously, so tests need no waiting.
///
/// Kotlin's `suspend fun`s are `async` here: a refusal arrives as a failed Future (Kotlin throws at the call site), and
/// everything else, including the listener calls, has happened by the time the call returns.
class FakeCookTogetherRemote implements CookTogetherRemote {
  FakeCookTogetherRemote({
    this.now = _defaultNow,
    this.currentUid = _nobody,
    this.isGroupOwner = _never,
    this.isGroupMember = _always,
  });

  static int _defaultNow() => 1700000000000;

  static String? _nobody() => null;

  static bool _never(String groupId, String uid) => false;

  static bool _always(String groupId, String uid) => true;

  /// Epoch milliseconds "now".
  int Function() now;
  String? Function() currentUid;
  bool Function(String groupId, String uid) isGroupOwner;
  bool Function(String groupId, String uid) isGroupMember;

  final Map<String, CookSession> _sessions = <String, CookSession>{}; // key: "$groupId/$sessionId"
  final Map<String, Map<String, CookProgress>> _progress = <String, Map<String, CookProgress>>{};

  // Records compare by value (key and the identical callback), like Kotlin's Pair in `remove(entry)`.
  final List<(String, void Function(List<CookSession>))> _sessionListeners =
      <(String, void Function(List<CookSession>))>[];
  final List<(String, void Function(CookSession?))> _oneListeners = <(String, void Function(CookSession?))>[];
  final List<(String, void Function(List<CookProgress>))> _progressListeners =
      <(String, void Function(List<CookProgress>))>[];
  int _nextId = 1;

  /// Every progress write that reached the "server", in order (for debounce tests): (uid, the bounded update).
  final List<(String, ProgressUpdate)> progressWrites = <(String, ProgressUpdate)>[];

  CookSession? session(String groupId, String sessionId) => _sessions['$groupId/$sessionId'];

  List<CookSession> allSessions() => _sessions.values.toList();

  List<CookProgress> progressOf(String groupId, String sessionId) =>
      _progress['$groupId/$sessionId']?.values.toList() ?? <CookProgress>[];

  String _me() => currentUid() ?? (throw CookTogetherException('Sign in first.'));

  @override
  AutoCloseable listenOpenSessions(
    String groupId,
    void Function(List<CookSession>) onSessions,
    void Function(Exception) onError,
  ) {
    final (String, void Function(List<CookSession>)) entry = (groupId, onSessions);
    _sessionListeners.add(entry);
    onSessions(_openOf(groupId));
    return AutoCloseable(() => _sessionListeners.remove(entry));
  }

  @override
  AutoCloseable listenSession(
    String groupId,
    String sessionId,
    void Function(CookSession?) onSession,
    void Function(Exception) onError,
  ) {
    final (String, void Function(CookSession?)) entry = ('$groupId/$sessionId', onSession);
    _oneListeners.add(entry);
    onSession(_sessions[entry.$1]);
    return AutoCloseable(() => _oneListeners.remove(entry));
  }

  @override
  AutoCloseable listenProgress(
    String groupId,
    String sessionId,
    void Function(List<CookProgress>) onProgress,
    void Function(Exception) onError,
  ) {
    final String key = '$groupId/$sessionId';
    final CookSession? s = _sessions[key];
    if (s == null || s.hostUid != currentUid()) {
      onError(CookTogetherException("Only the host can see everyone's progress."));
      return AutoCloseable(() {});
    }
    final (String, void Function(List<CookProgress>)) entry = (key, onProgress);
    _progressListeners.add(entry);
    onProgress(progressOf(groupId, sessionId));
    return AutoCloseable(() => _progressListeners.remove(entry));
  }

  @override
  Future<String> startSession(
    String groupId,
    String recipeId,
    SessionRecipe recipe,
    String hostUid,
    String hostName,
    int endsAt,
  ) async {
    final String uid = _me();
    if (uid != hostUid || !isGroupOwner(groupId, uid)) {
      throw CookTogetherException("Only the group's host can start Cook Together.");
    }
    final String id = 's${_nextId++}';
    final int start = now();
    _sessions['$groupId/$id'] = CookSession(id, groupId, recipeId, recipe, hostUid, hostName, start,
        math.min(endsAt, start + CookTogetherLimits.sessionMillis), CookSessionStatus.open);
    _notify(groupId, id);
    return id;
  }

  @override
  Future<void> endSession(String groupId, String sessionId) async {
    final String key = '$groupId/$sessionId';
    final CookSession s = _sessions[key] ?? (throw CookTogetherException('That session is gone.'));
    if (s.hostUid != _me() || s.status != CookSessionStatus.open) {
      throw CookTogetherException('Only the host can end it.');
    }
    _sessions[key] = s.copyWith(status: CookSessionStatus.ended);
    _notify(groupId, sessionId);
  }

  @override
  Future<void> writeProgress(String groupId, String sessionId, String uid, ProgressUpdate update) async {
    final String key = '$groupId/$sessionId';
    final CookSession s = _sessions[key] ?? (throw CookTogetherException('That session is gone.'));
    if (uid != _me() || !isGroupMember(groupId, uid)) throw CookTogetherException('Not allowed.');
    if (!s.isOpen(now())) throw CookTogetherException('This session has ended.');
    final ProgressUpdate b = update.bounded();
    progressWrites.add((uid, b));
    _progress.putIfAbsent(key, () => <String, CookProgress>{})[uid] =
        CookProgress(uid, b.name, b.step, b.totalSteps, b.done, now());
    final List<CookProgress> list = progressOf(groupId, sessionId);
    for (final (String k, void Function(List<CookProgress>) cb) in _progressListeners.toList()) {
      if (k == key) cb(list);
    }
  }

  // ---- test helpers ----

  /// Puts a session on the "server" directly (another person's phone started it).
  void seedSession(CookSession session) {
    _sessions['${session.groupId}/${session.id}'] = session;
    _notify(session.groupId, session.id);
  }

  /// A cook's progress as if written at its updatedAt (for stuck tests).
  void seedProgress(String groupId, String sessionId, CookProgress p) {
    final String key = '$groupId/$sessionId';
    _progress.putIfAbsent(key, () => <String, CookProgress>{})[p.uid] = p;
    final List<CookProgress> list = progressOf(groupId, sessionId);
    for (final (String k, void Function(List<CookProgress>) cb) in _progressListeners.toList()) {
      if (k == key) cb(list);
    }
  }

  List<CookSession> _openOf(String groupId) =>
      listedSessions(_sessions.values.where((CookSession it) => it.groupId == groupId).toList(), now());

  void _notify(String groupId, String sessionId) {
    final List<CookSession> open = _openOf(groupId);
    for (final (String g, void Function(List<CookSession>) cb) in _sessionListeners.toList()) {
      if (g == groupId) cb(open);
    }
    final String key = '$groupId/$sessionId';
    for (final (String k, void Function(CookSession?) cb) in _oneListeners.toList()) {
      if (k == key) cb(_sessions[key]);
    }
  }
}
