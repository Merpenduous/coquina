// The Kotlin app's one plain SharedPreferences file, shared_prefs/coquina_auth.xml (core/auth/FirebaseAuthService.kt):
// `signed_in_before` (boolean: Credential Manager's quiet auto-select on return visits) and `last_sign_in_problem`
// (string: the sanitised last failure shown under the sign-in button). Flutter's shared_preferences plugin only reads
// its own FlutterSharedPreferences file, so this reads and writes the XML directly, in Android's own format, and keeps
// the file where it is. Phase 4's auth service is the consumer; LocalDataWipe clears it.
import 'dart:io';

import 'package:meta/meta.dart';

@immutable
final class LegacyAuthPrefs {
  const LegacyAuthPrefs({this.signedInBefore = false, this.lastSignInProblem});

  /// Kotlin `prefs.getBoolean("signed_in_before", false)`.
  final bool signedInBefore;

  /// Kotlin `prefs.getString("last_sign_in_problem", null)`.
  final String? lastSignInProblem;

  static const String fileName = 'coquina_auth.xml';
  static const String signedInBeforeKey = 'signed_in_before';
  static const String lastSignInProblemKey = 'last_sign_in_problem';

  /// What Android writes for an empty map (`edit().clear().commit()`).
  static const String emptyXml = "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map />\n";

  /// Reads [file]; a missing or unreadable file reads as the defaults (SharedPreferences does the same).
  static LegacyAuthPrefs read(File file) {
    if (!file.existsSync()) return const LegacyAuthPrefs();
    final String xml;
    try {
      xml = file.readAsStringSync();
    } on FileSystemException {
      return const LegacyAuthPrefs();
    }
    bool signedIn = false;
    String? problem;
    for (final RegExpMatch m in RegExp(r'<boolean\s+name="([^"]*)"\s+value="(true|false)"\s*/>').allMatches(xml)) {
      if (_unescape(m.group(1)!) == signedInBeforeKey) signedIn = m.group(2) == 'true';
    }
    for (final RegExpMatch m in RegExp(r'<string\s+name="([^"]*)"\s*>([\s\S]*?)</string>').allMatches(xml)) {
      if (_unescape(m.group(1)!) == lastSignInProblemKey) problem = _unescape(m.group(2)!);
    }
    for (final RegExpMatch m in RegExp(r'<string\s+name="([^"]*)"\s*/>').allMatches(xml)) {
      if (_unescape(m.group(1)!) == lastSignInProblemKey) problem = '';
    }
    return LegacyAuthPrefs(signedInBefore: signedIn, lastSignInProblem: problem);
  }

  /// Writes [prefs] in Android's XmlUtils form (keys this file never had stay out), via a sibling file and rename.
  static void write(File file, LegacyAuthPrefs prefs) {
    final StringBuffer b = StringBuffer("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n");
    if (prefs.lastSignInProblem != null) {
      b.write('    <string name="$lastSignInProblemKey">${_escape(prefs.lastSignInProblem!)}</string>\n');
    }
    b
      ..write('    <boolean name="$signedInBeforeKey" value="${prefs.signedInBefore}" />\n')
      ..write('</map>\n');
    _atomic(file, b.toString());
  }

  /// LocalDataWipe: `getSharedPreferences(AUTH_PREFS).edit().clear().commit()`.
  static void clear(File file) {
    if (!file.existsSync()) return;
    _atomic(file, emptyXml);
  }

  static void _atomic(File file, String text) {
    file.parent.createSync(recursive: true);
    final File tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(text, flush: true);
    tmp.renameSync(file.path);
  }

  static String _escape(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static String _unescape(String s) => s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);'),
          (Match m) {
        final String e = m.group(1)!;
        switch (e) {
          case 'amp':
            return '&';
          case 'lt':
            return '<';
          case 'gt':
            return '>';
          case 'quot':
            return '"';
          case 'apos':
            return "'";
        }
        final int code = e.startsWith('#x') ? int.parse(e.substring(2), radix: 16) : int.parse(e.substring(1));
        return String.fromCharCode(code);
      });

  @override
  bool operator ==(Object other) =>
      other is LegacyAuthPrefs && other.signedInBefore == signedInBefore && other.lastSignInProblem == lastSignInProblem;

  @override
  int get hashCode => Object.hash(signedInBefore, lastSignInProblem);

  @override
  String toString() => 'LegacyAuthPrefs(signedInBefore=$signedInBefore, lastSignInProblem=$lastSignInProblem)';
}
