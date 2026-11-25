// Port of the parts of OkHttp 5.5.1's `HttpUrl` the importer uses: `toHttpUrlOrNull()`, `resolve(link)`,
// `toString()`, `scheme`, `host`, `port`. The importer compares and stores these strings (a recipe's sourceUrl, its
// photo URL), so the canonical form matters: lower-case host, IDN to punycode, IPv6 shortened, default port dropped,
// an empty path made "/", dot segments resolved, and OkHttp's own percent-encoding sets.
//
// Dart's `Uri` canonicalises differently (it keeps `\`, encodes other characters, has no IDN), so it is not used.
//
// Accepted difference: OkHttp maps a non-ASCII host through the full UTS #46 table. Here a host is mapped with NFKC
// and Unicode lower case (which is what that table does for every letter a real host name uses), then punycoded and
// checked the same way. Exotic code points the table disallows or maps specially may differ.
import 'dart:convert';

import '../domain/kotlin_compat.dart';

/// OkHttp `HttpUrl`: an http or https URL in canonical form.
final class HttpUrl {
  HttpUrl._(this.scheme, this._encodedUsername, this._encodedPassword, this.host, this.port, this._pathSegments,
      this._encodedQuery, this._encodedFragment)
      : _url = _render(scheme, _encodedUsername, _encodedPassword, host, port, _pathSegments, _encodedQuery,
            _encodedFragment);

  /// "http" or "https".
  final String scheme;
  final String _encodedUsername;
  final String _encodedPassword;

  /// The canonical host: lower case, punycode, an IPv6 address without brackets.
  final String host;
  final int port;
  final List<String> _pathSegments;
  final String? _encodedQuery;
  final String? _encodedFragment;
  final String _url;

  /// Kotlin `String.toHttpUrlOrNull()`.
  static HttpUrl? parse(String input) {
    try {
      return _Builder().parse(null, input).build();
    } on ArgumentError {
      return null;
    }
  }

  /// OkHttp `HttpUrl.resolve(link)`: [link] against this URL, or null when it is not a usable http(s) URL.
  HttpUrl? resolve(String link) {
    try {
      return _Builder().parse(this, link).build();
    } on ArgumentError {
      return null;
    }
  }

  /// The path, query and fragment as OkHttp encodes them.
  String get encodedPath => '/${_pathSegments.join('/')}';
  String? get encodedQuery => _encodedQuery;
  String? get encodedFragment => _encodedFragment;

  static int defaultPort(String scheme) => scheme == 'http' ? 80 : (scheme == 'https' ? 443 : -1);

  @override
  String toString() => _url;

  @override
  bool operator ==(Object other) => other is HttpUrl && other._url == _url;

  @override
  int get hashCode => _url.hashCode;

  static String _render(String scheme, String user, String pass, String host, int port, List<String> path,
      String? query, String? fragment) {
    final StringBuffer b = StringBuffer()
      ..write(scheme)
      ..write('://');
    if (user.isNotEmpty || pass.isNotEmpty) {
      b.write(user);
      if (pass.isNotEmpty) {
        b
          ..write(':')
          ..write(pass);
      }
      b.write('@');
    }
    if (host.contains(':')) {
      b
        ..write('[')
        ..write(host)
        ..write(']');
    } else {
      b.write(host);
    }
    if (port != defaultPort(scheme)) {
      b
        ..write(':')
        ..write(port);
    }
    for (final String s in path) {
      b
        ..write('/')
        ..write(s);
    }
    if (query != null) {
      b
        ..write('?')
        ..write(query);
    }
    if (fragment != null) {
      b
        ..write('#')
        ..write(fragment);
    }
    return b.toString();
  }
}

const String _usernameEncodeSet = ' "\':;<=>@[]^`{}|/\\?#';
const String _passwordEncodeSet = ' "\':;<=>@[]^`{}|/\\?#';
const String _pathSegmentEncodeSet = ' "<>^`{}|/\\?#';
const String _queryEncodeSet = ' "\'<>#';
const String _fragmentEncodeSet = '';

