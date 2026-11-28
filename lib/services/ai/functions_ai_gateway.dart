// Port of core/ai/FunctionsAiGateway.kt: AiGateway over the Cloud Functions callables `aiRequest` and `getQuota`
// (Claude/firebase/functions/index.js). The server counts every help; this class only maps answers and failures to
// AiResult with words a person can read. Signed out (or no Firebase in this build) it answers [signInMessage] without
// touching the network, so callers can fall back to the offline rules.
//
// Dart difference: Kotlin's `withTimeoutOrNull(ASK_GUARD_MILLIS)` backstop cancels the call; a Dart future cannot be
// cancelled, so the late answer (if one ever comes) is ignored. The callable's own deadline is unchanged (60 s).
import 'dart:async';

import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../features/common/platform_words.dart';
import '../firebase/firebase_provider.dart';
import 'ai_callable.dart';

/// 1.0.13: whatever the app's AI gateway is (FunctionsAiGateway, or the consent gate wrapped round it), it can say
/// that the Cloud Functions are not deployed yet.
abstract interface class AiServerStatus implements AiGateway {
  bool get serverMissing;
}

class FunctionsAiGateway implements AiGateway, AiServerStatus {
  FunctionsAiGateway({required this._callable, required this._signedIn, this.retryDelays = const <Duration>[]});

  /// App wiring: real callables; signed in = Firebase available and [auth] has a user (same Firebase app).
  factory FunctionsAiGateway.of(FirebaseProvider firebase, AuthService auth) => FunctionsAiGateway(
        callable: FirebaseAiCallable(firebase).call,
        signedIn: () => auth.signedInUser.value != null && firebase.isAvailable,
        retryDelays: appRetryDelays,
      );

  /// 1.0.12: a passing blip (no network for a moment, the model busy) is tried again after these waits. Never a
  /// refused answer (asking again would not help) and never a timeout (the server may still be working on it). The
  /// server gives the use back on every failure, so a retry costs the person nothing.
  final List<Duration> retryDelays;
  static const List<Duration> appRetryDelays = <Duration>[Duration(seconds: 2), Duration(seconds: 6)];

  final AiCallable _callable;
  final bool Function() _signedIn;

