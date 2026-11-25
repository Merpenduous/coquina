// RecipeApp.onCreate + MainActivity.onCreate.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'app.dart';
import 'app_version.dart';
import 'data/app_paths.dart';
import 'design/licenses.dart';
import 'features/common/intake.dart';
import 'features/common/notifications.dart';
import 'features/cooking/timers.dart';
import 'features/shell/app_router.dart';
import 'features/shell/providers.dart';
import 'services/cloud_services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  // Phase 6: versionName (versionCode) from the installed package (package_info_plus), before CrashLog records it.
  await loadAppVersion();
  final AppPaths paths = await AppPaths.resolve();
  // CrashLog hooks (FlutterError.onError + PlatformDispatcher.onError) are installed first thing inside open(), then
  // Firebase (the real recipe-14bb2 from google-services.json; signed-out fakes if a build has none), the Kotlin
  // takeover, the data and the cloud.
  final CloudServices cloud = await CloudServices.open(paths, version: appVersion);
  unawaited(cloud.data.seedIfNeeded().then((_) {}, onError: (Object _) {}));
  // Decided once, before the first frame (Kotlin showed a blank background while it read the setting).
  final bool firstRunDone = await cloud.data.settings.firstRunDone.first;

  // Phase 6, Android: the native timer alarms / notifications, meal-train reminders, the notification prompt, and the
  // Share / Open with / invite-link intake (iPhone: Phase 7; until then the in-process defaults stay).
  final PendingShare share = PendingShare();
  final List<Override> android = <Override>[];
  if (Platform.isAndroid) {
    final NotificationsBridge notifications = NotificationsBridge()..start();
    TimerManager.instance =
        TimerManager(alarms: ChannelTimerAlarms(notifications), ringer: ChannelTimerRinger(notifications));
    android.addAll(<Override>[
      mealTrainRemindersProvider.overrideWithValue(ChannelMealTrainReminders(notifications)),
      notificationPermissionProvider.overrideWithValue(ChannelNotificationPermission(notifications)),
    ]);
    unawaited(AppIntake(
      platform: ChannelIntakePlatform(),
      share: share,
      offerJoinLink: cloud.groups.offerJoinLink,
      cacheDir: paths.cacheDir,
    ).start());
  }

  runApp(
    ProviderScope(
      overrides: <Override>[
        cloudServicesProvider.overrideWithValue(cloud),
        appFilesDirProvider.overrideWithValue(paths.filesDir),
        appCacheDirProvider.overrideWithValue(paths.cacheDir),
        // Phase 5e: Sign-in details reads the last attempt and the last crash from the no-backup files.
        diagnosticsFilesProvider.overrideWithValue(
          DiagnosticsFiles(signIn: paths.signInDiagnosticsFile, crash: paths.crashLogFile),
        ),
        pendingShareProvider.overrideWithValue(share),
        ...android,
      ],
      child: CoquinaApp(initialLocation: startLocation(firstRunDone: firstRunDone)),
    ),
  );
}
