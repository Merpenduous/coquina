// Todd's change (1.0.22): "hands free stopped, the phone couldn't listen" (Pixel 9 on GrapheneOS). The listening loop
// keeps going through timeouts and failures, pauses while reading aloud, stops only for no recognizer or no microphone,
// and uses the offline voice pack where the phone has no recognizer.
import 'dart:async';
import 'dart:io';

import 'package:coquina/domain/cooking/voice_commands.dart';
import 'package:coquina/features/cooking/hands_free.dart';
import 'package:coquina/features/cooking/voice.dart';
import 'package:coquina/features/cooking/voice_pack.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Run {
  _Run(FakeVoiceIO v, {VoicePack? pack}) {
    hands = HandsFree(v, pack: pack, wait: (Duration d) async {
      waits.add(d);
      await Future<void>.delayed(Duration.zero);
    });
  }

  late final HandsFree hands;
  final List<Duration> waits = <Duration>[];
  final List<VoiceCommand> commands = <VoiceCommand>[];
  final List<HandsFreeTrouble> stopped = <HandsFreeTrouble>[];

  Future<HandsFreeTrouble?> start() => hands.start(
        onCommand: (VoiceCommand c) async => commands.add(c),
        onStopped: stopped.add,
      );

  List<Duration> get backoffs => waits.where((Duration d) => d != HandsFree.afterNothing).toList();
}

