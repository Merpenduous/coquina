// Riverpod wiring for the screens: Kotlin's `AppContainer`, passed to every screen as `container`, is
// [cloudServicesProvider] here (CloudServices carries the DataContainer as `.data`). main.dart and tests override it.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_version.dart';
import '../../data/data_container.dart';
import '../../domain/account_deletion.dart';
import '../../domain/feedback/feedback.dart';
import '../../domain/feedback/feedback_status.dart';
import '../../services/feedback/firestore_feedback_status.dart';
import '../../services/firebase/firebase_provider.dart' show FirebaseProvider;
import '../../domain/search/recipe_search.dart';
import '../../domain/model/models.dart';
import '../../importer/impl.dart';
import '../../importer/recipe_importer.dart';
import '../../services/auth/sign_in_diagnostics.dart';
import '../../services/cloud_services.dart';
import '../common/notifications.dart' show NoNotificationPermission, NotificationPermission;
import '../common/platform_actions.dart';
import '../add/snap/snap_photos.dart' show NoTextReader, TextReader;
import '../cooking/rate_later.dart';
import '../cooking/timers.dart';
import '../cooking/voice.dart';
import '../cooking/voice_pack.dart';
import '../grocery/grocery_controller.dart' show StoreBookFile;
import '../suggest/suggestions_row.dart';
import '../../services/billing/packs.dart';
import '../../services/ideas/ideas.dart';
import '../../services/importfile/learned_formats.dart';
import '../../services/kroger/kroger_api.dart';
import '../feedback/feedback_button.dart';
import '../groups/group_parts.dart' show ShareToGroupButton;
import '../mealtrain/meal_train_reminders.dart';

/// The whole app container. Never read before main.dart (or a test) overrides it.
final Provider<CloudServices> cloudServicesProvider = Provider<CloudServices>(
  (Ref ref) => throw StateError('cloudServicesProvider must be overridden (main.dart opens CloudServices)'),
);

/// The local half: database, settings, repositories.
final Provider<DataContainer> dataProvider = Provider<DataContainer>((Ref ref) => ref.watch(cloudServicesProvider).data);

/// Kotlin `container.recipeSearch`: one search index for the recipe box and the plan's add-meal picker, so the text
/// worked out for one is reused by the other.
final Provider<RecipeSearchIndex> recipeSearchIndexProvider = Provider<RecipeSearchIndex>((Ref ref) {
  ref.watch(cloudServicesProvider);
  return RecipeSearchIndex();
});

/// Kotlin `Chrome(container, screen)`'s FeedbackButton: what every top bar draws at its far right, given the screen's
/// FeedbackScreens name. Phase 5e: the labelled FeedbackButton (null = no button, e.g. a test that wants bare bars).
final Provider<Widget Function(BuildContext context, String screen)?> topBarTrailingProvider =
    Provider<Widget Function(BuildContext context, String screen)?>(
  (Ref ref) => (BuildContext context, String screen) => FeedbackButton(screen: screen),
);

/// Kotlin `LocalFeedbackSender ?: container.firebase?.let { FirestoreFeedbackSender(it) } ?: NotConfiguredFeedbackSender`:
/// CloudServices already holds the right one (Firestore with Firebase, NotConfigured without). Tests override it with a
/// FakeFeedbackSender.
final Provider<FeedbackSender> feedbackSenderProvider =
    Provider<FeedbackSender>((Ref ref) => ref.watch(cloudServicesProvider).feedback);

/// Todd's change (1.0.20): reads the person's own feedback and its status (Settings > Feedback). Firestore when this
/// build has Firebase, otherwise never available. Tests override it with a FakeFeedbackStatus.
final Provider<FeedbackStatusReader> feedbackStatusProvider = Provider<FeedbackStatusReader>((Ref ref) {
  final FirebaseProvider? fb = ref.watch(cloudServicesProvider).firebase;
  return fb != null && fb.isAvailable ? FirestoreFeedbackStatus.of(fb) : const NoFeedbackStatus();
});

