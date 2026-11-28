// The Firebase half of core/AppContainer.kt (AppContainer.create): Firebase, auth, sync, account deletion, feedback,
// the crash log, groups, Cook Together, photo backup and cloud photos, the AI gateway, Plus, Tidy up and file imports,
// and the Phase-4 hooks of the local data wipe and the Kotlin takeover. The data half is lib/data/data_container.dart;
// [CloudServices.open] builds both, in Kotlin's order.
//
// Signed out, or with no Firebase in this build (today: no google-services wiring yet, see firebase_provider.dart),
// every seam stays on its offline behaviour: auth answers NotConfigured, sync reports SignedOut, groups and Cook Together
// have no remote (NO_SERVER / sign-in messages), photo backup reports NotAvailable, AI falls back to the offline rules,
// feedback answers NotConfigured, account deletion answers "isn't available in this build yet".
//
// Play Billing is Phase 8: [billing] is FakeBillingGateway (Plus not on sale) and Plus comes from the family allowlist
// through getQuota, as on a Kotlin build whose product was never set up in Play Console.
import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:path/path.dart' as p;

import '../data/app_paths.dart';
import '../data/data_container.dart';
import '../data/kotlin_backup_cleanup.dart';
import '../data/kotlin_takeover.dart';
import '../data/local_data_wipe.dart';
import '../data/local_photo_memory.dart';
import '../data/repositories.dart';
import '../data/family_route.dart';
import '../domain/family/family.dart';
import 'family/family_service.dart';
import 'mealtrain/meal_train_delivery.dart';
import 'family/firestore_family_remote.dart';
import '../domain/account_deletion.dart';
import '../domain/cloud_contracts.dart';
import '../domain/contracts.dart';
import '../domain/cooktogether/cook_together.dart';
import '../domain/fakes/cloud_fakes.dart';
import '../domain/feedback/feedback.dart';
import '../domain/groups/groups.dart';
import '../domain/model/meal_slot.dart';
import '../domain/photo_backup.dart';
import 'account/functions_account_deletion.dart';
import 'agreements/agreements.dart';
import 'consents/adapt_consent.dart';
import 'ai/advanced_features_gate.dart';
import 'ai/ai_gate.dart';
import 'ai/ai_backed_recipe_ai.dart';
import '../domain/advanced_feature.dart';
import 'ai/ai_callable.dart';
import 'voice/just_audio_out.dart';
import 'voice/natural_voice.dart';
import 'ai/functions_ai_gateway.dart';
import 'auth/credential_manager_android.dart';
import 'auth/apple_revoke.dart';
import 'auth/credential_requester_ios.dart';
import 'auth/firebase_auth_backend.dart';
import 'auth/firebase_auth_service.dart';
import 'auth/sign_in_diagnostics.dart';
import 'billing/plus_entitlement_service.dart';
import 'cooktogether/cook_together_repository.dart';
import 'cooktogether/firestore_cook_together_remote.dart';
import 'diagnostics/crash_log.dart';
import 'feedback/firestore_feedback_sender.dart';
import 'firebase/firebase_provider.dart';
import 'notify/family_notify.dart';
import 'notify/firebase_family_notify.dart';
import 'groups/firestore_groups_remote.dart';
import 'groups/groups_cache.dart';
import 'groups/groups_repository.dart';
import 'importfile/file_imports.dart';
import 'photos/cloud_photos.dart';
import 'photos/firebase_photo_store.dart';
import 'photos/photo_backup.dart';
import 'photos/photo_backup_scheduler.dart';
import 'photos/photo_encoder.dart';
import 'safety/safety.dart';
import 'sync/firestore_field_sync.dart';
import 'sync/cloud_sync_gate.dart';
import 'sync/firestore_sync_service.dart';
import 'sync/sync_scheduler.dart';
import 'tidy/tidy_ai.dart';
import 'tidy/tidy_repository.dart';

