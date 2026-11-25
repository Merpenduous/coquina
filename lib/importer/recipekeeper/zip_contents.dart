// Port of importer/recipekeeper/ZipContents.kt: the files of a zip, held in memory, with the limits checked while it
// was read.
//
// Kotlin reads the zip with java.util.zip.ZipInputStream, which walks the LOCAL headers front to back (it never looks
// at the central directory), refuses encrypted entries and methods other than stored/deflated, verifies each entry's
// CRC and size, and stops at the first thing that is not a local header. [_LocalHeaderReader] does the same over the
// bytes, inflating with package:archive's `Inflate` into a counting sink, so the uncompressed total is checked while it
// grows (a zip bomb stops at the limit, not after it). Accepted difference: ZipInputStream also refuses a deflated
// entry whose stream ends before the header's compressed size; archive's inflater reads up to two bytes ahead, so a
// stream that ends one or two bytes short of that size is accepted here.
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

import '../../domain/kotlin_compat.dart';

/// Kotlin `ZipContents`. Names are normalised to forward slashes. Lookup is exact first, then case-insensitive,
/// because exports made on Windows and read on Android do not always agree on case.
final class ZipContents {
  ZipContents._(this._entries) : _lowerIndex = _indexLower(_entries.keys);

  final LinkedHashMap<String, Uint8List> _entries;
  final Map<String, String> _lowerIndex;

  /// Kotlin `entries.keys.associateBy { it.lowercase() }`: the LAST name with a given lower case wins.
  static Map<String, String> _indexLower(Iterable<String> names) => <String, String>{
        for (final String n in names) n.kotlinLowercase(): n,
      };

  Set<String> get names => _entries.keys.toSet();

  int get totalBytes => _entries.values.fold(0, (int sum, Uint8List b) => sum + b.length);

  /// Bytes of [path] (inside the zip), or null when there is no such file.
  Uint8List? bytes(String path) {
    final String? key = normalise(path);
    if (key == null) return null;
    final Uint8List? exact = _entries[key];
    if (exact != null) return exact;
    final String? real = _lowerIndex[key.kotlinLowercase()];
    return real == null ? null : _entries[real];
  }

  bool contains(String path) => bytes(path) != null;

  /// The stored name for [path] (its real case), or null.
  String? resolve(String path) {
    final String? key = normalise(path);
    if (key == null) return null;
    if (_entries.containsKey(key)) return key;
    return _lowerIndex[key.kotlinLowercase()];
  }

  /// A Recipe Keeper export is a few MB of photos; 50 MB uncompressed is generous and stops zip bombs.
  static const int defaultMaxTotalBytes = 50 * 1024 * 1024;

  /// One html file plus a handful of photos per recipe; 5,000 entries is far beyond any real box.
  static const int defaultMaxEntries = 5000;

  /// Reads every file entry. Throws [ZipRejected] when the zip breaks a limit or names a file outside itself; the
  /// whole zip is refused in that case, because a crafted name means the file cannot be trusted.
  static ZipContents read(
    List<int> input, {
    int maxTotalBytes = defaultMaxTotalBytes,
    int maxEntries = defaultMaxEntries,
  }) {
    final LinkedHashMap<String, Uint8List> out = LinkedHashMap<String, Uint8List>();
    int total = 0;
    int count = 0;
    try {
      final _LocalHeaderReader zip = _LocalHeaderReader(input is Uint8List ? input : Uint8List.fromList(input));
      while (true) {
        final _LocalEntry? entry = zip.nextEntry();
        if (entry == null) break;
        count++;
        if (count > maxEntries) throw ZipRejected(ZipRejectedReason.tooManyEntries, 'more than $maxEntries entries');
        final String? name = safeName(entry.name);
        if (name == null) throw ZipRejected(ZipRejectedReason.unsafePath, entry.name);
        if (entry.isDirectory || name.endsWith('/')) {
          zip.readData(entry, null); // ZipInputStream still reads (and checks) it when moving on
          continue;
        }
        // Count real inflated bytes: the sizes in the entry header are whatever the zip claims.
        final Uint8List data = zip.readData(entry, (int n) {
          total += n;
          if (total > maxTotalBytes) {
            throw ZipRejected(ZipRejectedReason.tooLarge, 'over $maxTotalBytes bytes uncompressed');
          }
        });
        out.putIfAbsent(name, () => data);
      }
    } on ZipRejected {
      rethrow;
    } on Object catch (e) {
      // Includes Android's own ZipException for ".." names (API 34+) and truncated / non-zip input.
      throw ZipRejected(ZipRejectedReason.notAZip, _messageOf(e));
    }
    if (out.isEmpty) throw ZipRejected(ZipRejectedReason.notAZip, 'no files in the zip');
    return ZipContents._(out);
  }

