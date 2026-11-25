// kotlinx-serialization-json 1.13.0 `Json { isLenient = true; allowTrailingComma = true; allowComments = true }
// .parseToJsonElement(text)`, the parser JsonLdExtractor reads every `<script type="application/ld+json">` with.
//
// A copy of kotlinx's JsonTreeReader over its StringJsonLexerWithComments, built on the non-lenient copy in
// lib/domain/tidy/organize.dart (`_KotlinxTreeReader`). The lenient differences: object keys may be unquoted
// (`consumeStringLenient`), a trailing comma before `]` or `}` is allowed, and `//` and `/* */` comments are skipped
// wherever whitespace may stand. Values keep kotlinx's literal text: `1200` is `JsonLiteral('1200', isString: false)`,
// so `content` prints exactly what the page wrote. Throws [FormatException] where kotlinx throws.
import '../domain/kotlinx_json.dart';

/// kotlinx `Json.parseToJsonElement` with the importer's lenient configuration.
JsonElement parseLenientJson(String text) => _LenientTreeReader(text).readDocument();

final class _LenientTreeReader {
  _LenientTreeReader(this.s);

  final String s;
  int _pos = 0;
  int _depth = 0;

  /// kotlinx 1.13's nesting limit (see `AiJson.maxNestingDepth`).
  static const int _maxDepth = 400;

  static const int _other = 0, _string = 1, _stringEsc = 2, _whitespace = 3, _comma = 4, _colon = 5;
  static const int _beginObj = 6, _endObj = 7, _beginList = 8, _endList = 9, _eof = 10, _invalid = 127;

  static int _classOf(int c) {
    if (c >= 0x7E) return _other;
    switch (c) {
      case 0x09 || 0x0A || 0x0D || 0x20:
        return _whitespace;
      case 0x2C:
        return _comma;
      case 0x3A:
        return _colon;
      case 0x7B:
        return _beginObj;
      case 0x7D:
        return _endObj;
      case 0x5B:
        return _beginList;
      case 0x5D:
        return _endList;
      case 0x22:
        return _string;
      case 0x5C:
        return _stringEsc;
    }
    return c < 0x20 ? _invalid : _other;
  }

  Never _fail(String message) => throw FormatException(message, s, _pos < 0 ? s.length : _pos);