class CloudServices {
  CloudServices._({
    required this.firebase,
    required this.entitlements,
    required this.billing,
    required this.data,
    required this.auth,
    required this.sync,
    this.syncGate,
    required this.accountDeletion,
    required this.feedback,
    required this.takeover,
    required this.aiGateway,
    required this.ai,
    required this.groups,
    required this.boxes,
    required this.cookTogether,
    required this.photoBackup,
    required this.cloudPhotos,
    required this.tidy,
    required this.tidyAi,
    required this.fileImports,
    required this.agreements,
    required this.safety,
    required this.appleRevoker,
    required this.adaptConsent,
    this.scheduler,
    this.photoScheduler,
  });

  /// Null in [CloudServices.inMemory] (Kotlin `AppContainer.inMemory`: `firebase == null`).
  final FirebaseProvider? firebase;

  /// Plus: PlusEntitlementService in [open]; whatever the test passes (FakeEntitlementService) in [inMemory].
  final EntitlementService entitlements;

  /// Phase 8: FakeBillingGateway until the real Play Billing client is written.
  final BillingGateway billing;
  final DataContainer data;
  final AuthService auth;

  /// The real service whenever Firebase is available; FakeSyncService (SignedOut) otherwise.
  final SyncService sync;

  /// Todd's change (1.0.27): "Cloud sync needs a pack". Null where there is no cloud (tests, no Firebase): sync then
  /// follows sign-in as before.
  final CloudSyncGate? syncGate;
  final AccountDeletion accountDeletion;
  final FeedbackSender feedback;
  final TakeoverReport takeover;
  final InProcessSyncScheduler? scheduler;

  /// Server AI (quota-counted). Falls back to [ai]'s offline rules when offline / signed out; callers decide.
  /// 1.0.13: in the app this is [AiGate] (no-actions check + the AI consent sheet) round FunctionsAiGateway.
  final AiGateway aiGateway;

  /// 1.0.13: the AI consent / Terms of Use answers, per account.
  final AccountAgreements agreements;

  /// Todd's change (1.0.22): the Adapt disclaimer acceptance (users/{uid}/consents/adapt_v{N} + a phone copy).
  final AdaptConsentStore adaptConsent;

  /// 1.0.13 (UGC): reports and the block list.
  final Safety safety;

  /// 1.0.13 (Apple TN3194): revokes Sign in with Apple tokens when an Apple account is deleted (iPhone only).
  final AppleRevoker appleRevoker;

  /// The gate, when [aiGateway] is one (the app; tests pass a bare fake).
  /// Todd's change (1.0.15): [aiGateway] is always the Advanced features switch ([AdvancedFeaturesGate]); AiGate is
  /// the gateway behind it.
  AiGate? get aiGate {
    AiGateway g = aiGateway;
    if (g is AdvancedFeaturesGate) g = g.inner;
    return g is AiGate ? g : null;
  }

  /// The RecipeAi the screens use: server Simplify, offline fallback (AiBackedRecipeAi).
  final RecipeAi ai;

  /// Family (2026-11-27): the shared plan, grocery list and wishes. Null while kFamilyEnabled is off, where there is no
  /// cloud, and in tests that don't ask for it.
  FamilyService? family;

  /// Todd's change (1.0.37): this phone's push address for family grocery notifications. Null without a cloud.
  FamilyNotifyDevices? familyNotify;

  /// Todd's change (1.0.39): natural voices for Cook mode (the `speak` callable). Null without a cloud: the phone's own
  /// voice reads.
  NaturalVoice? naturalVoice;

  /// Todd's change (1.0.33): the meal train's when-and-where (recipient + day notes). Null without a cloud.
  MealTrainDeliveryRemote? mealTrainDelivery;

  /// Real groups (signed out = none) and the box switcher fed by them.
  final GroupsRepository groups;
  final BoxRepository boxes;
  final CookTogetherRepository cookTogether;

  /// Backs up the person's own photos, and [cloudPhotos] fetches backed-up ones this phone doesn't have.
  final PhotoBackup photoBackup;
  final CloudPhotos cloudPhotos;
  final InProcessPhotoBackupScheduler? photoScheduler;