  static String _messageOf(Object e) => switch (e) {
        final ZipFormatException z => z.message,
        final archive.ArchiveException a => a.message,
        final FormatException f => f.message,
        _ => e.runtimeType.toString(),
      };

  /// For tests and callers that already hold the files. Names are checked the same way.
  static ZipContents of(Map<String, List<int>> files) {
    final LinkedHashMap<String, Uint8List> m = LinkedHashMap<String, Uint8List>();
    files.forEach((String k, List<int> v) {
      final String? name = safeName(k);
      if (name == null) throw ZipRejected(ZipRejectedReason.unsafePath, k);
      m[name] = v is Uint8List ? v : Uint8List.fromList(v);
    });
    return ZipContents._(m);
  }

  static final RegExp _drive = RegExp('^[A-Za-z]:(?! )');

  /// Normalised entry name, or null when it could escape the extraction folder: absolute paths, drive letters, "..",
  /// NUL, or an empty name. Backslashes count as separators (Windows-made zips use them).
  static String? safeName(String raw) {
    if (raw.isEmpty || raw.contains('\u0000')) return null;
    final String s = raw.replaceAll('\\', '/');
    if (s.startsWith('/')) return null;
    // "C:\x" and "C:x" name a drive; "B: my soup" is a title.
    if (_drive.hasMatch(s)) return null;
    final List<String> parts = s.split('/');
    if (parts.any((String it) => it == '..')) return null;
    final String cleaned = parts.where((String it) => it.isNotEmpty && it != '.').join('/');
    if (cleaned.isEmpty) return null;
    return s.endsWith('/') ? '$cleaned/' : cleaned;
  }

  /// Lookup form of a path the html references ("images/x.jpg", "./images/x.jpg"); null when unsafe.
  static String? normalise(String path) => safeName(path.kotlinTrim())?.trimEndChars('/');
}

/// Kotlin `ZipRejected.Reason`.
enum ZipRejectedReason {
  notAZip('NOT_A_ZIP'),
  tooLarge('TOO_LARGE'),
  tooManyEntries('TOO_MANY_ENTRIES'),
  unsafePath('UNSAFE_PATH');

  const ZipRejectedReason(this.wire);

  /// The Kotlin enum name.
  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `ZipRejected`: the zip as a whole was refused. One bad recipe never causes this.
final class ZipRejected implements Exception {
  ZipRejected(this.reason, String detail) : message = '${reason.wire}: $detail';

  final ZipRejectedReason reason;
  final String message;

  @override
  String toString() => 'ZipRejected: $message';
}

/// One local header of [ZipLocalReader] (java.util.zip.ZipEntry as ZipInputStream makes it).
final class ZipLocalEntry {
  ZipLocalEntry._(this._e);

  final _LocalEntry _e;

  String get name => _e.name;

  bool get isDirectory => _e.isDirectory;
}

/// ZipInputStream's walk over the local headers of a zip held in memory, for callers that check each entry themselves
/// (the file importer's Tandoor reader, which reads a zip inside a zip). Throws [ZipFormatException] where
/// ZipInputStream throws ZipException.
final class ZipLocalReader {
  ZipLocalReader(Uint8List bytes) : _r = _LocalHeaderReader(bytes);

  final _LocalHeaderReader _r;