final class _Builder {
  String? scheme;
  String encodedUsername = '';
  String encodedPassword = '';
  String? host;
  int port = -1;
  final List<String> encodedPathSegments = <String>[''];
  String? encodedQuery;
  String? encodedFragment;

  HttpUrl build() {
    if (scheme == null) throw ArgumentError('scheme == null');
    if (host == null) throw ArgumentError('host == null');
    return HttpUrl._(scheme!, encodedUsername, encodedPassword, host!, port != -1 ? port : HttpUrl.defaultPort(scheme!),
        List<String>.unmodifiable(encodedPathSegments), encodedQuery, encodedFragment);
  }

  _Builder parse(HttpUrl? base, String input) {
    int pos = _indexOfFirstNonAsciiWhitespace(input, 0, input.length);
    final int limit = _indexOfLastNonAsciiWhitespace(input, pos, input.length);

    // Scheme.
    final int schemeDelimiterOffset = _schemeDelimiterOffset(input, pos, limit);
    if (schemeDelimiterOffset != -1) {
      if (_startsWithAsciiIgnoreCase(input, 'https:', pos)) {
        scheme = 'https';
        pos += 'https:'.length;
      } else if (_startsWithAsciiIgnoreCase(input, 'http:', pos)) {
        scheme = 'http';
        pos += 'http:'.length;
      } else {
        throw ArgumentError('Expected URL scheme \'http\' or \'https\'');
      }
    } else if (base != null) {
      scheme = base.scheme;
    } else {
      throw ArgumentError('Expected URL scheme \'http\' or \'https\' but no scheme was found');
    }

    // Authority.
    bool hasUsername = false;
    bool hasPassword = false;
    final int slashCount = _slashCount(input, pos, limit);
    if (slashCount >= 2 || base == null || base.scheme != scheme) {
      pos += slashCount;
      while (true) {
        final int componentDelimiterOffset = _delimiterOffset(input, '@/\\?#', pos, limit);
        final int c = componentDelimiterOffset != limit ? input.codeUnitAt(componentDelimiterOffset) : -1;
        if (c == 0x40) {
          // '@': user info precedes.
          if (!hasPassword) {
            final int passwordColonOffset = _delimiterOffset(input, ':', pos, componentDelimiterOffset);
            final String canonicalUsername =
                _canonicalize(input, pos, passwordColonOffset, _usernameEncodeSet, alreadyEncoded: true);
            encodedUsername = hasUsername ? '$encodedUsername%40$canonicalUsername' : canonicalUsername;
            if (passwordColonOffset != componentDelimiterOffset) {
              hasPassword = true;
              encodedPassword = _canonicalize(
                  input, passwordColonOffset + 1, componentDelimiterOffset, _passwordEncodeSet,
                  alreadyEncoded: true);
            }
            hasUsername = true;
          } else {
            encodedPassword =
                '$encodedPassword%40${_canonicalize(input, pos, componentDelimiterOffset, _passwordEncodeSet, alreadyEncoded: true)}';
          }
          pos = componentDelimiterOffset + 1;
        } else {
          // Host info precedes.
          final int portColonOffset = _portColonOffset(input, pos, componentDelimiterOffset);
          if (portColonOffset + 1 < componentDelimiterOffset) {
            host = _toCanonicalHost(_percentDecode(input, pos, portColonOffset));
            port = _parsePort(input, portColonOffset + 1, componentDelimiterOffset);
            if (port == -1) throw ArgumentError('Invalid URL port');
          } else {
            host = _toCanonicalHost(_percentDecode(input, pos, portColonOffset));
            port = HttpUrl.defaultPort(scheme!);
          }
          if (host == null) throw ArgumentError('Invalid URL host');
          pos = componentDelimiterOffset;
          break;
        }
      }
    } else {
      // A relative link: copy the authority, and maybe the path and query.
      encodedUsername = base._encodedUsername;
      encodedPassword = base._encodedPassword;
      host = base.host;
      port = base.port;
      encodedPathSegments
        ..clear()
        ..addAll(base._pathSegments);
      if (pos == limit || input.codeUnitAt(pos) == 0x23) encodedQuery = base._encodedQuery;
    }

    // Resolve the relative path.
    final int pathDelimiterOffset = _delimiterOffset(input, '?#', pos, limit);
    _resolvePath(input, pos, pathDelimiterOffset);
    pos = pathDelimiterOffset;

    // Query.
    if (pos < limit && input.codeUnitAt(pos) == 0x3F) {
      final int queryDelimiterOffset = _delimiterOffset(input, '#', pos, limit);
      encodedQuery = _canonicalize(input, pos + 1, queryDelimiterOffset, _queryEncodeSet,
          alreadyEncoded: true, plusIsSpace: true);
      pos = queryDelimiterOffset;
    }

    // Fragment.
    if (pos < limit && input.codeUnitAt(pos) == 0x23) {
      encodedFragment =
          _canonicalize(input, pos + 1, limit, _fragmentEncodeSet, alreadyEncoded: true, unicodeAllowed: true);
    }
    return this;
  }

