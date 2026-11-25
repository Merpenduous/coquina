// A hand-written codec for Jetpack DataStore's Preferences file format (androidx.datastore 1.3.0,
// preferences.proto), so the Flutter app reads and writes the SAME files/datastore/*.preferences_pb the Kotlin app
// left on the phone:
//
//   message PreferenceMap { map<string, Value> preferences = 1; }
//   message Value { oneof valueName { bool boolean = 1; float float = 2; int32 integer = 3; int64 long = 4;
//                   string string = 5; StringSet string_set = 6; double double = 7; bytes bytes = 8; } }
//   message StringSet { repeated string strings = 1; }
//
// Checked both ways against the real library (tools\parity\port-harnesses\data\DataStoreFixtures.java): the files in
// test\data\fixtures\datastore were written by androidx.datastore's PreferencesFileSerializer and decode here to the
// same values, re-encoding them gives the same bytes, and files encoded here read back in the library unchanged.
//
// Reading follows the library: unknown fields are skipped (protobuf), a later duplicate key wins (protobuf map
// semantics), and a Value with no field set is corrupt ("Value not set." in PreferencesSerializer). Anything that is
// not valid protobuf throws [PreferencesCorruptionException], which the store treats as Kotlin's
// ReplaceFileCorruptionHandler does.
import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

/// androidx.datastore.core.CorruptionException.
class PreferencesCorruptionException implements Exception {
  PreferencesCorruptionException(this.message);

  final String message;

  @override
  String toString() => 'PreferencesCorruptionException: $message';
}

/// One stored value, keeping its protobuf kind, so keys this app never reads are written back unchanged.
@immutable
sealed class PreferenceValue {
  const PreferenceValue();

  Object get value;
}

final class BoolPreference extends PreferenceValue {
  const BoolPreference(this.value);

  @override
  final bool value;

  @override
  bool operator ==(Object other) => other is BoolPreference && other.value == value;

  @override
  int get hashCode => Object.hash(1, value);

  @override
  String toString() => 'Boolean:$value';
}

/// A 32-bit float, kept as the double it widens to.
final class FloatPreference extends PreferenceValue {
  FloatPreference(double value) : value = (Float32List(1)..[0] = value)[0];

  @override
  final double value;

  @override
  bool operator ==(Object other) => other is FloatPreference && other.value == value;

  @override
  int get hashCode => Object.hash(2, value);

  @override
  String toString() => 'Float:$value';
}

/// int32.
final class IntPreference extends PreferenceValue {
  IntPreference(int value) : value = value.toSigned(32);

  @override
  final int value;

  @override
  bool operator ==(Object other) => other is IntPreference && other.value == value;

  @override
  int get hashCode => Object.hash(3, value);

  @override
  String toString() => 'Integer:$value';
}

/// int64.
final class LongPreference extends PreferenceValue {
  const LongPreference(this.value);

  @override
  final int value;

  @override
  bool operator ==(Object other) => other is LongPreference && other.value == value;

  @override
  int get hashCode => Object.hash(4, value);

  @override
  String toString() => 'Long:$value';
}

final class StringPreference extends PreferenceValue {
  const StringPreference(this.value);

  @override
  final String value;

  @override
  bool operator ==(Object other) => other is StringPreference && other.value == value;

  @override
  int get hashCode => Object.hash(5, value);

  @override
  String toString() => 'String:$value';
}

/// A string set, in the order the file lists it (DataStore reads it into a LinkedHashSet).
final class StringSetPreference extends PreferenceValue {
  StringSetPreference(Iterable<String> value) : value = Set<String>.unmodifiable(value);

  @override
  final Set<String> value;

  @override
  bool operator ==(Object other) => other is StringSetPreference && const SetEquality<String>().equals(other.value, value);

  @override
  int get hashCode => Object.hash(6, const SetEquality<String>().hash(value));

  @override
  String toString() => 'set$value';
}

final class DoublePreference extends PreferenceValue {
  const DoublePreference(this.value);

  @override
  final double value;

  @override
  bool operator ==(Object other) => other is DoublePreference && other.value == value;

  @override
  int get hashCode => Object.hash(7, value);