  /// StringJsonLexerWithComments.skipWhitespaces.
  int _skip() {
    int current = _pos;
    while (current < s.length) {
      final int c = s.codeUnitAt(current);
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
        current++;
        continue;
      }
      if (c == 0x2F && current + 1 < s.length) {
        final int d = s.codeUnitAt(current + 1);
        if (d == 0x2F) {
          final int nl = s.indexOf('\n', current + 2);
          current = nl == -1 ? s.length : nl + 1;
          continue;
        }
        if (d == 0x2A) {
          final int close = s.indexOf('*/', current + 2);
          if (close == -1) {
            _pos = s.length;
            _fail('Expected end of the block comment: "*/", but had EOF instead');
          }
          current = close + 2;
          continue;
        }
      }
      break;
    }
    _pos = current;
    return current;
  }

  JsonElement readDocument() {
    final JsonElement result = _read();
    if (_consumeNextToken() != _eof) _fail('Expected EOF after parsing');
    return result;
  }

  int _peekNextToken() {
    final int p = _skip();
    return p < s.length ? _classOf(s.codeUnitAt(p)) : _eof;
  }

  int _consumeNextToken() {
    final int p = _skip();
    if (p >= s.length) return _eof;
    _pos = p + 1;
    return _classOf(s.codeUnitAt(p));
  }

  void _consumeExpected(int expectedChar) {
    final int p = _skip();
    if (p >= s.length) _fail('Unexpected EOF');
    _pos = p + 1;
    if (s.codeUnitAt(p) != expectedChar) _fail('Unexpected JSON token');
  }

  bool _canConsumeValue() {
    final int p = _skip();
    if (p >= s.length) return false;
    final int c = s.codeUnitAt(p);
    return !(c == 0x7D || c == 0x5D || c == 0x3A || c == 0x2C);
  }

  JsonElement _read() => switch (_peekNextToken()) {
        _string => JsonLiteral(_consumeString(), isString: true),
        _other => _literal(_consumeStringLenient()),
        _beginObj => _readObject(),
        _beginList => _readArray(),
        _ => _fail('Cannot read Json element because of unexpected token'),
      };

  static JsonElement _literal(String text) => text == 'null' ? JsonNull.instance : JsonLiteral(text, isString: false);

  void _enter() {
    if (++_depth > _maxDepth) _fail('Json input is too nested');
  }

  JsonObject _readObject() {
    _enter();
    int lastToken = _consumeNextToken(); // '{'
    if (_peekNextToken() == _comma) _fail('Unexpected leading comma');
    final Map<String, JsonElement> result = <String, JsonElement>{};
    while (_canConsumeValue()) {
      final String key = _consumeStringLenient();
      _consumeExpected(0x3A);
      result[key] = _read();
      lastToken = _consumeNextToken();
      if (lastToken == _comma) continue;
      if (lastToken == _endObj) break;
      _fail('Expected end of the object or comma');
    }
    if (lastToken == _beginObj || lastToken == _comma) _consumeExpected(0x7D);
    _depth--;
    return JsonObject(result);
  }

  JsonArray _readArray() {
    _enter();
    int lastToken = _consumeNextToken(); // '['
    if (_peekNextToken() == _comma) _fail('Unexpected leading comma');
    final List<JsonElement> result = <JsonElement>[];
    while (_canConsumeValue()) {
      result.add(_read());
      lastToken = _consumeNextToken();
      if (lastToken == _comma) continue;
      if (lastToken != _endList) _fail('Expected end of the array or comma');
      break;
    }
    if (lastToken == _beginList || lastToken == _comma) _consumeExpected(0x5D);
    _depth--;
    return JsonArray(result);
  }

  String _consumeString() {
    final int p = _skip();
    if (p >= s.length || s.codeUnitAt(p) != 0x22) _fail('Expected quotation mark');
    _pos = p + 1;
    final StringBuffer out = StringBuffer();
    int last = _pos;
    while (true) {
      if (_pos >= s.length) _fail('Unexpected EOF');
      final int c = s.codeUnitAt(_pos);
      if (c == 0x22) break;
      if (c != 0x5C) {
        _pos++;
        continue;
      }
      out.write(s.substring(last, _pos));
      _pos++;
      if (_pos >= s.length) _fail('Expected escape sequence to continue, got EOF');
      final int e = s.codeUnitAt(_pos++);
      if (e == 0x75) {
        if (_pos + 4 >= s.length) _fail('Unexpected EOF during unicode escape');
        int code = 0;
        for (int i = 0; i < 4; i++) {
          code = (code << 4) + _hex(s.codeUnitAt(_pos + i));
        }
        out.writeCharCode(code);
        _pos += 4;
      } else {
        final int? ch = switch (e) {
          0x62 => 0x08,
          0x74 => 0x09,
          0x6E => 0x0A,
          0x66 => 0x0C,
          0x72 => 0x0D,
          0x2F || 0x22 || 0x5C => e,
          _ => null,
        };
        if (ch == null) _fail('Invalid escaped char');
        out.writeCharCode(ch);
      }
      last = _pos;
    }
    out.write(s.substring(last, _pos));
    _pos++;
    return out.toString();
  }

  int _hex(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    _fail('Invalid toHexChar char');
  }

  String _consumeStringLenient() {
    final int p = _skip();
    if (p >= s.length) _fail('EOF');
    final int token = _classOf(s.codeUnitAt(p));
    if (token == _string) return _consumeString();
    if (token != _other) _fail('Expected beginning of the string');
    int end = p;
    while (end < s.length && _classOf(s.codeUnitAt(end)) == _other) {
      end++;
    }
    _pos = end;
    return s.substring(p, end);
  }
}