  /// Tidy up (0.2.11): applies reviewed changes through the repositories, and undoes them; [tidyAi] runs the AI kinds.
  final TidyRepository tidy;
  final TidyAi tidyAi;

  /// Import from a file (0.2.13): runs apart from any screen, all or nothing, with Undo.
  final FileImports fileImports;

  /// Kotlin `AppContainer.courseOffers`: "Not now" answers to the Plan's add-a-course offer, for the life of the app
  /// process (Phase 5c).
  final CourseOfferMemory courseOffers = CourseOfferMemory();

  /// Phase 7 (iPhone): main.dart calls this whenever the app comes back to the front on iOS, where nothing runs in the
  /// background (Todd deferred background sync and photo backup): a waiting sync drain runs now and a due photo backup
  /// is asked for. Android keeps its own behaviour (not called there).
  Future<void> onAppResumed() async {
    if (auth.signedInUser.value != null) scheduler?.resume();
    await photoBackup.kickOnResume();
  }

  FirestoreSyncService? get cloudSync => sync is FirestoreSyncService ? sync as FirestoreSyncService : null;

  /// The app: crash log, Firebase, takeover (cancelling the Kotlin WorkManager jobs on Android), data, then cloud.
  static Future<CloudServices> open(
    AppPaths paths, {
    required String version,
    FirebaseProvider? firebase,
    String fallbackPackage = 'digital.bluegrass.coquina',
  }) async {
    CrashLog.install(paths.crashLogFile, version);
    final FirebaseProvider fb = firebase ?? FirebaseProvider();
    await fb.init();
    final AuthService auth = firebaseAuthServiceFor(
      fb,
      // Phase 7: iOS signs in to Google through package:google_sign_in, and offers Sign in with Apple beside it.
      credentials: Platform.isAndroid
          ? AndroidCredentialRequester()
          : (Platform.isIOS ? IosCredentialRequester() : null),
      appleSignIn: Platform.isIOS,
      googleNeedsWebClientId: !Platform.isIOS,
      diagnostics: SignInDiagnosticsStore(paths.signInDiagnosticsFile),
      prefs: FileAuthPrefsStore(paths.authPrefsFile),
    );

    FirestoreSyncService? cloudSync;
    final (DataContainer data, TakeoverReport report) = await DataContainer.open(
      paths,
      auth: auth,
      cancelLegacyWork: Platform.isAndroid ? LegacyWorkCanceller.cancelKotlinJobs : null,
      accountPulledForSeeding: (String uid) async => await cloudSync?.pullBeforeSeeding(uid) ?? true,
    );
    InProcessSyncScheduler? scheduler;
    // Todd's change (1.0.27): "Cloud sync needs a pack" (cloud_sync_gate.dart). The AI gateway is made below; the gate
    // only calls it once started, by which time it exists.
    AiGate? gateAi;
    final CloudSyncGate syncGate = CloudSyncGate(
      auth: auth,
      settings: data.settings,
      remote: (String uid) => CloudSyncGateRemote.ask(
          uid,
          family: () async => (await gateAi?.remaining())?.family,
          ledger: fb.isAvailable
              ? () async => (await fb.firestore.doc('users/$uid/entitlements/actions').get()).data()
              : null),
    );
    if (fb.isAvailable) {
      scheduler = InProcessSyncScheduler(() async => await cloudSync?.drainOnce() ?? true);
      cloudSync = FirestoreSyncService(
        db: data.db,
        settings: data.settings,
        auth: auth,
        remote: () => FirestoreFieldSync(() => fb.firestore),
        scheduler: scheduler,
        photoMemory: LocalPhotoMemory(paths.photoMemoryFile),
        syncUser: syncGate.effectiveUid,
        family: kFamilyEnabled ? data.familyRoute.active : null,
        personal: kFamilyEnabled ? syncGate.personalAllowed : null,
      );
      syncGate.start();
    }
    final SyncService sync = cloudSync ?? FakeSyncService();
    final FirestoreGroupsRemote groupsRemote = FirestoreGroupsRemote(fb);
    final FirestoreCookTogetherRemote cookRemote = FirestoreCookTogetherRemote(fb);
    final FirebasePhotoStore photoStore = FirebasePhotoStore(() => fb.storage!);
    // 1.0.13: every advanced feature goes through the gate (no actions -> the example; first use -> consent sheet).
    final AccountAgreements agreements = AccountAgreements(
      file: AccountAgreements.fileIn(paths.filesDir),
      remote: fb.isAvailable ? FirestoreAgreementsRemote(fb) : null,
    );
    final AiGate aiGateway =
        AiGate(FunctionsAiGateway.of(fb, auth), agreements: agreements, uid: () => auth.signedInUser.value?.uid);
    gateAi = aiGateway;
    final FakeBillingGateway billing = FakeBillingGateway();
    final PlusEntitlementService plus = PlusEntitlementService(billing: billing, cache: data.entitlementCache);

    final CloudServices c = _build(
      firebase: fb,
      data: data,
      auth: auth,
      sync: sync,
      syncGate: fb.isAvailable ? syncGate : null,
      scheduler: scheduler,
      accountDeletion: fb.isAvailable
          ? FunctionsAccountDeletion(
              callable: FirebaseAiCallable(fb).call,
              isOnline: () async => true, // Kotlin asked ConnectivityManager; a failed call is mapped instead.
              isSignedIn: () => auth.signedInUser.value != null && fb.isAvailable,
            )
          : const UnavailableAccountDeletion(),
      feedback: fb.isAvailable ? FirestoreFeedbackSender.of(fb) : const NotConfiguredFeedbackSender(),
      takeover: report,
      aiGateway: aiGateway,
      agreements: agreements,
      adaptConsent: AdaptConsentStore(
        file: AdaptConsentStore.fileIn(paths.filesDir),
        remote: fb.isAvailable ? FirestoreConsentRemote(fb) : null,
      ),
      safetyRemote: () => fb.isAvailable ? FirestoreSafetyRemote(fb) : null,
      appleRevoker: FirebaseAppleRevoker(fb),
      billing: billing,
      entitlements: plus,
      groupsRemote: () => fb.isAvailable ? groupsRemote : null,
      groupsCache: FileGroupsCache(paths.filesDir),
      cookTogetherRemote: () => fb.isAvailable ? cookRemote : null,
      photoStore: () => (fb.isAvailable && fb.storage != null) ? photoStore : null,
      filesDir: paths.filesDir,
      cacheDir: paths.cacheDir,
      importJournal: paths.fileImportsJournal,
      encoder: const IsolatePhotoEncoder(),
      network: ConnectivityPhotoNetwork(),
    );
    if (fb.isAvailable) c.mealTrainDelivery = FirestoreMealTrainDelivery(fb);
    if (fb.isAvailable) {
      c.naturalVoice = NaturalVoice(
        call: callableSpeak(FirebaseAiCallable(fb).call, reasonOf: (Object e) => switch (e) {
              AiCallException(error: AiCallError.notDeployed) => 'old',
              AiCallException(error: AiCallError.unauthenticated) => 'signedOut',
              AiCallException(error: AiCallError.invalidArgument) => 'old',
              _ => 'offline',
            }),
        audio: JustAudioOut(),
        cacheDir: paths.cacheDir,
      );
    }
    if (kFamilyEnabled && fb.isAvailable) {
      c.family = c.makeFamily(FirestoreFamilyRemote(fb), onFamilySyncs: syncGate.setFamilySyncs)..start();
      // Todd's change (1.0.37): family shopping notify (this phone's push address).
      c.familyNotify = FamilyNotifyDevices(
        push: FirebasePushTokens(),
        docs: FirestoreDeviceDocs(fb),
        user: c.auth.signedInUser,
        settings: c.data.settings,
        platform: Platform.isIOS ? 'ios' : 'android',
        family: c.family!.routed,
      )..start();
    }
    // M2-plus: the entitlement check needs the final auth + AI seams, so it is attached after construction.
    plus.attach(c.auth, c.aiGateway);
    plus.start();
    // Settles an import the app was closed in the middle of (drops its photos).
    unawaited(c.fileImports.load().then((_) {}, onError: (Object _) {}));
    c.photoBackup.start();
    // M2-sync: after each sign-in, meal-train rows still waiting to sync are queued again for that account.
    c.cloudSync?.setSignedInHook((String uid) => c.data.mealTrains.requeuePending(uid));
    // Phase 6 prep (Todd): the one-time databases/kotlin-backup copy goes after the first successful sync.
    final KotlinBackupCleanup kotlinBackup = KotlinBackupCleanup(paths);
    c.cloudSync?.setSyncSucceededHook((String _) async {
      await kotlinBackup.afterSuccessfulSync();
    });
    return c;
  }

