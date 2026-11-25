// The java.io / java.util.zip pieces the file importer is written against, in plain synchronous Dart.
//
// Kotlin reads every import through blocking streams: a zip entry or a gzip member is inflated a little at a time, each
// byte is counted as it comes out (Budget, BudgetStream), and text is decoded as it is read. That is what keeps a zip
// bomb or a 250 MB export from ever being held in memory, so this port keeps the same shape instead of reading whole
// files: [InputStream] and [Reader] are synchronous pull streams, and [Inflater] is a pure-Dart raw-deflate decoder that
// pulls compressed bytes on demand and stops exactly where the deflate stream ends (dart:io's zlib filter cannot say
// where that is, and a gzip trailer and Java's "Unexpected end of ZLIB input stream" both depend on it).
//
// | Java                                   | here                                                          |
// |----------------------------------------|---------------------------------------------------------------|
// | `IOException`, `EOFException`, `ZipException` | [JavaIOException], [EOFException], [ZipException] (all implement dart:io [IOException]) |
// | `InputStream`, `FilterInputStream`     | [InputStream], [FilterInputStream]                            |
// | `ByteArrayInputStream`, `FileInputStream` | [ByteArrayInputStream], [FileInputStream]                  |
// | `Inflater` + `InflaterInputStream`     | [Inflater], [InflaterInputStream]                             |
// | `GZIPInputStream`                      | [GZIPInputStream] (header, CRC and size trailer, concatenated members) |
// | `Base64.getDecoder().wrap(in)`         | [Base64DecodingStream]                                        |
// | `Reader`, `InputStreamReader` + REPLACE decoder, `StringReader` | [Reader], [DecodingReader], [StringReader] |
// | `Charset` (only the decoders the importer uses) | [JavaCharset]                                         |
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

import 'java_single_byte.dart';

/// java.io.IOException. Implements dart:io's [IOException], so `on IOException` also catches file-system errors, as
/// Java's catch does.
class JavaIOException implements IOException {
  const JavaIOException([this.message]);

  final String? message;

  @override
  String toString() => message == null ? '$runtimeType' : '$runtimeType: $message';
}

/// java.io.EOFException.
class EOFException extends JavaIOException {
  const EOFException([super.message]);
}

/// java.util.zip.ZipException.
class ZipException extends JavaIOException {
  const ZipException([super.message]);
}

// ---- byte streams ----------------------------------------------------------------------------------------------------

/// java.io.InputStream: synchronous, `-1` at the end.
abstract class InputStream {
  final Uint8List _one = Uint8List(1);

  /// Up to [len] bytes into [b] at [off]; the number read, or -1 at the end. 0 only when [len] is 0.
  int read(Uint8List b, int off, int len);

  /// One byte (0..255), or -1 at the end.
  int readByte() {
    while (true) {
      final int n = read(_one, 0, 1);
      if (n < 0) return -1;
      if (n == 1) return _one[0];
    }
  }

  /// java.io.InputStream.skip: reads and drops.
  int skip(int n) {
    if (n <= 0) return 0;
    final Uint8List buf = Uint8List(math.min(n, 2048));
    int left = n;
    while (left > 0) {
      final int r = read(buf, 0, math.min(left, buf.length));
      if (r < 0) break;
      left -= r;
    }
    return n - left;
  }

  /// An estimate of what can be read without blocking: here, 0 only when nothing more will come.
  int available() => 0;

  void close() {}
}

/// java.io.FilterInputStream.
class FilterInputStream extends InputStream {
  FilterInputStream(this.input);

  final InputStream input;

  @override
  int read(Uint8List b, int off, int len) => input.read(b, off, len);

  @override
  int readByte() => input.readByte();

  @override
  int skip(int n) => input.skip(n);

  @override
  int available() => input.available();

  @override
  void close() => input.close();
}

/// java.io.ByteArrayInputStream.
class ByteArrayInputStream extends InputStream {
  ByteArrayInputStream(List<int> bytes, [int offset = 0, int? length])
      : _b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
        _pos = offset,
        _end = offset + (length ?? bytes.length - offset);

  final Uint8List _b;
  int _pos;
  final int _end;

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    if (_pos >= _end) return -1;
    final int n = math.min(len, _end - _pos);
    b.setRange(off, off + n, _b, _pos);
    _pos += n;
    return n;
  }

  @override
  int readByte() => _pos < _end ? _b[_pos++] : -1;

  @override
  int skip(int n) {
    final int k = math.max(0, math.min(n, _end - _pos));
    _pos += k;
    return k;
  }

  @override
  int available() => _end - _pos;
}