  void _resolvePath(String input, int startPos, int limit) {
    int pos = startPos;
    if (pos == limit) return; // Empty path: keep the base path as-is.
    final int c = input.codeUnitAt(pos);
    if (c == 0x2F || c == 0x5C) {
      encodedPathSegments
        ..clear()
        ..add('');
      pos++;
    } else {
      encodedPathSegments[encodedPathSegments.length - 1] = '';
    }
    int i = pos;
    while (i < limit) {
      final int segmentEnd = _delimiterOffset(input, '/\\', i, limit);
      final bool trailingSlash = segmentEnd < limit;
      _push(input, i, segmentEnd, trailingSlash);
      i = segmentEnd;
      if (trailingSlash) i++;
    }
  }

  void _push(String input, int pos, int limit, bool addTrailingSlash) {
    final String segment = _canonicalize(input, pos, limit, _pathSegmentEncodeSet, alreadyEncoded: true);
    if (segment == '.' || segment.equalsIgnoreCase('%2e')) return;
    if (segment == '..' ||
        segment.equalsIgnoreCase('%2e.') ||
        segment.equalsIgnoreCase('.%2e') ||
        segment.equalsIgnoreCase('%2e%2e')) {
      _pop();
      return;
    }
    if (encodedPathSegments.last.isEmpty) {
      encodedPathSegments[encodedPathSegments.length - 1] = segment;
    } else {
      encodedPathSegments.add(segment);
    }
    if (addTrailingSlash) encodedPathSegments.add('');
  }

  void _pop() {
    final String removed = encodedPathSegments.removeLast();
    if (removed.isEmpty && encodedPathSegments.isNotEmpty) {
      encodedPathSegments[encodedPathSegments.length - 1] = '';
    } else {
      encodedPathSegments.add('');
    }
  }
}

bool _isAsciiWs(int c) => c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D || c == 0x20;

int _indexOfFirstNonAsciiWhitespace(String s, int start, int end) {
  for (int i = start; i < end; i++) {
    if (!_isAsciiWs(s.codeUnitAt(i))) return i;
  }
  return end;
}

int _indexOfLastNonAsciiWhitespace(String s, int start, int end) {
  for (int i = end - 1; i >= start; i--) {
    if (!_isAsciiWs(s.codeUnitAt(i))) return i + 1;
  }
  return start;
}

int _schemeDelimiterOffset(String input, int pos, int limit) {
  if (limit - pos < 2) return -1;
  final int c0 = input.codeUnitAt(pos);
  if ((c0 < 0x61 || c0 > 0x7A) && (c0 < 0x41 || c0 > 0x5A)) return -1;
  for (int i = pos + 1; i < limit; i++) {
    final int c = input.codeUnitAt(i);
    if ((c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39) || c == 0x2B || c == 0x2D ||
        c == 0x2E) {
      continue;
    }
    return c == 0x3A ? i : -1;
  }
  return -1;
}