  /// The next entry, or null at the end.
  ZipLocalEntry? nextEntry() {
    final _LocalEntry? e = _r.nextEntry();
    return e == null ? null : ZipLocalEntry._(e);
  }

  /// The entry's data, checked as ZipInputStream checks it. [onBytes] sees each inflated piece's length as it is
  /// produced, with the zip bytes taken so far, and may throw.
  Uint8List readData(ZipLocalEntry e, void Function(int n, int consumed) onBytes) =>
      _r.readData(e._e, null, onBytesAt: onBytes);
}

/// java.util.zip.ZipException.
final class ZipFormatException implements Exception {
  const ZipFormatException(this.message);

  final String message;

  @override
  String toString() => 'ZipException: $message';
}

final class _LocalEntry {
  _LocalEntry(this.name, this.flag, this.method, this.crc, this.csize, this.size, this.dataStart);

  final String name;
  final int flag;
  final int method;
  int crc;
  int csize;
  int size;
  final int dataStart;

  bool get isDirectory => name.endsWith('/');
  bool get hasDescriptor => flag & 8 == 8;
}

/// What ZipInputStream does with the bytes: local headers front to back.
final class _LocalHeaderReader {
  _LocalHeaderReader(this._b);

  final Uint8List _b;
  int _pos = 0;

  static const int _locSig = 0x04034b50;
  static const int _extSig = 0x08074b50;
  static const int _zip64Magic = 0xFFFFFFFF;

  int _u16(int at) => _b[at] | (_b[at + 1] << 8);
  int _u32(int at) => _b[at] | (_b[at + 1] << 8) | (_b[at + 2] << 16) | (_b[at + 3] << 24);
  int _u64(int at) => _u32(at) + (_u32(at + 4) << 32);

  void _need(int at, int n) {
    if (at + n > _b.length) throw const ZipFormatException('Unexpected end of ZLIB input stream');
  }

  /// ZipInputStream.getNextEntry: null at the end (fewer than 30 bytes left, or no local header signature).
  _LocalEntry? nextEntry() {
    if (_pos + 30 > _b.length) return null;
    if (_u32(_pos) != _locSig) return null;
    final int flag = _u16(_pos + 6);
    final int nameLen = _u16(_pos + 26);
    final int extraLen = _u16(_pos + 28);
    _need(_pos + 30, nameLen);
    final Uint8List nameBytes = _b.sublist(_pos + 30, _pos + 30 + nameLen);
    if (flag & 1 == 1) throw const ZipFormatException('encrypted ZIP entry not supported');
    final String name;
    try {
      name = utf8.decode(nameBytes); // ZipInputStream's default charset, strict
    } on FormatException {
      throw const ZipFormatException('MALFORMED');
    }
    final int method = _u16(_pos + 8);
    int crc = 0;
    int csize = -1;
    int size = -1;
    if (flag & 8 == 8) {
      if (method != 8) throw const ZipFormatException('only DEFLATED entries can have EXT descriptor');
    } else {
      crc = _u32(_pos + 14);
      csize = _u32(_pos + 18);
      size = _u32(_pos + 22);
    }
    final int extraStart = _pos + 30 + nameLen;
    _need(extraStart, extraLen);
    if (csize == _zip64Magic || size == _zip64Magic) {
      // Zip64 extended information extra field (id 0x0001): size then csize, each only when its header field is the
      // magic value.
      int off = extraStart;
      while (off + 4 <= extraStart + extraLen) {
        final int id = _u16(off);
        final int len = _u16(off + 2);
        if (id == 0x0001) {
          int p = off + 4;
          if (size == _zip64Magic && p + 8 <= off + 4 + len) {
            size = _u64(p);
            p += 8;
          }
          if (csize == _zip64Magic && p + 8 <= off + 4 + len) csize = _u64(p);
          break;
        }
        off += 4 + len;
      }
    }
    final _LocalEntry e = _LocalEntry(name, flag, method, crc, csize, size, extraStart + extraLen);
    _pos = e.dataStart;
    return e;
  }