/// Kotlin `currentDeviceInfo()`: what the phone says about itself (auto-filled into feedback, never typed). Read from
/// the diagnostics channel's phone facts; tests override it with a fixed phone (Robolectric's Build values).
final Provider<Future<DeviceInfo> Function()> deviceInfoProvider = Provider<Future<DeviceInfo> Function()>(
  (Ref ref) => () async {
    final PhoneFacts facts = await SignInDiagnostics.readPhoneFacts();
    final String device = facts.device.trim().isEmpty ? 'unknown' : facts.device;
    return DeviceInfo(appVersion, device, facts.android);
  },
);

/// Kotlin `LocalAccountDeletion ?: FunctionsAccountDeletion ?: UnavailableAccountDeletion`: CloudServices holds the
/// right one. Tests override it with a FakeAccountDeletion.
final Provider<AccountDeletion> accountDeletionProvider =
    Provider<AccountDeletion>((Ref ref) => ref.watch(cloudServicesProvider).accountDeletion);

/// Where Sign-in details reads the last sign-in attempt and the last crash (Kotlin: the no-backup files in
/// `context`). main.dart passes AppPaths' files; null = nothing recorded (tests pass their own files).
final class DiagnosticsFiles {
  const DiagnosticsFiles({this.signIn, this.crash});

  final File? signIn;
  final File? crash;
}

final Provider<DiagnosticsFiles> diagnosticsFilesProvider =
    Provider<DiagnosticsFiles>((Ref ref) => const DiagnosticsFiles());

/// Kotlin `MealTrainReminders` (WorkManager): the day-before and morning-of reminders for a claimed day. Recorded in
/// process by default (tests); Phase 6: main.dart overrides it on Android with ChannelMealTrainReminders (WorkManager).
final Provider<MealTrainReminders> mealTrainRemindersProvider =
    Provider<MealTrainReminders>((Ref ref) => InProcessMealTrainReminders());

/// Kotlin's POST_NOTIFICATIONS prompt (cook mode's first timer, a meal-train claim). Nothing to ask by default (tests);
/// Phase 6: main.dart overrides it on Android with ChannelNotificationPermission.
final Provider<NotificationPermission> notificationPermissionProvider =
    Provider<NotificationPermission>((Ref ref) => const NoNotificationPermission());

/// The + sheet's "Import from Recipe Keeper (.zip)" picker (Kotlin ZipIntake.OpenZipDocument): answers the picked zip
/// as a readable path, or null when cancelled. Phase 5c: through [PlatformActions.pickFile] with Kotlin's
/// ZipIntake.PICKER_TYPES.
final Provider<Future<String?> Function()?> zipPickerProvider = Provider<Future<String?> Function()?>((Ref ref) {
  final PlatformActions platform = ref.watch(platformActionsProvider);
  return () => platform.pickFile(zipPickerTypes);
});

/// Kotlin `ZipIntake.PICKER_TYPES`: the OpenDocument filter for a Recipe Keeper zip.
const List<String> zipPickerTypes = <String>['application/zip', 'application/x-zip-compressed', 'application/octet-stream'];

/// The wall clock the Plan reads "today" from (Kotlin `LocalDate.now()`). Tests pin it so goldens do not move with the
/// date.
final Provider<DateTime Function()> clockProvider = Provider<DateTime Function()>((Ref ref) => DateTime.now);

/// Kotlin `context.cacheDir`: where a picked or shared file is copied before it is read (`file-import\`). main.dart
/// overrides it with AppPaths.cacheDir; null (tests that do not pass one) = the system temp folder.
final Provider<Directory?> appCacheDirProvider = Provider<Directory?>((Ref ref) => null);

/// Kotlin `container.importer`: the web importer the Import screen uses. Tests override it with a canned page (the
/// harness's FakeImporter, Kotlin's TestRecipeApp), so no test reaches the network.
final Provider<RecipeImporter> recipeImporterProvider = Provider<RecipeImporter>((Ref ref) => WebRecipeImporter());

/// Share, open a link, pick a photo, keep the screen on, read the clipboard. Tests override it with a recorder.
final Provider<PlatformActions> platformActionsProvider =
    Provider<PlatformActions>((Ref ref) => const DevicePlatformActions());