int _slashCount(String s, int pos, int limit) {
  int count = 0;
  int p = pos;
  while (p < limit) {
    final int c = s.codeUnitAt(p);
    if (c == 0x5C || c == 0x2F) {
      count++;
      p++;
    } else {
      break;
    }
  }
  return count;
}

int _delimiterOffset(String s, String delimiters, int start, int end) {
  for (int i = start; i < end; i++) {
    if (delimiters.contains(s[i])) return i;
  }
  return end;
}

int _portColonOffset(String input, int pos, int limit) {
  int i = pos;
  while (i < limit) {
    final int c = input.codeUnitAt(i);
    if (c == 0x5B) {
      while (++i < limit) {
        if (input.codeUnitAt(i) == 0x5D) break;
      }
    } else if (c == 0x3A) {
      return i;
    }
    i++;
  }
  return limit;
}

int _parsePort(String input, int pos, int limit) {
  final String s = _canonicalize(input, pos, limit, '');
  final int? i = kotlinToIntOrNull(s);
  return i != null && i >= 1 && i <= 65535 ? i : -1;
}

int _codePointAt(String s, int i) {
  final int c = s.codeUnitAt(i);
  if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
    final int d = s.codeUnitAt(i + 1);
    if (d >= 0xDC00 && d <= 0xDFFF) return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
  }
  return c;
}

const String _hexDigits = '0123456789ABCDEF';

bool _isPercentEncoded(String s, int pos, int limit) =>
    pos + 2 < limit && s.codeUnitAt(pos) == 0x25 && _hexValue(s.codeUnitAt(pos + 1)) != -1 &&
    _hexValue(s.codeUnitAt(pos + 2)) != -1;

int _hexValue(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
  if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
  return -1;
}

/// okio `writeUtf8CodePoint`: a lone surrogate becomes '?'.
List<int> _utf8Of(int codePoint) {
  if (codePoint >= 0xD800 && codePoint <= 0xDFFF) return const <int>[0x3F];
  return utf8.encode(String.fromCharCode(codePoint));
}

/// OkHttp `String.canonicalize`.
String _canonicalize(
  String input,
  int pos,
  int limit,
  String encodeSet, {
  bool alreadyEncoded = false,
  bool strict = false,
  bool plusIsSpace = false,
  bool unicodeAllowed = false,
}) {
  bool needsEncoding(int cp, int i) =>
      cp < 0x20 ||
      cp == 0x7F ||
      (cp >= 0x80 && !unicodeAllowed) ||
      (cp < 0x10000 && encodeSet.contains(String.fromCharCode(cp))) ||
      (cp == 0x25 && (!alreadyEncoded || (strict && !_isPercentEncoded(input, i, limit)))) ||
      (cp == 0x2B && plusIsSpace);

  int i = pos;
  while (i < limit) {
    final int cp = _codePointAt(input, i);
    if (needsEncoding(cp, i) || (cp >= 0xD800 && cp <= 0xDFFF)) {
      // Slow path.
      final StringBuffer out = StringBuffer(input.substring(pos, i));
      int j = i;
      while (j < limit) {
        final int c = _codePointAt(input, j);
        if (alreadyEncoded && (c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D)) {
          // Skip this character.
        } else if (c == 0x2B && plusIsSpace) {
          out.write(alreadyEncoded ? '+' : '%2B');
        } else if (needsEncoding(c, j)) {
          for (final int b in _utf8Of(c)) {
            out
              ..write('%')
              ..write(_hexDigits[(b >> 4) & 0xF])
              ..write(_hexDigits[b & 0xF]);
          }
        } else if (c >= 0xD800 && c <= 0xDFFF) {
          out.write('?'); // okio writes '?' for a lone surrogate
        } else {
          out.writeCharCode(c);
        }
        j += c > 0xFFFF ? 2 : 1;
      }
      return out.toString();
    }
    i += cp > 0xFFFF ? 2 : 1;
  }
  return input.substring(pos, limit);
}

