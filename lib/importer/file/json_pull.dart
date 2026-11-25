// Port of importer/file/JsonPull.kt: a small streaming JSON reader, and the tree helpers the formats use.
import 'dart:collection';
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'photos.dart';

/// Kotlin `JsonDamaged` (an IOException).
final class JsonDamaged extends JavaIOException {
  const JsonDamaged(String super.message);
}

/// Kotlin `JsonPull`: never holds more than one element; never recurses past [ImportLimits.maxJsonDepth] (deeper values
/// are skipped without recursion); a long string becomes a file in the staging folder when it is picture data, and is
/// cut otherwise. Real line breaks inside strings are accepted, because exports have them.
final class JsonPull {
  JsonPull(this._reader, this._limits, this._staging);

  final Reader _reader;
  final ImportLimits _limits;
  final Staging? _staging;
  final Uint16List _buf = Uint16List(8192);
  int _pos = 0;
  int _end = 0;
  int _nodes = 0;
  int _chars = 0;

  /// Why the last [element] is not complete, or null.
  String? trouble;

  bool _fill() {
    final int r = _reader.read(_buf, 0, _buf.length);
    _end = r < 0 ? 0 : r;
    _pos = 0;
    return _end > 0;
  }

  int _peekRaw() => (_pos < _end || _fill()) ? _buf[_pos] : -1;

  int _nextRaw() => (_pos < _end || _fill()) ? _buf[_pos++] : -1;

