// Todd's change (1.0.39): natural voices for Cook mode. The server's `speak` callable (functions/lib/speak.js) turns one
// line into MP3 with Google Cloud Text-to-Speech; this side keeps a copy of every line on the phone (so a second read
// needs no server at all), plays it, and falls back to the phone's own voice whenever anything goes wrong: signed out,
// offline, slow, out of uses, the server switched it off, or a server from before 1.0.39 (no `speak`).
//
// Cost: the first natural read of each recipe costs 1 advanced feature use; the rest of that recipe is free (the
// server keeps the "already paid" mark). recipeKey is a hash of the recipe id, so the id never leaves the phone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// One voice offered in Settings. Ids are the server's list (functions/lib/speak.js VOICES).
@immutable
final class NaturalVoiceOption {
  const NaturalVoiceOption(this.id, this.label);

  final String id;
  final String label;
}

const List<NaturalVoiceOption> naturalVoices = <NaturalVoiceOption>[
  NaturalVoiceOption('en-US-Neural2-F', 'Ava (US)'),
  NaturalVoiceOption('en-US-Neural2-D', 'Ben (US)'),
  NaturalVoiceOption('en-US-Neural2-C', 'Cara (US)'),
  NaturalVoiceOption('en-GB-Neural2-B', 'Hugh (UK)'),
  NaturalVoiceOption('en-GB-Neural2-A', 'Rose (UK)'),
];

bool isNaturalVoice(String? id) => id != null && naturalVoices.any((NaturalVoiceOption v) => v.id == id);

/// The server's answer to one line.
sealed class SpeakResult {
  const SpeakResult();
}

final class SpeakAudio extends SpeakResult {
  const SpeakAudio(this.bytes, {this.counted = false});

  final Uint8List bytes;

  /// This line paid for the recipe's first natural read.
  final bool counted;
}

/// Not read: [reason] is the server's ('daily', 'global', 'off', 'down', 'balance', 'tooLong', 'voice') or the app's
/// ('offline', 'old' = no speak on this server, 'signedOut'); [message] is said once on screen.
final class SpeakRefused extends SpeakResult {
  const SpeakRefused(this.reason, [this.message]);

  final String reason;
  final String? message;

  /// Worth trying again later in the same session (a single slow or lost call); the rest stop natural reading
  /// until Cook mode is opened again.
  bool get passing => reason == 'offline' || reason == 'tooLong';
}

typedef SpeakCall = Future<SpeakResult> Function(String text, String voice, String recipeKey);

/// Plays one MP3 file to the end (or until [stop]).
abstract class AudioOut {
  Future<void> play(File file);
  Future<void> stop();
}