/// OkHttp `String.percentDecode`: %XX becomes the byte, then the bytes are read as UTF-8 (bad sequences U+FFFD).
String _percentDecode(String s, int pos, int limit) {
  bool any = false;
  for (int i = pos; i < limit; i++) {
    if (s.codeUnitAt(i) == 0x25) {
      any = true;
      break;
    }
  }
  if (!any) return s.substring(pos, limit);
  final List<int> bytes = <int>[];
  int i = pos;
  while (i < limit) {
    final int c = _codePointAt(s, i);
    if (c == 0x25 && i + 2 < limit) {
      final int d1 = _hexValue(s.codeUnitAt(i + 1));
      final int d2 = _hexValue(s.codeUnitAt(i + 2));
      if (d1 != -1 && d2 != -1) {
        bytes.add((d1 << 4) + d2);
        i += 3;
        continue;
      }
    }
    bytes.addAll(_utf8Of(c));
    i += c > 0xFFFF ? 2 : 1;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// OkHttp `String.toCanonicalHost`.
String? _toCanonicalHost(String host) {
  if (host.contains(':')) {
    final List<int>? address = host.startsWith('[') && host.endsWith(']')
        ? _decodeIpv6(host, 1, host.length - 1)
        : _decodeIpv6(host, 0, host.length);
    if (address == null) return null;
    // An IPv4-mapped IPv6 address becomes the IPv4 address.
    bool mapped = true;
    for (int i = 0; i < 10; i++) {
      if (address[i] != 0) mapped = false;
    }
    if (mapped && address[10] == 0xFF && address[11] == 0xFF) return address.sublist(12).join('.');
    return _inet6AddressToAscii(address);
  }
  final String? result = _idnToAscii(host);
  if (result == null || result.isEmpty) return null;
  if (_containsInvalidHostnameAsciiCodes(result)) return null;
  if (_containsInvalidLabelLengths(result)) return null;
  return result;
}

bool _containsInvalidHostnameAsciiCodes(String s) {
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c <= 0x1F || c >= 0x7F) return true;
    if (' #%/:?@[\\]'.contains(s[i])) return true;
  }
  return false;
}

bool _containsInvalidLabelLengths(String s) {
  if (s.isEmpty || s.length > 253) return true;
  int labelStart = 0;
  while (true) {
    final int dot = s.indexOf('.', labelStart);
    final int labelLength = dot == -1 ? s.length - labelStart : dot - labelStart;
    if (labelLength < 1 || labelLength > 63) return true;
    if (dot == -1) break;
    if (dot == s.length - 1) break; // A trailing '.' is allowed.
    labelStart = dot + 1;
  }
  return false;
}

/// OkHttp `idnToAscii` (see the header for how the UTS #46 mapping is approximated).
String? _idnToAscii(String host) {
  final StringBuffer mapped = StringBuffer();
  bool ascii = true;
  for (int i = 0; i < host.length; i++) {
    if (host.codeUnitAt(i) >= 0x80) ascii = false;
  }
  if (ascii) {
    for (int i = 0; i < host.length; i++) {
      final int c = host.codeUnitAt(i);
      mapped.writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
    }
  } else {
    // Ideographic and fullwidth full stops are dots.
    final String dots = host.replaceAll(RegExp('[。．｡]'), '.');
    mapped.write(normalizeNfkc(dots).kotlinLowercase());
  }
  final String normalized = normalizeNfc(mapped.toString());
  final String? decoded = _Punycode.decode(normalized);
  if (decoded == null) return null;
  if (decoded != normalizeNfc(decoded)) return null;
  return _Punycode.encode(decoded);
}