/// java.io.FileInputStream (read with a synchronous RandomAccessFile).
class FileInputStream extends InputStream {
  FileInputStream(File file) : _f = file.openSync();

  final RandomAccessFile _f;
  bool _closed = false;

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    final int n = _f.readIntoSync(b, off, off + len);
    return n == 0 ? -1 : n;
  }

  @override
  int available() => _closed ? 0 : math.max(0, _f.lengthSync() - _f.positionSync());

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _f.closeSync();
  }
}

/// java.io.BufferedInputStream (8 KB): single-byte reads come from memory.
class BufferedInputStream extends FilterInputStream {
  BufferedInputStream(super.input);

  final Uint8List _buf = Uint8List(8192);
  int _pos = 0;
  int _count = 0;

  bool _fill() {
    final int n = input.read(_buf, 0, _buf.length);
    _pos = 0;
    _count = n < 0 ? 0 : n;
    return _count > 0;
  }

  @override
  int readByte() {
    if (_pos >= _count && !_fill()) return -1;
    return _buf[_pos++];
  }

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    if (_pos >= _count) {
      if (len >= _buf.length) return input.read(b, off, len);
      if (!_fill()) return -1;
    }
    final int n = math.min(len, _count - _pos);
    b.setRange(off, off + n, _buf, _pos);
    _pos += n;
    return n;
  }

  @override
  int skip(int n) {
    if (n <= 0) return 0;
    final int inBuffer = math.min(n, _count - _pos);
    _pos += inBuffer;
    return inBuffer + (n > inBuffer ? input.skip(n - inBuffer) : 0);
  }

  @override
  int available() => (_count - _pos) + input.available();
}

/// Runs [block] with [c], then closes it (Kotlin `use`).
R useStream<C extends InputStream, R>(C c, R Function(C) block) {
  try {
    return block(c);
  } finally {
    c.close();
  }
}

/// Runs [block] with [r], then closes it (Kotlin `use`).
R useReader<C extends Reader, R>(C r, R Function(C) block) {
  try {
    return block(r);
  } finally {
    r.close();
  }
}

// ---- inflate ---------------------------------------------------------------------------------------------------------

/// java.util.zip.DataFormatException.
class DataFormatException implements Exception {
  const DataFormatException(this.message);

  final String message;

  @override
  String toString() => 'DataFormatException: $message';
}

/// A raw deflate (RFC 1951) decoder that pulls its input from [_fill] (the next chunk, or null at the end) and stops
/// exactly where the stream ends. Throws [EOFException] when the input ends first, [DataFormatException] (with zlib's
/// words) when the data is not deflate. Output is produced only as fast as it is asked for, so a bomb costs nothing
/// until it is read, and every byte read can be counted.
final class Inflater {
  Inflater(this._fill);

  final Uint8List? Function() _fill;
  Uint8List _in = Uint8List(0);
  int _inPos = 0;
  bool _eof = false;
  int _bits = 0;
  int _nbits = 0;

  static const int _wsize = 1 << 16;
  static const int _wmask = _wsize - 1;
  final Uint8List _win = Uint8List(_wsize);
  int _produced = 0; // bytes produced so far (window position is _produced & _wmask)
  int _delivered = 0;

  bool _finished = false;
  bool _lastBlock = false;
  int _mode = 0; // 0: block header, 1: stored, 2: huffman
  int _stored = 0;
  int _copyLen = 0;
  int _copyDist = 0;
  Int32List? _lit;
  int _litBits = 0;
  Int32List? _dist;
  int _distBits = 0;

  /// The stream's end was reached and all of it was delivered.
  bool get finished => _finished && _delivered == _produced;

  /// Bytes written so far (Java `getBytesWritten`).
  int get bytesWritten => _delivered;

  /// After [finished]: the input bytes past the end of the deflate stream that were already taken from the source.
  Uint8List takeRemaining() {
    final BytesBuilder b = BytesBuilder(copy: false);
    final int drop = _nbits & 7;
    _bits >>= drop;
    _nbits -= drop;
    while (_nbits >= 8) {
      b.addByte(_bits & 0xFF);
      _bits >>= 8;
      _nbits -= 8;
    }
    _bits = 0;
    _nbits = 0;
    if (_inPos < _in.length) b.add(Uint8List.sublistView(_in, _inPos));
    _inPos = _in.length;
    return b.takeBytes();
  }

  bool _more() {
    if (_eof) return false;
    while (true) {
      final Uint8List? next = _fill();
      if (next == null) {
        _eof = true;
        return false;
      }
      if (next.isNotEmpty) {
        _in = next;
        _inPos = 0;
        return true;
      }
    }
  }

