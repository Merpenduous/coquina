// Port of importer/file/SafeZip.kt: a zip on disk, read entry by entry through its central directory.
//
// Kotlin opens the zip with java.util.zip.ZipFile. [_ZipFile] does what JDK 21's ZipFile does with the bytes: it finds
// the end record from the back (a record whose comment length does not reach the end of the file counts only when a
// central and a local header stand where it points), reads the whole central directory, refuses an entry that is
// encrypted, uses another method than stored / deflated, or overruns the directory, and decodes names as UTF-8 (or the
// fallback charset for entries without the UTF-8 flag) strictly. A lookup by name finds the LAST entry of that name, as
// ZipFile's hash chain does. Data is read from the local header's offset; a deflated entry is inflated as it is read
// (ZipFile's InflaterInputStream, including the one zero byte it adds when the compressed data runs out), so nothing is
// held in memory. ZipFile verifies no CRC, and neither does this. Not modelled: Zip64 extra-field validation (JDK 21
// `checkExtraFields`); a Zip64 end record is followed.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import '../recipekeeper/zip_contents.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'photos.dart';
import 'safety.dart';

/// Kotlin `SafeZip`: entry names are only lookup keys: no path is ever built from one.
final class SafeZip {
  SafeZip._(this._zip, this._entries, this._budget, this._limits)
      : names = List<String>.unmodifiable(_entries.keys),
        _lower = _lowerIndex(_entries.keys);

  final _ZipFile _zip;
  final LinkedHashMap<String, _ZipEntry> _entries;
  final Budget _budget;
  final ImportLimits _limits;
  final List<String> names;

  /// First of two names that differ only in case wins, as the first of two equal names does.
  final Map<String, String> _lower;

  static Map<String, String> _lowerIndex(Iterable<String> names) {
    final Map<String, String> m = <String, String>{};
    for (final String n in names) {
      m.putIfAbsent(n.kotlinLowercase(), () => n);
    }
    return m;
  }

  String? resolve(String path) {
    final String? key = ZipContents.normalise(path);
    if (key == null) return null;
    return _entries.containsKey(key) ? key : _lower[key.kotlinLowercase()];
  }

  InputStream open(String name, [int? max]) {
    final _ZipEntry? e = _entries[name];
    if (e == null) throw const ItemRejected('It is missing from the zip.');
    final int packed = e.csize;
    return BudgetStream(_zip.getInputStream(e), _budget, _limits, max ?? _limits.maxEntryBytes,
        packed > 0 ? () => packed : null);
  }

  /// First bytes, for telling what an entry is; null when it can't be read.
  Uint8List? head(String name, [int n = 32]) {
    try {
      final _ZipEntry? e = _entries[name];
      if (e == null) return null;
      return useStream(_zip.getInputStream(e), (InputStream it) => readUpTo(it, n));
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      return null;
    }
  }

  /// Not charged to the budget (a preview reads the same picture again and again); capped per picture.
  Uint8List? photo(String name, int max) {
    final String? key = resolve(name);
    if (key == null) return null;
    final _ZipEntry? e = _entries[key];
    if (e == null) return null;
    final Uint8List b = useStream(_zip.getInputStream(e), (InputStream it) => readUpTo(it, max + 1));
    return b.length <= max ? b : null;
  }

  bool isPhoto(String name) {
    final Uint8List? h = head(name, 64);
    return h != null && ImageSniff.isImage(h);
  }

  void close() => _zip.close();

  static Uint8List readUpTo(InputStream input, int n) {
    final BytesBuilder out = BytesBuilder(copy: false);
    final Uint8List buf = Uint8List(math.max(1, math.min(n, 32 * 1024)));
    int size = 0;
    while (size < n) {
      final int r = input.read(buf, 0, math.min(buf.length, n - size));
      if (r < 0) break;
      out.add(Uint8List.fromList(Uint8List.sublistView(buf, 0, r)));
      size += r;
    }
    return out.takeBytes();
  }

  /// Kotlin `SafeZip.open(file, budget, limits)` (renamed: Dart cannot have a static and an instance `open`).
  static SafeZip openFile(File file, Budget budget, ImportLimits limits) {
    _preflight(file, limits);
    _ZipFile zip;
    try {
      zip = _ZipFile.open(file, utf8Names: true);
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      // Names that are not UTF-8. (Android 14+ also refuses ".." names itself, which lands here: refused.)
      try {
        zip = _ZipFile.open(file, utf8Names: false);
      } on OutOfMemoryError {
        rethrow;
      } on Object {
        throw const ImportRefused(RefusalReason.damaged);
      }
    }
    try {
      if (zip.size > limits.maxEntries) throw const ImportRefused(RefusalReason.limit, 'number of files');
      final LinkedHashMap<String, _ZipEntry> map = LinkedHashMap<String, _ZipEntry>();
      for (final _ZipEntry e in zip.entries) {
        budget.entry();
        if (_isOnlyDots(e.name)) continue; // "./" is a folder that names nothing
        final String? name = ZipContents.safeName(e.name);
        if (name == null) throw const ImportRefused(RefusalReason.unsafe);
        if (e.isDirectory || name.endsWith('/') || isJunk(name)) continue;
        map.putIfAbsent(name, () => e);
      }
      if (map.isEmpty) throw const ImportRefused(RefusalReason.noRecipes);
      return SafeZip._(zip, map, budget, limits);
    } on Object {
      zip.close();
      rethrow;
    }
  }