List<int>? _decodeIpv6(String input, int pos, int limit) {
  final List<int> address = List<int>.filled(16, 0);
  int b = 0;
  int compress = -1;
  int groupOffset = -1;
  int i = pos;
  while (i < limit) {
    if (b == address.length) return null;
    if (i + 2 <= limit && input.startsWith('::', i)) {
      if (compress != -1) return null;
      i += 2;
      b += 2;
      compress = b;
      if (i == limit) break;
    } else if (b != 0) {
      if (input.startsWith(':', i)) {
        i++;
      } else if (input.startsWith('.', i)) {
        if (!_decodeIpv4Suffix(input, groupOffset, limit, address, b - 2)) return null;
        b += 2;
        break;
      } else {
        return null;
      }
    }
    int value = 0;
    groupOffset = i;
    while (i < limit) {
      final int hexDigit = _hexValue(input.codeUnitAt(i));
      if (hexDigit == -1) break;
      value = (value << 4) + hexDigit;
      i++;
    }
    final int groupLength = i - groupOffset;
    if (groupLength == 0 || groupLength > 4) return null;
    address[b++] = (value >> 8) & 0xFF;
    address[b++] = value & 0xFF;
  }
  if (b != address.length) {
    if (compress == -1) return null;
    final List<int> moved = address.sublist(compress, b);
    address.setAll(address.length - (b - compress), moved);
    address.fillRange(compress, compress + (address.length - b), 0);
  }
  return address;
}

bool _decodeIpv4Suffix(String input, int pos, int limit, List<int> address, int addressOffset) {
  int b = addressOffset;
  int i = pos;
  while (i < limit) {
    if (b == address.length) return false;
    if (b != addressOffset) {
      if (input.codeUnitAt(i) != 0x2E) return false;
      i++;
    }
    int value = 0;
    final int groupOffset = i;
    while (i < limit) {
      final int c = input.codeUnitAt(i);
      if (c < 0x30 || c > 0x39) break;
      if (value == 0 && groupOffset != i) return false;
      value = value * 10 + c - 0x30;
      if (value > 255) return false;
      i++;
    }
    if (i - groupOffset == 0) return false;
    address[b++] = value;
  }
  return b == addressOffset + 4;
}

String _inet6AddressToAscii(List<int> address) {
  int longestRunOffset = -1;
  int longestRunLength = 0;
  int i = 0;
  while (i < address.length) {
    final int currentRunOffset = i;
    while (i < 16 && address[i] == 0 && address[i + 1] == 0) {
      i += 2;
    }
    final int currentRunLength = i - currentRunOffset;
    if (currentRunLength > longestRunLength && currentRunLength >= 4) {
      longestRunOffset = currentRunOffset;
      longestRunLength = currentRunLength;
    }
    i += 2;
  }
  final StringBuffer result = StringBuffer();
  i = 0;
  while (i < address.length) {
    if (i == longestRunOffset) {
      result.write(':');
      i += longestRunLength;
      if (i == 16) result.write(':');
    } else {
      if (i > 0) result.write(':');
      final int group = (address[i] << 8) | address[i + 1];
      result.write(group.toRadixString(16));
      i += 2;
    }
  }
  return result.toString();
}

/// OkHttp's Punycode (RFC 3492), label by label; "xn--" labels are decoded, non-ASCII labels encoded.
abstract final class _Punycode {
  static const int _base = 36, _tMin = 1, _tMax = 26, _skew = 38, _damp = 700, _initialBias = 72, _initialN = 0x80;

  static String? encode(String string) {
    final StringBuffer out = StringBuffer();
    final List<String> labels = string.split('.');
    for (int k = 0; k < labels.length; k++) {
      if (k > 0) out.write('.');
      final String label = labels[k];
      if (label.codeUnits.any((int c) => c >= 0x80)) {
        final String? enc = _encodeLabel(label);
        if (enc == null) return null;
        out
          ..write('xn--')
          ..write(enc);
      } else {
        out.write(label);
      }
    }
    return out.toString();
  }