  @override
  String toString() => 'Double:$value';
}

final class BytesPreference extends PreferenceValue {
  BytesPreference(List<int> value) : value = Uint8List.fromList(value);

  @override
  final Uint8List value;

  @override
  bool operator ==(Object other) => other is BytesPreference && const ListEquality<int>().equals(other.value, value);

  @override
  int get hashCode => Object.hash(8, const ListEquality<int>().hash(value));

  @override
  String toString() => 'bytes$value';
}

abstract final class PreferencesProto {
  /// PreferenceMap bytes -> key -> value, in file order (later duplicates replace earlier ones in place, as a
  /// LinkedHashMap put does).
  static Map<String, PreferenceValue> decode(List<int> bytes) {
    final _Reader r = _Reader(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    final Map<String, PreferenceValue> out = <String, PreferenceValue>{};
    while (!r.atEnd) {
      final int tag = r.varint();
      final int field = tag >> 3;
      final int wire = tag & 7;
      if (field == 1 && wire == 2) {
        final (String, PreferenceValue) entry = _entry(r.sub(r.length()));
        out[entry.$1] = entry.$2;
      } else {
        r.skip(wire);
      }
    }
    return out;
  }

  static (String, PreferenceValue) _entry(_Reader r) {
    String key = '';
    PreferenceValue? value;
    bool sawValue = false;
    while (!r.atEnd) {
      final int tag = r.varint();
      final int field = tag >> 3;
      final int wire = tag & 7;
      if (field == 1 && wire == 2) {
        key = r.string();
      } else if (field == 2 && wire == 2) {
        sawValue = true;
        // protobuf merges repeated occurrences of a message field; for a oneof the last set field wins.
        value = _value(r.sub(r.length()), value);
      } else {
        r.skip(wire);
      }
    }
    if (!sawValue || value == null) throw PreferencesCorruptionException('Value not set.');
    return (key, value);
  }

  static PreferenceValue? _value(_Reader r, PreferenceValue? merged) {
    PreferenceValue? v = merged;
    while (!r.atEnd) {
      final int tag = r.varint();
      final int field = tag >> 3;
      final int wire = tag & 7;
      switch ((field, wire)) {
        case (1, 0):
          v = BoolPreference(r.varint() != 0);
        case (2, 5):
          v = FloatPreference(r.fixed32Float());
        case (3, 0):
          v = IntPreference(r.varint());
        case (4, 0):
          v = LongPreference(r.varint());
        case (5, 2):
          v = StringPreference(r.string());
        case (6, 2):
          final _Reader set = r.sub(r.length());
          // A repeated StringSet merge appends to the one already there.
          final List<String> strings = <String>[if (v is StringSetPreference) ...v.value];
          while (!set.atEnd) {
            final int t = set.varint();
            if (t >> 3 == 1 && (t & 7) == 2) {
              strings.add(set.string());
            } else {
              set.skip(t & 7);
            }
          }
          v = StringSetPreference(strings);
        case (7, 1):
          v = DoublePreference(r.fixed64Double());
        case (8, 2):
          v = BytesPreference(r.bytes(r.length()));
        default:
          r.skip(wire);
      }
    }
    return v;
  }

  /// key -> value as PreferenceMap bytes, in map order, every entry with its key and value (as protobuf-lite
  /// writes map entries).
  static Uint8List encode(Map<String, PreferenceValue> prefs) {
    final _Writer w = _Writer();
    for (final MapEntry<String, PreferenceValue> e in prefs.entries) {
      final _Writer entry = _Writer()
        ..tag(1, 2)
        ..lengthDelimited(utf8.encode(e.key))
        ..tag(2, 2)
        ..lengthDelimited(_encodeValue(e.value));
      w
        ..tag(1, 2)
        ..lengthDelimited(entry.bytes());
    }
    return w.bytes();
  }

  static Uint8List _encodeValue(PreferenceValue v) {
    final _Writer w = _Writer();
    switch (v) {
      case BoolPreference(:final bool value):
        w
          ..tag(1, 0)
          ..varint(value ? 1 : 0);
      case FloatPreference(:final double value):
        w
          ..tag(2, 5)
          ..fixed32Float(value);
      case IntPreference(:final int value):
        // int32 negatives are sign-extended to ten varint bytes.
        w
          ..tag(3, 0)
          ..varint(value);
      case LongPreference(:final int value):
        w
          ..tag(4, 0)
          ..varint(value);
      case StringPreference(:final String value):
        w
          ..tag(5, 2)
          ..lengthDelimited(utf8.encode(value));
      case StringSetPreference(:final Set<String> value):
        final _Writer set = _Writer();
        for (final String s in value) {
          set
            ..tag(1, 2)
            ..lengthDelimited(utf8.encode(s));
        }
        w
          ..tag(6, 2)
          ..lengthDelimited(set.bytes());
      case DoublePreference(:final double value):
        w
          ..tag(7, 1)
          ..fixed64Double(value);
      case BytesPreference(:final Uint8List value):
        w
          ..tag(8, 2)
          ..lengthDelimited(value);
    }
    return w.bytes();
  }
}

final class _Reader {
  _Reader(this._b, [this._pos = 0, int? end]) : _end = end ?? _b.length;