  /// At least [n] bits in the buffer, or throws at the end of input.
  void _need(int n) {
    while (_nbits < n) {
      if (_inPos >= _in.length && !_more()) throw const EOFException('Unexpected end of ZLIB input stream');
      _bits |= _in[_inPos++] << _nbits;
      _nbits += 8;
    }
  }

  /// As many bits as are there, up to [n], without failing at the end.
  void _want(int n) {
    while (_nbits < n) {
      if (_inPos >= _in.length && !_more()) return;
      _bits |= _in[_inPos++] << _nbits;
      _nbits += 8;
    }
  }

  int _take(int n) {
    _need(n);
    final int v = _bits & ((1 << n) - 1);
    _bits >>= n;
    _nbits -= n;
    return v;
  }

  int _decode(Int32List table, int maxBits) {
    _want(maxBits);
    final int e = table[_bits & ((1 << maxBits) - 1)];
    final int len = e & 15;
    if (len == 0) {
      // A code that no symbol has, or the input ended inside one.
      if (_nbits < maxBits && _eof) throw const EOFException('Unexpected end of ZLIB input stream');
      throw const DataFormatException('invalid code');
    }
    if (len > _nbits) throw const EOFException('Unexpected end of ZLIB input stream');
    _bits >>= len;
    _nbits -= len;
    return e >> 4;
  }

  /// Up to [len] bytes of output into [b] at [off]: the number written, or -1 once the stream has ended.
  int inflate(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    if (_delivered == _produced) {
      if (_finished) return -1;
      _run(math.min(len, _wsize >> 1));
      if (_delivered == _produced) return -1;
    }
    final int n = math.min(len, _produced - _delivered);
    final int start = _delivered & _wmask;
    final int first = math.min(n, _wsize - start);
    b.setRange(off, off + first, _win, start);
    if (first < n) b.setRange(off + first, off + n, _win, 0);
    _delivered += n;
    return n;
  }

  void _put(int byte) {
    _win[_produced & _wmask] = byte;
    _produced++;
  }

  /// Produces up to [want] bytes (at most half the window ahead of what was delivered, so nothing unread is lost).
  void _run(int want) {
    final int target = _produced + want;
    while (_produced < target) {
      if (_copyLen > 0) {
        final int n = math.min(_copyLen, target - _produced);
        int from = _produced - _copyDist;
        for (int i = 0; i < n; i++) {
          _win[_produced & _wmask] = _win[from & _wmask];
          _produced++;
          from++;
        }
        _copyLen -= n;
        continue;
      }
      switch (_mode) {
        case 0:
          if (_lastBlock) {
            _finished = true;
            return;
          }
          _lastBlock = _take(1) == 1;
          final int type = _take(2);
          if (type == 0) {
            final int drop = _nbits & 7;
            _bits >>= drop;
            _nbits -= drop;
            final int l = _take(16);
            final int nl = _take(16);
            if (l != (~nl & 0xFFFF)) throw const DataFormatException('invalid stored block lengths');
            _stored = l;
            _mode = 1;
          } else if (type == 1) {
            _lit = _fixedLit;
            _litBits = 9;
            _dist = _fixedDist;
            _distBits = 5;
            _mode = 2;
          } else if (type == 2) {
            _dynamic();
            _mode = 2;
          } else {
            throw const DataFormatException('invalid block type');
          }
        case 1:
          if (_stored == 0) {
            _mode = 0;
            continue;
          }
          // Whole bytes left in the bit buffer come first.
          if (_nbits >= 8) {
            _put(_bits & 0xFF);
            _bits >>= 8;
            _nbits -= 8;
            _stored--;
            continue;
          }
          if (_inPos >= _in.length && !_more()) throw const EOFException('Unexpected end of ZLIB input stream');
          final int n = math.min(math.min(_stored, _in.length - _inPos), target - _produced);
          for (int i = 0; i < n; i++) {
            _put(_in[_inPos++]);
          }
          _stored -= n;
        default:
          final int sym = _decode(_lit!, _litBits);
          if (sym < 256) {
            _put(sym);
          } else if (sym == 256) {
            _mode = 0;
          } else {
            final int li = sym - 257;
            if (li >= 29) throw const DataFormatException('invalid literal/length code');
            final int length = _lenBase[li] + _take(_lenExtra[li]);
            final int ds = _decode(_dist!, _distBits);
            if (ds >= 30) throw const DataFormatException('invalid distance code');
            final int dist = _distBase[ds] + _take(_distExtra[ds]);
            if (dist > _produced || dist > 32768) throw const DataFormatException('invalid distance too far back');
            _copyLen = length;
            _copyDist = dist;
          }
      }
    }
  }

