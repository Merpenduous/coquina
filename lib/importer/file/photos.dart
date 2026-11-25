// Port of importer/file/Photos.kt: telling a picture from its bytes, and the private work folder of one import.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'safe_zip.dart';
import 'safety.dart';

enum _Kind { jpeg, png, gif, webp, heic }

/// Kotlin `ImageSniff`: says what a picture is from its first bytes; the name and the claimed type are ignored. SVG is
/// never a picture here.
abstract final class ImageSniff {
  static bool isImage(Uint8List b) => _kind(b) != null;

  static _Kind? _kind(Uint8List b) {
    if (b.length < 12) return null;
    if (_u(b, 0) == 0xFF && _u(b, 1) == 0xD8 && _u(b, 2) == 0xFF) return _Kind.jpeg;
    if (_u(b, 0) == 0x89 && _ascii(b, 1, 3) == 'PNG') return _Kind.png;
    if (_ascii(b, 0, 4) == 'GIF8') return _Kind.gif;
    if (_ascii(b, 0, 4) == 'RIFF' && _ascii(b, 8, 4) == 'WEBP') return _Kind.webp;
    if (_ascii(b, 4, 4) == 'ftyp' && const <String>{'heic', 'heix', 'mif1', 'hevc', 'msf1'}.contains(_ascii(b, 8, 4))) {
      return _Kind.heic;
    }
    return null;
  }

  /// A picture we know, not above [maxPixels] by its own header.
  static bool acceptable(Uint8List b, int maxPixels) {
    final _Kind? k = _kind(b);
    if (k == null) return false;
    if (k == _Kind.heic) return _heicPixels(b) <= maxPixels;
    (int, int)? size;
    try {
      size = _dimensions(k, b);
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      size = null;
    }
    if (size == null) return false;
    return size.$1 > 0 && size.$2 > 0 && size.$1 * size.$2 <= maxPixels;
  }

  /// The biggest size box ("ispe") in the header; 0 when there is none (the decoder's own limits apply then).
  static int _heicPixels(Uint8List b) {
    int max = 0;
    final int end = math.min(b.length, 256 * 1024) - 16;
    for (int i = 4; i < end; i++) {
      if (b[i] != 0x69 || _ascii(b, i, 4) != 'ispe') continue;
      final int w = _be32(b, i + 8) & 0xFFFFFFFF;
      final int h = _be32(b, i + 12) & 0xFFFFFFFF;
      max = math.max(max, (w > 1000000 || h > 1000000) ? longMaxValue : w * h);
    }
    return max;
  }

  static (int, int)? _dimensions(_Kind k, Uint8List b) {
    switch (k) {
      case _Kind.png:
        return (_be32(b, 16), _be32(b, 20));
      case _Kind.gif:
        return (_le16(b, 6), _le16(b, 8));
      case _Kind.webp:
        switch (_ascii(b, 12, 4)) {
          case 'VP8X':
            return (_le24(b, 24) + 1, _le24(b, 27) + 1);
          case 'VP8 ':
            return (_le16(b, 26) & 0x3FFF, _le16(b, 28) & 0x3FFF);
          case 'VP8L':
            final int v = toInt32(_le16(b, 21) | (_le16(b, 23) << 16));
            return ((v & 0x3FFF) + 1, (((v & 0xFFFFFFFF) >> 14) & 0x3FFF) + 1);
          default:
            return null;
        }
      case _Kind.jpeg:
        return _jpeg(b);
      case _Kind.heic:
        return null;
    }
  }

  static (int, int)? _jpeg(Uint8List b) {
    int i = 2;
    while (i + 9 < b.length) {
      if (_u(b, i) != 0xFF || _u(b, i + 1) == 0xFF) {
        i++;
        continue;
      }
      final int m = _u(b, i + 1);
      if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) return (_be16(b, i + 7), _be16(b, i + 5));
      if (m == 0x01 || (m >= 0xD0 && m <= 0xD8)) {
        i += 2;
        continue;
      }
      if (m == 0xD9 || m == 0xDA) return null;
      i += 2 + math.max(_be16(b, i + 2), 2);
    }
    return null;
  }

  static int _u(Uint8List b, int i) => b[i];

  static String _ascii(Uint8List b, int i, int n) => i + n <= b.length ? latin1.decode(Uint8List.sublistView(b, i, i + n)) : '';

  static int _be16(Uint8List b, int i) => (_u(b, i) << 8) | _u(b, i + 1);

  /// Kotlin Int: may be negative.
  static int _be32(Uint8List b, int i) => toInt32((_be16(b, i) << 16) | _be16(b, i + 2));

  static int _le16(Uint8List b, int i) => _u(b, i) | (_u(b, i + 1) << 8);

  static int _le24(Uint8List b, int i) => _le16(b, i) | (_u(b, i + 2) << 16);
}

