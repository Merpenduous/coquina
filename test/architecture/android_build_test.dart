// Phase 6 (build): what the Android build takes from the frozen Kotlin app, pinned so it cannot drift.
//  - The share-in / Open with / invite-link filters and the timer permissions + receiver are the Kotlin manifest's,
//    filter for filter (no broader, no narrower).
//  - Firebase: the google-services plugin at the Kotlin version, applied when android\app\google-services.json is there;
//    the file holds both app ids (checked by package name only: nothing of its content is printed).
//  - Secrets and local config stay out of git (.gitignore rules), and the Kotlin release settings (no R8) are kept.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/app_version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

String _read(String path) => File(path).readAsStringSync().replaceAll('\r', '');
String _code(String xml) => xml.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

/// One XML element per line, attributes in a fixed order, whitespace collapsed: two filters compare equal when they say
/// the same thing however they are laid out.
String _normalise(String xml) => <String>[
      for (final Match m in RegExp(r'<(/?)([\w-]+)([^>]*?)(/?)>', dotAll: true).allMatches(_code(xml)))
        () {
          final List<String> attrs = <String>[
            for (final Match a in RegExp(r'([\w:]+)="([^"]*)"').allMatches(m.group(3)!)) '${a.group(1)}="${a.group(2)}"',
          ]..sort();
          return '<${m.group(1)}${m.group(2)}${attrs.isEmpty ? '' : ' ${attrs.join(' ')}'}${m.group(4)}>';
        }(),
    ].join('\n');

List<String> _filters(String manifest) {
  final String activity =
      RegExp(r'<activity\b[^>]*android:name="\.MainActivity"[^>]*>(.*?)</activity>', dotAll: true).firstMatch(_code(manifest))!.group(1)!;
  return <String>[
    for (final Match m in RegExp(r'<intent-filter\b[^>]*>.*?</intent-filter>', dotAll: true).allMatches(activity)) _normalise(m.group(0)!),
  ];
}

List<String> _permissions(String manifest) => <String>[
      for (final Match m in RegExp(r'<uses-permission\s+android:name="([^"]+)"').allMatches(_code(manifest))) m.group(1)!,
    ]..sort();

