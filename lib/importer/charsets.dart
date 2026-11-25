// Java `Charset.forName(name)` + `String(bytes, charset)` for the importer: the charsets a recipe page or export
// names in practice. Lookup ignores case and knows Java's common aliases. Decoding replaces what a charset cannot
// map with U+FFFD, as Java's String constructor does.
//
// Not covered (forName returns null, so callers fall back exactly as Kotlin does when Charset.forName throws):
// charsets Java ships that no recipe source uses (EBCDIC, KOI8-U, x-mac-*, ISCII, Big5-HKSCS, ...).
// Java's UTF-8 decoder replaces each maximal ill-formed subsequence with one U+FFFD, as Dart's does.
import 'dart:convert';

import 'package:charset/charset.dart' as cs;

/// Java charsets by name.
abstract final class JavaCharsets {
  static final Map<String, Encoding> _byName = _build();

  static Map<String, Encoding> _build() {
    final Map<String, Encoding> m = <String, Encoding>{};
    void add(Encoding e, List<String> names) {
      for (final String n in names) {
        m[n.toLowerCase()] = e;
      }
    }

    add(const Utf8Codec(allowMalformed: true), <String>['UTF-8', 'UTF8', 'unicode-1-1-utf-8']);
    add(const Latin1Codec(allowInvalid: true), <String>[
      'ISO-8859-1', 'ISO8859-1', 'ISO8859_1', 'ISO_8859_1', 'ISO_8859-1', 'ISO_8859-1:1987', 'latin1', 'l1', //
      'iso-ir-100', 'IBM819', 'IBM-819', 'cp819', '819', 'csISOLatin1', '8859_1',
    ]);
    add(const AsciiCodec(allowInvalid: true), <String>[
      'US-ASCII', 'ASCII', 'iso-ir-6', 'ANSI_X3.4-1986', 'ISO_646.irv:1991', 'ANSI_X3.4-1968', 'iso646-us', 'us', //
      'IBM367', 'cp367', 'csASCII', 'default', '646', 'ascii7',
    ]);
    add(const _Utf16(null), <String>['UTF-16', 'UTF_16', 'utf16', 'unicode']);
    add(const _Utf16(true), <String>['UTF-16BE', 'UTF_16BE', 'ISO-10646-UCS-2', 'X-UTF-16BE', 'UnicodeBigUnmarked']);
    add(const _Utf16(false), <String>['UTF-16LE', 'UTF_16LE', 'X-UTF-16LE', 'UnicodeLittleUnmarked']);
    add(const _Utf32(true), <String>['UTF-32', 'UTF_32', 'UTF32', 'UTF-32BE', 'UTF_32BE', 'X-UTF-32BE']);
    add(const _Utf32(false), <String>['UTF-32LE', 'UTF_32LE', 'X-UTF-32LE']);
    final Map<String, Encoding> windows = <String, Encoding>{
      '1250': cs.windows1250, '1251': cs.windows1251, '1252': cs.windows1252, '1253': cs.windows1253, //
      '1254': cs.windows1254, '1255': cs.windows1255, '1256': cs.windows1256, '1257': cs.windows1257, //
      '1258': cs.windows1258,
    };
    windows.forEach((String n, Encoding e) => add(e, <String>['windows-$n', 'cp$n', 'cp-$n']));
    add(cs.windows874, <String>['x-windows-874', 'windows-874', 'ms874', 'ms-874']);
    final Map<int, Encoding> iso = <int, Encoding>{
      2: cs.latin2, 3: cs.latin3, 4: cs.latin4, 5: cs.latinCyrillic, 6: cs.latinArabic, 7: cs.latinGreek, //
      8: cs.latinHebrew, 9: cs.latin5, 11: cs.latinThai, 13: cs.latin7, 15: cs.latin9, 16: cs.latin10,
    };
    iso.forEach((int n, Encoding e) => add(e, <String>['ISO-8859-$n', 'ISO8859-$n', 'ISO8859_$n', 'ISO_8859-$n', '8859_$n']));
    add(cs.latin9, <String>['latin9', 'l9', 'csISOlatin9', 'IBM923', 'cp923']);
    add(cs.latin2, <String>['latin2', 'l2', 'csISOLatin2', 'iso-ir-101']);
    add(cs.latin5, <String>['latin5', 'l5', 'csISOLatin5', 'iso-ir-148']);
    add(cs.latinCyrillic, <String>['cyrillic', 'csISOLatinCyrillic', 'iso-ir-144']);
    add(cs.latinGreek, <String>['greek', 'greek8', 'csISOLatinGreek', 'iso-ir-126', 'ECMA-118', 'ELOT_928']);
    add(cs.latinHebrew, <String>['hebrew', 'csISOLatinHebrew', 'iso-ir-138']);
    add(cs.latinArabic, <String>['arabic', 'csISOLatinArabic', 'iso-ir-127', 'ECMA-114', 'ASMO-708']);
    add(cs.shiftJis, <String>['Shift_JIS', 'shift-jis', 'sjis', 'ms_kanji', 'x-sjis', 'csShiftJIS']);
    add(cs.eucJp, <String>['EUC-JP', 'eucjp', 'x-euc-jp', 'csEUCPkdFmtjapanese', 'euc_jp']);
    add(cs.eucKr, <String>['EUC-KR', 'euckr', 'ksc5601', 'ks_c_5601-1987', 'ksc_5601', 'csEUCKR', 'euc_kr']);
    add(cs.gbk, <String>['GBK', 'CP936', 'windows-936', 'x-gbk', 'GB2312', 'gb2312-80', 'EUC-CN', 'euccn', 'x-EUC-CN']);
    return m;
  }

