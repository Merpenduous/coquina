// Todd's change (1.0.22): the hands-free listening loop, out of cooking_screen.dart so it can be tested on its own.
// "Hands free stopped, the phone couldn't listen" (Pixel 9 on GrapheneOS): the loop gave up after four quick failures.
// Now it keeps listening through timeouts and failures (a short, growing pause between tries, capped), stops
// listening while a step is read aloud so it never hears itself, and only stops for good when there is no recognizer
// or no microphone permission. A phone with no recognizer uses the offline voice pack when it is installed.
import 'dart:async';
import 'dart:math' as math;

import '../../domain/cooking/voice_commands.dart';
import 'voice.dart';
import 'voice_pack.dart';

enum HandsFreeEngine { system, offline }

/// Why hands-free can't run (or stopped).
enum HandsFreeTrouble { noRecognizer, mic, keepsFailing, packBroken }

/// What to tell the cook: a title, why and how to fix it.
class HandsFreeMessage {
  const HandsFreeMessage(this.title, this.body, {this.offerPack = false});

  final String title;
  final String body;

  /// Show "Download (40 MB)".
  final bool offerPack;
}

/// [packOffered]: this phone can use the voice pack and it isn't installed. [iPhone]: the iPhone's own Settings words.
HandsFreeMessage handsFreeMessage(HandsFreeTrouble t, {required bool packOffered, bool iPhone = false}) {
  switch (t) {
    case HandsFreeTrouble.noRecognizer:
      if (iPhone) {
        return const HandsFreeMessage("Hands-free isn't available on this phone",
            "Speech recognition isn't available right now. Check that Dictation is on in Settings > General > "
            'Keyboard, then try again.');
      }
      return HandsFreeMessage(
        "Hands-free isn't available on this phone",
        packOffered
            ? 'This phone has no speech recognizer. Install one (for example a speech services app), or download '
                "Coquina's offline voice pack (${VoicePack.sizeLabel}, Wi-Fi recommended). It only understands the "
                'hands-free commands and works without the internet.'
            : 'This phone has no speech recognizer. Install one (for example a speech services app), then try again.',
        offerPack: packOffered,
      );
    case HandsFreeTrouble.mic:
      return HandsFreeMessage(
        'Hands-free needs the microphone',
        iPhone
            ? 'Allow it in Settings > Coquina: turn on Microphone and Speech Recognition.'
            : 'Allow it in Settings > Apps > Coquina > Permissions > Microphone, then tap the mic again.',
      );
    case HandsFreeTrouble.keepsFailing:
      return HandsFreeMessage(
        "Hands-free stopped: the phone couldn't listen",
        packOffered
            ? "The phone's speech recognizer keeps failing. Tap the mic to try again, or download Coquina's offline "
                'voice pack (${VoicePack.sizeLabel}, Wi-Fi recommended).'
            : "The phone's speech recognizer keeps failing. Tap the mic to try again.",
        offerPack: packOffered,
      );
    case HandsFreeTrouble.packBroken:
      return const HandsFreeMessage("Hands-free stopped: the voice pack can't be read",
          'Remove the offline voice pack in Settings and download it again.');
  }
}

class HandsFree {
  HandsFree(this.io, {this.pack, Future<void> Function(Duration)? wait}) : _wait = wait ?? Future<void>.delayed;

  final VoiceIO io;

  /// Null where there is none (iPhone, tests).
  final VoicePack? pack;
  final Future<void> Function(Duration) _wait;

  /// Failures in a row before it gives up (each one waits [backoff] first).
  static const int maxFailures = 8;

  /// 0.3 s, 0.6 s, 1.2 s ... at most 4 s.
  static Duration backoff(int failures) =>
      Duration(milliseconds: math.min(300 * (1 << math.min(failures - 1, 10)), 4000));

  /// After nothing was heard, before listening again (a broken recognizer can answer at once, every time).
  static const Duration afterNothing = Duration(milliseconds: 150);

  bool _on = false;
  int _run = 0;
  HandsFreeEngine? _engine;
  int _speaking = 0;
  Completer<void>? _quiet;

