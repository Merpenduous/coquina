// Port of importer/file/SafeText.kt: text of unknown encoding read as a stream, bounded lines, and plain-text cleaning.
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import '../text_utils.dart';
import 'java_io.dart';
import 'safe_zip.dart';

/// Kotlin `TextSource`: text that can be opened more than once: the first pass finds its encoding, the second reads it.
final class TextSource {
  TextSource(this._openRaw) {
    final Uint8List head = useStream(_openRaw(), (InputStream it) => SafeZip.readUpTo(it, 64 * 1024));
    final (JavaCharset, int)? bom = _bomOf(head);
    _bomLength = bom?.$2 ?? 0;
    final JavaCharset? known = bom?.$1 ?? _bareUtf16(head);
    if (known != null && known != JavaCharset.utf8) {
      charset = known;
      guessed = false;
    } else if (useStream(_openRaw(), strictUtf8)) {
      charset = JavaCharset.utf8;
      guessed = false;
    } else {
      charset = _declared(head) ?? JavaCharset.windows1252;
      guessed = true;
    }
    final String sample = charset.decode(head, _bomLength, head.length - _bomLength);
    int control = 0;
    int nul = 0;
    for (int i = 0; i < sample.length; i++) {
      final int c = sample.codeUnitAt(i);
      if (c == 0) nul++;
      if (c < 0x20 && c != 0x0A && c != 0x0D && c != 0x09 && c != 0x0C && c != 0x1A) control++;
    }
    // MX2 files carry a few control characters; a binary file is full of them, and of NULs.
    looksBinary = nul > 2 || control * 50 > sample.length;
  }

  final InputStream Function() _openRaw;

  /// Decided on the whole text, never line by line.
  late final JavaCharset charset;

  /// True when it was not UTF-8 / UTF-16 and a Western encoding was assumed.
  late final bool guessed;
  late final bool looksBinary;
  late final int _bomLength;

  /// Malformed UTF-8 cannot occur here (it was checked); other encodings show the replacement character.
  Reader reader() {
    final InputStream input = _openRaw();
    for (int i = 0; i < _bomLength; i++) {
      input.readByte();
    }
    return DecodingReader(input, charset);
  }

  String head([int chars = 64 * 1024]) => useReader(reader(), (Reader r) {
        final Uint16List buf = Uint16List(chars);
        int n = 0;
        while (n < chars) {
          final int got = r.read(buf, n, chars - n);
          if (got < 0) break;
          n += got;
        }
        return String.fromCharCodes(buf, 0, n);
      });

  static (JavaCharset, int)? _bomOf(Uint8List b) {
    int u(int i) => i < b.length ? b[i] : -1;
    if (u(0) == 0xEF && u(1) == 0xBB && u(2) == 0xBF) return (JavaCharset.utf8, 3);
    if (u(0) == 0xFF && u(1) == 0xFE) return (JavaCharset.utf16le, 2);
    if (u(0) == 0xFE && u(1) == 0xFF) return (JavaCharset.utf16be, 2);
    return null;
  }

  /// ASCII-ish text stored as UTF-16 without a mark: every other byte is zero.
  static JavaCharset? _bareUtf16(Uint8List b) {
    final int n = (b.length < 256 ? b.length : 256) ~/ 2;
    if (n < 4) return null;
    int even = 0;
    int odd = 0;
    for (int i = 0; i < n; i++) {
      if (b[2 * i] == 0) even++;
      if (b[2 * i + 1] == 0) odd++;
    }
    if (odd > n * 0.8 && even == 0) return JavaCharset.utf16le;
    if (even > n * 0.8 && odd == 0) return JavaCharset.utf16be;
    return null;
  }

  /// Kotlin `TextSource.strictUtf8`: the whole stream is well-formed UTF-8 (Java's decoder with REPORT: no overlong
  /// forms, no surrogates, nothing past U+10FFFF, no sequence cut off at the end).
  static bool strictUtf8(InputStream input) {
    final Uint8List buf = Uint8List(16 * 1024);
    int need = 0; // continuation bytes still expected
    int lo = 0x80, hi = 0xBF; // the allowed range of the next continuation byte
    while (true) {
      final int n = input.read(buf, 0, buf.length);
      if (n < 0) return need == 0;
      for (int i = 0; i < n; i++) {
        final int b = buf[i];
        if (need > 0) {
          if (b < lo || b > hi) return false;
          need--;
          lo = 0x80;
          hi = 0xBF;
          continue;
        }
        if (b < 0x80) continue;
        if (b >= 0xC2 && b <= 0xDF) {
          need = 1;
        } else if (b == 0xE0) {
          need = 2;
          lo = 0xA0;
        } else if ((b >= 0xE1 && b <= 0xEC) || b == 0xEE || b == 0xEF) {
          need = 2;
        } else if (b == 0xED) {
          need = 2;
          hi = 0x9F;
        } else if (b == 0xF0) {
          need = 3;
          lo = 0x90;
        } else if (b >= 0xF1 && b <= 0xF3) {
          need = 3;
        } else if (b == 0xF4) {
          need = 3;
          hi = 0x8F;
        } else {
          return false;
        }
      }
    }
  }

  static final RegExp _declaredRx = RegExp(
      '(?:encoding|charset)${JavaRegex.whitespace}{0,4}=${JavaRegex.whitespace}{0,4}["\']?([A-Za-z0-9_-]{2,20})',
      caseSensitive: false);

