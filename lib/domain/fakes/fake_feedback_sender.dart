// Port of domain/fakes/FakeFeedbackSender.kt.
import '../feedback/feedback.dart' show FeedbackPayload, FeedbackSendResult, FeedbackSendResultSent, FeedbackSender;

/// Test double for [FeedbackSender]: records every payload and answers [result].
class FakeFeedbackSender implements FeedbackSender {
  FakeFeedbackSender({this.result = const FeedbackSendResultSent()});

  FeedbackSendResult result;

  final List<FeedbackPayload> sent = <FeedbackPayload>[];

  @override
  Future<FeedbackSendResult> send(FeedbackPayload payload) async {
    sent.add(payload);
    return result;
  }
}