  static bool _isOnlyDots(String raw) =>
      raw.startsWith('.') && raw.replaceAll('\\', '/').split('/').every((String it) => it.isEmpty || it == '.');

  static bool isJunk(String name) {
    final String base = name.substringAfterLast('/');
    return '/$name'.contains('/__MACOSX/') ||
        base.startsWith('._') ||
        base == '.DS_Store' ||
        base.equalsIgnoreCase('Thumbs.db') ||
        base.equalsIgnoreCase('desktop.ini');
  }

  /// Looks at the end-of-directory record before anything loads the whole directory into memory.
  static void _preflight(File file, ImportLimits limits) {
    final RandomAccessFile f = file.openSync();
    try {
      final int length = f.lengthSync();
      final int n = math.min(length, 65557);
      final Uint8List tail = Uint8List(n);
      f.setPositionSync(length - n);
      f.readIntoSync(tail);
      int u16(int i) => tail[i] | (tail[i + 1] << 8);
      int u32(int i) => u16(i) | (u16(i + 2) << 16);
      bool found = false;
      for (int i = n - 22; i >= 0; i--) {
        if (u32(i) != 0x06054b50) continue;
        found = true;
        // Every candidate must be small, so a fake record in the comment cannot hide a big one.
        if (u16(i + 10) > limits.maxEntries || u32(i + 12) > limits.maxCentralDirectoryBytes) {
          throw const ImportRefused(RefusalReason.limit, 'number of files');
        }
      }
      if (!found) throw const ImportRefused(RefusalReason.damaged);
      f.setPositionSync(0);
      final Uint8List head = Uint8List(8);
      if (f.readIntoSync(head) == 8 && (head[6] & 1) == 1) throw const ImportRefused(RefusalReason.encrypted);
    } finally {
      f.closeSync();
    }
  }
}

/// One central-directory record (java.util.zip.ZipEntry as ZipFile makes it).
final class _ZipEntry {
  _ZipEntry(this.name, this.method, this.csize, this.size, this.locOffset);

  final String name;
  final int method;
  final int csize;
  final int size;

  /// Absolute offset of the local header.
  final int locOffset;

  bool get isDirectory => name.endsWith('/');
}

/// java.util.zip.ZipFile (JDK 21), reading through one synchronous file handle.
final class _ZipFile {
  _ZipFile._(this._f, this.entries, this._byName);

  final RandomAccessFile _f;
  final List<_ZipEntry> entries;
  final Map<String, _ZipEntry> _byName;
  bool _closed = false;

  int get size => entries.length;

  static const int _endhdr = 22, _cenhdr = 46, _lochdr = 30;
  static const int _endsig = 0x06054b50, _censig = 0x02014b50, _locsig = 0x04034b50;
  static const int _zip64Locsig = 0x07064b50, _zip64Endsig = 0x06064b50;
  static const int _maxCen = 0x7FFFFFFF - 2;

  static Never _zerror(String msg) => throw ZipException(msg);

  static int _readFullyAt(RandomAccessFile f, Uint8List b, int off, int len, int pos) {
    f.setPositionSync(pos);
    int got = 0;
    while (got < len) {
      final int n = f.readIntoSync(b, off + got, off + len);
      if (n <= 0) break;
      got += n;
    }
    return got;
  }

