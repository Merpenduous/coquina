// Todd's change (1.0.39): natural voice playback (just_audio). One player, made on first use.
import 'dart:io';

import 'package:just_audio/just_audio.dart';

import 'natural_voice.dart';

class JustAudioOut implements AudioOut {
  AudioPlayer? _player;

  @override
  Future<void> play(File file) async {
    final AudioPlayer p = _player ??= AudioPlayer();
    await p.setFilePath(file.path);
    // Completes when the line has been read to the end, or when stop() pauses it.
    await p.play();
    await p.stop();
  }

  @override
  Future<void> stop() async => _player?.stop();
}
