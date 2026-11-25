// One-off: compare kotlin_compat's KotlinChar and kotlinLowercase/kotlinUppercase with the full JDK 21 dump.
import 'dart:io';

import 'package:coquina/domain/kotlin_compat.dart';

void main(List<String> args) {
  final List<String> lines = File(args[0]).readAsLinesSync();
  int charDiffs = 0, strDiffs = 0, checked = 0;
  final Set<int> listed = <int>{};
  String hex(String s) => s.runes.map((int r) => r.toRadixString(16)).join('_');
  for (final String l in lines) {
    final List<String> p = l.split(' ');
    if (p[0] == 'c') {
      final int c = int.parse(p[1], radix: 16);
      final String flags = p[2];
      final String got = <bool>[
        KotlinChar.isLetter(c),
        KotlinChar.isDigit(c),
        KotlinChar.isLetterOrDigit(c),
        KotlinChar.isWhitespace(c),
        KotlinChar.isUpperCase(c),
        KotlinChar.isLowerCase(c),
      ].map((bool b) => b ? '1' : '0').join();
      final int up = int.parse(p[3], radix: 16), lo = int.parse(p[4], radix: 16);
      if (got != flags || KotlinChar.uppercaseChar(c) != up || KotlinChar.lowercaseChar(c) != lo) {
        charDiffs++;
        if (charDiffs < 30) stdout.writeln('CHAR ${p[1]} java=$flags/${p[3]}/${p[4]} dart=$got/${KotlinChar.uppercaseChar(c).toRadixString(16)}/${KotlinChar.lowercaseChar(c).toRadixString(16)}');
      }
      checked++;
    } else if (p[0] == 's') {
      final int cp = int.parse(p[1], radix: 16);
      listed.add(cp);
      final String s = String.fromCharCode(cp);
      final String lo = hex(s.kotlinLowercase()), up = hex(s.kotlinUppercase());
      if (lo != p[2] || up != p[3]) {
        strDiffs++;
        if (strDiffs < 30) stdout.writeln('STR ${p[1]} java=${p[2]}/${p[3]} dart=$lo/$up');
      }
    }
  }
  // Code points the JVM leaves unchanged must stay unchanged here too.
  int identityDiffs = 0;
  for (int cp = 0; cp <= 0x10FFFF; cp++) {
    if (cp >= 0xD800 && cp <= 0xDFFF) continue;
    if (listed.contains(cp)) continue;
    final String s = String.fromCharCode(cp);
    if (s.kotlinLowercase() != s || s.kotlinUppercase() != s) {
      identityDiffs++;
      if (identityDiffs < 30) stdout.writeln('ID ${cp.toRadixString(16)} dart=${hex(s.kotlinLowercase())}/${hex(s.kotlinUppercase())}');
    }
  }
  stdout.writeln('checked $checked chars: $charDiffs char diffs, $strDiffs string diffs, $identityDiffs identity diffs');
}
