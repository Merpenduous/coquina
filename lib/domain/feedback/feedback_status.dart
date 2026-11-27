// Todd's change (1.0.20): testers see what became of their feedback (Settings > Feedback > "Your feedback").
// The person's own `feedback/{id}` docs (uid == theirs), newest first, each with a status: "Shipped in 1.0.x"
// (`shippedIn`, set by Todd's tools), "Closed" (`closedReason`) or "Received". Reading needs the 1.0.20 rule (a
// signed-in person may get / list their own); until that is live the read is denied, and [FeedbackStatusReader.mine]
// answers null: the screen says so quietly, never an error.
import 'package:meta/meta.dart';

/// One of the person's own feedback docs, as far as the list needs it.
@immutable
final class MyFeedback {
  const MyFeedback(this.id, this.message, {this.createdAt, this.shippedIn, this.closedReason});

  final String id;
  final String message;

  /// Epoch millis; null while the server time is not back yet (just sent).
  final int? createdAt;

  /// e.g. "1.0.20"; blank counts as none.
  final String? shippedIn;
  final String? closedReason;

  /// The chip: "Shipped in 1.0.20", "Closed" or "Received".
  String get statusLabel {
    final String? v = shippedIn?.trim();
    if (v != null && v.isNotEmpty) return 'Shipped in $v';
    final String? c = closedReason?.trim();
    if (c != null && c.isNotEmpty) return 'Closed';
    return 'Received';
  }

  /// The first line or so of the message, for the list.
  String get snippet => snippetOf(message);

  static const int snippetMax = 90;

  static String snippetOf(String message) {
    final String flat = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= snippetMax) return flat;
    return '${flat.substring(0, snippetMax - 1).trimRight()}…';
  }

  /// From a doc's fields, read loosely (they are written by the app and by Todd's tools): a missing or odd-typed field
  /// is treated as absent. [createdAtMillis] is the doc's `createdAt` already turned into millis by the caller.
  static MyFeedback fromFields(String id, Map<String, Object?> f, {int? createdAtMillis}) => MyFeedback(
        id,
        f['message'] is String ? f['message']! as String : '',
        createdAt: createdAtMillis,
        shippedIn: f['shippedIn'] is String ? f['shippedIn']! as String : null,
        closedReason: f['closedReason'] is String ? f['closedReason']! as String : null,
      );

  /// Newest first; just-sent ones (no time yet) at the top.
  static List<MyFeedback> newestFirst(Iterable<MyFeedback> items) {
    final List<MyFeedback> out = List<MyFeedback>.of(items);
    out.sort((MyFeedback a, MyFeedback b) {
      final int at = a.createdAt ?? 1 << 53;
      final int bt = b.createdAt ?? 1 << 53;
      return at != bt ? bt.compareTo(at) : a.id.compareTo(b.id);
    });
    return List<MyFeedback>.unmodifiable(out);
  }

  @override
  bool operator ==(Object other) =>
      other is MyFeedback &&
      other.id == id &&
      other.message == message &&
      other.createdAt == createdAt &&
      other.shippedIn == shippedIn &&
      other.closedReason == closedReason;

  @override
  int get hashCode => Object.hash(id, message, createdAt, shippedIn, closedReason);

  @override
  String toString() => 'MyFeedback($id, $statusLabel)';
}

/// Reads the signed-in person's own feedback.
abstract interface class FeedbackStatusReader {
  /// Newest first. Null = can't be read (no Firebase, offline with nothing cached, or the rules deny it): say
  /// "Status isn't available yet", never an error. Must not throw.
  Future<List<MyFeedback>?> mine(String uid);
}

/// No Firebase in this build: never available.
final class NoFeedbackStatus implements FeedbackStatusReader {
  const NoFeedbackStatus();

  @override
  Future<List<MyFeedback>?> mine(String uid) async => null;
}

/// Copy shown by the list.
abstract final class FeedbackStatusText {
  static const String heading = 'Your feedback';
  static const String unavailable = "Status isn't available yet.";
  static const String none = "You haven't sent any feedback yet.";
}
