// Todd's change (1.0.22): the offline voice pack, for hands-free on a phone with no speech recognizer (Todd's Pixel on
// GrapheneOS has none). Vosk's small English model (vosk-model-small-en-us-0.15, Apache-2.0, alphacephei.com), about
// 40 MB, downloaded only when the cook asks for it, unpacked into the app's no_backup folder (so Auto Backup never
// tries to copy it) and removable in Settings. Never bundled in the app. VoiceChannel.kt listens with it.
import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// What the voice pack is doing.
sealed class VoicePackState {
  const VoicePackState();
}

final class VoicePackMissing extends VoicePackState {
  const VoicePackMissing();
}

final class VoicePackDownloading extends VoicePackState {
  const VoicePackDownloading(this.received, this.total);
  final int received;

  /// Null while the size isn't known.
  final int? total;
}

final class VoicePackUnpacking extends VoicePackState {
  const VoicePackUnpacking();
}

final class VoicePackReady extends VoicePackState {
  const VoicePackReady();
}

final class VoicePackFailed extends VoicePackState {
  const VoicePackFailed(this.message);
  final String message;
}

/// Downloads [url] into [to], reporting bytes as they come. Throws on any failure.
typedef VoicePackDownload = Future<void> Function(Uri url, File to, void Function(int received, int? total) progress);

class VoicePack {
  VoicePack({required this.dir, VoicePackDownload? download}) : _download = download ?? httpVoicePackDownload {
    state.value = _installed ? const VoicePackReady() : const VoicePackMissing();
  }

  static final Uri url = Uri.parse('https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip');

  /// Said before the download (the zip is 41,205,931 bytes).
  static const String sizeLabel = '40 MB';

  /// `<no_backup>/voice-pack`.
  final Directory dir;
  final VoicePackDownload _download;
  final ValueNotifier<VoicePackState> state = ValueNotifier<VoicePackState>(const VoicePackMissing());
  Future<bool>? _running;

  /// The app's no_backup folder (a sibling of files/, as AppPaths.noBackupDir).
  static Directory dirIn(Directory filesDir) => Directory(p.join(filesDir.parent.path, 'no_backup', 'voice-pack'));

  Directory get _model => Directory(p.join(dir.path, 'model'));
  File get _ready => File(p.join(_model.path, '.coquina-ready'));
  bool get _installed => _ready.existsSync();

  /// The model's folder when it is installed, else null.
  String? get modelDir => _installed ? _model.path : null;

  /// Downloads and unpacks it (once; a second call joins the first). True when it is ready.
  Future<bool> download() => _running ??= _get().whenComplete(() => _running = null);

  Future<bool> _get() async {
    if (_installed) {
      state.value = const VoicePackReady();
      return true;
    }
    final File zip = File(p.join(dir.path, 'download.zip'));
    final Directory unpack = Directory(p.join(dir.path, 'unpack'));
    try {
      await dir.create(recursive: true);
      await _clear(unpack);
      state.value = const VoicePackDownloading(0, null);
      await _download(url, zip, (int got, int? total) => state.value = VoicePackDownloading(got, total));
      state.value = const VoicePackUnpacking();
      await extractFileToDisk(zip.path, unpack.path, throwOnError: true);
      final Directory? found = _findModel(unpack);
      if (found == null) throw const FormatException('not a voice pack');
      await _clear(_model);
      await found.rename(_model.path);
      await _ready.writeAsString('vosk-model-small-en-us-0.15\n');
      state.value = const VoicePackReady();
      return true;
    } on Object catch (e) {
      state.value = VoicePackFailed(e is SocketException || e is http.ClientException || e is HttpException
          ? "Couldn't download the voice pack. Check the connection and try again."
          : "Couldn't set up the voice pack. Try again.");
      await _clear(_model);
      return false;
    } finally {
      await _deleteQuietly(zip);
      await _clear(unpack);
    }
  }

  /// Removes it from the phone.
  Future<void> remove() async {
    await _running;
    await _clear(dir);
    state.value = const VoicePackMissing();
  }

  /// The folder holding Vosk's model files (am/final.mdl and conf/), at most two levels down.
  static Directory? _findModel(Directory root) {
    bool isModel(Directory d) =>
        File(p.join(d.path, 'am', 'final.mdl')).existsSync() && Directory(p.join(d.path, 'conf')).existsSync();
    if (isModel(root)) return root;
    for (final FileSystemEntity e in root.listSync()) {
      if (e is Directory && isModel(e)) return e;
    }
    return null;
  }

  static Future<void> _clear(Directory d) async {
    try {
      if (d.existsSync()) await d.delete(recursive: true);
    } on FileSystemException {
      // gone already, or busy: the next try clears it
    }
  }

  static Future<void> _deleteQuietly(File f) async {
    try {
      if (f.existsSync()) await f.delete();
    } on FileSystemException {
      // already gone
    }
  }
}

/// The real download: streamed to the file, so the 40 MB never sits in memory.
Future<void> httpVoicePackDownload(Uri url, File to, void Function(int received, int? total) progress) async {
  final http.Client client = http.Client();
  try {
    final http.StreamedResponse res = await client.send(http.Request('GET', url));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
    final IOSink sink = to.openWrite();
    int got = 0;
    try {
      await for (final List<int> chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        progress(got, res.contentLength);
      }
    } finally {
      await sink.close();
    }
    final int? want = res.contentLength;
    if (want != null && got != want) throw HttpException('short download', uri: url);
  } finally {
    client.close();
  }
}

/// "12 of 40 MB".
String voicePackProgress(VoicePackDownloading d) {
  String mb(int b) => (b / (1024 * 1024)).round().toString();
  final int? t = d.total;
  return t == null ? '${mb(d.received)} MB' : '${mb(d.received)} of ${mb(t)} MB';
}