Future<void> until(bool Function() ok, {String what = 'condition'}) async {
  final Stopwatch w = Stopwatch()..start();
  while (!ok()) {
    if (w.elapsed > const Duration(seconds: 5)) fail('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

int listens(FakeVoiceIO v) => v.log.where((String s) => s.startsWith('listen')).length;

const Duration ms300 = Duration(milliseconds: 300);

/// A voice pack folder with the model already in it (as after a download).
VoicePack readyPack(Directory tmp) {
  final VoicePack pack = VoicePack(dir: Directory(p.join(tmp.path, 'voice-pack')));
  Directory(p.join(pack.dir.path, 'model')).createSync(recursive: true);
  File(p.join(pack.dir.path, 'model', '.coquina-ready')).writeAsStringSync('x');
  return VoicePack(dir: pack.dir);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('hands_free_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('keeps listening through timeouts and no-match, then hears a command', () async {
    final FakeVoiceIO v = FakeVoiceIO();
    v.heard.addAll(<List<String>>[<String>[], <String>[], <String>['what was that'], <String>['next step']]);
    final _Run r = _Run(v);
    expect(await r.start(), isNull);
    await until(() => r.commands.isNotEmpty, what: 'a command');
    expect(r.commands.single, isA<VoiceNext>());
    expect(r.hands.on, isTrue);
    expect(r.stopped, isEmpty);
    expect(r.waits.where((Duration d) => d == HandsFree.afterNothing).length, 3);
    await r.hands.stop();
  });

  test('a failing recognizer is retried with a growing pause, and the run carries on', () async {
    final FakeVoiceIO v = FakeVoiceIO();
    v.fails.addAll(const <VoiceProblem>[VoiceProblem('speech'), VoiceProblem('busy'), VoiceProblem('speech')]);
    v.heard.add(<String>['go back']);
    final _Run r = _Run(v);
    await r.start();
    await until(() => r.commands.isNotEmpty, what: 'a command');
    expect(r.backoffs, const <Duration>[ms300, Duration(milliseconds: 600), Duration(milliseconds: 1200)]);
    expect(r.commands.single, isA<VoiceBack>());
    expect(r.hands.on, isTrue);
    // A success resets the count.
    v.fails.add(const VoiceProblem('speech'));
    await until(() => r.backoffs.length == 4, what: 'the next backoff');
    expect(r.backoffs.last, ms300);
    await r.hands.stop();
  });

  test('gives up only after many failures in a row, capped pauses, and says why', () async {
    final FakeVoiceIO v = FakeVoiceIO();
    v.fails.addAll(List<VoiceProblem>.filled(HandsFree.maxFailures + 1, const VoiceProblem('speech')));
    final _Run r = _Run(v);
    await r.start();
    await until(() => r.stopped.isNotEmpty, what: 'stopped');
    expect(r.stopped.single, HandsFreeTrouble.keepsFailing);
    expect(r.hands.on, isFalse);
    expect(r.backoffs, const <Duration>[
      ms300, Duration(milliseconds: 600), Duration(milliseconds: 1200), Duration(milliseconds: 2400), //
      Duration(seconds: 4), Duration(seconds: 4), Duration(seconds: 4), Duration(seconds: 4),
    ]);
    expect(listens(v), HandsFree.maxFailures + 1);
  });

  test('listening pauses while a step is read aloud, and resumes after', () async {
    final FakeVoiceIO v = FakeVoiceIO();
    final _Run r = _Run(v);
    await r.start();
    await until(() => listens(v) >= 1, what: 'listening');
    final Completer<void> hold = v.holdSpeech = Completer<void>();
    final Future<void> said = r.hands.say('Step 1. Chop the onion.');
    await until(() => v.log.contains('speak'), what: 'speaking');
    // It stopped listening before it spoke.
    expect(v.log.lastIndexOf('stop'), lessThan(v.log.indexOf('speak')));
    final int before = listens(v);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(listens(v), before, reason: 'no listening while it talks');
    hold.complete();
    await said;
    await until(() => listens(v) > before, what: 'listening again');
    expect(v.log.indexOf('spoken'), lessThan(v.log.lastIndexOf('listen')));
    expect(r.hands.on, isTrue);
    await r.hands.stop();
  });

  test('no recognizer: does not start, and stops if it goes away', () async {
    final _Run off = _Run(FakeVoiceIO(listens: false));
    expect(await off.start(), HandsFreeTrouble.noRecognizer);
    expect(off.hands.on, isFalse);

    final FakeVoiceIO v = FakeVoiceIO();
    v.fails.add(const VoiceProblem('unavailable'));
    final _Run r = _Run(v);
    await r.start();
    await until(() => r.stopped.isNotEmpty, what: 'stopped');
    expect(r.stopped.single, HandsFreeTrouble.noRecognizer);
    expect(r.backoffs, isEmpty);
  });

  test('a recognizer that never gets ready counts as none', () async {
    final FakeVoiceIO v = FakeVoiceIO();
    v.fails.addAll(const <VoiceProblem>[VoiceProblem('nostart'), VoiceProblem('nostart')]);
    final _Run r = _Run(v);
    await r.start();
    await until(() => r.stopped.isNotEmpty, what: 'stopped');
    expect(r.stopped.single, HandsFreeTrouble.noRecognizer);
    expect(listens(v), 2);
  });

  test('microphone refused: does not start; taken away: stops', () async {
    final _Run off = _Run(FakeVoiceIO(mic: false));
    expect(await off.start(), HandsFreeTrouble.mic);
    expect(off.hands.on, isFalse);

    final FakeVoiceIO v = FakeVoiceIO();
    v.fails.add(const VoiceProblem('mic'));
    final _Run r = _Run(v);
    await r.start();
    await until(() => r.stopped.isNotEmpty, what: 'stopped');
    expect(r.stopped.single, HandsFreeTrouble.mic);
  });

  test('no recognizer but the voice pack is in: the offline engine listens for the commands', () async {
    final VoicePack pack = readyPack(tmp);
    final FakeVoiceIO v = FakeVoiceIO(listens: false, offline: true);
    v.heard.add(<String>['step three']);
    final _Run r = _Run(v, pack: pack);
    expect(await r.start(), isNull);
    expect(r.hands.engine, HandsFreeEngine.offline);
    await until(() => r.commands.isNotEmpty, what: 'a command');
    expect(r.commands.single, const VoiceGoTo(3));
    expect(v.log.first, 'listen offline');
    expect(v.lastOffline!.modelDir, pack.modelDir);
    expect(v.lastOffline!.phrases, containsAll(<String>['next step', 'read step two', 'repeat']));
    await r.hands.stop();
  });

  test('a recognizer that never starts gives way to the voice pack', () async {
    final FakeVoiceIO v = FakeVoiceIO(offline: true);
    v.fails.addAll(const <VoiceProblem>[VoiceProblem('nostart'), VoiceProblem('nostart')]);
    v.heard.add(<String>['next']);
    final _Run r = _Run(v, pack: readyPack(tmp));
    await r.start();
    expect(r.hands.engine, HandsFreeEngine.system);
    await until(() => r.commands.isNotEmpty, what: 'a command');
    expect(r.hands.engine, HandsFreeEngine.offline);
    expect(v.log.take(3), <String>['listen', 'listen', 'listen offline']);
    expect(r.stopped, isEmpty);
    await r.hands.stop();
  });

  test('an unreadable voice pack stops with its own message', () async {
    final FakeVoiceIO v = FakeVoiceIO(listens: false, offline: true);
    v.fails.add(const VoiceProblem('offline'));
    final _Run r = _Run(v, pack: readyPack(tmp));
    await r.start();
    await until(() => r.stopped.isNotEmpty, what: 'stopped');
    expect(r.stopped.single, HandsFreeTrouble.packBroken);
  });

  test('the voice pack is offered only where it would run and is not in yet', () async {
    final VoicePack missing = VoicePack(dir: Directory(p.join(tmp.path, 'none')));
    expect(await HandsFree(FakeVoiceIO(offline: true), pack: missing).packOffered(), isTrue);
    expect(await HandsFree(FakeVoiceIO(), pack: missing).packOffered(), isFalse); // iPhone: no offline engine
    expect(await HandsFree(FakeVoiceIO(offline: true)).packOffered(), isFalse);
    expect(await HandsFree(FakeVoiceIO(offline: true), pack: readyPack(tmp)).packOffered(), isFalse);
  });

  test('the messages say why and how to fix it', () {
    final HandsFreeMessage none = handsFreeMessage(HandsFreeTrouble.noRecognizer, packOffered: true);
    expect(none.title, "Hands-free isn't available on this phone");
    expect(none.body, contains('no speech recognizer'));
    expect(none.body, contains('Install one'));
    expect(none.body, contains('40 MB'));
    expect(none.body, contains('Wi-Fi recommended'));
    expect(none.offerPack, isTrue);
    expect(handsFreeMessage(HandsFreeTrouble.noRecognizer, packOffered: false).body, isNot(contains('voice pack')));
    final HandsFreeMessage mic = handsFreeMessage(HandsFreeTrouble.mic, packOffered: true);
    expect(mic.title, contains('needs the microphone'));
    expect(mic.body, contains('Permissions > Microphone'));
    expect(mic.offerPack, isFalse);
    expect(handsFreeMessage(HandsFreeTrouble.mic, packOffered: false, iPhone: true).body, contains('Speech Recognition'));
    expect(handsFreeMessage(HandsFreeTrouble.keepsFailing, packOffered: false).body, contains('try again'));
  });
}