  void _dynamic() {
    final int hlit = _take(5) + 257;
    final int hdist = _take(5) + 1;
    final int hclen = _take(4) + 4;
    if (hlit > 286 || hdist > 30) throw const DataFormatException('too many length or distance symbols');
    final Uint8List clens = Uint8List(19);
    for (int i = 0; i < hclen; i++) {
      clens[_order[i]] = _take(3);
    }
    final (Int32List, int)? ct = _build(clens, 0, 19, _kindCodes);
    if (ct == null) throw const DataFormatException('invalid code lengths set');
    final Uint8List lens = Uint8List(hlit + hdist);
    int i = 0;
    while (i < hlit + hdist) {
      final int sym = _decode(ct.$1, ct.$2);
      if (sym < 16) {
        lens[i++] = sym;
        continue;
      }
      int len = 0;
      int rep;
      if (sym == 16) {
        if (i == 0) throw const DataFormatException('invalid bit length repeat');
        len = lens[i - 1];
        rep = 3 + _take(2);
      } else if (sym == 17) {
        rep = 3 + _take(3);
      } else {
        rep = 11 + _take(7);
      }
      if (i + rep > hlit + hdist) throw const DataFormatException('invalid bit length repeat');
      while (rep-- > 0) {
        lens[i++] = len;
      }
    }
    if (lens[256] == 0) throw const DataFormatException('invalid code -- missing end-of-block');
    final (Int32List, int)? lt = _build(lens, 0, hlit, _kindLens);
    if (lt == null) throw const DataFormatException('invalid literal/lengths set');
    final (Int32List, int)? dt = _build(lens, hlit, hdist, _kindDists);
    if (dt == null) throw const DataFormatException('invalid distances set');
    _lit = lt.$1;
    _litBits = lt.$2;
    _dist = dt.$1;
    _distBits = dt.$2;
  }

  static const int _kindCodes = 0, _kindLens = 1, _kindDists = 2;

  /// A lookup table indexed by the next `maxBits` input bits (LSB first); each entry is symbol << 4 | code length, 0
  /// where no code applies. Null when the lengths do not make a code zlib accepts.
  static (Int32List, int)? _build(Uint8List lens, int start, int n, int kind) {
    final Int32List count = Int32List(16);
    for (int i = 0; i < n; i++) {
      count[lens[start + i]]++;
    }
    int maxBits = 15;
    while (maxBits >= 1 && count[maxBits] == 0) {
      maxBits--;
    }
    if (maxBits == 0) {
      // No codes at all: only a distance tree may be empty (any use of it is then an error).
      if (kind == _kindCodes || kind == _kindLens) return null;
      return (Int32List(2), 1);
    }
    int left = 1;
    for (int len = 1; len <= 15; len++) {
      left <<= 1;
      left -= count[len];
      if (left < 0) return null; // over-subscribed
    }
    if (left > 0 && (kind == _kindCodes || maxBits != 1)) return null; // incomplete
    final Int32List next = Int32List(16);
    int code = 0;
    count[0] = 0;
    for (int len = 1; len <= 15; len++) {
      code = (code + count[len - 1]) << 1;
      next[len] = code;
    }
    final Int32List table = Int32List(1 << maxBits);
    for (int sym = 0; sym < n; sym++) {
      final int len = lens[start + sym];
      if (len == 0) continue;
      final int c = next[len]++;
      int rev = 0;
      for (int k = 0; k < len; k++) {
        rev |= ((c >> k) & 1) << (len - 1 - k);
      }
      final int entry = (sym << 4) | len;
      for (int idx = rev; idx < table.length; idx += 1 << len) {
        table[idx] = entry;
      }
    }
    return (table, maxBits);
  }

