// Todd's change (1.0.11): an unknown file format is learned once with advanced features, then read on the phone.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/importfile/learned_formats.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const String ckb = '{"cookbookPro": 3, "recipeList": ['
    '{"name": "Tomato Soup", "items": ["4 tomatoes", "1 onion", "2 cups stock"], "method": "Chop.\\nSimmer."},'
    '{"name": "Pancakes", "items": ["1 cup flour", "1 egg"], "method": "Mix.\\nFry."}'
    ']}';

final String mapping = jsonEncode(<String, Object?>{
  'kind': 'learnformat',
  'formatName': 'Cookbook Pro',
  'container': 'json',
  'extensions': <String>['ckb'],
  'mustContain': <String>['"cookbookPro"', '"recipeList"'],
  'recordsPath': 'recipeList',
  'delimiter': '',
  'recordStart': '',
  'ingredientsHeading': '',
  'stepsHeading': '',
  'fields': <String, String>{
    'title': 'name', 'ingredients': 'items', 'steps': 'method', 'servings': '', 'totalMinutes': '', 'tags': '',
    'photo': '', 'sourceUrl': '',
  },
  'ingredientSplit': '',
  'stepSplit': r'\n',
  'recipes': <Object?>[
    <String, Object?>{'title': 'Tomato Soup', 'ingredients': <String>['4 tomatoes', '1 onion', '2 cups stock'], 'steps': <String>['Chop.']},
    <String, Object?>{'title': 'Pancakes', 'ingredients': <String>['1 cup flour', '1 egg'], 'steps': <String>['Mix.']},
  ],
});

class _Ai implements AiGateway {
  _Ai(this.answer);

  final String answer;
  final List<AiKind> asked = <AiKind>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add(kind);
    return AiResultOk(answer, 9);
  }

  @override
  Future<AiQuota?> remaining() async => null;
}

Future<(_Ai, InMemoryLearnedFormatsRemote)> _open(WidgetTester tester, String answer, {InMemoryLearnedFormatsRemote? remote}) async {
  phone(tester, height: 1100);
  final Directory dir = Directory.systemTemp.createTempSync('learn');
  addTearDown(() => dir.deleteSync(recursive: true));
  final File f = File('${dir.path}${Platform.pathSeparator}box.ckb')..writeAsStringSync(ckb);
  final _Ai ai = _Ai(answer);
  final InMemoryLearnedFormatsRemote r = remote ?? InMemoryLearnedFormatsRemote();
  final CloudServices c = await testCloud(tester, aiGateway: ai, cacheDir: dir);
  await pumpApp(tester, c,
      start: Routes.importFile(Uri.file(f.path).toString()),
      filesDir: dir,
      cacheDir: dir,
      overrides: <Override>[learnedFormatBookProvider.overrideWithValue(LearnedFormatBook(remote: r))]);
  return (ai, r);
}

void main() {
  testScreen('learned once: the mapping is checked, kept for everyone, and the file is read', (WidgetTester tester) async {
    final (_Ai ai, InMemoryLearnedFormatsRemote remote) = await _open(tester, mapping);
    await waitForText(tester, 'Learn this layout');
    await tester.tap(find.text('Learn this layout'));
    await waitForText(tester, 'Recognized as Cookbook Pro (learned), 2 recipes', substring: true);
    expect(ai.asked, <AiKind>[AiKind.learnFormat]);
    expect(remote.saved.single.formatName, 'Cookbook Pro');
  });

  testScreen('next time the learned format reads it with no advanced feature', (WidgetTester tester) async {
    final InMemoryLearnedFormatsRemote remote = InMemoryLearnedFormatsRemote();
    final (_Ai first, _) = await _open(tester, mapping, remote: remote);
    await waitForText(tester, 'Learn this layout');
    await tester.tap(find.text('Learn this layout'));
    await waitForText(tester, '(learned)', substring: true);
    expect(first.asked, hasLength(1));
    // Another phone: only the shared list.
    final (_Ai second, _) = await _open(tester, mapping, remote: remote);
    await waitForText(tester, 'Recognized as Cookbook Pro (learned), 2 recipes', substring: true);
    expect(second.asked, isEmpty);
  });

  testScreen('a mapping that does not read what advanced features found is not kept', (WidgetTester tester) async {
    final Map<String, Object?> bad = jsonDecode(mapping) as Map<String, Object?>;
    bad['recordsPath'] = 'nothing.here';
    final (_, InMemoryLearnedFormatsRemote remote) = await _open(tester, jsonEncode(bad));
    await waitForText(tester, 'Learn this layout');
    await tester.tap(find.text('Learn this layout'));
    await waitForText(tester, "Couldn't work out this file's layout", substring: true);
    expect(remote.saved, isEmpty);
  });
}