  /// True after a callable answered NOT_FOUND / UNIMPLEMENTED: the Cloud Functions are not deployed yet. Cleared by
  /// the next success.
  @override
  bool get serverMissing => _serverMissing;
  bool _serverMissing = false;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    AiResult r = await _askOnce(kind, payload);
    for (final Duration wait in retryDelays) {
      if (!(r is AiResultError && (r.message == offlineMessage || r.message == modelDownMessage))) break;
      await Future<void>.delayed(wait);
      if (!_isSignedIn()) break;
      r = await _askOnce(kind, payload);
    }
    return r;
  }

  Future<AiResult> _askOnce(AiKind kind, String payload) async {
    if (!_isSignedIn()) return const AiResultError(signInMessage);
    try {
      final Map<String, Object?> data = <String, Object?>{'kind': serverKind(kind), 'payload': payload};
      // The callable has its own deadline (askTimeoutSeconds); this is the backstop if it never answers.
      final Future<Object?> call = _callable(aiRequest, data, askTimeoutSeconds);
      final Object? answer;
      try {
        answer = await call.timeout(const Duration(milliseconds: askGuardMillis));
      } on TimeoutException {
        call.ignore();
        return const AiResultError(timeoutMessage);
      }
      final AiResult result = AiResponses.toResult(answer);
      _serverMissing = false;
      return result;
    } on AiCallException catch (e) {
      if (e.error == AiCallError.notDeployed) _serverMissing = true;
      // An older server answers a kind it doesn't know with INVALID_ARGUMENT (Tidy up keeps its payloads in limits).
      if (_newKinds.contains(kind) && (e.error == AiCallError.invalidArgument || e.error == AiCallError.notDeployed)) {
        return const AiResultError(notOnYetMessage);
      }
      return AiResponses.fromError(e.error);
    } on Object {
      // Kotlin `catch (e: Exception)`; IllegalStateException is a Dart StateError, so Object here.
      return const AiResultError(genericMessage);
    }
  }

  @override
  Future<AiQuota?> remaining() async {
    if (!_isSignedIn()) return null;
    try {
      final AiQuota? q = AiResponses.toQuota(await _callable(getQuota, null, quotaTimeoutSeconds));
      _serverMissing = false;
      return q;
    } on AiCallException catch (e) {
      if (e.error == AiCallError.notDeployed) _serverMissing = true;
      return null;
    } on Object {
      return null;
    }
  }

  bool _isSignedIn() {
    try {
      return _signedIn();
    } on Object {
      return false;
    }
  }

  static const String aiRequest = 'aiRequest';
  static const String getQuota = 'getQuota';

  /// How long the app waits for `aiRequest` (the server calls Claude Opus, function timeout 180 s).
  static const int askTimeoutSeconds = 60;

  /// Backstop a few seconds past the callable's own deadline.
  static const int askGuardMillis = (askTimeoutSeconds + 5) * 1000;
  static const int quotaTimeoutSeconds = 10;

  static const String signInMessage = 'Sign in to use advanced features.';
  static const String offlineMessage = "Can't reach advanced features right now. Check your connection and try again.";
  /// 1.0.13 (App Store 2.3.10): names the store this phone has.
  static String get verifyMessage =>
      "Advanced features couldn't check this copy of Coquina. Update the app from ${PlatformWords.store} and try again.";
  static const String timeoutMessage = 'Advanced features took too long this time. Try again in a minute.';

  /// 1.0.12: the server's own check refused this answer. Nothing changed and the use was given back.
  static const String refusedMessage = "Advanced features couldn't do this one safely, so nothing changed and no use was counted.";

  /// 1.0.12: the server was reached but the model did not answer. Not the person's connection.
  static const String modelDownMessage =
      "Advanced features aren't answering right now (it's on our side, not your connection). Try again in a few minutes. No use was counted.";

  /// Shown while an AI request is in flight (it can take up to a minute).
  static const String workingMessage = 'Working on it. Advanced features can take up to a minute.';
  static const String genericMessage = "Advanced features didn't work this time. Try again in a minute.";
  static const String notReadyMessage =
      "Advanced features are still being switched on. Simplify uses Coquina's built-in kitchen rules for now.";

  /// 0.2.11's kinds: a server from before them refuses the kind. Todd's change (1.0.21): adapt too, so a server
  /// without it answers "not switched on yet" (the server counts nothing for an unknown kind).
  static const Set<AiKind> _newKinds = <AiKind>{
    AiKind.organize, AiKind.tidy, AiKind.tidyBatch, AiKind.scan, AiKind.learnFormat, AiKind.adapt, AiKind.adaptSave, //
  };
  static const String notOnYetMessage = "This isn't switched on yet. Nothing was changed and no advanced feature use was counted.";
  static const String limitFallbackMessage = "You've used this month's advanced feature uses. They come back on the 1st.";

  /// 1.0.13: no actions left (the server's `balance` refusal, or the app knows the balance is 0).
  static const String outOfActionsMessage =
      'Advanced features need actions. See an example or get a pack in Settings > Advanced features.';

  /// 1.0.13: the person chose "Not now" on the advanced features sheet: nothing was sent anywhere.
  static const String notAllowedMessage = 'Advanced features are off until you allow them. Nothing was sent.';

  /// App kinds onto the server's kinds (functions/config.js AI_KINDS).
  static String serverKind(AiKind kind) => switch (kind) {
        AiKind.cleanUp => 'cleanup',
        AiKind.simplify => 'simplify',
        AiKind.suggestTags => 'tags',
        AiKind.substitute => 'substitute',
        AiKind.fillWeek => 'mealplan',
        AiKind.mealTrainIdeas => 'mealtrain',
        AiKind.ask => 'ask',
        AiKind.organize => 'organize',
        AiKind.tidy => 'tidy',
        AiKind.tidyBatch => 'tidybatch', // Todd's change (1.0.38)
        AiKind.scan => 'scan',
        AiKind.learnFormat => 'learnformat',
        AiKind.adapt => 'adapt', // Todd's change (1.0.21)
        AiKind.adaptSave => 'adaptsave', // Todd's change (1.0.22)
      };
}

/// Pure mapping of callable answers to domain types.
abstract final class AiResponses {
  /// Kotlin `(v as? Number)?.toInt()`.
  static int? _int(Object? v) => v is int ? toInt32(v) : (v is double ? kotlinDoubleToInt(v) : null);