  bool get on => _on;
  HandsFreeEngine? get engine => _engine;

  /// The offline engine can run here and its voice pack is installed: the pack's folder.
  Future<String?> _offlineModel() async {
    final String? dir = pack?.modelDir;
    if (dir == null || !await io.canListenOffline()) return null;
    return dir;
  }

  /// This phone could use the voice pack, and it isn't installed yet.
  Future<bool> packOffered() async => pack != null && pack!.modelDir == null && await io.canListenOffline();

  /// Starts listening; null when it is on, otherwise why it can't. [onStopped] is called if it stops by itself.
  Future<HandsFreeTrouble?> start({
    required Future<void> Function(VoiceCommand command) onCommand,
    required void Function(HandsFreeTrouble why) onStopped,
  }) async {
    if (_on) return null;
    final bool system = await io.canListen();
    final String? model = system ? null : await _offlineModel();
    if (!system && model == null) return HandsFreeTrouble.noRecognizer;
    if (!await io.requestMic()) return HandsFreeTrouble.mic;
    _engine = system ? HandsFreeEngine.system : HandsFreeEngine.offline;
    _on = true;
    unawaited(_loop(++_run, model, onCommand, onStopped));
    return null;
  }

  Future<void> stop() async {
    if (!_on) return;
    _on = false;
    _run++;
    await io.stopListening();
    await io.stopSpeaking();
  }

  /// Reads [text] aloud. Listening pauses until it has been said, so it never hears itself.
  Future<void> say(String text) async {
    _speaking++;
    _quiet ??= Completer<void>();
    try {
      if (_on) await io.stopListening();
      await io.speak(text);
    } finally {
      if (--_speaking == 0) {
        _quiet?.complete();
        _quiet = null;
      }
    }
  }

  Future<void> _loop(
    int run,
    String? model,
    Future<void> Function(VoiceCommand command) onCommand,
    void Function(HandsFreeTrouble why) onStopped,
  ) async {
    bool alive() => _on && run == _run;
    void end(HandsFreeTrouble why) {
      if (!alive()) return;
      _on = false;
      _run++;
      onStopped(why);
    }

    // Moves to the offline engine (true) when the voice pack is there.
    Future<bool> toOffline() async {
      if (_engine == HandsFreeEngine.offline) return false;
      model = await _offlineModel();
      if (model == null) return false;
      _engine = HandsFreeEngine.offline;
      return true;
    }

    int failures = 0;
    int noStarts = 0;
    bool worked = false;
    final List<String> phrases = VoiceCommands.phrases();
    while (alive()) {
      final Completer<void>? quiet = _quiet;
      if (quiet != null) {
        await quiet.future;
        continue;
      }
      List<String> heard;
      try {
        heard = await io.listen(
          offline: _engine == HandsFreeEngine.offline ? OfflineListen(model!, phrases) : null,
        );
        failures = 0;
        noStarts = 0;
        worked = true;
      } on VoiceProblem catch (p) {
        if (!alive()) return;
        if (_quiet != null) continue; // cut short to read a step aloud
        switch (p.code) {
          case 'mic':
            end(HandsFreeTrouble.mic);
            return;
          case 'offline':
            end(HandsFreeTrouble.packBroken);
            return;
          case 'unavailable':
            if (await toOffline()) continue;
            end(HandsFreeTrouble.noRecognizer);
            return;
          case 'nostart':
            // Never got ready, twice, before it ever worked: as good as no recognizer.
            if (!worked && ++noStarts >= 2) {
              if (await toOffline()) {
                failures = 0;
                continue;
              }
              end(HandsFreeTrouble.noRecognizer);
              return;
            }
        }
        if (++failures > maxFailures) {
          if (await toOffline()) {
            failures = 0;
            continue;
          }
          end(HandsFreeTrouble.keepsFailing);
          return;
        }
        await _wait(backoff(failures));
        continue;
      }
      if (!alive()) return;
      if (_quiet != null) continue;
      final VoiceCommand? command = VoiceCommands.parseAny(heard);
      if (command != null) {
        await onCommand(command);
      } else {
        await _wait(afterNothing);
      }
    }
  }
}