  static CloudServices _build({
    required FirebaseProvider? firebase,
    required DataContainer data,
    required AuthService auth,
    required SyncService sync,
    CloudSyncGate? syncGate,
    InProcessSyncScheduler? scheduler,
    required AccountDeletion accountDeletion,
    required FeedbackSender feedback,
    required TakeoverReport takeover,
    required AiGateway aiGateway,
    AccountAgreements? agreements,
    AdaptConsentStore? adaptConsent,
    SafetyRemote? Function()? safetyRemote,
    AppleRevoker appleRevoker = const NoAppleRevoker(),
    RecipeAi? ai,
    required BillingGateway billing,
    required EntitlementService entitlements,
    required GroupsRemote? Function() groupsRemote,
    required GroupsCache groupsCache,
    required CookTogetherRemote? Function() cookTogetherRemote,
    required PhotoStore? Function() photoStore,
    Directory? filesDir,
    Directory? cacheDir,
    File? importJournal,
    PhotoEncoder encoder = const IsolatePhotoEncoder(),
    PhotoNetwork? network,
    PhotoBattery? battery,
  }) {
    final FirestoreSyncService? cloudSync = sync is FirestoreSyncService ? sync : null;
    // Todd's change (1.0.15): every AI path (screens, Simplify, Tidy up) goes through the Advanced features switch
    // first; off = nothing is sent and the consent sheet behind it is never reached.
    final AiGateway gated = aiGateway is AdvancedFeaturesGate
        ? aiGateway
        : AdvancedFeaturesGate(aiGateway, () => data.settings.advancedFeaturesEnabled.first,
            off: () async => AdvancedFeature.parse(await data.settings.advancedOff.first));
    final PhotoBackup photoBackup = PhotoBackup(
      db: data.db,
      recipes: data.recipes,
      settings: data.settings,
      auth: auth,
      outbox: data.syncOutbox,
      filesDir: filesDir,
      store: photoStore,
      clock: data.clock,
      encoder: encoder,
      cookDocs: (String uid) async => cloudSync?.fetchOwn(uid, 'cooks'),
      pulled: (String uid) async => await cloudSync?.pullFresh(uid) ?? true,
    );
    InProcessPhotoBackupScheduler? photoScheduler;
    if (network != null) {
      photoScheduler = InProcessPhotoBackupScheduler(
        ({required int until, required bool Function() cancelled}) async {
          // Kotlin's worker waits up to 5 s for auth to restore the session.
          if (auth.signedInUser.value == null) {
            try {
              await auth.signedInUser.stream
                  .firstWhere((AuthUser? u) => u != null)
                  .timeout(const Duration(seconds: 5));
            } on TimeoutException {
              return PhotoRunOutcome.done;
            }
          }
          return photoBackup.runOnce(until: until, cancelled: cancelled);
        },
        network: network,
        battery: battery ?? const ChannelPhotoBattery(),
        clock: data.clock,
      );
      photoBackup.scheduler = photoScheduler;
    }
    final GroupsRepository groups = GroupsRepository(
      auth: auth,
      remote: groupsRemote,
      cache: groupsCache,
      outbox: data.syncOutbox,
      clock: data.clock,
    );
    final Safety safety = Safety(auth: auth, remote: safetyRemote ?? () => null);
    // 1.0.13: a blocked person's shared recipes are hidden in every group.
    safety.blocked.stream.listen((Map<String, String> m) => groups.setBlocked(m.keys.toSet()));
    return CloudServices._(
      syncGate: syncGate,
      firebase: firebase,
      safety: safety,
      appleRevoker: appleRevoker,
      entitlements: entitlements,
      billing: billing,
      data: data,
      auth: auth,
      sync: sync,
      accountDeletion: accountDeletion,
      feedback: feedback,
      takeover: takeover,
      scheduler: scheduler,
      aiGateway: gated,
      agreements: agreements ?? AccountAgreements(),
      // Todd's change (1.0.22): tests get an in-memory server record (CloudServices.inMemory).
      adaptConsent: adaptConsent ?? AdaptConsentStore(remote: InMemoryConsentRemote()),
      ai: ai ?? AiBackedRecipeAi(gated),
      groups: groups,
      boxes: BoxRepository(groups.boxes),
      cookTogether: CookTogetherRepository(
        auth: auth,
        remote: cookTogetherRemote,
        groups: groups,
        recipes: data.recipes,
        clock: data.clock,
      ),
      photoBackup: photoBackup,
      photoScheduler: photoScheduler,
      cloudPhotos: CloudPhotos(
        cacheDir == null ? null : Directory(p.join(cacheDir.path, CloudPhotos.dirName)),
        photoStore,
        () => auth.signedInUser.value?.uid,
        clock: data.clock,
      ),
      tidy: TidyRepository(
        db: data.db,
        recipes: data.recipes,
        pantry: data.pantry,
        plan: data.plan,
        grocery: data.grocery,
        store: data.tidyStore,
        clock: data.clock,
        uid: () => auth.signedInUser.value?.uid,
      ),
      tidyAi: TidyAi(gated, () => auth.signedInUser.value != null,
          offlineWaits: FirebaseProvider.isUnderTests ? const <Duration>[] : TidyAi.appOfflineWaits,
          batchCleanUp: !FirebaseProvider.isUnderTests), // Todd's change (1.0.38): batch Clean up
      fileImports: FileImports(
        recipes: data.recipes,
        filesDir: filesDir,
        journal: importJournal,
        cacheDir: cacheDir,
        clock: data.clock,
        uid: () => auth.signedInUser.value?.uid,
      ),
    );
  }

