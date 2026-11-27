// Todd's change (1.0.22): the offline voice pack's download flow, on a fake download (nothing leaves the PC).
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:coquina/features/cooking/voice_pack.dart';
import 'package:coquina/features/cooking/voice_pack_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A tiny zip shaped like vosk-model-small-en-us-0.15.zip.
List<int> modelZip({bool real = true}) {
  final Archive a = Archive()
    ..addFile(ArchiveFile.string('vosk-model-small-en-us-0.15/conf/model.conf', '--min-active=200\n'))
    ..addFile(ArchiveFile.string('vosk-model-small-en-us-0.15/README', 'small model\n'));
  if (real) a.addFile(ArchiveFile.string('vosk-model-small-en-us-0.15/am/final.mdl', 'model'));
  return ZipEncoder().encodeBytes(a);
}

/// Writes [bytes] in two halves, reporting each.
VoicePackDownload fakeDownload(List<int> bytes, {List<Uri>? asked}) => (Uri url, File to, progress) async {
      asked?.add(url);
      final int half = bytes.length ~/ 2;
      await to.writeAsBytes(bytes.sublist(0, half));
      progress(half, bytes.length);
      await to.writeAsBytes(bytes.sublist(half), mode: FileMode.append);
      progress(bytes.length, bytes.length);
    };

void main() {
  late Directory tmp;
  late Directory dir;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('voice_pack_');
    dir = Directory(p.join(tmp.path, 'no_backup', 'voice-pack'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('download: missing, downloading with progress, setting up, ready; kept on the phone; removable', () async {
    final List<Uri> asked = <Uri>[];
    final VoicePack pack = VoicePack(dir: dir, download: fakeDownload(modelZip(), asked: asked));
    expect(pack.state.value, isA<VoicePackMissing>());
    expect(pack.modelDir, isNull);
    final List<VoicePackState> seen = <VoicePackState>[];
    pack.state.addListener(() => seen.add(pack.state.value));

    expect(await pack.download(), isTrue);
    expect(asked.single.toString(), 'https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip');
    expect(seen.first, isA<VoicePackDownloading>());
    final List<VoicePackDownloading> progress = seen.whereType<VoicePackDownloading>().toList();
    expect(progress.last.received, progress.last.total);
    expect(progress.length, 3); // 0, half, all
    expect(seen[seen.length - 2], isA<VoicePackUnpacking>());
    expect(seen.last, isA<VoicePackReady>());
    expect(File(p.join(pack.modelDir!, 'am', 'final.mdl')).existsSync(), isTrue);
    expect(File(p.join(dir.path, 'download.zip')).existsSync(), isFalse, reason: 'the zip is not kept');

    // Still there next time the app starts.
    expect(VoicePack(dir: dir).state.value, isA<VoicePackReady>());

    await pack.remove();
    expect(pack.state.value, isA<VoicePackMissing>());
    expect(dir.existsSync(), isFalse);
  });

  test('two taps download once', () async {
    final List<Uri> asked = <Uri>[];
    final VoicePack pack = VoicePack(dir: dir, download: fakeDownload(modelZip(), asked: asked));
    final List<bool> both = await Future.wait(<Future<bool>>[pack.download(), pack.download()]);
    expect(both, <bool>[true, true]);
    expect(asked, hasLength(1));
  });

  test('no connection: failed, says so, nothing half-installed', () async {
    final VoicePack pack = VoicePack(
      dir: dir,
      download: (Uri url, File to, progress) async {
        await to.writeAsBytes(<int>[1, 2, 3]);
        throw const SocketException('offline');
      },
    );
    expect(await pack.download(), isFalse);
    final VoicePackState s = pack.state.value;
    expect(s, isA<VoicePackFailed>());
    expect((s as VoicePackFailed).message, contains("Couldn't download"));
    expect(pack.modelDir, isNull);
    expect(File(p.join(dir.path, 'download.zip')).existsSync(), isFalse);
  });

  test('a zip that is not a voice pack is refused', () async {
    final VoicePack pack = VoicePack(dir: dir, download: fakeDownload(modelZip(real: false)));
    expect(await pack.download(), isFalse);
    expect(pack.state.value, isA<VoicePackFailed>());
    expect(pack.modelDir, isNull);
  });

  test('the folder is no_backup (Auto Backup must not copy 40 MB)', () {
    final Directory files = Directory(p.join(tmp.path, 'files'));
    expect(VoicePack.dirIn(files).path, p.join(tmp.path, 'no_backup', 'voice-pack'));
  });

  test('Settings lines: size and Wi-Fi first, then progress', () {
    expect(voicePackLine(const VoicePackMissing()), allOf(contains('40 MB'), contains('Wi-Fi recommended')));
    expect(voicePackLine(const VoicePackDownloading(12 * 1024 * 1024, 40 * 1024 * 1024)), 'Downloading: 12 of 40 MB.');
    expect(voicePackLine(const VoicePackReady()), contains('On this phone'));
  });
}