  static String? decode(String string) {
    final StringBuffer out = StringBuffer();
    final List<String> labels = string.split('.');
    for (int k = 0; k < labels.length; k++) {
      if (k > 0) out.write('.');
      final String label = labels[k];
      if (_startsWithAsciiIgnoreCase(label, 'xn--', 0)) {
        final String? dec = _decodeLabel(label.substring(4));
        if (dec == null) return null;
        out.write(dec);
      } else {
        out.write(label);
      }
    }
    return out.toString();
  }

  static int _adapt(int delta, int numPoints, bool first) {
    int d = first ? delta ~/ _damp : delta ~/ 2;
    d += d ~/ numPoints;
    int k = 0;
    while (d > ((_base - _tMin) * _tMax) ~/ 2) {
      d ~/= _base - _tMin;
      k += _base;
    }
    return k + ((_base - _tMin + 1) * d) ~/ (d + _skew);
  }

  static String _digit(int d) => String.fromCharCode(d < 26 ? d + 0x61 : d - 26 + 0x30);

  static String? _encodeLabel(String label) {
    final List<int> cps = label.runes.toList();
    final StringBuffer out = StringBuffer();
    int b = 0;
    for (final int c in cps) {
      if (c < 0x80) {
        out.writeCharCode(c);
        b++;
      }
    }
    if (b > 0) out.write('-');
    int n = _initialN;
    int delta = 0;
    int bias = _initialBias;
    int h = b;
    while (h < cps.length) {
      int m = 0x7FFFFFFF;
      for (final int c in cps) {
        if (c >= n && c < m) m = c;
      }
      delta += (m - n) * (h + 1);
      n = m;
      for (final int c in cps) {
        if (c < n) delta++;
        if (c == n) {
          int q = delta;
          for (int k = _base;; k += _base) {
            final int t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
            if (q < t) break;
            out.write(_digit(t + (q - t) % (_base - t)));
            q = (q - t) ~/ (_base - t);
          }
          out.write(_digit(q));
          bias = _adapt(delta, h + 1, h == b);
          delta = 0;
          h++;
        }
      }
      delta++;
      n++;
    }
    return out.toString();
  }

  static String? _decodeLabel(String input) {
    final int lastDelimiter = input.lastIndexOf('-');
    final List<int> output = <int>[];
    int pos;
    if (lastDelimiter >= 0) {
      for (int i = 0; i < lastDelimiter; i++) {
        final int c = input.codeUnitAt(i);
        if (c >= 0x80) return null;
        output.add(c);
      }
      pos = lastDelimiter + 1;
    } else {
      pos = 0;
    }
    int n = _initialN;
    int i = 0;
    int bias = _initialBias;
    while (pos < input.length) {
      final int oldI = i;
      int w = 1;
      for (int k = _base;; k += _base) {
        if (pos == input.length) return null;
        final int c = input.codeUnitAt(pos++);
        int digit;
        if (c >= 0x61 && c <= 0x7A) {
          digit = c - 0x61;
        } else if (c >= 0x41 && c <= 0x5A) {
          digit = c - 0x41;
        } else if (c >= 0x30 && c <= 0x39) {
          digit = c - 0x30 + 26;
        } else {
          return null;
        }
        i += digit * w;
        if (i > 0x7FFFFFFF) return null;
        final int t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
        if (digit < t) break;
        w *= _base - t;
        if (w > 0x7FFFFFFF) return null;
      }
      bias = _adapt(i - oldI, output.length + 1, oldI == 0);
      n += i ~/ (output.length + 1);
      if (n > 0x10FFFF) return null;
      i %= output.length + 1;
      output.insert(i, n);
      i++;
    }
    return String.fromCharCodes(output);
  }
}

/// Kotlin `startsWith(prefix, ignoreCase = true, startIndex)` for an ASCII [prefix].
bool _startsWithAsciiIgnoreCase(String s, String prefix, int start) {
  if (start + prefix.length > s.length) return false;
  return s.substring(start, start + prefix.length).toLowerCase() == prefix;
}