  static int _u16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);
  static int _u32(Uint8List b, int i) => _u16(b, i) | (_u16(b, i + 2) << 16);
  static int _u64(Uint8List b, int i) => _u32(b, i) + (_u32(b, i + 4) << 32);

  static _ZipFile open(File file, {required bool utf8Names}) {
    final RandomAccessFile f = file.openSync();
    try {
      final List<_ZipEntry> entries = _readCen(f, utf8Names);
      final Map<String, _ZipEntry> byName = <String, _ZipEntry>{};
      for (final _ZipEntry e in entries) {
        byName[e.name] = e; // the last of equal names wins, as ZipFile's hash chain finds it first
      }
      return _ZipFile._(f, entries, byName);
    } on Object {
      f.closeSync();
      rethrow;
    }
  }

  static List<_ZipEntry> _readCen(RandomAccessFile f, bool utf8Names) {
    final int ziplen = f.lengthSync();
    if (ziplen <= 0) _zerror('zip file is empty');
    // findEND
    final Uint8List buf = Uint8List(128);
    final int minHdr = math.max(0, ziplen - (0xFFFF + _endhdr));
    final int minPos = minHdr - (buf.length - _endhdr);
    int endpos = -1, cenlen = 0, cenoff = 0;
    outer:
    for (int pos = ziplen - buf.length; pos >= minPos; pos -= buf.length - _endhdr) {
      int off = 0;
      if (pos < 0) {
        off = -pos;
        buf.fillRange(0, off, 0);
      }
      final int len = buf.length - off;
      if (_readFullyAt(f, buf, off, len, pos + off) != len) _zerror('zip END header not found');
      for (int i = buf.length - _endhdr; i >= 0; i--) {
        if (_u32(buf, i) != _endsig) continue;
        final int ecenlen = _u32(buf, i + 12);
        final int ecenoff = _u32(buf, i + 16);
        final int eendpos = pos + i;
        final int comlen = _u16(buf, i + 20);
        if (eendpos + _endhdr + comlen != ziplen) {
          final Uint8List s = Uint8List(4);
          final int cenpos = eendpos - ecenlen;
          final int locpos = cenpos - ecenoff;
          if (cenpos < 0 ||
              locpos < 0 ||
              _readFullyAt(f, s, 0, 4, cenpos) != 4 ||
              _u32(s, 0) != _censig ||
              _readFullyAt(f, s, 0, 4, locpos) != 4 ||
              _u32(s, 0) != _locsig) {
            continue;
          }
        }
        // ZipFile reads the comment the record announces, and fails when the file ends first.
        if (comlen > 0 && eendpos + _endhdr + comlen > ziplen) _zerror('zip comment read failed');
        endpos = eendpos;
        cenlen = ecenlen;
        cenoff = ecenoff;
        // A Zip64 end record, when its locator stands right before.
        if (endpos >= 20) {
          final Uint8List loc64 = Uint8List(20);
          if (_readFullyAt(f, loc64, 0, 20, endpos - 20) == 20 && _u32(loc64, 0) == _zip64Locsig) {
            final int end64pos = _u64(loc64, 8);
            final Uint8List end64 = Uint8List(56);
            if (end64pos >= 0 &&
                end64pos < ziplen &&
                _readFullyAt(f, end64, 0, 56, end64pos) == 56 &&
                _u32(end64, 0) == _zip64Endsig) {
              final int cenlen64 = _u64(end64, 40);
              final int cenoff64 = _u64(end64, 48);
              if (!((cenlen64 != cenlen && cenlen != 0xFFFFFFFF) || (cenoff64 != cenoff && cenoff != 0xFFFFFFFF))) {
                cenlen = cenlen64;
                cenoff = cenoff64;
                endpos = end64pos;
              }
            }
          }
        }
        break outer;
      }
    }
    if (endpos < 0) _zerror('zip END header not found');
    if (endpos == 0) return const <_ZipEntry>[];
    if (cenlen > endpos) _zerror('invalid END header (bad central directory size)');
    final int cenpos = endpos - cenlen;
    final int locpos = cenpos - cenoff;
    if (locpos < 0) _zerror('invalid END header (bad central directory offset)');
    if (cenlen > _maxCen) _zerror('invalid END header (central directory size too large)');
    final Uint8List cen = Uint8List(cenlen + _endhdr);
    if (_readFullyAt(f, cen, 0, cen.length, cenpos) != cenlen + _endhdr) _zerror('read CEN tables failed');
    final List<_ZipEntry> out = <_ZipEntry>[];
    int pos = 0;
    final int limit = cen.length - _endhdr;
    while (pos + _cenhdr <= limit) {
      if (_u32(cen, pos) != _censig) _zerror('invalid CEN header (bad signature)');
      final int flag = _u16(cen, pos + 8);
      final int method = _u16(cen, pos + 10);
      if (flag & 1 != 0) _zerror('invalid CEN header (encrypted entry)');
      if (method != 0 && method != 8) _zerror('invalid CEN header (bad compression method: $method)');
      final int nlen = _u16(cen, pos + 28);
      final int elen = _u16(cen, pos + 30);
      final int clen = _u16(cen, pos + 32);
      final int headerSize = _cenhdr + nlen + clen + elen;
      if (headerSize > 0xFFFF || pos > cen.length - headerSize) _zerror('invalid CEN header (bad header size)');
      int csize = _u32(cen, pos + 20);
      int size = _u32(cen, pos + 24);
      int off = _u32(cen, pos + 42);
      final int nameStart = pos + _cenhdr;
      final Uint8List nameBytes = Uint8List.sublistView(cen, nameStart, nameStart + nlen);
      String name;
      try {
        name = (utf8Names || flag & 0x800 != 0) ? _strictUtf8(nameBytes) : latin1.decode(nameBytes);
        if (clen > 0 && (utf8Names || flag & 0x800 != 0)) {
          _strictUtf8(Uint8List.sublistView(cen, nameStart + nlen + elen, nameStart + nlen + elen + clen));
        }
      } on FormatException {
        _zerror('invalid CEN header (bad entry name or comment)');
      }
      // Zip64 sizes and offset in the extra field.
      if (elen > 0 && (csize == 0xFFFFFFFF || size == 0xFFFFFFFF || off == 0xFFFFFFFF)) {
        int e = nameStart + nlen;
        final int end = e + elen;
        while (e + 4 <= end) {
          final int id = _u16(cen, e);
          final int sz = _u16(cen, e + 2);
          if (id == 0x0001) {
            int p = e + 4;
            if (size == 0xFFFFFFFF && p + 8 <= e + 4 + sz) {
              size = _u64(cen, p);
              p += 8;
            }
            if (csize == 0xFFFFFFFF && p + 8 <= e + 4 + sz) {
              csize = _u64(cen, p);
              p += 8;
            }
            if (off == 0xFFFFFFFF && p + 8 <= e + 4 + sz) off = _u64(cen, p);
            break;
          }
          e += 4 + sz;
        }
      }
      out.add(_ZipEntry(name, method, csize, size, locpos + off));
      pos += headerSize;
    }
    if (pos + _endhdr != cen.length) _zerror('invalid CEN header (bad header size)');
    return out;
  }

  /// Strict UTF-8 that keeps a leading byte order mark as U+FEFF (Dart's decoder drops it, Java's does not).
  static String _strictUtf8(Uint8List b) {
    int i = 0;
    final StringBuffer out = StringBuffer();
    while (i + 3 <= b.length && b[i] == 0xEF && b[i + 1] == 0xBB && b[i + 2] == 0xBF) {
      out.writeCharCode(0xFEFF);
      i += 3;
    }
    out.write(const Utf8Decoder(allowMalformed: false).convert(b, i));
    return out.toString();
  }

  /// ZipFile.getInputStream: looked up by name, so of equal names the last one's data is read.
  InputStream getInputStream(_ZipEntry entry) {
    if (_closed) throw const JavaIOException('zip file closed');
    final _ZipEntry e = _byName[entry.name] ?? entry;
    final _EntryData data = _EntryData(this, e);
    switch (e.method) {
      case 0:
        return data;
      case 8:
        int size = e.size + 2;
        if (size > 65536) size = 8192;
        if (size <= 0) size = 4096;
        return InflaterInputStream(_Slack(data), bufferSize: size, declaredSize: e.size);
      default:
        throw const ZipException('invalid compression method');
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _f.closeSync();
  }
}

