// Todd's change (1.0.39): Cook mode reads with a natural voice when one is picked in Settings, and with the phone's own
// voice otherwise or whenever the natural one can't (natural_voice.dart). Listening is always the phone's.
import '../../services/voice/natural_voice.dart';
import 'voice.dart';

class NaturalVoiceIO extends VoiceIO {
  NaturalVoiceIO(this.inner, this.natural, {required this.voice, required this.recipeKey});

  final VoiceIO inner;
  final NaturalVoice natural;

  /// The picked voice id, read on every line (Settings can change it); null = the phone's voice.
  final String? Function() voice;
  final String recipeKey;

  @override
  Future<bool> canListen() => inner.canListen();

  @override
  Future<bool> canListenOffline() => inner.canListenOffline();

  @override
  Future<bool> requestMic() => inner.requestMic();

  @override
  Future<List<String>> listen({OfflineListen? offline}) => inner.listen(offline: offline);

  @override
  Future<void> stopListening() => inner.stopListening();

  @override
  Future<void> speak(String text) async {
    final String? v = voice();
    bool done = false;
    if (v != null) {
      try {
        done = await natural.speak(text, v, recipeKey);
      } on Object {
        done = false;
      }
    }
    if (!done) await inner.speak(text);
  }

  @override
  Future<void> stopSpeaking() async {
    await natural.stop();
    await inner.stopSpeaking();
  }
}
