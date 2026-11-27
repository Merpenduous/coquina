// Todd's change (1.0.6): hands-free Cook mode. The phone's own speech recognizer (on the device) and text-to-speech,
// through the app's own channel (android VoiceChannel.kt, ios CoquinaNative.swift CoquinaVoice). What is heard becomes
// a command in domain/cooking/voice_commands.dart.
//
// Todd's change (1.0.22): Android can also listen with the offline engine (Vosk, voice_pack.dart) on a phone with no
// speech recognizer; [listen] then takes an [OfflineListen]. The listening loop is hands_free.dart.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// Why voice stopped.
class VoiceProblem implements Exception {
  const VoiceProblem(this.code);

  /// "mic" (no permission), "unavailable" (no recognizer on this phone), "speech" (it failed). Todd's change (1.0.22):
  /// "nostart" (the recognizer never got ready: there may be none that works), "busy" (try again in a moment),
  /// "offline" (the offline voice pack can't be read).
  final String code;

  @override
  String toString() => 'VoiceProblem($code)';
}

/// Todd's change (1.0.22): one listen with the offline engine: the voice pack's folder and the phrases it may hear.
class OfflineListen {
  const OfflineListen(this.modelDir, this.phrases);

  final String modelDir;
  final List<String> phrases;
}

abstract class VoiceIO {
  const VoiceIO();

  /// Whether this phone can listen at all (false = say so instead of offering hands-free).
  Future<bool> canListen();

  /// Todd's change (1.0.22): whether this phone can run the offline engine (Android builds have it; iPhone does not).
  Future<bool> canListenOffline() async => false;

  /// The microphone (and, on iPhone, speech recognition) permission. True = allowed.
  Future<bool> requestMic();

  /// One utterance: the recognizer's guesses, best first; empty when nothing was understood. Throws [VoiceProblem].
  /// With [offline], the offline engine listens instead of the phone's recognizer.
  Future<List<String>> listen({OfflineListen? offline});
  Future<void> stopListening();

  /// Completes when it has been said (or stopped).
  Future<void> speak(String text);
  Future<void> stopSpeaking();
}

/// Tests and phones without the native half: can't listen.
class NoVoice extends VoiceIO {
  const NoVoice();

  @override
  Future<bool> canListen() async => false;
  @override
  Future<bool> requestMic() async => false;
  @override
  Future<List<String>> listen({OfflineListen? offline}) async => throw const VoiceProblem('unavailable');
  @override
  Future<void> stopListening() async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stopSpeaking() async {}
}

class ChannelVoiceIO extends VoiceIO {
  ChannelVoiceIO([MethodChannel? channel]) : _ch = channel ?? const MethodChannel('digital.bluegrass.coquina/voice');

  final MethodChannel _ch;

  Future<Map<Object?, Object?>?> _available() async {
    try {
      return await _ch.invokeMethod<Map<Object?, Object?>>('available');
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> canListen() async => (await _available())?['listen'] == true;

  @override
  Future<bool> canListenOffline() async => (await _available())?['offline'] == true;

  @override
  Future<bool> requestMic() async {
    try {
      return await _ch.invokeMethod<bool>('requestMic') ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<List<String>> listen({OfflineListen? offline}) async {
    try {
      final List<Object?>? l = await _ch.invokeMethod<List<Object?>>(
        'listen',
        offline == null
            ? null
            : <String, Object?>{
                'engine': 'offline',
                'model': offline.modelDir,
                // Vosk's grammar: the phrases, plus "[unk]" so anything else is heard as nothing.
                'grammar': jsonEncode(<String>[...offline.phrases, '[unk]']),
              },
      );
      return <String>[for (final Object? s in l ?? const <Object?>[]) if (s is String) s];
    } on PlatformException catch (e) {
      throw VoiceProblem(e.code);
    } on MissingPluginException {
      throw const VoiceProblem('unavailable');
    }
  }

  @override
  Future<void> stopListening() async {
    try {
      await _ch.invokeMethod<void>('stopListening');
    } on Object {
      // nothing to stop
    }
  }

  @override
  Future<void> speak(String text) async {
    try {
      await _ch.invokeMethod<void>('speak', <String, Object?>{'text': text});
    } on Object {
      // can't say it: the step is on screen anyway
    }
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _ch.invokeMethod<void>('stopSpeaking');
    } on Object {
      // nothing to stop
    }
  }
}

/// A scripted voice for tests: [heard] is answered one utterance per listen; then it waits until stopped.
///
/// Todd's change (1.0.22): [fails] are thrown first (one per listen), [offline] is whether the offline engine runs
/// here, [log] records every call ("listen", "listen offline", "stop", "speak", "spoken"), [lastOffline] is what the
/// last offline listen was given, and [holdSpeech] keeps [speak] going until it is completed.
class FakeVoiceIO extends VoiceIO {
  FakeVoiceIO({this.listens = true, this.mic = true, this.offline = false});

  final bool listens;
  final bool mic;
  final bool offline;
  final List<List<String>> heard = <List<String>>[];
  final List<VoiceProblem> fails = <VoiceProblem>[];
  final List<String> said = <String>[];
  final List<String> log = <String>[];
  OfflineListen? lastOffline;
  Completer<void>? holdSpeech;
  int stops = 0;
  Completer<void>? _waiting;

  @override
  Future<bool> canListen() async => listens;
  @override
  Future<bool> canListenOffline() async => offline;
  @override
  Future<bool> requestMic() async => mic;

  @override
  Future<List<String>> listen({OfflineListen? offline}) async {
    log.add(offline == null ? 'listen' : 'listen offline');
    if (offline != null) lastOffline = offline;
    if (fails.isNotEmpty) throw fails.removeAt(0);
    if (heard.isNotEmpty) return heard.removeAt(0);
    final Completer<void> w = _waiting = Completer<void>();
    await Future.any(<Future<void>>[w.future, Future<void>.delayed(const Duration(milliseconds: 50))]);
    _waiting = null;
    return const <String>[];
  }

  @override
  Future<void> stopListening() async {
    stops++;
    log.add('stop');
    final Completer<void>? w = _waiting;
    if (w != null && !w.isCompleted) w.complete();
  }

  @override
  Future<void> speak(String text) async {
    log.add('speak');
    said.add(text);
    final Completer<void>? hold = holdSpeech;
    if (hold != null) await hold.future;
    log.add('spoken');
  }

  @override
  Future<void> stopSpeaking() async {}
}
