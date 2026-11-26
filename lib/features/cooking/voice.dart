// Todd's change (1.0.6): hands-free Cook mode. The phone's own speech recognizer (on the device) and text-to-speech,
// through the app's own channel (android VoiceChannel.kt, ios CoquinaNative.swift CoquinaVoice). What is heard becomes
// a command in domain/cooking/voice_commands.dart.
import 'package:flutter/services.dart';

/// Why voice stopped.
class VoiceProblem implements Exception {
  const VoiceProblem(this.code);

  /// "mic" (no permission), "unavailable" (no recognizer on this phone), "speech" (it failed).
  final String code;

  @override
  String toString() => 'VoiceProblem($code)';
}

abstract class VoiceIO {
  const VoiceIO();

  /// Whether this phone can listen at all (false = say so instead of offering hands-free).
  Future<bool> canListen();

  /// The microphone (and, on iPhone, speech recognition) permission. True = allowed.
  Future<bool> requestMic();

  /// One utterance: the recognizer's guesses, best first; empty when nothing was understood. Throws [VoiceProblem].
  Future<List<String>> listen();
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
  Future<List<String>> listen() async => throw const VoiceProblem('unavailable');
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

  @override
  Future<bool> canListen() async {
    try {
      final Map<Object?, Object?>? m = await _ch.invokeMethod<Map<Object?, Object?>>('available');
      return m?['listen'] == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> requestMic() async {
    try {
      return await _ch.invokeMethod<bool>('requestMic') ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<List<String>> listen() async {
    try {
      final List<Object?>? l = await _ch.invokeMethod<List<Object?>>('listen');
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
class FakeVoiceIO extends VoiceIO {
  FakeVoiceIO({this.listens = true, this.mic = true});

  final bool listens;
  final bool mic;
  final List<List<String>> heard = <List<String>>[];
  final List<String> said = <String>[];
  int stops = 0;

  @override
  Future<bool> canListen() async => listens;
  @override
  Future<bool> requestMic() async => mic;

  @override
  Future<List<String>> listen() async {
    if (heard.isNotEmpty) return heard.removeAt(0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return const <String>[];
  }

  @override
  Future<void> stopListening() async => stops++;
  @override
  Future<void> speak(String text) async => said.add(text);
  @override
  Future<void> stopSpeaking() async {}
}
