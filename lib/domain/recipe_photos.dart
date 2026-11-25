// Port of domain/RecipePhotos.kt.
//
// Kotlin turns a "file:" photo into a java.io.File with `File(URI(p))`. Dart's `Uri.parse` is lenient where
// java.net.URI throws (a space, "[", a bad %-escape) and it removes "." and ".." segments, so [RecipePhotos.fileOf]
// parses the uri the way java.net.URI + File(URI) do instead, and then normalizes the path as java.io.File does
// (UnixFileSystem on Android/iOS; WinNTFileSystem when the tests run on Windows).
import 'dart:convert';
import 'dart:io';

import 'kotlin_compat.dart';

/// Where a `Recipe.photo` lives (0.2.11). A local photo is a file this app copied into its own storage on ONE phone:
/// it is never uploaded, and after a reinstall (or on another phone) the stored path points at nothing. Every screen
/// asks [usable] first, so a dead path shows the letter tile.
abstract final class RecipePhotos {
  static final RegExp _drive = RegExp('^[A-Za-z]:[\\\\/]${JavaRegex.dot}*');

  /// A path or uri that only means something on the phone that wrote it. Web links and bundled samples are not.
  static bool isLocal(String? photo) {
    final String p = photo?.kotlinTrim() ?? '';
    return p.startsWith('/') ||
        p.startsWithIgnoreCase('file:') ||
        p.startsWithIgnoreCase('content:') ||
        p.kotlinMatches(_drive);
  }

