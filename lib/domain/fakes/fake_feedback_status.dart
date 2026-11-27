// Todd's change (1.0.20): test double for FeedbackStatusReader.
import '../feedback/feedback_status.dart' show FeedbackStatusReader, MyFeedback;

/// Answers [byUid] for a uid (newest first), null when [denied] (today's live rules), or throws when [throws].
class FakeFeedbackStatus implements FeedbackStatusReader {
  FakeFeedbackStatus({Map<String, List<MyFeedback>>? byUid, this.denied = false, this.throws = false})
      : byUid = byUid ?? <String, List<MyFeedback>>{};

  final Map<String, List<MyFeedback>> byUid;
  bool denied;
  bool throws;
  final List<String> asked = <String>[];

  @override
  Future<List<MyFeedback>?> mine(String uid) async {
    asked.add(uid);
    if (throws) throw StateError('fake failure');
    if (denied) return null;
    return MyFeedback.newestFirst(byUid[uid] ?? const <MyFeedback>[]);
  }
}
