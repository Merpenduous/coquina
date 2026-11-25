import 'dart:io';

String hex(String s) => s.runes.map((r) => r.toRadixString(16)).join('_');

void main(List<String> args) {
  final l = RegExp(r'^\p{L}$', unicode: true);
  final nd = RegExp(r'^\p{Nd}$', unicode: true);
  final up = RegExp(r'^\p{Uppercase}$', unicode: true);
  final lo = RegExp(r'^\p{Lowercase}$', unicode: true);
  final ws = RegExp(r'^[\p{Zs}\p{Zl}\p{Zp}\t\n\x0B\f\r\x1C-\x1F]$', unicode: true);
  final out = StringBuffer();
  for (var c = 0; c <= 0xFFFF; c++) {
    final s = String.fromCharCode(c);
    final surrogate = c >= 0xD800 && c <= 0xDFFF;
    final isL = !surrogate && l.hasMatch(s);
    final isD = !surrogate && nd.hasMatch(s);
    final u = s.toUpperCase();
    final lw = s.toLowerCase();
    out.writeln('c ${c.toRadixString(16)} ${isL ? 1 : 0}${isD ? 1 : 0}${isL || isD ? 1 : 0}${!surrogate && ws.hasMatch(s) ? 1 : 0}'
        '${!surrogate && up.hasMatch(s) ? 1 : 0}${!surrogate && lo.hasMatch(s) ? 1 : 0} '
        '${u.length == 1 ? u.codeUnitAt(0).toRadixString(16) : 'X$u'} ${lw.length == 1 ? lw.codeUnitAt(0).toRadixString(16) : 'X$lw'}');
  }
  for (var cp = 0; cp <= 0x10FFFF; cp++) {
    if (cp >= 0xD800 && cp <= 0xDFFF) continue;
    final s = String.fromCharCode(cp);
    final lw = s.toLowerCase(), u = s.toUpperCase();
    if (lw != s || u != s) out.writeln('s ${cp.toRadixString(16)} ${hex(lw)} ${hex(u)}');
  }
  File(args[0]).writeAsStringSync(out.toString());
}