  /// Kotlin `AppContainer.inMemory`: in-memory data and a fake for every cloud seam (signed out, offline unless a test
  /// passes a fake remote). Photo backup has no scheduler here (tests call runOnce).
  factory CloudServices.inMemory({
    DataContainer? data,
    Clock? clock,
    AuthService? auth,
    SyncService? sync,
    AiGateway? aiGateway,
    // Phase 5b: Kotlin tests build an AppContainer with their own RecipeAi (Release026Test's slow AI).
    RecipeAi? ai,
    EntitlementService? entitlements,
    BillingGateway? billing,
    GroupsRemote? groupsRemote,
    CookTogetherRemote? cookTogetherRemote,
    PhotoStore? photoStore,
    Directory? filesDir,
    Directory? cacheDir,
    SafetyRemote? safetyRemote,
    AccountAgreements? agreements,
    FamilyRemote? familyRemote,
  }) {
    final SafetyRemote safe = safetyRemote ?? InMemorySafetyRemote();
    final DataContainer d = data ?? DataContainer.inMemory(auth: auth ?? FakeAuthService(), clock: clock);
    final CloudServices c = _build(
      firebase: null,
      data: d,
      auth: d.auth,
      sync: sync ?? FakeSyncService(),
      accountDeletion: const UnavailableAccountDeletion(),
      feedback: const NotConfiguredFeedbackSender(),
      takeover: const TakeoverReport(alreadyDone: true),
      aiGateway: aiGateway ?? FakeAiGateway(),
      agreements: agreements,
      safetyRemote: () => safe,
      ai: ai,
      billing: billing ?? FakeBillingGateway(),
      entitlements: entitlements ?? FakeEntitlementService(),
      groupsRemote: () => groupsRemote,
      groupsCache: InMemoryGroupsCache(),
      cookTogetherRemote: () => cookTogetherRemote,
      photoStore: () => photoStore,
      filesDir: filesDir,
      cacheDir: cacheDir,
    );
    if (familyRemote != null) c.family = c.makeFamily(familyRemote)..start();
    return c;
  }

