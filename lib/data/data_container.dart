// The data half of core/AppContainer.kt: the database, settings, the sync outbox writer, the repositories, Tidy up's
// store, and first-run seeding. Firebase, auth and sync are wired around it by lib/services/cloud_services.dart
// (Phase 4); groups, photo backup and the rest of AppContainer.create() come with the second half of Phase 4. Without
// them the seams are the lib/domain fakes (FakeAuthService and friends), as in AppContainer.inMemory.
import '../domain/cloud_contracts.dart';
import '../domain/fakes/cloud_fakes.dart';
import '../domain/kotlin_compat.dart';
import '../domain/model/models.dart';
import 'app_paths.dart';
import 'database/recipe_database.dart';
import 'family_route.dart';
import 'kotlin_takeover.dart';
import 'meal_train_repository.dart';
import 'repositories.dart';
import 'sample_recipes.dart';
import 'settings/entitlement_cache.dart';
import 'settings/preferences_file.dart';
import 'settings/settings_store.dart';
import 'sync_outbox_writer.dart';
import 'tidy_store.dart';

class DataContainer {
  DataContainer({
    required this.db,
    required this.settings,
    Clock? clock,
    AuthService? auth,
    TidyStore? tidyStore,
    EntitlementCache? entitlementCache,
    this.paths,
    this._accountPulledForSeeding,
  })  : clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        auth = auth ?? FakeAuthService(),
        tidyStore = tidyStore ?? TidyStore(null),
        entitlementCache = entitlementCache ?? InMemoryEntitlementCache();

  final RecipeDatabase db;
  final SettingsStore settings;
  final Clock clock;
  final AuthService auth;
  final TidyStore tidyStore;
  final EntitlementCache entitlementCache;

  /// Null in tests (memory only).
  final AppPaths? paths;

  /// Signed in, the account's own recipes are pulled before seeding (Phase 4 passes the sync service's
  /// pullBeforeSeeding); false = the server couldn't be asked, so nothing is seeded yet. Null = true (no sync).
  final Future<bool> Function(String uid)? _accountPulledForSeeding;

  /// M2-sync: queues changed fields for Firestore while someone is signed in (no-op signed out).
  /// Family (2026-11-27): whose plan and grocery list the tables hold (loaded by [open]).
  late final FamilyRoute familyRoute = FamilyRoute.inDir(paths?.filesDir);
  late final SyncOutboxWriter syncOutbox =
      SyncOutboxWriter(db, () => auth.signedInUser.value?.uid, clock, familyId: () => familyRoute.active.value);
  late final RecipeRepository recipes = RecipeRepository(db, clock, syncOutbox);
  late final PantryRepository pantry = PantryRepository(db, clock, syncOutbox);
  late final PlanRepository plan = PlanRepository(db, clock, syncOutbox);
  late final GroceryRepository grocery = GroceryRepository(db, clock, syncOutbox);
  late final MealTrainRepository mealTrains = MealTrainRepository(db, clock, auth);

  /// The real app: takes over any Kotlin-era data in place (KotlinTakeover), then opens it.
  static Future<(DataContainer, TakeoverReport)> open(
    AppPaths paths, {
    AuthService? auth,
    Clock? clock,
    Future<void> Function()? cancelLegacyWork,
    Future<bool> Function(String uid)? accountPulledForSeeding,
  }) async {
    final TakeoverReport report = await KotlinTakeover(paths, cancelLegacyWork: cancelLegacyWork).run();
    final DataContainer c = DataContainer(
      db: RecipeDatabase.open(paths.recipeDb),
      settings: DataStoreSettings(PreferencesFile(paths.settingsFile)),
      clock: clock,
      auth: auth,
      tidyStore: TidyStore(paths.tidyFile),
      entitlementCache: DataStoreEntitlementCache(PreferencesFile(paths.entitlementFile)),
      paths: paths,
      accountPulledForSeeding: accountPulledForSeeding,
    );
    await c.familyRoute.load();
    return (c, report);
  }

  /// Kotlin `AppContainer.inMemory`: in-memory database and settings, fakes for every cloud seam.
  factory DataContainer.inMemory({
    SettingsStore? settings,
    Clock? clock,
    AuthService? auth,
    Future<bool> Function(String uid)? accountPulledForSeeding,
  }) =>
      DataContainer(
        db: RecipeDatabase.inMemory(),
        settings: settings ?? InMemorySettings(),
        clock: clock ?? () => 1700000000000,
        auth: auth,
        accountPulledForSeeding: accountPulledForSeeding,
      );

  /// Called at app start. The first-run flow owns seeding ([seedFirstRunSamples]), so this does nothing until first run
  /// is done; after that it is only a safety net. Never re-seeds after the user deletes the samples.
  Future<void> seedIfNeeded() async {
    if (!await settings.firstRunDone.first) return;
    await seedFirstRunSamples();
  }

  /// First launch only: the three starter samples, and only into an empty box. Returns the samples that are actually
  /// in the box now. Idempotent: the seeded flag makes it seed once ever.
  Future<List<Recipe>> seedFirstRunSamples() async {
    final List<Recipe> samples = SampleRecipes.starters();
    await _seedLock.withLock(() async {
      if (!await settings.isSeeded() && await _accountPulled()) {
        if (await recipes.count() == 0) await recipes.saveAll(samples);
        await settings.setSeeded();
      }
    });
    final List<Recipe> out = <Recipe>[];
    for (final Recipe s in samples) {
      final Recipe? r = await recipes.get(s.id);
      if (r != null) out.add(r);
    }
    return out;
  }

  final Mutex _seedLock = Mutex();

  Future<bool> _accountPulled() async {
    final AuthUser? user = auth.signedInUser.value;
    final Future<bool> Function(String uid)? pull = _accountPulledForSeeding;
    if (user == null || pull == null) return true;
    return pull(user.uid);
  }

  Future<void> close() => db.close();
}