  /// The file a local photo names, or null (web link, sample, content uri, unreadable).
  static File? fileOf(String? photo) {
    final String p = photo?.kotlinTrim() ?? '';
    if (!isLocal(p) || p.startsWithIgnoreCase('content:')) return null;
    if (p.startsWithIgnoreCase('file:')) {
      final String? path = _fileUriPath(p);
      if (path == null) return null;
      final String p2 = _fromUriPath(path);
      return File(_normalize(Platform.isWindows ? p2.replaceAll('/', r'\') : p2));
    }
    return File(_normalize(p));
  }

  /// True for a local photo that cannot be shown on this phone. A content uri is trusted (its provider decides).
  static bool isMissing(String? photo) {
    if (!isLocal(photo) || photo!.kotlinTrim().startsWithIgnoreCase('content:')) return false;
    final File? file = fileOf(photo);
    if (file == null) return true;
    try {
      final FileStat stat = file.statSync(); // follows links, like java.io.File.isFile
      return !(stat.type == FileSystemEntityType.file && stat.size > 0);
    } catch (_) {
      return true;
    }
  }

  /// [photo] when there is something to show, otherwise null (= "no photo", the letter tile). Never saved anywhere.
  static String? usable(String? photo) => (photo != null && photo.kotlinIsNotBlank && !isMissing(photo)) ? photo : null;

  /// A local photo whose file is on this phone.
  static bool isWorkingLocal(String? photo) => isLocal(photo) && !isMissing(photo);

  /// Which photo to keep when a synced copy arrives. A photo file that works on this phone is never replaced (the
  /// other side can't know about it), and another phone's file path never replaces a photo that can be shown here.
  static String? afterSync(String? here, String? incoming) {
    if (isWorkingLocal(here)) return here;
    if (isMissing(incoming) && usable(here) != null) return here;
    return incoming;
  }

  // -------------------------------------------------------------------------------- java.net.URI + java.io.File(URI)

  /// The decoded path of a "file:" uri, or null where `File(URI(p))` throws: a uri java.net.URI refuses (illegal
  /// character, bad %-escape, no scheme-specific part), an opaque one ("file:x"), or one with an authority, a query, a
  /// fragment or an empty path. [p] starts with "file:" in any case.
  static String? _fileUriPath(String p) {
    // The scheme must be ASCII "file" (URI refuses other letters, such as a dotless i that ignore-case let through).
    for (int i = 0; i < 4; i++) {
      if ((p.codeUnitAt(i) | 0x20) != 'file'.codeUnitAt(i)) return null;
    }
    final String r = p.substring(5);
    if (!r.startsWith('/')) return null; // empty ("Expected scheme-specific part") or opaque
    int start = 0;
    if (r.startsWith('//')) {
      int q = 2;
      while (q < r.length && !'/?#'.contains(r[q])) {
        q++;
      }
      if (q > 2 || q == r.length) return null; // an authority, or "file://" with nothing after it
      start = 2;
    }
    final String path = r.substring(start);
    if (path.contains('?') || path.contains('#') || path.isEmpty) return null;
    for (int i = 0; i < path.length; i++) {
      final int c = path.codeUnitAt(i);
      if (c == 0x25) {
        if (i + 2 >= path.length || !_isHex(path.codeUnitAt(i + 1)) || !_isHex(path.codeUnitAt(i + 2))) return null;
        i += 2;
      } else if (!_pathChar(c)) {
        return null;
      }
    }
    return _decode(path);
  }

  static bool _isHex(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66);

  /// java.net.URI path characters: unreserved, `;:@&=+$,/`, or a visible non-ASCII char (`c > 128`, not a space
  /// separator and not an ISO control).
  static bool _pathChar(int c) {
    if (c < 0x80) {
      return (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || r"-_.!~*'();:@&=+$,/".codeUnits.contains(c);
    }
    if (c <= 0x9F) return false; // 0x80 is not > 128, and 0x81..0x9F are ISO controls
    // Character.isSpaceChar (Zs, Zl, Zp)
    return !(c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000);
  }

  /// URI.getPath(): each run of %XX escapes is decoded as UTF-8, malformed bytes as U+FFFD.
  static String _decode(String s) {
    if (!s.contains('%')) return s;
    final StringBuffer out = StringBuffer();
    int i = 0;
    while (i < s.length) {
      if (s.codeUnitAt(i) != 0x25) {
        out.writeCharCode(s.codeUnitAt(i));
        i++;
        continue;
      }
      final List<int> bytes = <int>[];
      while (i < s.length && s.codeUnitAt(i) == 0x25) {
        bytes.add(int.parse(s.substring(i + 1, i + 3), radix: 16));
        i += 3;
      }
      out.write(utf8.decode(bytes, allowMalformed: true));
    }
    return out.toString();
  }

  /// FileSystem.fromURIPath, then File(URI) turns '/' into the platform separator (normalize does that on Windows).
  static String _fromUriPath(String path) {
    String p = path;
    if (Platform.isWindows) {
      if (p.length > 2 && p.codeUnitAt(2) == 0x3A) {
        p = p.substring(1); // "/c:/foo" -> "c:/foo"
        if (p.length > 3 && p.endsWith('/')) p = p.substring(0, p.length - 1);
      } else if (p.length > 1 && p.endsWith('/')) {
        p = p.substring(0, p.length - 1);
      }
    } else if (p.endsWith('/') && p.length > 1) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  /// java.io.File's path normalization.
  static String _normalize(String path) => Platform.isWindows ? _normalizeWindows(path) : _normalizeUnix(path);

  /// UnixFileSystem.normalize: runs of '/' become one, and a trailing '/' goes (a path of only slashes is "/").
  static String _normalizeUnix(String path) {
    final String collapsed = path.replaceAll(RegExp('/+'), '/');
    return (collapsed.length > 1 && collapsed.endsWith('/')) ? collapsed.substring(0, collapsed.length - 1) : collapsed;
  }

  static bool _isSlash(int c) => c == 0x5C || c == 0x2F;

  static bool _isAsciiLetter(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  /// WinNTFileSystem.normalize (JDK 21), for the tests on Windows.
  static String _normalizeWindows(String path) {
    final int n = path.length;
    int prev = 0;
    for (int i = 0; i < n; i++) {
      final int c = path.codeUnitAt(i);
      if (c == 0x2F) return _normalizeWindowsFrom(path, n, prev == 0x5C ? i - 1 : i);
      if (c == 0x5C && prev == 0x5C && i > 1) return _normalizeWindowsFrom(path, n, i - 1);
      if (c == 0x3A && i > 1) return _normalizeWindowsFrom(path, n, 0);
      prev = c;
    }
    if (prev == 0x5C) return _normalizeWindowsFrom(path, n, n - 1);
    return path;
  }

  static String _normalizeWindowsFrom(String path, int len, int offset) {
    if (len == 0) return path;
    final int off = offset < 3 ? 0 : offset;
    final StringBuffer sb = StringBuffer();
    int src;
    if (off == 0) {
      // normalizePrefix
      src = 0;
      while (src < len && _isSlash(path.codeUnitAt(src))) {
        src++;
      }
      if (len - src >= 2 && _isAsciiLetter(path.codeUnitAt(src)) && path.codeUnitAt(src + 1) == 0x3A) {
        sb.writeCharCode(path.codeUnitAt(src));
        sb.write(':');
        src += 2;
      } else {
        src = 0;
        if (len >= 2 && _isSlash(path.codeUnitAt(0)) && _isSlash(path.codeUnitAt(1))) {
          src = 1;
          sb.write(r'\');
        }
      }
    } else {
      src = off;
      sb.write(path.substring(0, off));
    }
    while (src < len) {
      final int c = path.codeUnitAt(src++);
      if (_isSlash(c)) {
        while (src < len && _isSlash(path.codeUnitAt(src))) {
          src++;
        }
        if (src == len) {
          final String built = sb.toString();
          final int sn = built.length;
          if ((sn == 2 && built.codeUnitAt(1) == 0x3A) || sn == 0 || (sn == 1 && _isSlash(built.codeUnitAt(0)))) {
            sb.write(r'\');
          }
          break;
        } else {
          sb.write(r'\');
        }
      } else {
        sb.writeCharCode(c);
      }
    }
    return sb.toString();
  }
}