  /// Family (2026-11-27): the service over [remote], on this container's tables and repositories.
  FamilyService makeFamily(FamilyRemote remote, {void Function(bool syncs)? onFamilySyncs}) {
    final FamilyService service = FamilyService(
      remote: remote,
      auth: auth,
      route: data.familyRoute,
      tables: FamilyTables(data.db),
      recipes: data.recipes,
      plan: data.plan,
      grocery: data.grocery,
      onFamilySyncs: onFamilySyncs,
      now: data.clock,
    );
    // Todd's change (1.0.39): "For the whole family" off stops every advanced feature call too, not only the buttons.
    final AiGateway g = aiGateway;
    if (g is AdvancedFeaturesGate) g.familyOff = () => service.family.value?.advancedOff ?? false;
    return service;
  }

  /// Kotlin `LocalDataWipe.wipe(container, ...)`'s cloud steps: photo backup paused and sync halted (listeners off,
  /// scheduled drain cancelled, drain and apply locks held) around the wipe, file imports stopped first, cloud photos
  /// and the Plus answer cleared, then Firestore terminated + its cache cleared, and the provider reset so signing in
  /// again syncs without a restart.
  LocalWipeHooks get wipeHooks {
    final LocalWipeHooks base = wipeHooksFor(sync: sync, firebase: firebase);
    final EntitlementService e = entitlements;
    return LocalWipeHooks(
      whileSyncStopped: (Future<void> Function() wipe) =>
          photoBackup.whilePaused(() => base.whileSyncStopped!(wipe)),
      stopFileImports: fileImports.wipe,
      clearFirestoreCache: base.clearFirestoreCache,
      clearCloudPhotos: cloudPhotos.clear,
      clearPlusCache: e is PlusEntitlementService ? e.clearCache : null,
    );
  }