  static final Int32List _fixedLit = () {
    final Uint8List l = Uint8List(288);
    for (int i = 0; i < 288; i++) {
      l[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
    }
    return _build(l, 0, 288, _kindLens)!.$1;
  }();

  /// As zlib builds it: 32 five-bit codes, of which 30 and 31 are invalid when used.
  static final Int32List _fixedDist = () {
    final Uint8List l = Uint8List(32)..fillRange(0, 32, 5);
    return _build(l, 0, 32, _kindDists)!.$1;
  }();

  static const List<int> _order = <int>[16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
  static const List<int> _lenBase = <int>[
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258, //
  ];
  static const List<int> _lenExtra = <int>[0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
  static const List<int> _distBase = <int>[
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, //
    8193, 12289, 16385, 24577,
  ];
  static const List<int> _distExtra = <int>[
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, //
  ];
}

/// java.util.zip.InflaterInputStream over a raw deflate stream ("nowrap", as zip entries are stored). Inflate errors
/// become [ZipException], as in Java.
class InflaterInputStream extends InputStream {
  InflaterInputStream(this.input, {int bufferSize = 512, this.declaredSize}) : _buf = Uint8List(bufferSize) {
    inf = Inflater(_next);
  }

  final InputStream input;
  final Uint8List _buf;

  /// For [available]: ZipFile's stream answers with the entry's size less what was read.
  final int? declaredSize;
  late Inflater inf;
  bool _eof = false;

  Uint8List? _next() {
    final int n = input.read(_buf, 0, _buf.length);
    if (n < 0) return null;
    return Uint8List.fromList(Uint8List.sublistView(_buf, 0, n));
  }

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    if (_eof) return -1;
    try {
      final int n = inf.inflate(b, off, len);
      if (n < 0) {
        _eof = true;
        return -1;
      }
      return n;
    } on DataFormatException catch (e) {
      throw ZipException(e.message);
    }
  }

  @override
  int available() {
    if (_eof) return 0;
    final int? size = declaredSize;
    if (size != null) return math.max(0, size - inf.bytesWritten);
    return 1;
  }

  @override
  void close() => input.close();
}

/// java.util.zip.GZIPInputStream: the header is read when it is made (so a stream that is not gzip throws here), the
/// trailer's CRC and size are checked, and further members are read on (anything after the last member that is not a
/// gzip header is ignored).
class GZIPInputStream extends InputStream {
  GZIPInputStream(this.input) {
    _readHeader(input);
    _inf = Inflater(_fromInput);
  }

  final InputStream input;
  late Inflater _inf;
  final Uint8List _buf = Uint8List(512);
  Uint8List _pending = Uint8List(0);
  int _crc = 0;
  bool _eos = false;

  Uint8List? _fromInput() {
    if (_pending.isNotEmpty) {
      final Uint8List p = _pending;
      _pending = Uint8List(0);
      return p;
    }
    final int n = input.read(_buf, 0, _buf.length);
    if (n < 0) return null;
    return Uint8List.fromList(Uint8List.sublistView(_buf, 0, n));
  }

  static const int _fhcrc = 2, _fextra = 4, _fname = 8, _fcomment = 16;

  /// Java `readHeader`: the header's length.
  static int _readHeader(InputStream s) {
    final List<int> seen = <int>[];
    int ubyte() {
      final int b = s.readByte();
      if (b < 0) throw const EOFException();
      seen.add(b);
      return b;
    }

    int ushort() => ubyte() | (ubyte() << 8);
    if (ushort() != 0x8b1f) throw const ZipException('Not in GZIP format');
    if (ubyte() != 8) throw const ZipException('Unsupported compression method');
    final int flg = ubyte();
    for (int i = 0; i < 6; i++) {
      ubyte();
    }
    int n = 10;
    if (flg & _fextra == _fextra) {
      final int len = ushort();
      for (int i = 0; i < len; i++) {
        ubyte();
      }
      n += len + 2;
    }
    if (flg & _fname == _fname) {
      do {
        n++;
      } while (ubyte() != 0);
    }
    if (flg & _fcomment == _fcomment) {
      do {
        n++;
      } while (ubyte() != 0);
    }
    if (flg & _fhcrc == _fhcrc) {
      final int want = archive.getCrc32(seen) & 0xFFFF;
      if (ushort() != want) throw const ZipException('Corrupt GZIP header');
      n += 2;
    }
    return n;
  }

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    while (true) {
      if (_eos) return -1;
      final int n;
      try {
        n = _inf.inflate(b, off, len);
      } on DataFormatException catch (e) {
        throw ZipException(e.message);
      }
      if (n >= 0) {
        _crc = archive.getCrc32(Uint8List.sublistView(b, off, off + n), _crc);
        return n;
      }
      if (_readTrailer()) {
        _eos = true;
        return -1;
      }
    }
  }

  /// True at the real end; false when another member follows (and is set up).
  bool _readTrailer() {
    final Uint8List rest = _inf.takeRemaining();
    final InputStream t = _Sequence(ByteArrayInputStream(rest), input);
    int ubyte() {
      final int b = t.readByte();
      if (b < 0) throw const EOFException();
      return b;
    }

    int uint() => ubyte() | (ubyte() << 8) | (ubyte() << 16) | (ubyte() << 24);
    final int crc = uint();
    final int size = uint();
    if (crc != (_crc & 0xFFFFFFFF) || size != (_inf.bytesWritten & 0xFFFFFFFF)) {
      throw const ZipException('Corrupt GZIP trailer');
    }
    final int left = rest.length - 8;
    if (input.available() > 0 || left > 26) {
      final _Recording rec = _Recording(_Sequence(ByteArrayInputStream(rest, math.min(8, rest.length)), input));
      try {
        _readHeader(rec);
      } on IOException {
        return true;
      }
      // What the header reading took from the leftover is gone; the rest of the leftover is input again.
      final int fromRest = math.max(0, rest.length - 8);
      final int used = rec.count;
      _pending = used < fromRest ? Uint8List.sublistView(rest, 8 + used) : Uint8List(0);
      _crc = 0;
      _inf = Inflater(_fromInput);
      return false;
    }
    return true;
  }

  @override
  int available() => _eos ? 0 : 1;

  @override
  void close() => input.close();
}

final class _Sequence extends InputStream {
  _Sequence(this._a, this._b);

