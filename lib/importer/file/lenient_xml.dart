// Port of importer/file/LenientXml.kt: a streaming reader for XML that is not well formed.
import 'dart:collection';
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import '../jsoup/jsoup.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'json_pull.dart';
import 'photos.dart';
import 'safety.dart';

/// Kotlin `XmlEvent`.
sealed class XmlEvent {
  const XmlEvent();
}

/// Kotlin `XmlEvent.Start`: [name] and attribute names are lower case.
final class XmlEventStart extends XmlEvent {
  const XmlEventStart(this.name, this.attrs, this.closed);

  final String name;
  final Map<String, String> attrs;
  final bool closed;
}

/// Kotlin `XmlEvent.End`.
final class XmlEventEnd extends XmlEvent {
  const XmlEventEnd(this.name);

  final String name;
}

/// Kotlin `XmlEvent.Text`.
final class XmlEventText extends XmlEvent {
  const XmlEventText(this.text);

  final String text;
}

/// Kotlin `LenientXml`: a streaming reader for XML that is not well formed (MX2 and FDX rarely are): unescaped quotes
/// and ampersands, control characters, odd attribute names, missing end tags. It knows no DTD, fetches nothing and
/// expands no declared entity; a file that declares one is refused. Flat, no recursion: depth costs nothing.
final class LenientXml {
  LenientXml(this._reader, this._limits, this._staging);

  final Reader _reader;
  final ImportLimits _limits;
  final Staging? _staging;
  final Uint16List _buf = Uint16List(16 * 1024);
  int _pos = 0;
  int _end = 0;
  bool _cutShort = false;

  /// The input ended inside a tag, a comment or a quoted value.
  bool get cutShort => _cutShort;

  /// Makes [n] characters available at [_pos] if the input has them.
  bool _ensure(int n) {
    if (_end - _pos >= n) return true;
    if (_pos > 0) {
      _buf.setRange(0, _end - _pos, _buf, _pos);
      _end -= _pos;
      _pos = 0;
    }
    while (_end - _pos < n) {
      final int r = _reader.read(_buf, _end, _buf.length - _end);
      if (r < 0) return false;
      _end += r;
    }
    return true;
  }

  /// The char at [_pos] + [i], or -1.
  int _peek([int i = 0]) => _ensure(i + 1) ? _buf[_pos + i] : -1;

  bool _at(String s) {
    if (!_ensure(s.length)) return false;
    for (int i = 0; i < s.length; i++) {
      if (!KotlinChar.equalsIgnoreCase(_buf[_pos + i], s.codeUnitAt(i))) return false;
    }
    return true;
  }

  static const int _lt = 0x3C, _gt = 0x3E, _slash = 0x2F, _bang = 0x21, _question = 0x3F, _underscore = 0x5F;
  static const int _space = 0x20;

  XmlEvent? next() {
    while (true) {
      final int c = _peek();
      if (c < 0) return null;
      if (c != _lt) return _text();
      final int d = _peek(1);
      if (_at('<!--')) {
        _skipPast('-->');
      } else if (_at('<![CDATA[')) {
        _pos += 9;
        return XmlEventText(_until(']]>', decode: false));
      } else if (d == _bang) {
        _doctype();
      } else if (d == _question) {
        _skipPast('?>');
      } else if (d == _slash) {
        _pos += 2;
        final XmlEventEnd e = XmlEventEnd(_name());
        _skipPast('>');
        return e;
      } else if (d >= 0 && (KotlinChar.isLetter(d) || d == _underscore) && _startsTag()) {
        _pos++;
        return _start();
      } else {
        return _text();
      }
    }
  }

  void _skipPast(String s) {
    while (_ensure(1)) {
      if (_at(s)) {
        _pos += s.length;
        return;
      }
      _pos++;
    }
    _cutShort = true;
  }

  bool _nameAt(int i) {
    final int c = _peek(i);
    return c >= 0 && _isNameChar(c);
  }

  bool _spaceAt(int i) {
    final int c = _peek(i);
    return c >= 0 && c <= _space;
  }

  /// At "<" and a letter: a tag, or words ("if <b and stir")? In a tag, a word after the name stands before "=". Looks
  /// a little way only.
  bool _startsTag() {
    int i = 1;
    while (_nameAt(i)) {
      if (++i > 100) return true;
    }
    final int after = _peek(i);
    if (after < 0 || after > _space) return true;
    while (_spaceAt(i)) {
      if (++i > 300) return true;
    }
    final int word = i;
    while (_nameAt(i)) {
      if (++i > 400) return true;
    }
    if (i == word) return true;
    while (_spaceAt(i)) {
      if (++i > 500) return true;
    }
    final int c = _peek(i);
    if (c < 0) return false;
    return !(_isNameChar(c) || c == 0x2C || c == 0x29 || c == _lt || c == _gt || c == 0x3B);
  }

  /// Skipped, never read. Declared entities are the billion-laughs and outside-file tricks: refuse the file.
  void _doctype() {
    int brackets = 0;
    while (_ensure(1)) {
      if (_at('<!ENTITY')) throw const ImportRefused(RefusalReason.unsafeXml);
      switch (_buf[_pos++]) {
        case 0x5B:
          brackets++;
        case 0x5D:
          brackets--;
        case _gt:
          if (brackets <= 0) return;
      }
    }
    _cutShort = true;
  }

  static bool _isNameChar(int c) =>
      KotlinChar.isLetterOrDigit(c) || c == _underscore || c == 0x2D || c == 0x2E || c == 0x3A;