  int _peek() {
    while (true) {
      final int c = _peekRaw();
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0xFEFF) {
        _pos++;
      } else {
        return c;
      }
    }
  }

  void _expect(String c) {
    if (_peek() != c.codeUnitAt(0)) throw JsonDamaged('expected $c');
    _pos++;
  }

  /// The next character that is not white space, or null at the end.
  String? peekChar() {
    final int c = _peek();
    return c < 0 ? null : String.fromCharCode(c);
  }

  static const int _lbrace = 0x7B, _rbrace = 0x7D, _lbracket = 0x5B, _rbracket = 0x5D, _comma = 0x2C, _colon = 0x3A;
  static const int _quote = 0x22, _backslash = 0x5C;

  /// Calls [onItem] before each element of an array; it must consume exactly one value.
  void array(void Function(int index) onItem) {
    _expect('[');
    if (_peek() == _rbracket) {
      _pos++;
      return;
    }
    int i = 0;
    while (true) {
      onItem(i++);
      switch (_peek()) {
        case _comma:
          _pos++;
          if (_peek() == _rbracket) {
            _pos++;
            return;
          }
        case _rbracket:
          _pos++;
          return;
        default:
          throw const JsonDamaged('array');
      }
    }
  }

  /// Calls [onKey] before each value of an object; it must consume exactly one value.
  void obj(void Function(String key) onKey) {
    _expect('{');
    if (_peek() == _rbrace) {
      _pos++;
      return;
    }
    while (true) {
      if (_peek() != _quote) throw const JsonDamaged('key');
      final String key = _string(1000, spool: false);
      _expect(':');
      onKey(key);
      switch (_peek()) {
        case _comma:
          _pos++;
          if (_peek() == _rbrace) {
            _pos++;
            return;
          }
        case _rbrace:
          _pos++;
          return;
        default:
          throw const JsonDamaged('object');
      }
    }
  }

  /// One whole value as a tree. Sets [trouble] when part of it was left out. [fresh] false: the caller keeps the
  /// earlier values too, so the size limits go on counting.
  JsonElement element({bool fresh = true}) {
    if (fresh) {
      _nodes = 0;
      _chars = 0;
    }
    trouble = null;
    return _value(0);
  }

  JsonElement _value(int depth) {
    final int c = _peek();
    if (depth > _limits.maxJsonDepth) {
      trouble = 'It is nested too deeply.';
      skip();
      return JsonNull.instance;
    }
    if (++_nodes > _limits.maxJsonNodes) {
      trouble = 'It is too big.';
      skip();
      return JsonNull.instance;
    }
    switch (c) {
      case _lbrace:
        final LinkedHashMap<String, JsonElement> map = LinkedHashMap<String, JsonElement>();
        obj((String k) => map[k] = _value(depth + 1));
        return JsonObject(map);
      case _lbracket:
        final List<JsonElement> list = <JsonElement>[];
        array((_) => list.add(_value(depth + 1)));
        return JsonArray(list);
      case _quote:
        return JsonPrimitive(_string(_limits.maxStringChars, spool: true));
      case -1:
        throw const JsonDamaged('ends early');
      default:
        return _literal();
    }
  }

  JsonElement _literal() {
    final StringBuffer sb = StringBuffer();
    int length = 0;
    while (true) {
      final int c = _peekRaw();
      if (c < 0) break;
      if (!KotlinChar.isLetterOrDigit(c) && c != 0x2D && c != 0x2B && c != 0x2E) break;
      sb.writeCharCode(c);
      length++;
      _pos++;
      if (length > 64) throw const JsonDamaged('literal');
    }
    final String s = sb.toString();
    switch (s) {
      case 'true':
        return JsonPrimitive(true);
      case 'false':
        return JsonPrimitive(false);
      case 'null':
        return JsonNull.instance;
      default:
        if (s.isEmpty ||
            !(s.codeUnitAt(0) == 0x2D || KotlinChar.isDigit(s.codeUnitAt(0))) ||
            kotlinToDoubleOrNull(s) == null) {
          throw const JsonDamaged('literal');
        }
        return JsonLiteral(s, isString: false); // kotlinx JsonUnquotedLiteral
    }
  }

  /// Reads past one value of any depth, keeping nothing.
  void skip() {
    int depth = 0;
    while (true) {
      final int c = _peek();
      switch (c) {
        case -1:
          throw const JsonDamaged('ends early');
        case _lbrace || _lbracket:
          depth++;
          _pos++;
        case _rbrace || _rbracket:
          depth--;
          _pos++;
        case _comma || _colon:
          if (depth == 0) throw const JsonDamaged('value');
          _pos++;
        case _quote:
          _skipString();
        default:
          if (KotlinChar.isLetterOrDigit(c) || c == 0x2D) {
            _literal();
          } else {
            throw const JsonDamaged('value');
          }
      }
      if (depth <= 0) return;
    }
  }

  void _skipString() {
    _pos++;
    while (true) {
      switch (_nextRaw()) {
        case -1:
          throw const JsonDamaged('string');
        case _backslash:
          if (_nextRaw() < 0) throw const JsonDamaged('string');
        case _quote:
          return;
      }
    }
  }

  String _string(int max, {required bool spool}) {
    _pos++; // opening quote
    final StringBuffer sb = StringBuffer();
    int sbLength = 0;
    StagingBlobWriter? blob;
    bool dropping = false;
    try {
      while (true) {
        int c = _nextRaw();
        if (c < 0) throw const JsonDamaged('string');
        if (c == _quote) break;
        if (c == _backslash) c = _escape();
        if (dropping) continue;
        sb.writeCharCode(c & 0xFFFF);
        sbLength++;
        if (blob == null && ++_chars > _maxTreeChars) {
          dropping = true;
          trouble = 'It is too big.';
        }
        final StagingBlobWriter? w = blob;
        if (w != null) {
          if (sbLength >= 16 * 1024) {
            w.append(sb.toString());
            sb.clear();
            sbLength = 0;
          }
        } else if (sbLength >= max) {
          final Staging? staging = _staging;
          final String text = sb.toString();
          if (spool && staging != null && looksLikePicture(text)) {
            blob = staging.blobWriter()..append(text);
            sb.clear();
            sbLength = 0;
          } else {
            dropping = true;
            trouble = 'Some of its text is too long and was cut.';
          }
        }
      }
    } on Object {
      blob?.abort();
      rethrow;
    }
    final StagingBlobWriter? w = blob;
    if (w == null) return sb.toString();
    w.append(sb.toString());
    final String token = w.finish();
    if (token.isEmpty) trouble = 'A photo is too big and was left out.';
    return token;
  }

  int _escape() {
    final int e = _nextRaw();
    switch (e) {
      case 0x6E: // n
        return 0x0A;
      case 0x72: // r
        return 0x0D;
      case 0x74: // t
        return 0x09;
      case 0x62: // b
        return 0x08;
      case 0x66: // f
        return 0x0C;
      case 0x75: // u
        int v = 0;
        for (int i = 0; i < 4; i++) {
          final int r = _nextRaw();
          final int d = _javaHexDigit(r < 0 ? 0 : r);
          if (d < 0) throw const JsonDamaged('escape');
          v = v * 16 + d;
        }
        return v;
      case -1:
        throw const JsonDamaged('escape');
      default:
        return e;
    }
  }

  /// Java `Character.digit(c, 16)`: a Unicode decimal digit, or a Latin or fullwidth Latin letter a-f / A-F.
  static int _javaHexDigit(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    if (c >= 0xFF21 && c <= 0xFF26) return c - 0xFF21 + 10;
    if (c >= 0xFF41 && c <= 0xFF46) return c - 0xFF41 + 10;
    if (KotlinChar.isDigit(c)) {
      // Every Nd run is ten long and starts at its zero.
      int zero = c;
      while (zero > 0 && KotlinChar.isDigit(zero - 1) && c - zero < 9) {
        zero--;
      }
      return (c - zero) % 10;
    }
    return -1;
  }

  /// Text one tree may hold in memory; photos do not count, they go to disk.
  static const int _maxTreeChars = 16000000;

  /// Base64 or a data: image, judged on its first characters.
  static bool looksLikePicture(String s) {
    final String head = s.substring(0, s.length < 300 ? s.length : 300).kotlinTrimStart();
    if (head.startsWithIgnoreCase('data:image/')) return true;
    final String first = head.take(64);
    if (first.length != 64) return false;
    for (int i = 0; i < first.length; i++) {
      final int c = first.codeUnitAt(i);
      final bool ok = (c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          (c >= 0x30 && c <= 0x39) ||
          c == 0x2B ||
          c == 0x2F ||
          c == 0x0A ||
          c == 0x0D;
      if (!ok) return false;
    }
    return true;
  }
}