/// Kotlin `Staging`: private files of one import. Names are made here; nothing from the import file becomes a path.
final class Staging {
  Staging(Directory parent, this._limits) : _dir = Directory('${parent.path}${Platform.pathSeparator}import-${_uuid()}');

  final Directory _dir;
  final ImportLimits _limits;

  /// Marks a string as "the text is in blob n"; unguessable, so a file cannot forge it.
  final String _mark = '${_uuid()}:';
  final List<File> _blobs = <File>[];
  int _used = 0;
  int _counter = 0;
  bool _full = false;

  /// A picture was left out because the work folder is full.
  bool get full => _full;

  static final math.Random _random = math.Random.secure();

  static String _uuid() {
    final List<int> b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0F) | 0x40;
    b[8] = (b[8] & 0x3F) | 0x80;
    final String h = b.map((int x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  File _newFile(String ext) {
    try {
      _dir.createSync(recursive: true);
    } on FileSystemException {
      // File.mkdirs() answers false; opening the file then fails.
    }
    return File('${_dir.path}${Platform.pathSeparator}${_counter++}.$ext');
  }

  bool isToken(String s) => s.startsWith(_mark);

  bool mentionsToken(String s) => s.contains(_mark);

  /// Drops long strings already turned into photos; call after each recipe.
  void dropBlobs() {
    for (final File f in _blobs) {
      try {
        _used -= f.lengthSync();
        f.deleteSync();
      } on FileSystemException {
        // File.length() is 0 and File.delete() false for a file that is not there.
      }
    }
    _blobs.clear();
  }

  /// Kotlin `Staging.BlobWriter`.
  StagingBlobWriter blobWriter() => StagingBlobWriter._(this);

  /// A base64 string, a `data:` image, or a blob token -> a stored picture, or null.
  ImportedPhoto? base64(String? value) {
    final String? t = value?.kotlinTrim();
    if (t == null || t.isEmpty) return null;
    final String v = t;
    try {
      if (isToken(v)) {
        final int? index = kotlinToIntOrNull(v.removePrefix(_mark));
        final File? f = (index == null || index < 0 || index >= _blobs.length) ? null : _blobs[index];
        if (f == null) return null;
        final Uint8List head = useStream(FileInputStream(f), (InputStream it) => SafeZip.readUpTo(it, 5));
        return useStream(BufferedInputStream(FileInputStream(f)), (InputStream it) => _decode(it, latin1.decode(head)));
      } else {
        if (v.length > _limits.maxPhotoBytes * 4 ~/ 3 + 4096) return null;
        return _decode(ByteArrayInputStream(_latin1Bytes(v)), v.take(5));
      }
    } on ImportControl {
      rethrow;
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      return null;
    }
  }

  /// `String.byteInputStream(ISO_8859_1)`: what Latin-1 cannot hold becomes '?', once per code point.
  static Uint8List _latin1Bytes(String s) {
    final BytesBuilder b = BytesBuilder(copy: false);
    for (final int c in s.runes) {
      b.addByte(c <= 0xFF ? c : 0x3F);
    }
    return b.takeBytes();
  }

  ImportedPhoto? _decode(InputStream input, String head) {
    if (head.equalsIgnoreCase('data:') && !_skipDataHeader(input)) return null;
    return store(Base64DecodingStream(_NoSpace(input)));
  }

  bool _skipDataHeader(InputStream input) {
    final StringBuffer sb = StringBuffer();
    int length = 0;
    while (length < 200) {
      final int c = input.readByte();
      if (c < 0) return false;
      if (c == 0x2C) {
        final String s = sb.toString();
        return s.startsWithIgnoreCase('data:image/') && s.endsWithIgnoreCase(';base64');
      }
      sb.writeCharCode(c);
      length++;
    }
    return false;
  }

  /// Copies at most one photo's worth; kept only when it really is a picture.
  ImportedPhoto? store(InputStream input) {
    final File f = _newFile('img');
    bool kept = false;
    try {
      int total = 0;
      Uint8List head = Uint8List(0);
      final Uint8List buf = Uint8List(32 * 1024);
      final RandomAccessFile out = f.openSync(mode: FileMode.write);
      try {
        while (true) {
          final int n = input.read(buf, 0, buf.length);
          if (n < 0) break;
          total += n;
          if (total > _limits.maxPhotoBytes) return null;
          if (head.length < 64) head = Uint8List.fromList(<int>[...head, ...Uint8List.sublistView(buf, 0, math.min(n, 64))]);
          if (head.length >= 12 && !ImageSniff.isImage(head)) return null;
          if (_used + total > _limits.maxStagedBytes) {
            _full = true;
            return null;
          }
          try {
            out.writeFromSync(buf, 0, n);
          } on FileSystemException {
            _full = true;
            return null;
          }
        }
      } finally {
        out.closeSync();
      }
      if (!ImageSniff.isImage(head)) return null;
      _used += total;
      kept = true;
      return ImportedPhoto(f, null);
    } finally {
      if (!kept) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          // File.delete() returns false
        }
      }
    }
  }