/// Kotlin `context.filesDir`: where the cook's photos (`cook-photos\`) and edited recipe photos (`recipe-photos\`)
/// are copied. main.dart overrides it with AppPaths.filesDir; null (tests) = the system temp folder.
final Provider<Directory?> appFilesDirProvider = Provider<Directory?>((Ref ref) => null);

/// Kotlin `object TimerManager`: the process-wide cook timers. Tests override it with one on fake alarms.
/// Todd's change (1.0.5): the "How was it?" half an hour after a cook. Kept in memory with an in-process notifier by
/// default (tests); main.dart overrides it with the app's files folder and the native reminder (notifications.dart).
final Provider<RateLater> rateLaterProvider = Provider<RateLater>((Ref ref) {
  final RateLater r = RateLater(file: rateLaterFile(ref.watch(appFilesDirProvider)));
  ref.onDispose(r.dispose);
  return r;
});

/// Todd's change (1.0.6): hands-free Cook mode's ears and voice. None by default (tests); main.dart installs the
/// phone's own (VoiceChannel.kt / CoquinaVoice).
final Provider<VoiceIO> voiceIOProvider = Provider<VoiceIO>((Ref ref) => const NoVoice());

/// Todd's change (1.0.22): the offline voice pack for phones with no speech recognizer. None by default (tests, iPhone);
/// main.dart installs it on Android.
final Provider<VoicePack?> voicePackProvider = Provider<VoicePack?>((Ref ref) => null);

/// Todd's change (1.0.7): "You might also like" suggestions waved away ("Not interested").
final Provider<NotInterested> notInterestedProvider =
    Provider<NotInterested>((Ref ref) => NotInterested(file: NotInterested.fileIn(ref.watch(appFilesDirProvider))));

/// Todd's change (1.0.8): the person's stores and each store's learned path, kept on the phone.
final Provider<StoreBookFile> storeBookProvider =
    Provider<StoreBookFile>((Ref ref) => StoreBookFile(file: StoreBookFile.fileIn(ref.watch(appFilesDirProvider))));

/// Todd's feedback (1.0.9): the Kroger API, or null when this build has no Firebase. main.dart installs HttpKrogerApi;
/// whether this account sees Kroger is [KrogerApi.state] (the server's call).
final Provider<KrogerApi?> krogerApiProvider = Provider<KrogerApi?>((Ref ref) => null);

/// Todd's change (1.0.10): the ideas board. In memory by default (tests); main.dart installs Firestore.
final Provider<IdeasRemote> ideasRemoteProvider = Provider<IdeasRemote>((Ref ref) => InMemoryIdeasRemote());

/// Todd's change (1.0.10): reads text in photos on the phone. None by default (tests); main.dart installs the native one.
final Provider<TextReader> textReaderProvider = Provider<TextReader>((Ref ref) => const NoTextReader());

/// Todd's change (1.0.11): import formats learned before. On the phone only by default (tests); main.dart adds the
/// shared list (Firestore importFormats + the saveImportFormat function).
final Provider<LearnedFormatBook> learnedFormatBookProvider = Provider<LearnedFormatBook>(
    (Ref ref) => LearnedFormatBook(file: LearnedFormatBook.fileIn(ref.watch(appFilesDirProvider))));

/// Phase 8 (app 1.0.13): where packs are bought. Nothing on sale by default (tests, builds without the RevenueCat
/// keys); main.dart installs RevenueCat when this build has them.
final Provider<PackStore> packStoreProvider = Provider<PackStore>((Ref ref) => const UnavailablePackStore());

final Provider<TimerManager> timerManagerProvider = Provider<TimerManager>((Ref ref) => TimerManager.instance);

/// M2-groups "Share with a group" on the recipe page (Kotlin ShareToGroupButton; Phase 5d). It draws nothing while
/// signed out or without groups. Tests may override it with null.
final Provider<Widget Function(BuildContext context, Recipe recipe)?> shareToGroupProvider =
    Provider<Widget Function(BuildContext context, Recipe recipe)?>(
  (Ref ref) => (BuildContext context, Recipe recipe) => ShareToGroupButton(recipe: recipe),
);