  static AiResult toResult(Object? data) {
    if (data is! Map) return const AiResultError(FunctionsAiGateway.genericMessage);
    final Object? m = data['message'];
    final String? message = (m is String && m.kotlinIsNotBlank) ? m : null;
    switch (data['ok']) {
      case true:
        final Object? text = data['text'];
        if (text is! String) return const AiResultError(FunctionsAiGateway.genericMessage);
        return AiResultOk(text, _int(data['remaining']),
            counted: data['counted'] != false, givenBack: (_int(data['givenBack']) ?? 0).coerceAtLeast(0));
      case false:
        switch (data['reason']) {
          case 'limit':
          case 'global':
            return AiResultLimitReached(message ?? FunctionsAiGateway.limitFallbackMessage, _parseDate(data['resetsOn']));
          // The daily cap clears tomorrow; the server's resetsOn is the MONTHLY reset, so it is not passed on.
          case 'daily':
            return AiResultLimitReached(message ?? FunctionsAiGateway.limitFallbackMessage, null);
          // 1.0.13 server: no advanced feature actions left (packs only; no free allowance).
          case 'balance':
            return AiResultLimitReached(message ?? FunctionsAiGateway.outOfActionsMessage, null, outOfActions: true);
          // Todd's change (1.0.22): other refusals keep the server's reason (and, for 'notAdaptable', its `why`).
          default:
            final Object? reason = data['reason'];
            final Object? why = data['why'];
            return AiResultError(
              message ?? FunctionsAiGateway.genericMessage,
              reason: reason is String && reason.isNotEmpty ? reason : null,
              detail: why is String && why.kotlinIsNotBlank ? why.kotlinTrim() : null,
            );
        }
      default:
        return const AiResultError(FunctionsAiGateway.genericMessage);
    }
  }

  static AiResult fromError(AiCallError error) => switch (error) {
        AiCallError.unauthenticated => const AiResultError(FunctionsAiGateway.signInMessage),
        AiCallError.permissionDenied => AiResultError(FunctionsAiGateway.verifyMessage),
        AiCallError.resourceExhausted => const AiResultLimitReached(FunctionsAiGateway.limitFallbackMessage, null),
        AiCallError.unavailable => const AiResultError(FunctionsAiGateway.offlineMessage),
        AiCallError.timeout => const AiResultError(FunctionsAiGateway.timeoutMessage),
        AiCallError.refused => const AiResultError(FunctionsAiGateway.refusedMessage),
        AiCallError.modelDown => const AiResultError(FunctionsAiGateway.modelDownMessage),
        AiCallError.notDeployed => const AiResultError(FunctionsAiGateway.notReadyMessage),
        AiCallError.invalidArgument || AiCallError.other => const AiResultError(FunctionsAiGateway.genericMessage),
      };

  static AiQuota? toQuota(Object? data) {
    if (data is! Map) return null;
    final int? used = _int(data['used']);
    if (used == null) return null;
    final int? limit = _int(data['limit']);
    if (limit == null) return null;
    final bool plus = data['plus'] == true;
    final Object? usedToday = data['usedToday'];
    final Object? dailyLimit = data['dailyLimit'];
    return AiQuota(
      used,
      limit,
      _parseDate(data['resetsOn']),
      plus,
      plusSource: plusSource(data['source'], plus),
      // Both or neither: one without the other can't be shown sensibly.
      usedToday: dailyLimit is num ? _int(usedToday) : null,
      dailyLimit: usedToday is num ? _int(dailyLimit) : null,
      // 1.0.13 server (action ledger); an older server sends no balance.
      balance: data['ledger'] == true ? (_int(data['balance']) ?? 0) : null,
    );
  }

  /// getQuota's `source`: "family" | "play" | null. Unknown or missing while Plus = null (source not known).
  static EntitlementSource? plusSource(Object? value, bool plus) => switch (value is String ? value.kotlinLowercase() : null) {
        'family' => EntitlementSource.family,
        'play' => EntitlementSource.play,
        _ => plus ? null : EntitlementSource.none,
      };

  static LocalDate? _parseDate(Object? value) {
    if (value is! String) return null;
    try {
      return LocalDate.parse(value);
    } on Object {
      return null;
    }
  }
}
