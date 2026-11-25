// Port of core/cooktogether/CookTogetherDocs.kt: Cook Together documents <-> domain objects. Pure (no Firestore
// instance). Key sets match firestore.rules exactly (the rules refuse any extra or missing key); servings, step and
// totalSteps are written as int (Kotlin Long, int64 on the wire), never as double.
import '../../domain/cooktogether/cook_together.dart';
import '../../domain/kotlin_compat.dart';
import '../groups/group_docs.dart';

abstract final class CookTogetherDocs {
  static const String sessions = 'cookSessions';
  static const String progress = 'progress';

  static const List<String> sessionKeys = <String>['recipeId', 'recipe', 'hostUid', 'hostName', 'startedAt', 'endsAt', 'status'];
  static const List<String> recipeKeys = <String>['title', 'servings', 'ingredients', 'steps'];
  static const List<String> progressKeys = <String>['name', 'step', 'totalSteps', 'done', 'updatedAt'];

  static String sessionsPath(String groupId) => '${GroupDocs.groups}/$groupId/$sessions';

  static String progressPath(String groupId, String sessionId) => '${sessionsPath(groupId)}/$sessionId/$progress';

  /// The new session doc. [serverTime] = FieldValue.serverTimestamp() (the rules want startedAt == request.time).
  static Map<String, Object?> sessionData(
    String recipeId,
    SessionRecipe recipe,
    String hostUid,
    String hostName,
    int endsAt,
    Object serverTime,
  ) =>
      <String, Object?>{
        'recipeId': recipeId,
        'recipe': recipeData(recipe),
        'hostUid': hostUid,
        'hostName': hostName,
        'startedAt': serverTime,
        'endsAt': GroupDocs.timestampOf(endsAt),
        'status': CookSessionStatus.open.wire,
      };

  static Map<String, Object?> recipeData(SessionRecipe r) => <String, Object?>{
        'title': r.title,
        'servings': r.servings,
        'ingredients': r.ingredients,
        'steps': r.steps,
      };

  /// The caller's progress doc (a full overwrite: exact keys).
  static Map<String, Object?> progressData(ProgressUpdate u, Object serverTime) {
    final ProgressUpdate b = u.bounded();
    return <String, Object?>{
      'name': b.name,
      'step': b.step,
      'totalSteps': b.totalSteps,
      'done': b.done,
      'updatedAt': serverTime,
    };
  }

  /// Kotlin `(v as? Number)?.toInt()`.
  static int? _int(Object? v) => v is int ? toInt32(v) : (v is double ? kotlinDoubleToInt(v) : null);

  static List<String> _strings(Object? v) => v is List ? v.whereType<String>().toList() : const <String>[];

  /// Null when the doc is unreadable. A pending server time (null) reads as [fallbackNow].
  static CookSession? parseSession(String groupId, String id, Map<String, Object?> data, int fallbackNow) {
    final Object? recipeMap = data['recipe'];
    if (recipeMap is! Map) return null;
    final Object? title = recipeMap['title'];
    if (title is! String) return null;
    final SessionRecipe recipe = SessionRecipe(
      title,
      _int(recipeMap['servings']),
      _strings(recipeMap['ingredients']),
      _strings(recipeMap['steps']),
    );
    final int startedMs = GroupDocs.millis(data['startedAt']);
    final int started = startedMs > 0 ? startedMs : fallbackNow;
    final Object? recipeId = data['recipeId'];
    final Object? hostUid = data['hostUid'];
    if (hostUid is! String) return null;
    final Object? hostName = data['hostName'];
    final int endsAt = GroupDocs.millis(data['endsAt']);
    if (endsAt <= 0) return null;
    final Object? status = data['status'];
    final CookSessionStatus? s = CookSessionStatus.fromWire(status is String ? status : null);
    if (s == null) return null;
    return CookSession(
      id,
      groupId,
      recipeId is String ? recipeId : '',
      recipe,
      hostUid,
      (hostName is String && hostName.kotlinIsNotBlank) ? hostName : 'Host',
      started,
      endsAt,
      s,
    );
  }

  static CookProgress? parseProgress(String uid, Map<String, Object?> data, int fallbackNow) {
    final int? step = _int(data['step']);
    if (step == null) return null;
    final int? total = _int(data['totalSteps']);
    if (total == null) return null;
    final Object? name = data['name'];
    final int updated = GroupDocs.millis(data['updatedAt']);
    return CookProgress(
      uid,
      (name is String && name.kotlinIsNotBlank) ? name : 'Cook',
      step,
      total,
      data['done'] == true,
      updated > 0 ? updated : fallbackNow,
    );
  }
}
