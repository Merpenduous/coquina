// Todd's change (1.0.39): natural voices in Cook mode (services/voice/natural_voice.dart, cooking/natural_voice_io.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/features/cooking/natural_voice_io.dart';
import 'package:coquina/features/cooking/voice.dart';
import 'package:coquina/services/voice/natural_voice.dart';
import 'package:flutter_test/flutter_test.dart';

class _Out implements AudioOut {
  final List<String> played = <String>[];

  @override
  Future<void> play(File file) async => played.add(await file.readAsString());

  @override
  Future<void> stop() async {}
}

const String _voice = 'en-US-Neural2-F';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('coquina_tts_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('long text is cut at sentence ends into pieces the server takes', () {
    final String step = List<String>.generate(40, (int i) => 'Stir the pot for a while number $i.').join(' ');
    final List<String> pieces = speakPieces(step);
    expect(pieces.length, greaterThan(1));
    expect(pieces.every((String p) => p.length <= 800), isTrue);
    expect(pieces.every((String p) => p.endsWith('.')), isTrue);
    expect(pieces.join(' '), speakableText(step));
    expect(speakPieces('  Boil \n water. '), <String>['Boil water.']);
    expect(speakPieces('   '), isEmpty);
  });

  test('a line is fetched once: the second read comes from the copy on the phone', () async {
    int calls = 0;
    final _Out out = _Out();
    final NaturalVoice v = NaturalVoice(
      call: (String text, String voice, String key) async {
        calls++;
        return SpeakAudio(Uint8List.fromList(utf8.encode('mp3:$text')));
      },
      audio: out,
      cacheDir: dir,
    );
    expect(await v.speak('Boil the water.', _voice, recipeKeyOf('r1')), isTrue);
    expect(await v.speak('Boil   the water. ', _voice, recipeKeyOf('r1')), isTrue);
    expect(calls, 1);
    expect(out.played, <String>['mp3:Boil the water.', 'mp3:Boil the water.']);
  });

  test('out of uses: says why once, stops asking, and the phone voice reads', () async {
    int calls = 0;
    final NaturalVoice v = NaturalVoice(
      call: (String t, String voice, String k) async {
        calls++;
        return const SpeakRefused('balance', 'No advanced feature uses left.');
      },
      audio: _Out(),
      cacheDir: dir,
    );
    expect(await v.speak('One.', _voice, 'k'), isFalse);
    expect(v.notice.value, 'No advanced feature uses left.');
    expect(await v.speak('Two.', _voice, 'k'), isFalse);
    expect(calls, 1, reason: 'no more asks this visit');
    v.reset();
    expect(v.stoppedForNow, isFalse);
  });

  test('a lost connection only skips that line; the next one tries again', () async {
    int calls = 0;
    final NaturalVoice v = NaturalVoice(
      call: (String t, String voice, String k) async {
        calls++;
        if (calls == 1) throw const SocketException('gone');
        return SpeakAudio(Uint8List.fromList(utf8.encode('ok')));
      },
      audio: _Out(),
      cacheDir: dir,
    );
    expect(await v.speak('One.', _voice, 'k'), isFalse);
    expect(v.notice.value, isNull);
    expect(await v.speak('Two.', _voice, 'k'), isTrue);
  });

  test('a slow server falls back instead of keeping the cook waiting', () async {
    final NaturalVoice v = NaturalVoice(
      call: (String t, String voice, String k) => Future<SpeakResult>.delayed(const Duration(seconds: 5), () => const SpeakRefused('down')),
      audio: _Out(),
      cacheDir: dir,
      timeout: const Duration(milliseconds: 20),
    );
    expect(await v.speak('One.', _voice, 'k'), isFalse);
  });

  test('an unknown voice never goes to the server', () async {
    final NaturalVoice v = NaturalVoice(
      call: (String t, String voice, String k) async => fail('asked'),
      audio: _Out(),
      cacheDir: dir,
    );
    expect(await v.speak('One.', 'en-US-Studio-O', 'k'), isFalse);
  });

  test('Cook mode: the natural voice reads when it can, the phone voice when it can not', () async {
    final FakeVoiceIO phone = FakeVoiceIO();
    bool refuse = false;
    final _Out out = _Out();
    final NaturalVoice natural = NaturalVoice(
      call: (String t, String voice, String k) async =>
          refuse ? const SpeakRefused('off', 'Off.') : SpeakAudio(Uint8List.fromList(utf8.encode('n:$t'))),
      audio: out,
      cacheDir: dir,
    );
    String? picked = _voice;
    final NaturalVoiceIO io = NaturalVoiceIO(phone, natural, voice: () => picked, recipeKey: 'k');
    await io.speak('Step one.');
    expect(out.played, <String>['n:Step one.']);
    expect(phone.said, isEmpty);
    refuse = true;
    await io.speak('Step two.');
    expect(phone.said, <String>['Step two.']);
    picked = null;
    await io.speak('Step three.');
    expect(phone.said, <String>['Step two.', 'Step three.']);
  });

  test('the callable answer is read: audio, a refusal with its words, a failed call', () async {
    final SpeakCall ok = callableSpeak((String n, Map<String, Object?>? d, int t) async =>
        <String, Object?>{'ok': true, 'audio': base64Encode(<int>[1, 2, 3]), 'counted': true});
    final SpeakResult a = await ok('x', _voice, 'k');
    expect(a, isA<SpeakAudio>());
    expect((a as SpeakAudio).bytes, <int>[1, 2, 3]);
    expect(a.counted, isTrue);

    final SpeakCall no = callableSpeak((String n, Map<String, Object?>? d, int t) async =>
        <String, Object?>{'ok': false, 'reason': 'daily', 'message': 'Enough for today.'});
    final SpeakResult b = await no('x', _voice, 'k');
    expect((b as SpeakRefused).reason, 'daily');
    expect(b.message, 'Enough for today.');
    expect(b.passing, isFalse);

    final SpeakCall gone = callableSpeak((String n, Map<String, Object?>? d, int t) async => throw StateError('x'),
        reasonOf: (Object e) => 'old');
    expect(((await gone('x', _voice, 'k')) as SpeakRefused).reason, 'old');
  });

  test('the recipe key is a hash: the recipe id never goes to the server', () {
    final String k = recipeKeyOf('recipe-123');
    expect(k, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(k.contains('123'), isFalse);
    expect(recipeKeyOf('recipe-123'), k);
  });
}
