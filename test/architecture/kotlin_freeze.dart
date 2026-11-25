// The Kotlin app (Recipe/Claude/android) was frozen by Todd on 2026-11-24 at 0.2.13 (versionCode 15): the Flutter
// rebuild replaces it, and the domain port and parity tests are checked against that exact tree. A fingerprint of
// every file is kept in kotlin_freeze.manifest; kotlin_freeze_test.dart fails when the tree differs from it, so a
// Kotlin change made after the freeze (a hotfix, say) cannot slip past the port unnoticed.
//
// The fingerprint is FNV-1a 64 over the file's bytes with every \r dropped (a Windows tool rewriting line endings is
// not a change). It detects edits; it is not a security hash and needs no package.
import 'dart:io';

const String kotlinRoot = '../android';
const String manifestPath = 'test/architecture/kotlin_freeze.manifest';

/// Generated or machine-local directories, skipped at any depth.
const Set<String> skippedDirs = <String>{'build', '.gradle', '.kotlin', '.idea', '.cxx', 'captures', '.externalNativeBuild'};

/// Machine-specific or secret-bearing files: never fingerprinted (a hash of a secret file is still a fingerprint of
/// it, and these differ per PC anyway).
const Set<String> skippedNames = <String>{'local.properties', 'keystore.properties', 'google-services.json'};
const List<String> skippedSuffixes = <String>['.log', '.hprof', '.apk', '.aab', '.jks', '.keystore', '.dpapi', '.env'];

/// FNV-1a 64-bit over [bytes], ignoring carriage returns, as 16 hex digits. Relies on the Dart VM's 64-bit
/// wrapping integers (this file only runs under `flutter test` / `dart test` on the VM).
String fingerprint(List<int> bytes) {
  int h = 0xcbf29ce484222325;
  for (final int b in bytes) {
    if (b == 13) continue;
    h ^= b;
    h *= 0x100000001b3;
  }
  String half(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return half(h >> 32) + half(h);
}

bool _skipped(String relative) {
  final List<String> parts = relative.split('/');
  if (parts.take(parts.length - 1).any(skippedDirs.contains)) return true;
  final String name = parts.last;
  return skippedNames.contains(name) || skippedSuffixes.any(name.endsWith);
}

/// path (relative to the Kotlin root, forward slashes) -> fingerprint, for every tracked file in the Kotlin tree.
Map<String, String> kotlinManifest() {
  final Directory root = Directory(kotlinRoot);
  final String prefix = root.absolute.path.replaceAll('\\', '/');
  final Map<String, String> out = <String, String>{};
  for (final FileSystemEntity e in root.listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    String relative = e.absolute.path.replaceAll('\\', '/').substring(prefix.length);
    if (relative.startsWith('/')) relative = relative.substring(1);
    if (_skipped(relative)) continue;
    out[relative] = fingerprint(e.readAsBytesSync());
  }
  return out;
}

/// `<fingerprint>  <path>` lines, sorted, LF endings, after a comment header.
String renderManifest(Map<String, String> manifest, String header) {
  final List<String> paths = manifest.keys.toList()..sort();
  return '${header.trimRight()}\n${paths.map((String p) => '${manifest[p]}  $p').join('\n')}\n';
}

Map<String, String> parseManifest(String text) {
  final Map<String, String> out = <String, String>{};
  for (final String raw in text.replaceAll('\r', '').split('\n')) {
    if (raw.trim().isEmpty || raw.startsWith('#')) continue;
    final RegExpMatch? m = RegExp(r'^([0-9a-f]{16})  (.+)$').firstMatch(raw);
    if (m == null) throw StateError('Bad line in $manifestPath: "$raw"');
    out[m.group(2)!] = m.group(1)!;
  }
  return out;
}

/// Human-readable differences: `added`, `removed`, `changed` lines, sorted by path.
List<String> manifestDiff(Map<String, String> frozen, Map<String, String> now) {
  final Set<String> all = <String>{...frozen.keys, ...now.keys};
  final List<String> out = <String>[
    for (final String p in all.toList()..sort())
      if (!frozen.containsKey(p))
        'added    $p'
      else if (!now.containsKey(p))
        'removed  $p'
      else if (frozen[p] != now[p])
        'changed  $p',
  ];
  return out;
}
