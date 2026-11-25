import 'dart:convert';

String esc(String s) => s.codeUnits.map((c) => c < 0x20 || c > 0x7e ? '\\u${c.toRadixString(16).toUpperCase().padLeft(4, '0')}' : String.fromCharCode(c)).join();

void main() {
  for (final s in ['İstanbul', 'STRASSE ß', 'ΟΔΟΣ ΟΔΟΣ', 'ﬁne', 'ẞ', 'JalapeÑo', 'ǅ', 'ŉ', 'ა', 'Ა', 'ᾳ', 'ͅ']) {
    print('S ${esc(s)} lower=${esc(s.toLowerCase())} upper=${esc(s.toUpperCase())}');
  }
  final props = ['L', 'Nd', 'Lowercase', 'Uppercase', 'Mn', 'Zs', 'White_Space'];
  for (final p in props) {
    try {
      final r = RegExp('^\\p{$p}\$', unicode: true);
      print('prop $p ok: a=${r.hasMatch('a')} A=${r.hasMatch('A')} 5=${r.hasMatch('5')} ª=${r.hasMatch('ª')} Ⅰ=${r.hasMatch('Ⅰ')} ͅ=${r.hasMatch('ͅ')}');
    } catch (e) {
      print('prop $p FAILED $e');
    }
  }
  print('json lone surrogate: ${esc(jsonEncode('a\uD800b\u007f \u0001/'))}');
  print('json double: ${jsonEncode([1.0, 1e7, 1e-4, 100.0, -0.0, 1e21])}');
  for (final d in [1.0, 1e7, 1e-4, 123456789.0, 5e-324, 1e23, 2e23, 0.1, 1.7976931348623157e308, 4.35, 1e21]) {
    print('exp ${d.toString()} ${d.toStringAsExponential()} ${d.toStringAsExponential(1)}');
  }
  print('trim: [${esc('\u0085\u001C a ﻿　 '.trim())}]');
  print('split: ${'ab'.split(RegExp('x*'))} ${'abc'.split('')} ${',a,'.split(',')}');
  print('mod: ${-7 % 3} ${(-7).remainder(3)} ${-1.5 % 1.0} ${(-1.5).remainder(1.0)}');
  print('round: ${(-2.5).round()} ${(2.5).round()}');
  print('clamp nan: ${double.nan.clamp(0.0, 1.0)} ${(-0.0).clamp(0.0, 1.0)}');
  try { print('toInt big: ${1e20.toInt()}'); } catch (e) { print('toInt big threw $e'); }
  print('hash nan: ${double.nan.hashCode == double.nan.hashCode} ${0.0.compareTo(-0.0)} ${double.nan.compareTo(double.nan)}');
  print('regex b: ${RegExp(r'\bcaf\b').hasMatch('café')} ci: ${RegExp('é', caseSensitive: false).hasMatch('É')} ciu: ${RegExp('é', caseSensitive: false, unicode: true).hasMatch('É')}');
  print('lookbehind var: ${RegExp(r'(?<=[\p{L}\p{Nd}_]|[\p{L}\p{Nd}]\p{Mn}+)x', unicode: true).hasMatch('éx')}');
  print('dart tryParse: ${double.tryParse(' 4 ')} ${double.tryParse('NaN')} ${double.tryParse('1e3')} ${double.tryParse('0x10')}');
  print('upper char single: ${esc(String.fromCharCode(0xDF).toUpperCase())} ${esc(String.fromCharCode(0x149).toUpperCase())} ${esc(String.fromCharCode(0x1FB3).toUpperCase())}');
}