void main() {
  const String flutterManifest = 'android/app/src/main/AndroidManifest.xml';
  final File kotlinManifest = File('../android/app/src/main/AndroidManifest.xml');
  final bool kotlinHere = kotlinManifest.existsSync();
  const String noKotlin = 'the frozen Kotlin tree is not on this machine';

  group('manifest = the Kotlin manifest', () {
    test('everyIntentFilterOfMainActivity_isTheKotlinOne', () {
      // Family (2026-11-27): plus coquina://family/<code> invites, in the group-invite filter (the Kotlin app has no
      // families). Everything else stays exactly Kotlin's.
      const String family = '<data android:scheme="coquina" android:host="family" />';
      final String flutter = _read(flutterManifest);
      expect(flutter, contains(family));
      expect(_filters(flutter.replaceFirst(family, '')), _filters(_read(kotlinManifest.path)));
    }, skip: kotlinHere ? false : noKotlin);

    test('thePermissions_areExactlyKotlins_andNoUseExactAlarm', () {
      // Todd's change (1.0.6): plus RECORD_AUDIO, for hands-free Cook mode only (the Kotlin app never listened).
      expect(_permissions(_read(flutterManifest)),
          <String>[..._permissions(_read(kotlinManifest.path)), 'android.permission.RECORD_AUDIO',
            'android.permission.CAMERA' /* 1.0.35: barcode scan */]..sort());
      expect(_code(_read(flutterManifest)), isNot(contains('USE_EXACT_ALARM')));
    }, skip: kotlinHere ? false : noKotlin);

    test('theTimerReceiver_keepsKotlinsClassName_andIsNotExported', () {
      final String receiver = RegExp(r'<receiver\b[^>]*/>', dotAll: true).firstMatch(_code(_read(flutterManifest)))!.group(0)!;
      expect(receiver, contains('android:name=".ui.cooking.TimerAlarmReceiver"'));
      expect(receiver, contains('android:exported="false"'));
      expect(_read('android/app/src/main/kotlin/digital/bluegrass/coquina/ui/cooking/TimerAlarmReceiver.kt'),
          contains('package digital.bluegrass.coquina.ui.cooking'));
      if (kotlinHere) {
        expect(_code(_read(kotlinManifest.path)), contains('android:name=".ui.cooking.TimerAlarmReceiver"'));
      }
    });

    test('theReminderWorker_keepsKotlinsClassName_soQueuedRemindersStillPost', () {
      const String kt = 'android/app/src/main/kotlin/digital/bluegrass/coquina/ui/mealtrain/MealTrainReminders.kt';
      final String src = _read(kt);
      expect(src, contains('package digital.bluegrass.coquina.ui.mealtrain'));
      expect(src, contains('class MealTrainReminderWorker('));
      for (final String key in <String>['KEY_ID = "id"', 'KEY_TITLE = "title"', 'KEY_TEXT = "text"', 'CHANNEL_ID = "meal_train_reminders"']) {
        expect(src, contains(key));
      }
    });

    test('theNotificationIcons_andStrings_areKotlins', () {
      for (final String icon in <String>['ic_stat_timer', 'ic_stat_meal']) {
        final File mine = File('android/app/src/main/res/drawable/$icon.xml');
        expect(mine.existsSync(), isTrue, reason: icon);
        final File theirs = File('../android/app/src/main/res/drawable/$icon.xml');
        if (theirs.existsSync()) expect(_read(mine.path), _read(theirs.path), reason: icon);
      }
      final String strings = _read('android/app/src/main/res/values/strings.xml');
      for (final String s in <String>['Save to Coquina', 'Import into Coquina', 'Cooking timers', 'Rings when a cooking timer finishes']) {
        expect(strings, contains('>$s<'));
      }
    });
  });

  group('Firebase (google-services)', () {
    test('thePluginIsTheKotlinVersion_andAppliedWhenTheFileIsThere', () {
      final String settings = _read('android/settings.gradle.kts');
      final RegExpMatch? v = RegExp(r'id\("com\.google\.gms\.google-services"\) version "([^"]+)" apply false').firstMatch(settings);
      expect(v, isNotNull);
      final File toml = File('../android/gradle/libs.versions.toml');
      if (toml.existsSync()) {
        expect(RegExp(r'googleServices = "([^"]+)"').firstMatch(_read(toml.path))!.group(1), v!.group(1));
      }
      final String app = _read('android/app/build.gradle.kts');
      expect(app, contains('if (hasGoogleServices) {\n    apply(plugin = "com.google.gms.google-services")'));
      expect(app, contains('releaseRequested && !hasGoogleServices'), reason: 'a release never ships without Firebase');
    });

    test('theCopiedConfig_holdsBothAppIds_andIsTheKotlinFile', () {
      final File mine = File('android/app/google-services.json');
      if (!mine.existsSync()) {
        markTestSkipped('android/app/google-services.json is not on this machine (copy it from Claude/android/app)');
        return;
      }
      final Map<String, Object?> json = jsonDecode(mine.readAsStringSync()) as Map<String, Object?>;
      final List<String> packages = <String>[
        for (final Object? c in json['client']! as List<Object?>)
          ((((c! as Map<String, Object?>)['client_info']! as Map<String, Object?>)['android_client_info']!
              as Map<String, Object?>)['package_name']!) as String,
      ];
      expect(packages, containsAll(<String>['digital.bluegrass.coquina', 'digital.bluegrass.coquina.dev']));
      expect((json['project_info']! as Map<String, Object?>)['project_id'], 'recipe-14bb2');
      final File theirs = File('../android/app/google-services.json');
      if (theirs.existsSync()) expect(mine.readAsBytesSync(), theirs.readAsBytesSync());
    });

    test('nothingProjectSpecificIsCompiledIntoDart', () {
      final String provider = _read('lib/services/firebase/firebase_provider.dart');
      expect(provider, contains('await Firebase.initializeApp();'));
      expect(provider, isNot(contains('TODO(real options)')));
      expect(Directory('lib').listSync(recursive: true).whereType<File>().any((File f) => f.path.endsWith('firebase_options.dart')),
          isFalse, reason: 'flutterfire configure output must never appear');
    });
  });

  group('kept out of git, and Kotlin release settings', () {
    test('secretsAndLocalConfig_areIgnored', () {
      final String root = _read('.gitignore');
      for (final String rule in <String>['google-services.json', 'keystore.properties', '*.jks', 'android-dart-defines.json']) {
        expect(root.split('\n'), contains(rule), reason: rule);
      }
      final String android = _read('android/.gitignore');
      expect(android.split('\n'), containsAll(<String>['keystore.properties', 'google-services.json']));
    });

    test('releaseIsNotShrunk_asKotlin', () {
      final String app = _read('android/app/build.gradle.kts');
      expect(app, contains('isMinifyEnabled = false'));
      expect(app, contains('isShrinkResources = false'));
    });
  });

  group('app version (package_info_plus)', () {
    tearDown(resetAppVersion);

    test('isTheInstalledPackagesNameAndCode', () async {
      expect(appVersion, fallbackAppVersion);
      final String v = await loadAppVersion(
        read: () async => PackageInfo(appName: 'Coquina', packageName: 'digital.bluegrass.coquina.dev', version: '1.0.0-dev', buildNumber: '100'),
      );
      expect(v, '1.0.0-dev (100)');
      expect(appVersion, '1.0.0-dev (100)');
      expect(settingsVersionLabel(), 'Coquina 1.0.0-dev (100)');
    });

    test('keepsTheFallback_whenThePlatformCannotSay', () async {
      expect(await loadAppVersion(read: () async => throw StateError('no plugin')), fallbackAppVersion);
      expect(await loadAppVersion(
          read: () async => PackageInfo(appName: '', packageName: '', version: ' ', buildNumber: '100')), fallbackAppVersion);
      expect(formatAppVersion('1.0.0', ''), '1.0.0');
    });

    test('theFallback_isPubspecsVersion', () {
      final RegExpMatch m = RegExp(r'^version: (\S+)\+(\d+)$', multiLine: true).firstMatch(_read('pubspec.yaml'))!;
      expect(fallbackAppVersion, '${m.group(1)} (${m.group(2)})');
    });
  });
}