/// The server's text rule (functions/lib/speak.js cleanText): single spaces, trimmed. Same text = same audio.
String speakableText(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Pieces of at most [max] characters, cut at sentence ends where it can (then at spaces).
List<String> speakPieces(String text, {int max = 800}) {
  final String t = speakableText(text);
  if (t.isEmpty) return const <String>[];
  if (t.length <= max) return <String>[t];
  final List<String> out = <String>[];
  String rest = t;
  while (rest.length > max) {
    final String head = rest.substring(0, max);
    int cut = head.lastIndexOf(RegExp(r'[.!?;:]\s'));
    if (cut < max ~/ 3) cut = head.lastIndexOf(' ');
    if (cut < 1) cut = max - 1;
    out.add(rest.substring(0, cut + 1).trim());
    rest = rest.substring(cut + 1).trim();
  }
  if (rest.isNotEmpty) out.add(rest);
  return out;
}

/// The phone's own key for a recipe (what the server sees instead of the recipe id).
String recipeKeyOf(String recipeId) => sha256.convert(utf8.encode('coquina-voice\n$recipeId')).toString().substring(0, 32);

String _fileKey(String voice, String text) => sha256.convert(utf8.encode('$voice\n$text')).toString();

class NaturalVoice {
  NaturalVoice({required this.call, required this.audio, required this.cacheDir, this.timeout = const Duration(seconds: 12)});

  final SpeakCall call;
  final AudioOut audio;

  /// Null = no copies kept on the phone (every line asks the server).
  final Directory? cacheDir;
  final Duration timeout;

  /// The last reason natural reading stopped for this Cook mode visit, said once on screen.
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);
  bool _stopped = false;
  int _gen = 0;

  /// Lets natural reading start again (a new Cook mode visit).
  void reset() {
    _stopped = false;
    notice.value = null;
  }

  bool get stoppedForNow => _stopped;

  File? _cached(String voice, String text) {
    final Directory? d = cacheDir;
    return d == null ? null : File('${d.path}${Platform.pathSeparator}tts_${_fileKey(voice, text)}.mp3');
  }

  /// Reads [text] in [voice]. True when it was read naturally to the end (or stopped); false = the caller reads it
  /// with the phone's voice instead.
  Future<bool> speak(String text, String voice, String recipeKey) async {
    if (_stopped || !isNaturalVoice(voice)) return false;
    final int gen = ++_gen;
    final List<String> pieces = speakPieces(text);
    if (pieces.isEmpty) return true;
    final List<File> files = <File>[];
    for (final String piece in pieces) {
      final File? f = await _fetch(piece, voice, recipeKey);
      if (gen != _gen) return true; // stopped meanwhile
      if (f == null) {
        // Nothing has been said yet when the first piece fails: the phone voice reads it all.
        if (files.isEmpty) return false;
        break;
      }
      files.add(f);
    }
    for (final File f in files) {
      if (gen != _gen) return true;
      try {
        await audio.play(f);
      } on Object {
        return files.first == f ? false : true;
      }
    }
    return true;
  }

  Future<File?> _fetch(String text, String voice, String recipeKey) async {
    final File? copy = _cached(voice, text);
    try {
      if (copy != null && await copy.exists() && await copy.length() > 0) return copy;
    } on Object {
      // can't read the copy: ask the server
    }
    SpeakResult r;
    try {
      r = await call(text, voice, recipeKey).timeout(timeout);
    } on Object {
      r = const SpeakRefused('offline');
    }
    switch (r) {
      case SpeakAudio(:final Uint8List bytes):
        if (bytes.isEmpty) return null;
        final File out = copy ?? File('${Directory.systemTemp.path}${Platform.pathSeparator}coquina_tts_${_fileKey(voice, text)}.mp3');
        try {
          await out.parent.create(recursive: true);
          await out.writeAsBytes(bytes, flush: true);
          return out;
        } on Object {
          return null;
        }
      case SpeakRefused():
        if (!r.passing) {
          _stopped = true;
          notice.value = r.message ?? "Natural voice isn't available right now. The phone's own voice reads instead.";
        }
        return null;
    }
  }

  Future<void> stop() async {
    _gen++;
    try {
      await audio.stop();
    } on Object {
      // nothing playing
    }
  }

  /// Settings > Delete data on this phone, or a voice change: the copies go.
  Future<void> clearCopies() async {
    final Directory? d = cacheDir;
    if (d == null) return;
    try {
      await for (final FileSystemEntity e in d.list()) {
        if (e is File && e.uri.pathSegments.last.startsWith('tts_')) await e.delete();
      }
    } on Object {
      // already gone
    }
  }
}

/// Maps the callable's answer. [invoke] is FirebaseAiCallable.call (or a test's closure); it throws on transport and
/// server errors, which become a refusal here.
SpeakCall callableSpeak(Future<Object?> Function(String name, Map<String, Object?>? data, int timeoutSeconds) invoke,
        {String Function(Object error)? reasonOf}) =>
    (String text, String voice, String recipeKey) async {
      Object? res;
      try {
        res = await invoke('speak', <String, Object?>{'text': text, 'voice': voice, 'recipeKey': recipeKey}, 30);
      } on Object catch (e) {
        return SpeakRefused(reasonOf?.call(e) ?? 'offline');
      }
      if (res is! Map) return const SpeakRefused('down');
      if (res['ok'] == true && res['audio'] is String) {
        try {
          return SpeakAudio(base64Decode(res['audio']! as String), counted: res['counted'] == true);
        } on Object {
          return const SpeakRefused('down');
        }
      }
      return SpeakRefused(res['reason'] is String ? res['reason']! as String : 'down',
          res['message'] is String ? res['message']! as String : null);
    };
