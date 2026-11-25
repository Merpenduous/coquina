// lib/domain and lib/importer are ports of the Kotlin :domain and :importer modules, which are plain JVM code with
// no Android or UI dependency. They must stay pure Dart (no Flutter, no dart:ui), so they run under plain `dart test`
// and in the parity harness exactly as in the app.
//
// Allowlist, checked per file (so in-package code is covered transitively without walking the import graph):
//   lib/domain   -> dart:* (not dart:ui / dart:ui_web / dart:html), lib/domain/**, the pure packages listed below
//   lib/importer -> everything lib/domain may use, plus lib/importer/** and its own pure packages
// Relative imports are resolved, so `import '../design/colors.dart'` is caught. Phase 1 adds a plain-VM backstop
// (`dart test` on the domain tests), which fails to compile if dart:ui is reachable at all.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pure-Dart packages each folder may import, with the reason. Add here deliberately, never a Flutter package.
const Map<String, Set<String>> allowedPackages = <String, Set<String>>{
  'lib/domain': <String>{
    'meta', // annotations only
    'collection', // deep equality, the Kotlin tests compare lists and sets
    'unorm_dart', // java.text.Normalizer NFD stand-in (pure Dart, no dependencies)
  },
  'lib/importer': <String>{
    'meta',
    'collection',
    'html', // jsoup stand-in
    'http', // OkHttp stand-in
    'archive', // zip / gzip
    'crypto', // SHA-1 import markers
    'charset', // windows-125x / ISO-8859-N / UTF-16 decoders (if chosen)
  },
};

const Set<String> forbiddenDartLibraries = <String>{'dart:ui', 'dart:ui_web', 'dart:html'};

/// Every URI in import/export directives, including conditional-import alternatives.
Iterable<String> directiveUris(String source) sync* {
  final RegExp directive = RegExp(r'^\s*(?:import|export)\s+([^;]+);', multiLine: true);
  final RegExp quoted = RegExp(r'''['"]([^'"]+)['"]''');
  for (final RegExpMatch d in directive.allMatches(source)) {
    for (final RegExpMatch q in quoted.allMatches(d.group(1)!)) {
      yield q.group(1)!;
    }
  }
}

/// Why [uri], imported from [file] in [folder], is not allowed; null when it is fine.
String? problem(String folder, File file, String uri) {
  if (uri.startsWith('dart:')) return forbiddenDartLibraries.contains(uri) ? 'UI library' : null;
  final List<String> ownFolders = folder == 'lib/importer' ? <String>['lib/domain', 'lib/importer'] : <String>['lib/domain'];
  String? inProject;
  if (uri.startsWith('package:coquina/')) {
    inProject = 'lib/${uri.substring('package:coquina/'.length)}';
  } else if (uri.startsWith('package:')) {
    final String pkg = uri.substring('package:'.length).split('/').first;
    return allowedPackages[folder]!.contains(pkg) ? null : 'package "$pkg" is not on the pure-Dart allowlist';
  } else {
    // Relative: resolve against the importing file and express it relative to the project root.
    final Uri resolved = Uri.file(file.absolute.path).resolve(uri);
    final String root = Directory.current.absolute.uri.toFilePath(windows: false);
    inProject = resolved.toFilePath(windows: false).replaceFirst(root, '');
  }
  return ownFolders.any((String f) => inProject!.startsWith('$f/')) ? null : 'outside ${ownFolders.join(' / ')}';
}

void main() {
  for (final String folder in allowedPackages.keys) {
    test('$folder stays pure Dart', () {
      final Directory dir = Directory(folder);
      if (!dir.existsSync()) return; // Empty until its phase starts (git keeps no empty folders).
      final List<String> offenders = <String>[
        for (final FileSystemEntity f in dir.listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart'))
            for (final String uri in directiveUris(f.readAsStringSync()))
              if (problem(folder, f, uri) case final String why) '${f.path}: $uri ($why)',
      ];
      expect(offenders, isEmpty);
    });
  }

  test('the guard itself catches Flutter, dart:ui and relative escapes', () {
    final File probe = File('lib/domain/probe.dart');
    expect(problem('lib/domain', probe, 'package:flutter/material.dart'), isNotNull);
    expect(problem('lib/domain', probe, 'dart:ui'), isNotNull);
    expect(problem('lib/domain', probe, '../design/colors.dart'), isNotNull);
    expect(problem('lib/domain', probe, 'package:coquina/design/theme.dart'), isNotNull);
    expect(problem('lib/domain', probe, 'package:coquina/importer/x.dart'), isNotNull);
    expect(problem('lib/domain', probe, 'units/units.dart'), isNull);
    expect(problem('lib/domain', probe, 'dart:math'), isNull);
    expect(problem('lib/importer', File('lib/importer/probe.dart'), '../domain/model.dart'), isNull);
    expect(problem('lib/importer', File('lib/importer/probe.dart'), 'package:html/parser.dart'), isNull);
  });
}
