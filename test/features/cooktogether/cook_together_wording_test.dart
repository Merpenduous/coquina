// Twins of the Kotlin CookTogetherWordingTest (app/src/test/.../CookTogetherWordingTest.kt). Todd's wording rule: the
// app never says "class", "teacher" or "student" (the feature is Cook Together, the owner is the host, members are
// cooks), and never names Food School. Scans the Flutter app's Android string resources and every string literal in
// the Cook Together sources (the screens in lib/features/cooktogether, the repository in lib/services/cooktogether,
// the domain model in lib/domain/cooktogether). Plain test: reads the source tree (run from the project root, as
// `flutter test` does).
import 'dart:io';

import 'package:coquina/features/cooktogether/cook_together_parts.dart';
import 'package:flutter_test/flutter_test.dart';

final RegExp _forbidden = RegExp(r'\b(class(es)?|teachers?|students?|food\s*school(bg)?)\b', caseSensitive: false);

/// Dart string literals: '...' and "..." on one line (escapes kept), as Kotlin's `"(?:[^"\\\n]|\\.)*"`.
final RegExp _literal = RegExp('"' r'(?:[^"\\\n]|\\.)*' '"|' "'" r"(?:[^'\\\n]|\\.)*" "'");

List<File> _sources() {
  final List<Directory> dirs = <Directory>[
    Directory('lib/features/cooktogether'),
    Directory('lib/services/cooktogether'),
    Directory('lib/domain/cooktogether'),
  ];
  for (final Directory d in dirs) {
    expect(d.existsSync(), isTrue, reason: 'missing source dir ${d.path}');
  }
  return <File>[
    for (final Directory d in dirs)
      for (final FileSystemEntity f in d.listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) f,
  ];
}

/// Source text without comments, so a doc comment explaining the rule (or a `class` declaration) is not read as copy.
String _code(String text) => text
    .split('\n')
    .map((String line) {
      final String t = line.trimLeft();
      return t.startsWith('//') ? '' : line;
    })
    .join('\n');

void main() {
  test('noForbiddenWordsInStringResources', () {
    final Directory res = Directory('android/app/src/main/res');
    final List<File> files = <File>[
      for (final FileSystemEntity f in res.listSync(recursive: true))
        if (f is File && f.uri.pathSegments.last.startsWith('strings') && f.path.endsWith('.xml')) f,
    ];
    expect(files, isNotEmpty, reason: 'no strings.xml found');
    final List<String> hits = <String>[
      for (final File f in files)
        for (final RegExpMatch m in RegExp(r'<string[^>]*>(.*?)</string>', dotAll: true).allMatches(f.readAsStringSync()))
          if (_forbidden.hasMatch(m.group(1)!)) '${f.path}: ${m.group(1)}',
    ];
    expect(hits, isEmpty, reason: 'Forbidden words in string resources:\n${hits.join('\n')}');
  });

  test('noForbiddenWordsInCookTogetherText', () {
    final List<File> files = _sources();
    expect(files.any((File f) => f.path.replaceAll(r'\', '/').endsWith('cook_together_host_screen.dart')), isTrue);
    final List<String> hits = <String>[
      for (final File f in files)
        for (final RegExpMatch m in _literal.allMatches(_code(f.readAsStringSync())))
          if (_forbidden.hasMatch(m.group(0)!)) '${f.path}: ${m.group(0)}',
    ];
    expect(hits, isEmpty, reason: 'Forbidden words in Cook Together text:\n${hits.join('\n')}');
  });

  test('theNamedWordingIsHostAndCooks', () {
    expect(CookTogetherText.start, 'Cook Together');
    expect(CookTogetherText.waiting('Ann'), contains('host'));
    expect(CookTogetherText.waiting(null), 'Cook Together: when the host starts one, you can join here.');
    expect(CookTogetherText.nobodyYet, contains('cooks'));
    for (final String it in <String>[
      CookTogetherText.join,
      CookTogetherText.endHelp,
      CookTogetherText.bannerCook('Ann'),
      CookTogetherText.bannerEnded('Ann'),
      CookTogetherText.keepHelp('Soup'),
      CookTogetherText.pickHelp,
    ]) {
      expect(_forbidden.hasMatch(it), isFalse, reason: it);
    }
  });

  test('theScannerCatchesTheWords', () {
    for (final String it in <String>['Teacher view', 'Send to class', '3 students', 'Food School', 'FoodSchoolBG']) {
      expect(_forbidden.hasMatch(it), isTrue, reason: it);
    }
    for (final String it in <String>['classic', 'Classically', 'subclassing']) {
      expect(_forbidden.hasMatch(it), isFalse, reason: it);
    }
  });
}
