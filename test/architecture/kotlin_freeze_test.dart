// Fails when the frozen Kotlin app changes (see kotlin_freeze.dart). Skips only when the Kotlin tree is not beside
// this project at all.
//
// After a deliberate Kotlin change (Todd-approved hotfix): port it, list it under "Parity delta" in HANDOVER.md, then
// rewrite the manifest (that run fails on purpose and prints the diff; the next run, without the variable, must pass):
//   try { $env:COQUINA_REFREEZE = '1'; powershell -File tools\test-locked.ps1 flutter test test/architecture/kotlin_freeze_test.dart } finally { Remove-Item env:COQUINA_REFREEZE }
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../design/kotlin_source.dart';
import 'kotlin_freeze.dart';

void main() {
  test('the Kotlin app is unchanged since the 2026-11-24 freeze', () {
    final Map<String, String> now = kotlinManifest();
    expect(now, isNotEmpty, reason: 'no files found under $kotlinRoot');
    final File manifest = File(manifestPath);

    if (Platform.environment['COQUINA_REFREEZE'] == '1') {
      final List<String> diff = manifest.existsSync() ? manifestDiff(parseManifest(manifest.readAsStringSync()), now) : <String>[];
      manifest.writeAsStringSync(renderManifest(now, '''
# Fingerprints of the frozen Kotlin app (Recipe/Claude/android). Written by kotlin_freeze_test.dart with
# COQUINA_REFREEZE=1. Frozen by Todd 2026-11-24 at 0.2.13 (versionCode 15). Rewrite only after porting a Kotlin
# change into Flutter and listing it under "Parity delta" in HANDOVER.md.
# ${now.length} files.'''));
      // Fail on purpose, so a COQUINA_REFREEZE left set in a terminal can never turn this test into a silent pass.
      fail('kotlin_freeze.manifest rewritten (${now.length} files). Changes since the previous one:\n'
          '${diff.isEmpty ? '  none' : diff.map((String l) => '  $l').join('\n')}\n'
          'Unset COQUINA_REFREEZE and run again: that run must pass.');
    }

    expect(manifest.existsSync(), isTrue, reason: '$manifestPath is missing');
    final List<String> diff = manifestDiff(parseManifest(manifest.readAsStringSync()), now);
    expect(diff, isEmpty,
        reason: 'The Kotlin app changed after the freeze. Port each change, add it to "Parity delta" in HANDOVER.md, '
            'then rewrite the manifest (see the top of this file).');
  }, skip: kotlinSkip());

  test('the fingerprint ignores carriage returns and catches edits', () {
    expect(fingerprint('a\r\nb\r\n'.codeUnits), fingerprint('a\nb\n'.codeUnits));
    expect(fingerprint('a\nb\n'.codeUnits), isNot(fingerprint('a\nc\n'.codeUnits)));
    expect(fingerprint(<int>[]), 'cbf29ce484222325'); // FNV-1a 64 offset basis
    expect(fingerprint('a'.codeUnits), 'af63dc4c8601ec8c'); // published FNV-1a 64 test vector
  });

  test('the diff names added, removed and changed files', () {
    expect(
      manifestDiff(<String, String>{'a.kt': '1', 'b.kt': '2', 'c.kt': '3'}, <String, String>{'a.kt': '1', 'b.kt': '9', 'd.kt': '4'}),
      <String>['changed  b.kt', 'removed  c.kt', 'added    d.kt'],
    );
    final String text = renderManifest(<String, String>{'z/y.kt': '0123456789abcdef', 'a.kt': 'fedcba9876543210'}, '# h');
    expect(text, '# h\nfedcba9876543210  a.kt\n0123456789abcdef  z/y.kt\n');
    expect(parseManifest(text.replaceAll('\n', '\r\n')), <String, String>{'a.kt': 'fedcba9876543210', 'z/y.kt': '0123456789abcdef'});
  });

  test('secret-bearing and generated files are never fingerprinted', () {
    final Map<String, String> now = kotlinManifest();
    expect(now.keys.where((String p) => p.endsWith('google-services.json') || p.endsWith('keystore.properties')),
        isEmpty);
    expect(now.keys.where((String p) => p.startsWith('build/') || p.contains('/build/')), isEmpty);
  }, skip: kotlinSkip());
}
