// Port of domain/feedback/Feedback.kt.
//
// In-app feedback (the lightbulb icon at the far right of every main tab's top bar).
//
// Each send is ONE Firestore doc in `feedback/{autoId}`:
//   {type, message, screen, appVersion, device, os, uid|null, email|null, createdAt (server time), status "new"}
// The rules (Claude/firebase/firestore.rules, `match /feedback/{id}`, function feedbackOk) accept exactly that key set
// and the sizes below, from anyone, signed in or not, and nobody can read, change or delete it from a client. Todd
// reads it with Claude/firebase/tools/feedback-digest.js. The limits here MUST match the rules.
//
// Names: Kotlin `const val`s are lowerCamel here (the Dart lints refuse SCREAMING_CAPS): FeedbackLimits.MESSAGE_MAX is
// [FeedbackLimits.messageMax], FeedbackMessages.TOO_LONG is [FeedbackMessages.tooLong]. The nested Kotlin result types
// are `<Outer><Inner>`: FeedbackSendResult.Sent is [FeedbackSendResultSent].
import 'package:meta/meta.dart';

import '../cloud_contracts.dart' show AuthUser;
import '../kotlin_compat.dart';

/// The `type` field. [wire] is what the doc stores ("bug"); toString() is the Kotlin enum name ("BUG").
enum FeedbackType {
  bug('bug', 'Bug'),
  idea('idea', 'Idea'),
  other('other', 'Other');

  const FeedbackType(this.wire, this.label);

  /// Kotlin `wire`: the value firestore.rules accepts ('bug', 'idea', 'other').
  final String wire;
  final String label;

  @override
  String toString() => name.toUpperCase();
}

/// Sizes and names shared with firestore.rules (feedbackOk) and tools/feedback-digest.js.
abstract final class FeedbackLimits {
  /// Kotlin `MESSAGE_MAX`; rules: `d.message.size() <= 2000`.
  static const int messageMax = 2000;

  /// Kotlin `SCREEN_MAX`; rules: `d.screen.size() <= 100`.
  static const int screenMax = 100;

  /// Kotlin `APP_VERSION_MAX`; rules: `d.appVersion.size() <= 40`.
  static const int appVersionMax = 40;

  /// Kotlin `DEVICE_MAX`; rules: `d.device.size() <= 100`.
  static const int deviceMax = 100;

  /// Kotlin `OS_MAX`; rules: `d.os.size() <= 40`.
  static const int osMax = 40;

  /// Kotlin `COLLECTION`: the Firestore collection name (rules + digest use the same).
  static const String collection = 'feedback';

  /// Kotlin `STATUS_NEW`; rules: `d.status == 'new'`.
  static const String statusNew = 'new';
}

/// What the phone knows about itself, filled in automatically (never typed by the person).
@immutable
final class DeviceInfo {
  const DeviceInfo(this.appVersion, this.device, this.os);

  /// e.g. "0.2.3 (5)".
  final String appVersion;

  /// e.g. "Google Pixel 8".
  final String device;

  /// e.g. "Android 15 (API 35)".
  final String os;

  DeviceInfo copyWith({String? appVersion, String? device, String? os}) =>
      DeviceInfo(appVersion ?? this.appVersion, device ?? this.device, os ?? this.os);

  @override
  bool operator ==(Object other) =>
      other is DeviceInfo && other.appVersion == appVersion && other.device == device && other.os == os;

  @override
  int get hashCode => Object.hash(appVersion, device, os);

  @override
  String toString() => 'DeviceInfo(appVersion=$appVersion, device=$device, os=$os)';
}

abstract final class FeedbackMessages {
  /// Kotlin `EMPTY`.
  static const String empty = 'Tell us a little about it first.';

  /// Kotlin `TOO_LONG`.
  static const String tooLong = "That's over ${FeedbackLimits.messageMax} characters. Please shorten it a little.";

  /// Kotlin `THANKS`.
  static const String thanks = 'Thanks, sent';

  /// Kotlin `NOT_CONFIGURED`.
  static const String notConfigured = "Feedback can't be sent from this copy of the app yet. Nothing was lost: please "
      'email todd@bluegrass.digital instead.';

  /// Kotlin `FAILED`.
  static const String failed = "That didn't go through. Please try again in a minute.";
}

abstract final class FeedbackValidator {
  /// Null = OK to send. [message] is what is in the box (the sent text is [message] trimmed). Blank uses Kotlin's
  /// `isBlank()`; the length is in UTF-16 code units, like Kotlin's `length`.
  static String? problem(String message) {
    if (message.kotlinIsBlank) return FeedbackMessages.empty;
    if (message.length > FeedbackLimits.messageMax) return FeedbackMessages.tooLong;
    return null;
  }

  static bool isValid(String message) => problem(message) == null;
}

/// The doc minus `createdAt`, which the sender sets to the server timestamp.
@immutable
final class FeedbackPayload {
  const FeedbackPayload(
    this.type,
    this.message,
    this.screen,
    this.appVersion,
    this.device,
    this.os,
    this.uid,
    this.email, {
    this.status = FeedbackLimits.statusNew,
  });