  static LocalWipeHooks wipeHooksFor({required SyncService sync, FirebaseProvider? firebase}) => LocalWipeHooks(
        whileSyncStopped: (Future<void> Function() wipe) async {
          if (sync is FirestoreSyncService) {
            await sync.haltForWipe(wipe);
          } else {
            try {
              sync.stop();
            } on Object {
              // Kotlin runCatching.
            }
            await wipe();
          }
        },
        clearFirestoreCache: firebase == null || !firebase.isAvailable
            ? null
            : () async {
                try {
                  final FirebaseFirestore f = firebase.firestore;
                  await f.terminate();
                  await f.clearPersistence();
                } finally {
                  // Always, even when terminate/clear failed: a terminated client must never be handed out again.
                  firebase.reset();
                }
              },
      );

  /// "Delete data on this phone". 1.0.13: the answers kept on the phone go too (the account keeps its own copy).
  Future<void> wipeLocalData() async {
    await _wipe();
    await agreements.clear();
    await adaptConsent.clear(); // Todd's change (1.0.22): the server record stays with the account

    aiGate?.forget();
  }

  Future<void> _wipe() => LocalDataWipe.wipe(
        db: data.db,
        settings: data.settings,
        tidyStore: data.tidyStore,
        auth: auth,
        entitlementCache: data.entitlementCache,
        paths: data.paths,
        hooks: wipeHooks,
      );

  /// Tests: stop listening and close the database.
  Future<void> close() async {
    await syncGate?.dispose();
    await safety.dispose();
    await photoBackup.stop();
    await groups.dispose();
    await data.close();
  }
}
