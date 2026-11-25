// The DataStore files the Kotlin app left (test/data/fixtures/datastore/*.preferences_pb, written by the real
// androidx.datastore 1.3.0 serializer: tools/parity/port-harnesses/data/DataStoreFixtures.java) read through the Dart
// codec and stores, and Dart-written files (dart_written/) that the real library read back
// (dart_written/read_by_datastore_1.3.0.txt).
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/data/settings/entitlement_cache.dart';
import 'package:coquina/data/settings/preferences_file.dart';
import 'package:coquina/data/settings/preferences_proto.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/kotlin_db.dart';

const String fixtures = 'test/data/fixtures/datastore';

Uint8List fixture(String name) => File('$fixtures/$name').readAsBytesSync();

/// DataStoreFixtures.java's `read` lines for one file: "key = Kind:value", keys sorted, sets sorted, bytes signed.
List<String> javaLines(Map<String, PreferenceValue> prefs) {
  String show(PreferenceValue v) => switch (v) {
        BytesPreference(:final Uint8List value) => 'bytes[${value.map((int b) => b.toSigned(8)).join(', ')}]',
        StringSetPreference(:final Set<String> value) => 'set[${(value.toList()..sort()).join(', ')}]',
        _ => '$v',
      };
  return <String>[for (final MapEntry<String, PreferenceValue> e in prefs.entries) '${e.key} = ${show(e.value)}']..sort();
}

/// The library's reading of each file in read_by_datastore_1.3.0.txt.
Map<String, List<String>> libraryReadings() {
  final Map<String, List<String>> out = <String, List<String>>{};
  String? current;
  for (final String raw in File('$fixtures/dart_written/read_by_datastore_1.3.0.txt').readAsLinesSync()) {
    final String line = raw.replaceAll('\r', '');
    if (line.startsWith('#') || line.trim().isEmpty) continue;
    if (line.startsWith('FILE ')) {
      current = line.substring(5);
      out[current] = <String>[];
    } else {
      out[current]!.add(line.trim());
    }
  }
  return out;
}

/// The same edits write_dart_prefs.dart made.
Future<void> editSettings(DataStoreSettings s) async {
  await s.setUnitSystem(UnitSystem.us);
  await s.setLastSyncAt(null);
  await s.setSyncOwnerUid('uid-2');
  await s.setFirstRunDone(true);
  await s.setStorePreference(GroceryStorePreference.instacart);
}

Map<String, PreferenceValue> allTypes() => <String, PreferenceValue>{
      'b': const BoolPreference(false),
      'f': FloatPreference(3.25),
      'i': IntPreference(-7),
      'l': const LongPreference(-1764000000123),
      's': const StringPreference('Tomato \u{1F345} soup & "stew"'),
      'set': StringSetPreference(<String>['z', 'y', '']),
      'd': const DoublePreference(-0.0),
      'bytes': BytesPreference(<int>[255, 0, 128]),
    };

