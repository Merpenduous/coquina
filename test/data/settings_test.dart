// Port of core/src/test/.../data/SettingsTest.kt (2 tests): DataStore settings on a real file (Kotlin: Robolectric's
// app context, files/datastore/settings.preferences_pb; here a temp file through the same codec).
import 'dart:io';

import 'package:coquina/data/settings/preferences_file.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/kotlin_db.dart';

void main() {
  late Directory dir;
  late DataStoreSettings settings;

  setUp(() {
    dir = newTemp('settings');
    settings = DataStoreSettings(PreferencesFile(File(p.join(dir.path, 'datastore', 'settings.preferences_pb'))));
  });
  tearDown(() => deleteTemp(dir));

  test('firstRunDone_defaultsToTheMilestone1FirstLaunchFlags', () async {
    await settings.clearAll();
    expect(await settings.firstRunDone.first, isFalse, reason: 'fresh install');
    await settings.setSeeded(); // a milestone-1 install seeded its samples at first launch
    expect(await settings.firstRunDone.first, isTrue);

    await settings.clearAll();
    await settings.setStarterDone(true);
    expect(await settings.firstRunDone.first, isTrue);

    await settings.setFirstRunDone(false); // an explicit answer always wins
    expect(await settings.firstRunDone.first, isFalse);
    await settings.clearAll();
  });

  test('syncOwnerUid_roundTripsAndIsWiped', () async {
    await settings.clearAll();
    expect(await settings.syncOwnerUid(), isNull);
    await settings.setSyncOwnerUid('u1');
    expect(await settings.syncOwnerUid(), 'u1');
    await settings.clearAll();
    expect(await settings.syncOwnerUid(), isNull);
  });
}