  final InputStream _a;
  final InputStream _b;
  bool _first = true;

  @override
  int read(Uint8List b, int off, int len) {
    if (_first) {
      final int n = _a.read(b, off, len);
      if (n >= 0) return n;
      _first = false;
    }
    return _b.read(b, off, len);
  }
}

final class _Recording extends InputStream {
  _Recording(this._in);

  final InputStream _in;
  int count = 0;

  @override
  int read(Uint8List b, int off, int len) {
    final int n = _in.read(b, off, len);
    if (n > 0) count += n;
    return n;
  }
}

/// `Base64.getDecoder().wrap(input)` (java.util.Base64.DecInputStream): the basic alphabet, padding optional, nothing
/// read after it; any other character, or one character left over at the end, throws.
class Base64DecodingStream extends InputStream {
  Base64DecodingStream(this.input);

  final InputStream input;
  int _bits = 0;
  int _nextin = 18;
  int _nextout = -8;
  bool _eof = false;

  static final Int8List _table = () {
    final Int8List t = Int8List(256)..fillRange(0, 256, -1);
    const String abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    for (int i = 0; i < abc.length; i++) {
      t[abc.codeUnitAt(i)] = i;
    }
    return t;
  }();

  @override
  int read(Uint8List b, int off, int len) {
    if (len == 0) return 0;
    if (_eof && _nextout < 0) return -1;
    final int old = off;
    while (_nextout >= 0) {
      if (len == 0) return off - old;
      b[off++] = (_bits >> _nextout) & 0xFF;
      len--;
      _nextout -= 8;
    }
    _bits = 0;
    while (len > 0) {
      int v = input.readByte();
      if (v == -1) {
        _eof = true;
        if (_nextin != 18) {
          if (_nextin == 12) throw const JavaIOException('Base64 stream has one un-decoded dangling byte.');
          b[off++] = (_bits >> 16) & 0xFF;
          len--;
          if (_nextin == 0) {
            if (len == 0) {
              _bits >>= 8;
              _nextout = 0;
            } else {
              b[off++] = (_bits >> 8) & 0xFF;
            }
          }
        }
        return off == old ? -1 : off - old;
      }
      if (v == 0x3D) {
        // padding
        if (_nextin == 18 || _nextin == 12 || (_nextin == 6 && input.readByte() != 0x3D)) {
          throw JavaIOException('Illegal base64 ending sequence:$_nextin');
        }
        b[off++] = (_bits >> 16) & 0xFF;
        len--;
        if (_nextin == 0) {
          if (len == 0) {
            _bits >>= 8;
            _nextout = 0;
          } else {
            b[off++] = (_bits >> 8) & 0xFF;
          }
        }
        _eof = true;
        break;
      }
      v = _table[v];
      if (v == -1) throw const JavaIOException('Illegal base64 character');
      _bits |= v << _nextin;
      if (_nextin == 0) {
        _nextin = 18;
        _nextout = 16;
        while (_nextout >= 0) {
          b[off++] = (_bits >> _nextout) & 0xFF;
          len--;
          _nextout -= 8;
          if (len == 0 && _nextout >= 0) return off - old;
        }
        _bits = 0;
      } else {
        _nextin -= 6;
      }
    }
    return off - old;
  }

  @override
  void close() => input.close();
}

// ---- characters ------------------------------------------------------------------------------------------------------

/// The decoders the importer uses, with Java's REPLACE behaviour (what cannot be decoded becomes U+FFFD).
sealed class JavaCharset {
  const JavaCharset(this.name);

  /// Java's canonical name.
  final String name;

  static const JavaCharset utf8 = _Utf8Charset();
  static const JavaCharset utf16le = _Utf16Charset('UTF-16LE', bigEndian: false);
  static const JavaCharset utf16be = _Utf16Charset('UTF-16BE', bigEndian: true);
  static final JavaCharset iso88591 = _SingleByte.of('ISO-8859-1')!;
  static final JavaCharset windows1252 = _SingleByte.of('windows-1252')!;