  String _name() {
    final StringBuffer sb = StringBuffer();
    int length = 0;
    while (true) {
      final int c = _peek();
      if (c < 0) break;
      if (!_isNameChar(c)) break;
      if (length < 200) {
        sb.writeCharCode(c);
        length++;
      }
      _pos++;
    }
    return sb.toString().kotlinLowercase();
  }

  void _skipSpace() {
    while (true) {
      final int c = _peek();
      if (c < 0) return;
      if (c > _space) return;
      _pos++;
    }
  }

  XmlEventStart _start() {
    final String name = _name();
    final LinkedHashMap<String, String> attrs = LinkedHashMap<String, String>();
    while (true) {
      _skipSpace();
      final int c = _peek();
      if (c < 0) {
        _cutShort = true;
        return XmlEventStart(name, attrs, false);
      }
      if (c == _gt) {
        _pos++;
        return XmlEventStart(name, attrs, false);
      } else if (c == _slash) {
        _pos++;
        if (_peek() == _gt) {
          _pos++;
          return XmlEventStart(name, attrs, true);
        }
      } else if (c == _lt) {
        return XmlEventStart(name, attrs, false); // a tag that was never closed
      } else if (!_isNameChar(c)) {
        _pos++;
      } else {
        final String key = _name();
        _skipSpace();
        String value = '';
        if (_peek() == 0x3D) {
          _pos++;
          _skipSpace();
          value = _attributeValue();
        }
        if (attrs.length < 100) attrs.putIfAbsent(key, () => value);
      }
    }
  }

  String _attributeValue() {
    final int q = _peek();
    if (q < 0) return '';
    final StringBuffer sb = StringBuffer();
    int length = 0;
    if (q != 0x22 && q != 0x27) {
      while (true) {
        final int c = _peek();
        if (c < 0) break;
        if (c <= _space || c == _gt) break;
        if (length < _limits.maxFieldChars) {
          sb.writeCharCode(c);
          length++;
        }
        _pos++;
      }
      return _decode(sb.toString());
    }
    _pos++;
    while (true) {
      final int c = _peek();
      if (c < 0) {
        _cutShort = true;
        break;
      }
      if (c == q && _endsValue()) {
        _pos++;
        break;
      }
      if (length < _limits.maxFieldChars) {
        sb.writeCharCode(c);
        length++;
      }
      _pos++;
    }
    return _decode(sb.toString());
  }

  /// A quote ends the value only when what follows can follow a value: 6" pan inside a value does not.
  bool _endsValue() {
    int i = 1;
    int c = _peek(i);
    if (c < 0) return true;
    if (c == _gt || c == _question || (c == _slash && _peek(i + 1) == _gt)) return true;
    if (c > _space) return false;
    while (c <= _space) {
      if (++i > 200) return true;
      c = _peek(i);
      if (c < 0) return true;
    }
    if (c == _gt || c == _question || (c == _slash && _peek(i + 1) == _gt)) return true;
    if (!_isNameChar(c)) return false;
    while (_isNameChar(c)) {
      if (++i > 300) return false;
      c = _peek(i);
      if (c < 0) return true;
    }
    while (c <= _space) {
      if (++i > 400) return false;
      c = _peek(i);
      if (c < 0) return true;
    }
    return c == 0x3D;
  }

  XmlEventText _text() => XmlEventText(_until('<', decode: true));

  /// Text up to [stop] ("<" is left for the next call); long picture data goes to the staging folder, other text is
  /// cut.
  String _until(String stop, {required bool decode}) {
    final StringBuffer sb = StringBuffer();
    int sbLength = 0;
    StagingBlobWriter? blob;
    bool? notPicture;
    try {
      bool first = true;
      while (_ensure(1)) {
        if (stop == '<') {
          // A "<" that starts no tag is text.
          if (!first && _buf[_pos] == _lt) {
            final int d = _peek(1);
            if (d < 0 || d == _slash || d == _bang || d == _question || ((KotlinChar.isLetter(d) || d == _underscore) && _startsTag())) {
              break;
            }
          }
        } else if (_at(stop)) {
          _pos += stop.length;
          break;
        }
        first = false;
        final int c = _buf[_pos++];
        final StagingBlobWriter? w = blob;
        if (w == null && sbLength >= _limits.maxStringChars) {
          // While text is dropped the buffer does not change, so neither does the answer: ask once.
          final Staging? staging = _staging;
          final bool picture = staging != null && (notPicture == null ? JsonPull.looksLikePicture(sb.toString()) : false);
          if (!picture) notPicture = true;
          if (picture) {
            final String text = sb.toString();
            blob = staging.blobWriter()..append(text);
            sb.clear();
            sbLength = 0;
          } else {
            continue;
          }
        }
        sb.writeCharCode(c);
        sbLength++;
        if (w != null && sbLength >= 16 * 1024) {
          w.append(sb.toString());
          sb.clear();
          sbLength = 0;
        }
      }
    } on Object {
      blob?.abort();
      rethrow;
    }
    final StagingBlobWriter? b = blob;
    if (b != null) {
      b.append(sb.toString());
      return b.finish();
    }
    return decode ? _decode(sb.toString()) : sb.toString();
  }

  /// Built-in and numeric character references only; a bare & stays as it is.
  static String _decode(String s) => s.contains('&') ? Jsoup.unescapeEntities(s, false) : s;
}
