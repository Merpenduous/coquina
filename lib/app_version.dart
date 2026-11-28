// The app's version as Kotlin showed and sent it: "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", e.g.
// "1.0.0-dev (100)" on a debug build. Phase 6: read from the installed package with package_info_plus
// ([loadAppVersion], called once by main.dart before anything reads it), so it can never drift from pubspec.yaml's
// `version:` and the build type's suffix. Tests and any platform that cannot say keep [fallbackAppVersion].
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// pubspec.yaml's `version: 1.0.0+100` as "name (code)"; `--dart-define=COQUINA_VERSION=...` overrides it.
const String fallbackAppVersion = String.fromEnvironment('COQUINA_VERSION', defaultValue: '1.0.42 (142)');

String _appVersion = fallbackAppVersion;

/// versionName (versionCode), as CrashLog records it and Feedback sends it.
String get appVersion => _appVersion;

/// "name (code)" from the platform's answer; null when it gave no name.
@visibleForTesting
String? formatAppVersion(String version, String buildNumber) {
  final String name = version.trim();
  if (name.isEmpty) return null;
  final String code = buildNumber.trim();
  return code.isEmpty ? name : '$name ($code)';
}

/// Reads the installed package's versionName and versionCode once (main.dart). Keeps the fallback when the platform
/// cannot say (no plugin, e.g. under tests).
Future<String> loadAppVersion({Future<PackageInfo> Function()? read}) async {
  try {
    final PackageInfo info = await (read ?? PackageInfo.fromPlatform)();
    _appVersion = formatAppVersion(info.version, info.buildNumber) ?? _appVersion;
  } on Object {
    // keep the fallback
  }
  return _appVersion;
}

/// Restores the fallback (tests that loaded a version).
@visibleForTesting
void resetAppVersion() => _appVersion = fallbackAppVersion;

/// Kotlin `settingsVersionLabel()`: "Coquina 0.2.6 (8)" at the foot of Settings.
String settingsVersionLabel() => 'Coquina $appVersion';

/// Kotlin `BuildConfig.WEB_CLIENT_ID` (a `--dart-define`, never committed; Android builds pass
/// `--dart-define-from-file=android-dart-defines.json`, git-ignored).
const String webClientId = String.fromEnvironment('WEB_CLIENT_ID');