  final Uint8List _b;
  int _pos;
  final int _end;

  bool get atEnd => _pos >= _end;

  int _byte() {
    if (_pos >= _end) throw PreferencesCorruptionException('truncated message');
    return _b[_pos++];
  }

  /// A varint as a 64-bit two's complement int (protobuf int32/int64/bool all read this way).
  int varint() {
    int result = 0;
    for (int shift = 0; shift < 70; shift += 7) {
      final int b = _byte();
      if (shift < 64) result |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) return result;
    }
    throw PreferencesCorruptionException('malformed varint');
  }

  int length() {
    final int n = varint();
    if (n < 0 || n > _end - _pos) throw PreferencesCorruptionException('bad length $n');
    return n;
  }

  _Reader sub(int n) {
    final _Reader r = _Reader(_b, _pos, _pos + n);
    _pos += n;
    return r;
  }

  Uint8List bytes(int n) {
    final Uint8List out = Uint8List.sublistView(_b, _pos, _pos + n);
    _pos += n;
    return Uint8List.fromList(out);
  }

  String string() {
    try {
      return utf8.decode(bytes(length()));
    } on FormatException catch (e) {
      throw PreferencesCorruptionException('invalid UTF-8: ${e.message}');
    }
  }

  double fixed32Float() {
    if (_end - _pos < 4) throw PreferencesCorruptionException('truncated float');
    final double v = ByteData.sublistView(_b, _pos, _pos + 4).getFloat32(0, Endian.little);
    _pos += 4;
    return v;
  }

  double fixed64Double() {
    if (_end - _pos < 8) throw PreferencesCorruptionException('truncated double');
    final double v = ByteData.sublistView(_b, _pos, _pos + 8).getFloat64(0, Endian.little);
    _pos += 8;
    return v;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        if (_end - _pos < 8) throw PreferencesCorruptionException('truncated fixed64');
        _pos += 8;
      case 2:
        _pos += length();
      case 5:
        if (_end - _pos < 4) throw PreferencesCorruptionException('truncated fixed32');
        _pos += 4;
      default:
        throw PreferencesCorruptionException('unsupported wire type $wire');
    }
  }
}

final class _Writer {
  final BytesBuilder _out = BytesBuilder(copy: false);

  void tag(int field, int wire) => varint((field << 3) | wire);

  void varint(int v) {
    // Unsigned 64-bit view of v: logical shifts.
    int x = v;
    while (true) {
      if (x & ~0x7F == 0) {
        _out.addByte(x);
        return;
      }
      _out.addByte((x & 0x7F) | 0x80);
      x = x >>> 7;
    }
  }

  void lengthDelimited(List<int> bytes) {
    varint(bytes.length);
    _out.add(bytes);
  }

  void fixed32Float(double v) => _out.add(Uint8List(4)..buffer.asByteData().setFloat32(0, v, Endian.little));

  void fixed64Double(double v) => _out.add(Uint8List(8)..buffer.asByteData().setFloat64(0, v, Endian.little));

  Uint8List bytes() => _out.toBytes();
}