  /// Only single-byte families a recipe program plausibly wrote; everything else falls to windows-1252.
  static JavaCharset? _declared(Uint8List head) {
    final String text = JavaCharset.iso88591.decode(head, 0, head.length < 2048 ? head.length : 2048);
    final String? name = _declaredRx.firstMatch(text)?.group(1)?.kotlinLowercase();
    if (name == null) return null;
    // Browsers read "iso-8859-1" as windows-1252 too.
    if (!name.startsWith('windows-125') && !(name.startsWith('iso-8859-') && name != 'iso-8859-1')) return null;
    return JavaCharset.singleByte(name);
  }
}

/// Kotlin `BoundedLines`: lines of any ending (CRLF, CR, LF), each cut at [_max] characters so one endless line
/// cannot fill memory.
final class BoundedLines {
  BoundedLines(this._reader, this._max);

  final Reader _reader;
  final int _max;
  final Uint16List _buf = Uint16List(8192);
  int _pos = 0;
  int _end = 0;
  bool _skipLf = false;
  bool _cut = false;

  /// At least one line was longer than the limit.
  bool get cut => _cut;

  String? next() {
    final StringBuffer sb = StringBuffer();
    int length = 0;
    bool any = false;
    int runStart = -1;
    void flushRun(int to) {
      if (runStart >= 0 && to > runStart) sb.write(String.fromCharCodes(_buf, runStart, to));
      runStart = -1;
    }

    while (true) {
      if (_pos >= _end) {
        flushRun(_end);
        final int r = _reader.read(_buf, 0, _buf.length);
        _end = r < 0 ? 0 : r;
        _pos = 0;
        if (_end == 0) return any ? sb.toString() : null;
      }
      final int c = _buf[_pos++];
      if (_skipLf) {
        _skipLf = false;
        if (c == 0x0A) continue;
      }
      any = true;
      if (c == 0x0A) {
        flushRun(_pos - 1);
        return sb.toString();
      }
      if (c == 0x0D) {
        flushRun(_pos - 1);
        _skipLf = true;
        return sb.toString();
      }
      if (length < _max) {
        if (runStart < 0) runStart = _pos - 1;
        length++;
      } else {
        flushRun(_pos - 1);
        _cut = true;
      }
    }
  }
}

/// Kotlin `Txt`.
abstract final class Txt {
  static bool _isSurrogate(int c) => c >= 0xD800 && c <= 0xDFFF;
  static bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;
  static bool _isLow(int c) => c >= 0xDC00 && c <= 0xDFFF;

  /// Drops control characters (except tab and newline), zero-width, soft-hyphen and direction-changing characters, and
  /// half of a broken pair. The joiners U+200C and U+200D stay: Persian, Hindi and joined emoji need them.
  static String strip(String s) {
    bool clean = true;
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      if (_unwanted(c) || _isSurrogate(c)) {
        clean = false;
        break;
      }
    }
    if (clean) return s;
    final StringBuffer b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      final bool lone = (_isHigh(c) && !(i + 1 < s.length && _isLow(s.codeUnitAt(i + 1)))) ||
          (_isLow(c) && (i == 0 || !_isHigh(s.codeUnitAt(i - 1))));
      if (!_unwanted(c) && !lone) b.writeCharCode(c);
    }
    return b.toString();
  }

  /// At most [max] characters, never half of a pair.
  static String cut(String s, int max) {
    final String t = s.take(max);
    return (t.length < s.length && t.isNotEmpty && _isHigh(t.codeUnitAt(t.length - 1))) ? t.dropLast(1) : t;
  }

  static bool _unwanted(int c) =>
      (c < 0x20 && c != 0x0A && c != 0x09 && c != 0x0D) ||
      (c >= 0x7F && c <= 0x9F) ||
      c == 0xAD ||
      c == 0x200B ||
      c == 0x200E ||
      c == 0x200F ||
      (c >= 0x202A && c <= 0x202E) ||
      (c >= 0x2060 && c <= 0x2069) ||
      c == 0xFEFF ||
      c == 0xFFFE ||
      c == 0xFFFF;

  /// One plain-text line: tags and entities gone, spaces collapsed.
  static String line(String? raw, int max) => cut(_plain(strip((raw ?? '').take(max * 4 + 1000))), max).kotlinTrim();

  static List<String> lines(String? raw, int maxField) => <String>[
        for (final String l in TextUtils.linesOf(strip((raw ?? '').take(maxField))))
          if (_again(l) case final String a when a.isNotEmpty) a,
      ];

  static String _plain(String s) => _again(TextUtils.clean(s));

  /// Characters that were hidden behind entities ("&#x202E;") come out of the cleaning, so look once more.
  static String _again(String s) {
    final String it = strip(s);
    return it.length == s.length ? s : TextUtils.clean(it);
  }

  /// http(s) with a host and no user name; anything else (file:, content:, javascript:, intent:) is not a link.
  static String? link(String? raw) {
    final String s = (raw ?? '').kotlinTrim();
    if (s.length < 8 || s.length > 2000) return null;
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      if (KotlinChar.isWhitespace(c) || c < 0x20) return null;
    }
    if (!s.startsWithIgnoreCase('http://') && !s.startsWithIgnoreCase('https://')) return null;
    final String? u = TextUtils.resolveUrl(s, '');
    if (u == null) return null;
    return u.substringAfter('://').substringBefore('/').contains('@') ? null : u;
  }

  static final RegExp _wholeNumber = RegExp(r'^[0-9]{1,9}\.0{1,20}$');

  /// "8.0" -> "8"; other numbers exactly as given.
  static String number(String? raw) {
    final String s = (raw ?? '').kotlinTrim();
    return _wholeNumber.hasMatch(s) ? s.substringBefore('.') : s;
  }
}
