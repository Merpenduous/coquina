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
import 'features/common/ios_intake.dart';
import 'features/common/feature_flags.dart';
import 'features/common/platform_actions.dart';
import 'features/add/snap/snap_photos.dart' show ChannelTextReader;
import 'features/common/notifications.dart';
import 'features/cooking/rate_later.dart';
import 'features/cooking/timers.dart';
import 'features/cooking/voice.dart';
import 'features/cooking/voice_pack.dart';
import 'features/shell/app_router.dart';
import 'features/shell/providers.dart';
import 'services/billing/packs.dart';
import 'services/billing/revenuecat_pack_store.dart';
import 'services/ideas/ideas.dart';
import 'services/importfile/learned_formats.dart';
import 'services/cloud_services.dart';
import 'services/kroger/functions_kroger_server.dart';
import 'services/kroger/kroger_api.dart';

/// Phase 7 (iPhone): kept for the life of the app (see main).
// ignore: unused_element
AppLifecycleListener? _iosResume;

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

  // Phase 6 (Android) and Phase 7 (iPhone): the native timer alarms / notifications, meal-train reminders and the
  // notification prompt answer on the same channel on both (iOS: scheduled local notifications, CoquinaNative.swift),
  // then the Share / Open with / invite-link intake (Android: intents; iOS: URLs, documents and the Share Extension's
  // App Group inbox, ios_intake.dart).
  final PendingShare share = PendingShare();
  final List<Override> android = <Override>[];
  if (Platform.isAndroid || Platform.isIOS) {
    final NotificationsBridge notifications = NotificationsBridge()..start();
    TimerManager.instance =
        TimerManager(alarms: ChannelTimerAlarms(notifications), ringer: ChannelTimerRinger(notifications));
    android.addAll(<Override>[
      mealTrainRemindersProvider.overrideWithValue(ChannelMealTrainReminders(notifications)),
      notificationPermissionProvider.overrideWithValue(ChannelNotificationPermission(notifications)),
      voiceIOProvider.overrideWithValue(ChannelVoiceIO()),
      textReaderProvider.overrideWithValue(const ChannelTextReader()),
      rateLaterProvider.overrideWithValue(
        RateLater(file: rateLaterFile(paths.filesDir), notifier: ChannelRateLaterNotifier(notifications)),
      ),
    ]);
  }
  if (Platform.isAndroid) {
    // Todd's change (1.0.22): the offline voice pack (hands-free on a phone with no speech recognizer).
    android.add(voicePackProvider.overrideWithValue(VoicePack(dir: VoicePack.dirIn(paths.filesDir))));
    unawaited(AppIntake(
      platform: ChannelIntakePlatform(),
      share: share,
      // Family (2026-11-27): a family invite link first, then a group one. App 1.0.46: Kroger's sign-in answer before both.
      offerJoinLink: (String? l) =>
          KrogerCallbacks.offer(l) || (cloud.family?.offerLink(l) ?? false) || cloud.groups.offerJoinLink(l),
      cacheDir: paths.cacheDir,
    ).start());
  } else if (Platform.isIOS) {
    unawaited(IosIntake(
            share: share,
            offerJoinLink: (String? l) =>
                KrogerCallbacks.offer(l) || (cloud.family?.offerLink(l) ?? false) || cloud.groups.offerJoinLink(l),
            cacheDir: paths.cacheDir)
        .start());
    // Phase 7: nothing runs in the background on iOS (Todd deferred background work), so sync and photo backup are
    // asked for again whenever the app comes back to the front (and at start, as on Android).
    _iosResume = AppLifecycleListener(onResume: () => unawaited(cloud.onAppResumed()));
  }

  // Phase 8 (1.0.13): packs through RevenueCat when this build has the key for this phone; the RevenueCat app user id
  // follows the Firebase sign-in, so the server credits the right account.
  final PackStore? packs = RevenueCatPackStore.fromEnvironment();
  if (packs != null) {
    unawaited(packs.identify(cloud.auth.signedInUser.value?.uid));
    cloud.auth.signedInUser.stream.listen((u) => unawaited(packs.identify(u?.uid)));
  }

  // App 1.0.46: Kroger through the krogerToken function. The server decides who sees it (Todd only for now), so the
  // status is asked again on every sign-in change and forgotten on sign-out.
  HttpKrogerApi? kroger;
  if (kKrogerEnabled && (cloud.firebase?.isAvailable ?? false)) {
    final HttpKrogerApi k =
        kroger = HttpKrogerApi(server: FunctionsKrogerServer(cloud.firebase!), openLink: const DevicePlatformActions().openLink);
    String? krogerUid = cloud.auth.signedInUser.value?.uid;
    if (krogerUid != null) unawaited(k.refresh());
    cloud.auth.signedInUser.stream.listen((u) {
      if (u?.uid == krogerUid) return;
      krogerUid = u?.uid;
      k.reset();
      if (u != null) unawaited(k.refresh());
    });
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
        // Todd's change (1.0.10): the ideas board on the real Firestore whenever Firebase is set up.
        if (cloud.firebase?.isAvailable ?? false) ideasRemoteProvider.overrideWithValue(FirestoreIdeasRemote(cloud.firebase!)),
        if (cloud.firebase?.isAvailable ?? false)
          learnedFormatBookProvider.overrideWithValue(LearnedFormatBook(
              file: LearnedFormatBook.fileIn(paths.filesDir), remote: FirestoreLearnedFormats(cloud.firebase!))),
        if (packs != null) packStoreProvider.overrideWithValue(packs),
        if (kroger != null) krogerApiProvider.overrideWithValue(kroger),
        ...android,
      ],
      child: CoquinaApp(initialLocation: startLocation(firstRunDone: firstRunDone)),
    ),
  );
}
