// Phase 3 (data): writes DataStore files with the Dart codec (lib/data/settings), so the real androidx.datastore 1.3.0
// can read them back (DataStoreFixtures.java read ...). Run from the project root:
//
//   dart --packages=.dart_tool\package_config.json tools\parity\port-harnesses\data\write_dart_prefs.dart <out-dir>
//
// The files are committed under test\data\fixtures\datastore\dart_written\ with the library's reading of them
// (read_by_datastore_1.3.0.txt); settings_store_test.dart checks the Dart side still writes exactly these bytes.
import 'dart:io';

import 'package:coquina/data/settings/preferences_file.dart';
import 'package:coquina/data/settings/preferences_proto.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';

Future<void> main(List<String> args) async {
  final Directory out = Directory(args.single)..createSync(recursive: true);

  // 1. The Kotlin settings file after a Flutter session changed some settings.
  final File settings = File('${out.path}/settings_edited.preferences_pb');
  File('test/data/fixtures/datastore/settings.preferences_pb').copySync(settings.path);
  await editSettings(DataStoreSettings(PreferencesFile(settings)));

  // 2. Every value kind, written by Dart.
  File('${out.path}/all_types_dart.preferences_pb').writeAsBytesSync(PreferencesProto.encode(allTypes()));
  stdout.writeln('wrote ${out.path}');
}

/// The edits settings_store_test.dart repeats.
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