  /// Java `Charset.forName(name)` for single-byte charsets only (what `TextSource.declared` accepts), else null.
  static JavaCharset? singleByte(String name) => _SingleByte.of(name);

  /// A fresh streaming decoder.
  JavaCharsetDecoder decoder();

  /// Java `String(bytes, offset, length, charset)`.
  String decode(List<int> bytes, [int offset = 0, int? length]) {
    final JavaCharsetDecoder d = decoder();
    final StringBuffer out = StringBuffer();
    d.feed(bytes is Uint8List ? bytes : Uint8List.fromList(bytes), offset, offset + (length ?? bytes.length - offset), out);
    d.end(out);
    return out.toString();
  }

  @override
  String toString() => name;
}

/// A streaming decoder of one [JavaCharset].
abstract class JavaCharsetDecoder {
  void feed(Uint8List b, int from, int to, StringBuffer out);

  void end(StringBuffer out);
}

final class _Utf8Charset extends JavaCharset {
  const _Utf8Charset() : super('UTF-8');

  @override
  JavaCharsetDecoder decoder() => _Utf8Decoder();
}

/// Dart's UTF-8 decoder drops a byte order mark at the start of its input; Java's keeps it as U+FEFF. So marks at the
/// very start are turned into U+FEFF here, before Dart sees them.
final class _Utf8Decoder extends JavaCharsetDecoder {
  final StringBuffer _collected = StringBuffer();
  late final ByteConversionSink _chunks =
      const Utf8Decoder(allowMalformed: true).startChunkedConversion(_CollectSink(_collected));
  bool _started = false;
  final List<int> _pending = <int>[];

  void _flush(StringBuffer out) {
    if (_collected.isNotEmpty) {
      out.write(_collected);
      _collected.clear();
    }
  }

  static const List<int> _bom = <int>[0xEF, 0xBB, 0xBF];

  @override
  void feed(Uint8List b, int from, int to, StringBuffer out) {
    if (!_started) {
      _pending.addAll(Uint8List.sublistView(b, from, to));
      int i = 0;
      while (_pending.length - i >= 3 && _pending[i] == 0xEF && _pending[i + 1] == 0xBB && _pending[i + 2] == 0xBF) {
        out.writeCharCode(0xFEFF);
        i += 3;
      }
      final int left = _pending.length - i;
      bool maybeBom = left < 3;
      for (int k = 0; k < left && maybeBom; k++) {
        if (_pending[i + k] != _bom[k]) maybeBom = false;
      }
      if (maybeBom) {
        _pending.removeRange(0, i);
        return;
      }
      _started = true;
      final Uint8List rest = Uint8List.fromList(_pending.sublist(i));
      _pending.clear();
      _chunks.addSlice(rest, 0, rest.length, false);
      _flush(out);
      return;
    }
    _chunks.addSlice(b, from, to, false);
    _flush(out);
  }

  @override
  void end(StringBuffer out) {
    if (!_started && _pending.isNotEmpty) {
      final Uint8List rest = Uint8List.fromList(_pending);
      _pending.clear();
      _chunks.addSlice(rest, 0, rest.length, false);
    }
    _started = true;
    _chunks.close();
    _flush(out);
  }
}

final class _CollectSink implements Sink<String> {
  _CollectSink(this._out);

  final StringBuffer _out;

  @override
  void add(String data) => _out.write(data);

  @override
  void close() {}
}

final class _Utf16Charset extends JavaCharset {
  const _Utf16Charset(super.name, {required this.bigEndian});

  final bool bigEndian;

  @override
  JavaCharsetDecoder decoder() => _Utf16Decoder(bigEndian);
}

/// Java's UTF-16LE / UTF-16BE decoder with REPLACE: an unpaired surrogate and an odd last byte become U+FFFD.
final class _Utf16Decoder extends JavaCharsetDecoder {
  _Utf16Decoder(this.bigEndian);

  final bool bigEndian;
  int _odd = -1;
  int _high = -1;

  void _unit(int u, StringBuffer out) {
    if (_high >= 0) {
      if (u >= 0xDC00 && u <= 0xDFFF) {
        out.writeCharCode(_high);
        out.writeCharCode(u);
        _high = -1;
        return;
      }
      out.writeCharCode(0xFFFD);
      _high = -1;
    }
    if (u >= 0xD800 && u <= 0xDBFF) {
      _high = u;
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      out.writeCharCode(0xFFFD);
    } else {
      out.writeCharCode(u);
    }
  }