/// ZipFile's ZipFileInputStream: the entry's compressed bytes, from the data offset its local header gives.
final class _EntryData extends InputStream {
  _EntryData(this._zip, _ZipEntry e)
      : _rem = e.csize,
        _loc = e.locOffset;

  final _ZipFile _zip;
  int _rem;
  final int _loc;
  int _pos = -1;

  void _init() {
    final Uint8List loc = Uint8List(_ZipFile._lochdr);
    if (_ZipFile._readFullyAt(_zip._f, loc, 0, loc.length, _loc) != loc.length) {
      throw const ZipException('ZipFile error reading zip file');
    }
    if (_ZipFile._u32(loc, 0) != _ZipFile._locsig) throw const ZipException('ZipFile invalid LOC header (bad signature)');
    _pos = _loc + _ZipFile._lochdr + _ZipFile._u16(loc, 26) + _ZipFile._u16(loc, 28);
  }

  @override
  int read(Uint8List b, int off, int len) {
    if (_zip._closed) throw const JavaIOException('zip file closed');
    if (_pos < 0) _init();
    if (_rem == 0) return -1;
    if (len <= 0) return 0;
    final int want = math.min(len, _rem);
    final int n = _ZipFile._readFullyAt(_zip._f, b, off, want, _pos);
    if (n <= 0) return -1;
    _pos += n;
    _rem -= n;
    return n;
  }

  @override
  int available() => _rem;
}

/// ZipFileInflaterInputStream.fill(): when the compressed bytes run out, one zero byte is given to the inflater ("it
/// likes a bit of slack"), and only then is the input at its end.
final class _Slack extends InputStream {
  _Slack(this._in);

  final InputStream _in;
  bool _given = false;

  @override
  int read(Uint8List b, int off, int len) {
    final int n = _in.read(b, off, len);
    if (n >= 0 || _given || len == 0) return n;
    _given = true;
    b[off] = 0;
    return 1;
  }

  @override
  int available() => _in.available();

  @override
  void close() => _in.close();
}