  /// Java `Charset.forName(name)`, or null where Java would throw (unknown or illegal name).
  static Encoding? forName(String? name) {
    if (name == null) return null;
    return _byName[name.toLowerCase()];
  }

  /// Java `String(bytes, charset)`.
  static String decode(List<int> bytes, Encoding charset) {
    if (charset is cs.CodePage) return charset.decode(bytes, allowInvalid: true);
    return charset.decode(bytes);
  }
}

final class _Utf16 extends Encoding {
  const _Utf16(this.bigEndian);

  /// null: read a byte-order mark (and drop it), big-endian without one, as Java's "UTF-16".
  final bool? bigEndian;

  @override
  String get name => bigEndian == null ? 'UTF-16' : (bigEndian! ? 'UTF-16BE' : 'UTF-16LE');

  @override
  Converter<List<int>, String> get decoder => _Utf16Decoder(bigEndian);

  @override
  Converter<String, List<int>> get encoder => throw UnsupportedError('decode only');
}

final class _Utf16Decoder extends Converter<List<int>, String> {
  const _Utf16Decoder(this.bigEndian);

  final bool? bigEndian;

  @override
  String convert(List<int> input) {
    bool be = bigEndian ?? true;
    int i = 0;
    if (bigEndian == null && input.length >= 2) {
      if (input[0] == 0xFE && input[1] == 0xFF) {
        i = 2;
      } else if (input[0] == 0xFF && input[1] == 0xFE) {
        be = false;
        i = 2;
      }
    }
    final List<int> units = <int>[];
    for (; i + 1 < input.length; i += 2) {
      units.add(be ? (input[i] << 8) | input[i + 1] : (input[i + 1] << 8) | input[i]);
    }
    final StringBuffer out = StringBuffer();
    for (int k = 0; k < units.length; k++) {
      final int u = units[k];
      if (u >= 0xD800 && u <= 0xDBFF) {
        if (k + 1 < units.length && units[k + 1] >= 0xDC00 && units[k + 1] <= 0xDFFF) {
          out
            ..writeCharCode(u)
            ..writeCharCode(units[k + 1]);
          k++;
        } else {
          out.write('\uFFFD');
        }
      } else if (u >= 0xDC00 && u <= 0xDFFF) {
        out.write('\uFFFD');
      } else {
        out.writeCharCode(u);
      }
    }
    if (i < input.length) out.write('\uFFFD'); // a trailing odd byte
    return out.toString();
  }
}

final class _Utf32 extends Encoding {
  const _Utf32(this.bigEndian);

  final bool bigEndian;

  @override
  String get name => bigEndian ? 'UTF-32BE' : 'UTF-32LE';

  @override
  Converter<List<int>, String> get decoder => _Utf32Decoder(bigEndian);

  @override
  Converter<String, List<int>> get encoder => throw UnsupportedError('decode only');
}

final class _Utf32Decoder extends Converter<List<int>, String> {
  const _Utf32Decoder(this.bigEndian);

  final bool bigEndian;

  @override
  String convert(List<int> input) {
    final StringBuffer out = StringBuffer();
    int i = 0;
    for (; i + 3 < input.length; i += 4) {
      final int c = bigEndian
          ? (input[i] << 24) | (input[i + 1] << 16) | (input[i + 2] << 8) | input[i + 3]
          : (input[i + 3] << 24) | (input[i + 2] << 16) | (input[i + 1] << 8) | input[i];
      if (c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) {
        out.write('\uFFFD');
      } else {
        out.writeCharCode(c);
      }
    }
    if (i < input.length) out.write('\uFFFD');
    return out.toString();
  }
}