void main() {
  late Directory dir;
  setUp(() => dir = newTemp('datastore'));
  tearDown(() => deleteTemp(dir));

  File copy(String name) => File('$fixtures/$name').copySync(p.join(dir.path, name));

  group('codec against the real library', () {
    test('every Kotlin-written file decodes and re-encodes to the same bytes', () {
      for (final String name in <String>[
        'settings.preferences_pb',
        'settings_explicit.preferences_pb',
        'all_types.preferences_pb',
        'entitlement.preferences_pb',
        'empty.preferences_pb',
      ]) {
        final Uint8List bytes = fixture(name);
        expect(PreferencesProto.encode(PreferencesProto.decode(bytes)), bytes, reason: name);
      }
    });

    test('every value kind reads as the library read it', () {
      final Map<String, PreferenceValue> all = PreferencesProto.decode(fixture('all_types.preferences_pb'));
      expect(javaLines(all), libraryReadings()['all_types.preferences_pb']);
      expect(all['long_min'], const LongPreference(longMinValue));
      expect(all['int_neg'], IntPreference(-42));
      expect(all['float'], FloatPreference(-1.5));
      expect(all['set'], StringSetPreference(<String>['b', 'a', 'é']));
      expect((all['set']! as StringSetPreference).value.toList(), <String>['b', 'a', 'é'], reason: 'file order kept');
      expect(all['string_unicode'], const StringPreference('Café 🍅 ½'));
      expect(all.keys.first, 'bool_false', reason: 'insertion order kept');
    });

    test('files the Dart side writes are read by the library exactly as meant', () async {
      final Map<String, List<String>> lib = libraryReadings();
      // These bytes were read by androidx.datastore 1.3.0; the Dart side must still write exactly them.
      final File edited = copy('settings.preferences_pb');
      await editSettings(DataStoreSettings(PreferencesFile(edited)));
      expect(edited.readAsBytesSync(), fixture('dart_written/settings_edited.preferences_pb'));
      expect(PreferencesProto.encode(allTypes()), fixture('dart_written/all_types_dart.preferences_pb'));
      // And what the library read is what the Dart side meant.
      expect(lib['settings_edited.preferences_pb'], javaLines(PreferencesProto.decode(edited.readAsBytesSync())));
      expect(lib['all_types_dart.preferences_pb'], javaLines(allTypes()));
      expect(lib['settings_edited.preferences_pb'], isNot(contains(startsWith('last_sync_at'))));
      expect(lib['settings_edited.preferences_pb'], contains('units = String:US'));
    });

    test('unknown fields are skipped and a later duplicate key wins', () {
      final Uint8List bytes = Uint8List.fromList(<int>[
        0x10, 0x05, // field 2 (unknown to PreferenceMap), varint 5
        ...fixture('entitlement.preferences_pb'),
        0x0a, 0x0c, 0x0a, 0x06, ...'family'.codeUnits, 0x12, 0x02, 0x08, 0x00, // family = false again
      ]);
      final Map<String, PreferenceValue> got = PreferencesProto.decode(bytes);
      expect(got['family'], const BoolPreference(false));
      expect(got['source'], const StringPreference('PLAY'));
    });

    test('an entry without a value, or bytes that are not protobuf, are corrupt', () {
      expect(() => PreferencesProto.decode(<int>[0x0a, 0x03, 0x0a, 0x01, 0x78]),
          throwsA(isA<PreferencesCorruptionException>()));
      expect(() => PreferencesProto.decode(<int>[0x0a, 0x7f, 0x00]), throwsA(isA<PreferencesCorruptionException>()));
      expect(() => PreferencesProto.decode(<int>[0x0f]), throwsA(isA<PreferencesCorruptionException>()));
    });
  });

  group('DataStoreSettings over the Kotlin file', () {
    test('reads every Settings.kt key with its Kotlin default rules', () async {
      final DataStoreSettings s = DataStoreSettings(PreferencesFile(copy('settings.preferences_pb')));
      expect(await s.unitSystem.first, UnitSystem.metric);
      expect(await s.starterDone.first, isTrue);
      expect(await s.isSeeded(), isTrue);
      expect(await s.firstRunDone.first, isTrue, reason: 'absent: seeded || starter_done');
      expect(await s.storePreference.first, GroceryStorePreference.meijer);
      expect(await s.lastSyncAt.first, 1764000000123);
      expect(await s.syncOwnerUid(), 'uid-Abc_123');
      expect(await s.photoBackupOn.first, isFalse);
      expect(await s.photoBackupAnyNetwork.first, isTrue);
      expect(await s.photoBackupTold.first, isTrue);
    });

    test('an explicit first_run_done wins; unknown enum names fall back to US and KROGER', () async {
      final DataStoreSettings s = DataStoreSettings(PreferencesFile(copy('settings_explicit.preferences_pb')));
      expect(await s.firstRunDone.first, isFalse);
      expect(await s.unitSystem.first, UnitSystem.us);
      expect(await s.storePreference.first, GroceryStorePreference.kroger);
    });

    test('a missing or empty file reads every default and is not created by reading', () async {
      final File missing = File(p.join(dir.path, 'datastore', 'settings.preferences_pb'));
      for (final DataStoreSettings s in <DataStoreSettings>[
        DataStoreSettings(PreferencesFile(missing)),
        DataStoreSettings(PreferencesFile(copy('empty.preferences_pb'))),
      ]) {
        expect(await s.unitSystem.first, UnitSystem.us);
        expect(await s.starterDone.first, isFalse);
        expect(await s.isSeeded(), isFalse);
        expect(await s.firstRunDone.first, isFalse);
        expect(await s.storePreference.first, GroceryStorePreference.kroger);
        expect(await s.lastSyncAt.first, isNull);
        expect(await s.syncOwnerUid(), isNull);
        expect(await s.photoBackupOn.first, isTrue);
        expect(await s.photoBackupAnyNetwork.first, isFalse);
        expect(await s.photoBackupTold.first, isFalse);
      }
      expect(missing.existsSync(), isFalse);
    });

    test('a write keeps every other key and leaves no scratch file', () async {
      final File f = copy('settings.preferences_pb');
      final PreferencesFile store = PreferencesFile(f);
      await DataStoreSettings(store).setPhotoBackupOn(true);
      final Map<String, PreferenceValue> after = PreferencesProto.decode(f.readAsBytesSync());
      expect(after.length, 9);
      expect(after['photo_backup_on'], const BoolPreference(true));
      expect(after['last_sync_at'], const LongPreference(1764000000123));
      expect(after.keys.toList(), PreferencesProto.decode(fixture('settings.preferences_pb')).keys.toList());
      expect(File('${f.path}.tmp').existsSync(), isFalse);
    });

    test('a corrupt file reads as empty, is reset like Kotlin, and its bytes are kept aside', () async {
      final File f = File(p.join(dir.path, 'settings.preferences_pb'))..writeAsBytesSync(<int>[0x0a, 0xff, 0x01]);
      final PreferencesFile store = PreferencesFile(f);
      final DataStoreSettings s = DataStoreSettings(store);
      expect(await s.firstRunDone.first, isFalse);
      expect(store.replacedCorruptFile, isTrue);
      expect(f.readAsBytesSync(), isEmpty);
      expect(File('${f.path}.corrupt').readAsBytesSync(), <int>[0x0a, 0xff, 0x01]);
    });
  });

  group('DataStoreEntitlementCache', () {
    test('reads the Kotlin cache, writes and clears it', () async {
      final File f = copy('entitlement.preferences_pb');
      final DataStoreEntitlementCache cache = DataStoreEntitlementCache(PreferencesFile(f));
      expect(await cache.read(), const CachedEntitlement('uid-Abc_123', EntitlementSource.play, true));
      await cache.write(const CachedEntitlement(null, EntitlementSource.family, false));
      expect(await DataStoreEntitlementCache(PreferencesFile(f)).read(),
          const CachedEntitlement(null, EntitlementSource.family, false));
      await cache.clear();
      expect(await DataStoreEntitlementCache(PreferencesFile(f)).read(), isNull);
      expect(await DataStoreEntitlementCache(PreferencesFile(File(p.join(dir.path, 'none')))).read(), isNull);
    });
  });
}