// ---- tree helpers ---------------------------------------------------------------------------------------------------

/// Kotlin's `JsonObject.any/text/nameOf/items/objects/texts/flag/isString` extension functions.
extension JsonObjectTree on JsonObject {
  /// The first of [names] that is there and not null.
  JsonElement? any(List<String> names) {
    for (final String n in names) {
      final JsonElement? v = content[n];
      if (v != null && v is! JsonNull) return v;
    }
    return null;
  }

  /// A string or number as text; null for anything else.
  String? text(List<String> names) {
    final JsonElement? v = any(names);
    return v is JsonPrimitive ? v.content : null;
  }

  String? nameOf(String key) {
    final JsonElement? v = any(<String>[key]);
    if (v is JsonPrimitive) return v.content;
    if (v is JsonObject) return v.text(const <String>['name']);
    return null;
  }

  List<JsonElement> items(List<String> names) {
    final JsonElement? v = any(names);
    return v is JsonArray ? v.content : const <JsonElement>[];
  }

  List<JsonObject> objects(List<String> names) => items(names).whereType<JsonObject>().toList();

  /// Strings of an array (or one string); objects give their name.
  List<String> texts(List<String> names) {
    final JsonElement? v = any(names);
    if (v is JsonPrimitive) return <String>[v.content];
    if (v is JsonArray) {
      return <String>[
        for (final JsonElement it in v.content)
          if (it is JsonPrimitive && it is! JsonNull)
            it.content
          else if (it is JsonObject && it.text(const <String>['name']) != null)
            it.text(const <String>['name'])!,
      ];
    }
    return const <String>[];
  }

  bool flag(String name) => const <String>{'true', '1', 'yes'}.contains(text(<String>[name])?.kotlinLowercase());

  bool isString(String name) {
    final JsonElement? v = content[name];
    return v is JsonPrimitive && v.isString;
  }
}