  void close() {
    try {
      if (_dir.existsSync()) {
        for (final FileSystemEntity e in _dir.listSync()) {
          try {
            e.deleteSync();
          } on FileSystemException {
            // File.delete() returns false
          }
        }
        _dir.deleteSync();
      }
    } on FileSystemException {
      // File.delete() returns false
    }
  }
}

/// Kotlin `Staging.BlobWriter`: a long string of picture data, written to a private file instead of memory.
final class StagingBlobWriter {
  StagingBlobWriter._(this._s) : _file = _s._newFile('b64') {
    try {
      _out = _file.openSync(mode: FileMode.write);
    } on FileSystemException {
      _s._full = true;
      _out = null;
    }
    _broken = _out == null;
    _cap = _s._limits.maxPhotoBytes * 4 ~/ 3 + 4096;
  }

  final Staging _s;
  final File _file;
  RandomAccessFile? _out;
  late int _cap;
  int _n = 0;
  late bool _broken;

  void append(String text) {
    if (_broken) return;
    _n += text.length;
    if (_n > _cap || _s._used + _n > _s._limits.maxStagedBytes) {
      _broken = true;
      return;
    }
    try {
      _out?.writeFromSync(utf8.encode(text));
    } on FileSystemException {
      _noRoom();
    }
  }

  /// The token to use in place of the text; "" when it was too big.
  String finish() {
    try {
      _out?.closeSync();
    } on FileSystemException {
      _noRoom();
    }
    _out = null;
    if (_broken) {
      _delete();
      return '';
    }
    _s._used += _file.lengthSync();
    _s._blobs.add(_file);
    return '${_s._mark}${_s._blobs.length - 1}';
  }

  /// The phone is full. That is no fault of the file: the photo is left out and the recipe stays.
  void _noRoom() {
    _broken = true;
    _s._full = true;
  }

  void _delete() {
    try {
      if (_file.existsSync()) _file.deleteSync();
    } on FileSystemException {
      // File.delete() returns false
    }
  }

  void abort() {
    try {
      _out?.closeSync();
    } on Object {
      // runCatching
    }
    _out = null;
    _delete();
  }
}

/// Line breaks inside base64.
final class _NoSpace extends InputStream {
  _NoSpace(this._in);

  final InputStream _in;

  @override
  int readByte() {
    while (true) {
      final int c = _in.readByte();
      if (c != 10 && c != 13 && c != 32 && c != 9) return c;
    }
  }

  @override
  int read(Uint8List b, int off, int len) {
    int n = 0;
    while (n < len) {
      final int c = readByte();
      if (c < 0) break;
      b[off + n++] = c;
    }
    return (n == 0 && len > 0) ? -1 : n;
  }
}