  /// Builds the payload. Signed out ([user] null) = uid and email null. [includeScreen] false = screen "".
  /// Auto fields are clipped to the rules' sizes so an odd device name can never get a send rejected.
  /// Throws [ArgumentError] (Kotlin: IllegalArgumentException) when [message] is not valid (callers check
  /// [FeedbackValidator] first).
  static FeedbackPayload build(
    FeedbackType type,
    String message,
    String screen,
    bool includeScreen,
    DeviceInfo device,
    AuthUser? user,
  ) {
    if (!FeedbackValidator.isValid(message)) throw ArgumentError('invalid feedback message');
    final String? email = user?.email;
    return FeedbackPayload(
      type.wire,
      message.kotlinTrim(),
      includeScreen ? screen.take(FeedbackLimits.screenMax) : '',
      device.appVersion.take(FeedbackLimits.appVersionMax),
      device.device.take(FeedbackLimits.deviceMax),
      device.os.take(FeedbackLimits.osMax),
      user?.uid,
      // The rules compare with the sign-in token's email; a blank one is sent as null.
      email != null && email.kotlinIsNotBlank ? email : null,
    );
  }

  final String type;
  final String message;
  final String screen;
  final String appVersion;
  final String device;
  final String os;
  final String? uid;
  final String? email;
  final String status;

  /// Firestore fields (createdAt added by the sender). Keys must match the rules' exact key set, in this order.
  Map<String, Object?> toFields() => <String, Object?>{
        'type': type,
        'message': message,
        'screen': screen,
        'appVersion': appVersion,
        'device': device,
        'os': os,
        'uid': uid,
        'email': email,
        'status': status,
      };

  FeedbackPayload copyWith({
    String? type,
    String? message,
    String? screen,
    String? appVersion,
    String? device,
    String? os,
    Object? uid = unset,
    Object? email = unset,
    String? status,
  }) =>
      FeedbackPayload(
        type ?? this.type,
        message ?? this.message,
        screen ?? this.screen,
        appVersion ?? this.appVersion,
        device ?? this.device,
        os ?? this.os,
        copyArg<String?>(uid, this.uid),
        copyArg<String?>(email, this.email),
        status: status ?? this.status,
      );

  @override
  bool operator ==(Object other) =>
      other is FeedbackPayload &&
      other.type == type &&
      other.message == message &&
      other.screen == screen &&
      other.appVersion == appVersion &&
      other.device == device &&
      other.os == os &&
      other.uid == uid &&
      other.email == email &&
      other.status == status;

  @override
  int get hashCode => Object.hash(type, message, screen, appVersion, device, os, uid, email, status);

  @override
  String toString() => 'FeedbackPayload(type=$type, message=$message, screen=$screen, appVersion=$appVersion, '
      'device=$device, os=$os, uid=${kotlinToString(uid)}, email=${kotlinToString(email)}, status=$status)';
}

/// Kotlin `sealed interface FeedbackSendResult`.
sealed class FeedbackSendResult {
  const FeedbackSendResult();
}

/// Kotlin `FeedbackSendResult.Sent` (a data object: every instance is equal). Written (or queued offline; Firestore
/// sends it when the phone is back online). Show "Thanks, sent".
@immutable
final class FeedbackSendResultSent extends FeedbackSendResult {
  const FeedbackSendResultSent();

  @override
  bool operator ==(Object other) => other is FeedbackSendResultSent;

  @override
  int get hashCode => 0x53454E54;

  @override
  String toString() => 'Sent';
}

/// Kotlin `FeedbackSendResult.NotConfigured`: no Firebase in this build (no google-services.json, emulators off).
/// [message] is friendly.
@immutable
final class FeedbackSendResultNotConfigured extends FeedbackSendResult {
  const FeedbackSendResultNotConfigured({this.message = FeedbackMessages.notConfigured});

  final String message;

  FeedbackSendResultNotConfigured copyWith({String? message}) =>
      FeedbackSendResultNotConfigured(message: message ?? this.message);

  @override
  bool operator ==(Object other) => other is FeedbackSendResultNotConfigured && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'NotConfigured(message=$message)';
}

/// Kotlin `FeedbackSendResult.Failed`: anything else. [message] is friendly (never server text).
@immutable
final class FeedbackSendResultFailed extends FeedbackSendResult {
  const FeedbackSendResultFailed({this.message = FeedbackMessages.failed});

  final String message;

  FeedbackSendResultFailed copyWith({String? message}) => FeedbackSendResultFailed(message: message ?? this.message);

  @override
  bool operator ==(Object other) => other is FeedbackSendResultFailed && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Failed(message=$message)';
}

/// Must never block: the real one queues the write and returns at once.
abstract interface class FeedbackSender {
  Future<FeedbackSendResult> send(FeedbackPayload payload);
}

/// Kotlin `object NotConfiguredFeedbackSender`: for builds and tests with no Firebase. Use [instance] (or the const
/// constructor; every instance behaves the same).
final class NotConfiguredFeedbackSender implements FeedbackSender {
  const NotConfiguredFeedbackSender();

  static const NotConfiguredFeedbackSender instance = NotConfiguredFeedbackSender();

  @override
  Future<FeedbackSendResult> send(FeedbackPayload payload) async => const FeedbackSendResultNotConfigured();
}
