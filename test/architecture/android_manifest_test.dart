// Phase 6 prep: the Android manifest and resources the first device build relies on, pinned without a Gradle build.
//  - Auto Backup stays on (Todd) with rules that keep the Kotlin app's default and leave out databases/kotlin-backup.
//  - <queries> for what the app opens on Android 11+ (url_launcher's https hand-off, Play services lookup).
//  - The battery channel photo backup asks is registered (BatteryChannel.kt; written without a build).
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/services/photos/photo_backup_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _read(String path) => File(path).readAsStringSync().replaceAll('\r', '');

/// The text without XML comments (so a rule named in a comment never counts).
String _code(String xml) => xml.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

/// The `<exclude .../>` and `<include .../>` rules inside [section] (the whole document when null).
List<String> _rules(String xml, [String? section]) {
  String body = _code(xml);
  if (section != null) {
    final Match? m = RegExp('<$section>(.*?)</$section>', dotAll: true).firstMatch(body);
    if (m == null) return const <String>[];
    body = m.group(1)!;
  }
  return <String>[
    for (final Match m in RegExp(r'<(include|exclude)\s+([^>]*?)/>').allMatches(body))
      '${m.group(1)} ${m.group(2)!.replaceAll(RegExp(r'\s+'), ' ').trim()}',
  ];
}

void main() {
  const String src = 'android/app/src/main';
  final String manifest = _code(_read('$src/AndroidManifest.xml'));
  final AppPaths paths = AppPaths(filesDir: Directory('/data/data/x/files'), cacheDir: Directory('/data/data/x/cache'));
  final List<String> excluded = <String>[
    'exclude domain="database" path="${p.basename(paths.kotlinBackupDir.path)}"',
    'exclude domain="database" path="${p.basename(paths.kotlinBackupDir.path)}.tmp"',
    'exclude domain="database" path="${p.basename(paths.kotlinBackupDeletingDir.path)}"',
  ];

  group('Auto Backup', () {
    test('staysOn_withRulesForEveryAndroidVersion', () {
      final String app = RegExp(r'<application\b[^>]*>', dotAll: true).firstMatch(manifest)!.group(0)!;
      expect(app, contains('android:allowBackup="true"'));
      expect(app, contains('android:fullBackupContent="@xml/backup_rules"'));
      expect(app, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
    });

    test('android11AndBelow_excludesOnlyTheKotlinBackupCopy', () {
      final String xml = _read('$src/res/xml/backup_rules.xml');
      expect(_code(xml), contains('<full-backup-content>'));
      // Only <exclude>: everything else stays in, which is the Kotlin app's default (allowBackup, no rules).
      expect(_rules(xml), excluded);
    });

    test('android12AndUp_excludesOnlyTheKotlinBackupCopy_inBackupAndTransfer', () {
      final String xml = _read('$src/res/xml/data_extraction_rules.xml');
      expect(_code(xml), contains('<data-extraction-rules>'));
      expect(_rules(xml, 'cloud-backup'), excluded);
      expect(_rules(xml, 'device-transfer'), excluded);
      expect(_rules(xml).length, excluded.length * 2, reason: 'no rule outside the two sections');
    });

    test('theKotlinAppHadAllowBackupWithNoRules', () {
      final File kotlin = File('../android/app/src/main/AndroidManifest.xml');
      if (!kotlin.existsSync()) {
        markTestSkipped('the frozen Kotlin tree is not on this machine');
        return;
      }
      final String app = RegExp(r'<application\b[^>]*>', dotAll: true).firstMatch(_code(_read(kotlin.path)))!.group(0)!;
      expect(app, contains('android:allowBackup="true"'));
      expect(app, isNot(contains('fullBackupContent')));
      expect(app, isNot(contains('dataExtractionRules')));
    });
  });

  group('queries (Android 11+ package visibility)', () {
    final String queries = RegExp(r'<queries>(.*?)</queries>', dotAll: true).firstMatch(manifest)!.group(1)!;
    List<String> intents() => <String>[
          for (final Match m in RegExp(r'<intent>(.*?)</intent>', dotAll: true).allMatches(queries))
            m.group(1)!.replaceAll(RegExp(r'\s+'), ''),
        ];

    test('httpsAndHttpLinksCanBeHandedOff', () {
      for (final String scheme in <String>['https', 'http']) {
        expect(
          intents().any((String it) =>
              it.contains('<actionandroid:name="android.intent.action.VIEW"/>') &&
              it.contains('<categoryandroid:name="android.intent.category.BROWSABLE"/>') &&
              it.contains('<dataandroid:scheme="$scheme"/>')),
          isTrue,
          reason: 'VIEW $scheme',
        );
      }
    });

    test('playServicesVersionStaysReadable_andTheEnginesProcessTextIsKept', () {
      expect(queries, contains('<package android:name="com.google.android.gms"/>'));
      expect(intents().any((String it) => it.contains('android.intent.action.PROCESS_TEXT')), isTrue);
    });
  });

  test('theBatteryChannelIsRegistered_underTheNameDartAsks', () {
    const String kotlin = '$src/kotlin/digital/bluegrass/coquina';
    expect(_read('$kotlin/BatteryChannel.kt'), contains('const val NAME = "${ChannelPhotoBattery.name}"'));
    expect(_read('$kotlin/MainActivity.kt'), contains('BatteryChannel.register(flutterEngine, this)'));
  });
}