  @override
  void feed(Uint8List b, int from, int to, StringBuffer out) {
    int i = from;
    if (_odd >= 0 && i < to) {
      final int a = _odd;
      final int c = b[i++];
      _odd = -1;
      _unit(bigEndian ? (a << 8) | c : (c << 8) | a, out);
    }
    for (; i + 1 < to; i += 2) {
      _unit(bigEndian ? (b[i] << 8) | b[i + 1] : (b[i + 1] << 8) | b[i], out);
    }
    if (i < to) _odd = b[i];
  }

  @override
  void end(StringBuffer out) {
    if (_high >= 0) {
      out.writeCharCode(0xFFFD);
      _high = -1;
    }
    if (_odd >= 0) {
      out.writeCharCode(0xFFFD);
      _odd = -1;
    }
  }
}

final class _SingleByte extends JavaCharset {
  _SingleByte(super.name, this._table);

  final Uint16List _table;

  static final Map<String, _SingleByte?> _cache = <String, _SingleByte?>{};

  /// Java's canonical names for the single-byte charsets a recipe program plausibly wrote.
  static String? _canonical(String lower) {
    if (lower == 'iso-8859-1') return 'ISO-8859-1';
    if (RegExp(r'^windows-125[0-8]$').hasMatch(lower)) return lower;
    final RegExpMatch? m = RegExp(r'^iso-8859-([0-9]{1,2})$').firstMatch(lower);
    if (m != null && const <String>{'2', '3', '4', '5', '6', '7', '8', '9', '11', '13', '15', '16'}.contains(m.group(1))) {
      return 'ISO-8859-${m.group(1)}';
    }
    return null;
  }

  static _SingleByte? of(String name) {
    final String lower = name.toLowerCase();
    return _cache.putIfAbsent(lower, () {
      final String? canonical = _canonical(lower);
      if (canonical == null) return null;
      final List<int>? high = javaSingleByteHigh[canonical];
      if (high == null) return null;
      final Uint16List t = Uint16List(256);
      for (int b = 0; b < 256; b++) {
        t[b] = b < 0x80 ? b : high[b - 0x80];
      }
      return _SingleByte(canonical, t);
    });
  }

  @override
  JavaCharsetDecoder decoder() => _SingleByteDecoder(_table);
}

final class _SingleByteDecoder extends JavaCharsetDecoder {
  _SingleByteDecoder(this._table);

  final Uint16List _table;

  @override
  void feed(Uint8List b, int from, int to, StringBuffer out) {
    final Uint16List chars = Uint16List(to - from);
    for (int i = from; i < to; i++) {
      chars[i - from] = _table[b[i]];
    }
    out.write(String.fromCharCodes(chars));
  }

  @override
  void end(StringBuffer out) {}
}

/// java.io.Reader: UTF-16 code units, -1 at the end.
abstract class Reader {
  /// Up to [len] chars into [cbuf] at [off]; the number read, or -1 at the end.
  int read(Uint16List cbuf, int off, int len);

  final Uint16List _one = Uint16List(1);

  /// One char, or -1 at the end.
  int readChar() {
    while (true) {
      final int n = read(_one, 0, 1);
      if (n < 0) return -1;
      if (n == 1) return _one[0];
    }
  }

  void close() {}
}

/// java.io.StringReader.
class StringReader extends Reader {
  StringReader(this._s);

  final String _s;
  int _pos = 0;

  @override
  int read(Uint16List cbuf, int off, int len) {
    if (len == 0) return 0;
    if (_pos >= _s.length) return -1;
    final int n = math.min(len, _s.length - _pos);
    for (int i = 0; i < n; i++) {
      cbuf[off + i] = _s.codeUnitAt(_pos + i);
    }
    _pos += n;
    return n;
  }
}

/// `BufferedReader(InputStreamReader(input, charset.newDecoder().onMalformedInput(REPLACE)...))`.
class DecodingReader extends Reader {
  DecodingReader(this.input, JavaCharset charset) : _decoder = charset.decoder();

  final InputStream input;
  final JavaCharsetDecoder _decoder;
  final Uint8List _bytes = Uint8List(8192);
  String _chars = '';
  int _pos = 0;
  bool _done = false;

  @override
  int read(Uint16List cbuf, int off, int len) {
    if (len == 0) return 0;
    while (_pos >= _chars.length) {
      if (_done) return -1;
      final StringBuffer out = StringBuffer();
      final int n = input.read(_bytes, 0, _bytes.length);
      if (n < 0) {
        _decoder.end(out);
        _done = true;
      } else {
        _decoder.feed(_bytes, 0, n, out);
      }
      _chars = out.toString();
      _pos = 0;
    }
    final int n = math.min(len, _chars.length - _pos);
    for (int i = 0; i < n; i++) {
      cbuf[off + i] = _chars.codeUnitAt(_pos + i);
    }
    _pos += n;
    return n;
  }

  @override
  void close() => input.close();
}
