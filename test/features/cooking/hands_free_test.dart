// Todd's change (1.0.6): hands-free Cook mode ("next step", "step 3", "read step 2").
import 'dart:io';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/cooking/voice.dart';
import 'package:coquina/features/cooking/voice_pack.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const Recipe _r = Recipe('r', 'Three Steps', steps: <Step>[Step('Chop the onion.'), Step('Fry it.'), Step('Serve.')]);

Future<FakeVoiceIO> _open(WidgetTester tester, FakeVoiceIO voice) async {
  phone(tester);
  final CloudServices c = await testCloud(tester);
  await tester.runAsync(() => c.data.recipes.save(_r));
  await pumpApp(tester, c,
      start: Routes.cooking('r'), overrides: <Override>[voiceIOProvider.overrideWithValue(voice)]);
  await waitForText(tester, 'Chop the onion.');
  return voice;
}

void main() {
  testScreen('step 3, back, next and read step 1 work by voice', (WidgetTester tester) async {
    final FakeVoiceIO v = FakeVoiceIO();
    await _open(tester, v);
    v.heard.addAll(<List<String>>[
      <String>['step three'],
    ]);
    await tester.tap(find.bySemanticsLabel('Hands-free: control by voice'));
    await waitForText(tester, 'Step 3 of 3', substring: true);
    v.heard.add(<String>['go back']);
    await waitForText(tester, 'Step 2 of 3', substring: true);
    v.heard.add(<String>['next step']);
    await waitForText(tester, 'Step 3 of 3', substring: true);
    v.heard.add(<String>['read step one']);
    await waitUntil(tester, () => v.said.isNotEmpty, what: 'read aloud');
    expect(v.said.single, 'Step 1. Chop the onion.');
    await waitForText(tester, 'Step 1 of 3', substring: true);
    await tester.tap(find.bySemanticsLabel('Stop hands-free'));
    await tester.pump();
    expect(find.bySemanticsLabel('Hands-free: control by voice'), findsOneWidget);
  });

  testScreen('a phone that cannot listen says so', (WidgetTester tester) async {
    await _open(tester, FakeVoiceIO(listens: false));
    await tester.tap(find.bySemanticsLabel('Hands-free: control by voice'));
    await waitForText(tester, "Hands-free isn't available on this phone");
  });

  // Todd's change (1.0.22): a phone with no recognizer is told why and offered the offline voice pack.
  testScreen('no recognizer offers the voice pack, with its size', (WidgetTester tester) async {
    final Directory tmp = Directory.systemTemp.createTempSync('hands_free_pack_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    phone(tester);
    final CloudServices c = await testCloud(tester);
    await tester.runAsync(() => c.data.recipes.save(_r));
    await pumpApp(tester, c, start: Routes.cooking('r'), overrides: <Override>[
      voiceIOProvider.overrideWithValue(FakeVoiceIO(listens: false, offline: true)),
      voicePackProvider.overrideWithValue(VoicePack(dir: Directory('${tmp.path}/voice-pack'))),
    ]);
    await waitForText(tester, 'Chop the onion.');
    await tester.tap(find.bySemanticsLabel('Hands-free: control by voice'));
    await waitForText(tester, "Hands-free isn't available on this phone");
    expect(find.textContaining('no speech recognizer'), findsOneWidget);
    expect(find.text('Download (40 MB)'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pump();
    expect(find.bySemanticsLabel('Stop hands-free'), findsNothing);
  });

  testScreen('no microphone permission says so and stays off', (WidgetTester tester) async {
    await _open(tester, FakeVoiceIO(mic: false));
    await tester.tap(find.bySemanticsLabel('Hands-free: control by voice'));
    await waitForText(tester, 'needs the microphone', substring: true);
    expect(find.bySemanticsLabel('Stop hands-free'), findsNothing);
  });
}
