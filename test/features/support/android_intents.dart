// Phase 6: Android's intent resolution against a manifest's <intent-filter>s, for the twins of Kotlin tests that asked
// Robolectric's PackageManager.queryIntentActivities (ImportFileScreenTest.manifestOffersFilesButNeverWebAddresses...).
// A port of android.content.IntentFilter.match (action, categories, data: scheme / host / pathPattern / MIME type) and
// PatternMatcher.PATTERN_SIMPLE_GLOB (its non-backtracking ".*", which is why the manifest also lists ".*\\..*\\.zip").
// Implicit activity starts add CATEGORY_DEFAULT, as startActivity does.
import 'dart:io';

/// One `<intent-filter>`, read from the manifest.
class ManifestFilter {
  ManifestFilter(this.xml)
      : actions = _attrs(xml, 'action', 'name'),
        categories = _attrs(xml, 'category', 'name'),
        schemes = _attrs(xml, 'data', 'scheme'),
        hosts = _attrs(xml, 'data', 'host'),
        mimeTypes = _attrs(xml, 'data', 'mimeType'),
        // aapt unescapes the attribute: ".*\\.zip" in XML is the pattern ".*\.zip".
        pathPatterns = <String>[for (final String s in _attrs(xml, 'data', 'pathPattern')) s.replaceAll(r'\\', r'\')];

  final String xml;
  final List<String> actions;
  final List<String> categories;
  final List<String> schemes;
  final List<String> hosts;
  final List<String> mimeTypes;
  final List<String> pathPatterns;

  static List<String> _attrs(String xml, String tag, String attr) => <String>[
        for (final Match m in RegExp('<$tag\\b([^>]*?)/?>', dotAll: true).allMatches(xml))
          ...RegExp('android:$attr="([^"]*)"').allMatches(m.group(1)!).map((Match a) => a.group(1)!),
      ];

  /// android.content.IntentFilter.match for an implicit activity start.
  bool matches(String action, {String? type, Uri? data, List<String> categories = const <String>[]}) {
    if (!actions.contains(action)) return false;
    for (final String c in <String>['android.intent.category.DEFAULT', ...categories]) {
      if (!this.categories.contains(c)) return false;
    }
    return _matchData(type, data);
  }

  bool _matchData(String? type, Uri? data) {
    final String scheme = data?.scheme ?? '';
    if (schemes.isEmpty) {
      // No scheme in the filter: only content:, file: or no data at all (with a MIME type), or no data and no type.
      if (scheme.isNotEmpty && scheme != 'content' && scheme != 'file') return false;
      if (mimeTypes.isEmpty && data != null) return false;
    } else {
      if (!schemes.contains(scheme)) return false;
      if (hosts.isNotEmpty) {
        final String host = data?.host ?? '';
        if (!hosts.any((String h) => h == '*' || h == host)) return false;
        if (pathPatterns.isNotEmpty) {
          final String path = data?.path ?? '';
          if (!pathPatterns.any((String pattern) => simpleGlob(path, pattern))) return false;
        }
      }
    }
    if (mimeTypes.isEmpty) return type == null;
    if (type == null) return false;
    return mimeTypes.any((String m) => _mimeMatches(m, type));
  }

  static bool _mimeMatches(String filter, String type) {
    if (filter == '*/*' || filter == '*') return true;
    final List<String> f = filter.split('/');
    final List<String> t = type.split('/');
    if (f.length != 2 || t.length != 2) return filter == type;
    return f[0] == t[0] && (f[1] == '*' || f[1] == t[1]);
  }

  /// android.os.PatternMatcher.matchPattern(PATTERN_SIMPLE_GLOB).
  static bool simpleGlob(String match, String pattern) {
    final int np = pattern.length;
    if (np <= 0) return match.isEmpty;
    final int nm = match.length;
    int ip = 0;
    int im = 0;
    String at(String s, int i) => i < s.length ? s[i] : '\u0000';
    String nextChar = pattern[0];
    while (ip < np && im < nm) {
      String c = nextChar;
      ip++;
      nextChar = at(pattern, ip);
      final bool escaped = c == r'\';
      if (escaped) {
        c = nextChar;
        ip++;
        nextChar = at(pattern, ip);
      }
      if (nextChar == '*') {
        if (!escaped && c == '.') {
          if (ip >= np - 1) return true; // ".*" ends the pattern
          ip++;
          nextChar = pattern[ip];
          if (nextChar == r'\') {
            ip++;
            nextChar = at(pattern, ip);
          }
          // Consume everything up to the next pattern character (first occurrence: no backtracking).
          do {
            if (match[im] == nextChar) break;
            im++;
          } while (im < nm);
          if (im == nm) return false;
          ip++;
          nextChar = at(pattern, ip);
          im++;
        } else {
          do {
            if (match[im] != c) break;
            im++;
          } while (im < nm);
          ip++;
          nextChar = at(pattern, ip);
        }
      } else {
        if (c != '.' && match[im] != c) return false;
        im++;
      }
    }
    if (ip >= np && im >= nm) return true;
    // A trailing ".*" still matches an exhausted string.
    return ip == np - 2 && pattern[ip] == '.' && pattern[ip + 1] == '*';
  }
}

/// The `<intent-filter>`s of [activity] (".MainActivity") in the manifest at [path], comments removed.
List<ManifestFilter> activityFilters(String path, {String activity = '.MainActivity'}) {
  final String xml = File(path).readAsStringSync().replaceAll('\r', '').replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  final Match? a = RegExp('<activity\\b[^>]*android:name="${RegExp.escape(activity)}"[^>]*>(.*?)</activity>', dotAll: true)
      .firstMatch(xml);
  if (a == null) throw StateError('$activity not found in $path');
  return <ManifestFilter>[
    for (final Match m in RegExp(r'<intent-filter\b[^>]*>.*?</intent-filter>', dotAll: true).allMatches(a.group(1)!))
      ManifestFilter(m.group(0)!),
  ];
}

/// PackageManager.queryIntentActivities(...).any { it is ours }.
bool resolves(List<ManifestFilter> filters, String action, {String? type, Uri? data}) =>
    filters.any((ManifestFilter f) => f.matches(action, type: type, data: data));
