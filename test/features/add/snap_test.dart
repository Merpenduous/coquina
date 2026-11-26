// Todd's change (1.0.10): Snap a recipe (handwritten card / cookbook page).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/snap/snap.dart';
import 'package:coquina/features/add/snap/snap_photos.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/fakes.dart';
import '../support/harness.dart';

const String cleanPage = 'Lemon Bars\nServes 12\nIngredients\n1 cup flour\n1/2 cup butter\n2 eggs\n1 cup sugar\n'
    'Instructions\nHeat the oven to 350F.\nPress the crust into the pan and bake 20 minutes.';

class _ScriptedAi implements AiGateway {
  _ScriptedAi(this.answer);

  final AiResult answer;
  final List<(AiKind, String)> asked = <(AiKind, String)>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add((kind, payload));
    return answer;
  }

  @override
  Future<AiQuota?> remaining() async => null;
}

const String handAnswer = '{"kind":"scan","title":"Gran\'s Pie","servings":"8","ingredients":'
    '[{"text":"2 cups flour","unsure":false},{"text":"1 cup lard","unsure":true}],'
    '"steps":[{"text":"Bake 40 minutes.","unsure":false}],"notes":"Best warm.","unclear":["the oven temperature"]}';

String _photo() {
  final Directory d = Directory.systemTemp.createTempSync('snap');
  addTearDown(() => d.deleteSync(recursive: true));
  final File f = File('${d.path}${Platform.pathSeparator}card.jpg')
    ..writeAsBytesSync(img.encodeJpg(img.Image(width: 300, height: 200)));
  return f.path;
}

Future<(CloudServices, FakePlatformActions)> _open(WidgetTester tester, String mode, AiGateway ai, TextReader reader) async {
  phone(tester, height: 1000);
  final FakePlatformActions platform = FakePlatformActions(photo: _photo());
  final CloudServices c = await testCloud(tester, aiGateway: ai);
  await pumpApp(tester, c,
      start: Routes.snap(mode), platform: platform, overrides: <Override>[textReaderProvider.overrideWithValue(reader)]);
  await waitForText(tester, 'Read it');
  return (c, platform);
}

Future<void> _addAndRead(WidgetTester tester) async {
  await tester.tap(find.text('From photos'));
  await tester.pump();
  await waitUntil(tester, () => find.bySemanticsLabel('Turn photo 1').evaluate().isNotEmpty, what: 'photo added');
  await tester.tap(find.text('Read it'));
}

void main() {
  group('SnapText', () {
    test('clean printed text is laid out on the phone', () {
      final SnapResult? r = SnapText.local(cleanPage);
      expect(r, isNotNull);
      expect(r!.local, isTrue);
      expect(r.draft.title, 'Lemon Bars');
      expect(r.draft.ingredients, hasLength(4));
      expect(r.draft.steps, isNotEmpty);
    });

    test('messy or thin text is left to advanced features', () {
      expect(SnapText.local('L3m0n ~~ b@rs\n%%% ^^ !!\n1 c fl#ur\n\$\$ 2 eg'), isNull);
      expect(SnapText.local('Lemon Bars\n1 cup flour'), isNull);
      expect(SnapText.local(''), isNull);
    });

    test('an answer keeps every amount as written, marks unsure lines and names what to check', () {
      final SnapResult r = SnapText.fromAnswer(handAnswer);
      expect(r.draft.title, "Gran's Pie");
      expect(r.draft.servings, 8);
      expect(r.draft.ingredients, <String>['2 cups flour', '1 cup lard [?]']);
      expect(r.unsure, 1);
      expect(r.notes, contains('Best warm.'));
      expect(r.notes, contains('Check: the oven temperature; the line marked [?].'));
      expect(() => SnapText.fromAnswer('[]'), throwsFormatException);
    });

    test('the payload carries mode, text and photos', () {
      final Map<String, Object?> p = jsonDecode(SnapText.payload(SnapMode.handwritten, 'hi', <String>['QUJD']))
          as Map<String, Object?>;
      expect(p['mode'], 'handwritten');
      expect((p['images']! as List<Object?>).single, <String, Object?>{'mediaType': 'image/jpeg', 'data': 'QUJD'});
    });

    test('photos are turned and cropped before reading', () {
      final List<int> jpg = img.encodeJpg(img.Image(width: 400, height: 200));
      final img.Image out = img.decodeJpg(prepareJpeg(Uint8List.fromList(jpg), 1, const <double>[0, 0, 0.5, 1], 2000, 90)!)!;
      expect(out.width, 100); // turned to 200 x 400, then the left half
      expect(out.height, 400);
    });
  });

  testScreen('a handwritten card goes to advanced features with the photo, then to the check screen', (WidgetTester tester) async {
    final _ScriptedAi ai = _ScriptedAi(const AiResultOk(handAnswer, 10));
    await _open(tester, 'handwritten', ai, FakeTextReader('Grans pie'));
    await _addAndRead(tester);
    await waitForText(tester, "Gran's Pie", substring: true);
    expect(ai.asked.single.$1, AiKind.scan);
    final Map<String, Object?> sent = jsonDecode(ai.asked.single.$2) as Map<String, Object?>;
    expect((sent['images']! as List<Object?>), hasLength(1));
  });

  testScreen('a clean cookbook page is laid out on the phone: no advanced feature used', (WidgetTester tester) async {
    final _ScriptedAi ai = _ScriptedAi(const AiResultOk(handAnswer, 10));
    await _open(tester, 'cookbook', ai, FakeTextReader(cleanPage));
    await _addAndRead(tester);
    await waitForText(tester, 'Lemon Bars', substring: true);
    expect(ai.asked, isEmpty);
  });

  testScreen('a messy cookbook page sends only the text it read', (WidgetTester tester) async {
    final _ScriptedAi ai = _ScriptedAi(const AiResultOk(handAnswer, 10));
    await _open(tester, 'cookbook', ai, FakeTextReader('L3m0n ~~ b@rs\n%%% ^^ !!\n1 c fl#ur\n\$\$ 2 eg'));
    await _addAndRead(tester);
    await waitForText(tester, "Gran's Pie", substring: true);
    final Map<String, Object?> sent = jsonDecode(ai.asked.single.$2) as Map<String, Object?>;
    expect(sent['images'], isEmpty);
    expect(sent['text'], contains('fl#ur'));
  });

  testScreen('at the limit it says so and stays', (WidgetTester tester) async {
    final _ScriptedAi ai = _ScriptedAi(const AiResultLimitReached('You have used all 15 advanced feature uses.', null));
    await _open(tester, 'handwritten', ai, FakeTextReader(''));
    await _addAndRead(tester);
    await waitForText(tester, 'You have used all 15 advanced feature uses.');
    expect(shown('Read it'), isTrue);
  });
}