  /// Reads (and checks) the entry's data; [onBytes] sees each inflated piece's length as it is produced and may
  /// throw. Leaves the reader at the next local header.
  Uint8List readData(_LocalEntry e, void Function(int n)? onBytes, {void Function(int n, int consumed)? onBytesAt}) {
    switch (e.method) {
      case 0:
        _need(e.dataStart, e.size);
        final Uint8List data = _b.sublist(e.dataStart, e.dataStart + e.size);
        onBytes?.call(data.length);
        onBytesAt?.call(data.length, e.dataStart + e.size);
        if (archive.getCrc32(data) != e.crc) throw const ZipFormatException('invalid entry CRC');
        _pos = e.dataStart + e.size;
        return data;
      case 8:
        final int end = e.hasDescriptor || e.csize < 0 ? _b.length : e.dataStart + e.csize;
        if (end > _b.length) throw const ZipFormatException('Unexpected end of ZLIB input stream');
        final archive.InputMemoryStream input = archive.InputMemoryStream(_b.sublist(e.dataStart, end));
        final _CountingOutput output = _CountingOutput((int n) {
          onBytes?.call(n);
          onBytesAt?.call(n, e.dataStart + input.position);
        });
        final archive.Inflate inflater = archive.Inflate.lazy(input, output: output);
        while (inflater.inflateBlock()) {}
        final Uint8List data = output.getBytes();
        final int consumedAtLeast = input.position; // may be up to 2 bytes past the real end (bit look-ahead)
        if (e.hasDescriptor) {
          _readDescriptor(e, consumedAtLeast);
        } else {
          if (consumedAtLeast < e.csize) throw const ZipFormatException('invalid entry compressed size');
          _pos = e.dataStart + e.csize;
        }
        if (e.size != data.length) {
          throw ZipFormatException('invalid entry size (expected ${e.size} but got ${data.length} bytes)');
        }
        if (archive.getCrc32(data) != e.crc) throw const ZipFormatException('invalid entry CRC');
        return data;
      default:
        throw const ZipFormatException('invalid compression method');
    }
  }

  /// The data descriptor after a deflated stream whose length the header did not give: the one position (at most a
  /// few bytes before where the inflater stopped) whose descriptor names that many compressed bytes.
  void _readDescriptor(_LocalEntry e, int consumedAtLeast) {
    for (int back = 0; back <= 3; back++) {
      final int consumed = consumedAtLeast - back;
      if (consumed < 0) break;
      final int at = e.dataStart + consumed;
      if (at + 12 <= _b.length && _u32(at) == _extSig && at + 16 <= _b.length && _u32(at + 8) == consumed) {
        e
          ..crc = _u32(at + 4)
          ..csize = _u32(at + 8)
          ..size = _u32(at + 12);
        _pos = at + 16;
        return;
      }
      if (at + 12 <= _b.length && _u32(at + 4) == consumed && _u32(at) != _extSig) {
        e
          ..crc = _u32(at)
          ..csize = _u32(at + 4)
          ..size = _u32(at + 8);
        _pos = at + 12;
        return;
      }
    }
    throw const ZipFormatException('invalid entry compressed size');
  }
}

/// An inflate sink that reports every write, so the caller's limit can stop a bomb mid-block. Writes that call other
/// writes are reported once, by the length they added.
final class _CountingOutput extends archive.OutputMemoryStream {
  _CountingOutput(this._onBytes);

  final void Function(int n)? _onBytes;
  int _depth = 0;

  void _counted(void Function() write) {
    final int before = length;
    _depth++;
    try {
      write();
    } finally {
      _depth--;
    }
    if (_depth == 0) _onBytes?.call(length - before);
  }

  @override
  void writeByte(int value) => _counted(() => super.writeByte(value));

  @override
  void writeBytes(List<int> bytes, {int? length}) => _counted(() => super.writeBytes(bytes, length: length));

  @override
  void writeStream(archive.InputStream stream) => _counted(() => super.writeStream(stream));

  @override
  void writeBackReference(int distance, int count) => _counted(() => super.writeBackReference(distance, count));
}
