// One DataStore Preferences file (androidx.datastore 1.3.0 FileStorage + PreferencesFileSerializer), read and written
// in place: files/datastore/settings.preferences_pb and entitlement.preferences_pb keep working across the Kotlin ->
// Flutter update, with no copy and no migration step.
//
// Like DataStore: the file is read once, lazily; a missing file is empty preferences; every edit is
// read-transform-write under one lock, skipped when nothing changed, written to `<file>.tmp`, flushed, then renamed
// over the file (FileStorage's scratch-file write), and only then published to readers.
//
// Corruption (bytes that are not a PreferenceMap): Kotlin's ReplaceFileCorruptionHandler { emptyPreferences() }
// replaces the file with empty preferences. This does the same, but first copies the unreadable bytes to
// `<file>.corrupt` (one copy, replaced each time), so a codec bug can never silently cost the family their settings.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';

import '../../domain/kotlin_compat.dart';
import 'preferences_proto.dart';

typedef Preferences = Map<String, PreferenceValue>;

class PreferencesFile {
  /// [file] null = memory only (tests).
  PreferencesFile(this.file);

  final File? file;
  final Mutex _lock = Mutex();
  MutableStateFlow<Preferences>? _state;

  /// Set when the last read found a corrupt file (it was then replaced with empty preferences).
  bool replacedCorruptFile = false;

  static const MapEquality<String, PreferenceValue> _eq = MapEquality<String, PreferenceValue>();

  Future<MutableStateFlow<Preferences>> _loaded() async {
    final MutableStateFlow<Preferences>? s = _state;
    if (s != null) return s;
    return _lock.withLock(() async => _state ??= MutableStateFlow<Preferences>(await _read()));
  }

  Future<Preferences> _read() async {
    final File? f = file;
    if (f == null || !f.existsSync()) return const <String, PreferenceValue>{};
    final Uint8List bytes = await f.readAsBytes();
    try {
      return Map<String, PreferenceValue>.unmodifiable(PreferencesProto.decode(bytes));
    } on PreferencesCorruptionException {
      replacedCorruptFile = true;
      await File('${f.path}.corrupt').writeAsBytes(bytes, flush: true);
      await _write(const <String, PreferenceValue>{});
      return const <String, PreferenceValue>{};
    }
  }

  /// The current preferences (DataStore `data.first()`).
  Future<Preferences> current() async => (await _loaded()).value;

  /// The current preferences, then every change (DataStore `data`). Equal values are not repeated.
  Stream<Preferences> get data async* {
    final MutableStateFlow<Preferences> s = await _loaded();
    yield* s.stream.distinct(_eq.equals);
  }

  /// DataStore `edit { }`: [transform] gets a mutable copy; the result is written atomically when it differs.
  Future<void> edit(void Function(Map<String, PreferenceValue> prefs) transform) async {
    final MutableStateFlow<Preferences> s = await _loaded();
    await _lock.withLock(() async {
      final Map<String, PreferenceValue> next = Map<String, PreferenceValue>.of(s.value);
      transform(next);
      if (_eq.equals(next, s.value)) return; // DataStore: `if (curData != newData) writeData(newData)`
      await _write(next);
      s.value = Map<String, PreferenceValue>.unmodifiable(next);
    });
  }

  Future<void> _write(Preferences prefs) async {
    final File? f = file;
    if (f == null) return;
    await f.parent.create(recursive: true);
    final File scratch = File('${f.path}.tmp');
    await scratch.writeAsBytes(PreferencesProto.encode(prefs), flush: true);
    await scratch.rename(f.path);
  }
}
