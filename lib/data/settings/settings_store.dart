// Port of core/data/Settings.kt: SettingsStore, DataStoreSettings (over the SAME files/datastore/settings.preferences_pb
// the Kotlin app wrote) and InMemorySettings. Keys, types and defaults are Kotlin's; Flows are Streams.
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/search/library_sort.dart';
import '../../domain/search/recipe_search.dart' show RecipeFilter;
import 'preferences_file.dart';
import 'preferences_proto.dart';

/// Small app settings. Abstract so tests can use [InMemorySettings].
abstract class SettingsStore {
  Stream<UnitSystem> get unitSystem;

  /// Herb & spice starter finished or skipped.
  Stream<bool> get starterDone;

  Future<void> setUnitSystem(UnitSystem system);

  Future<void> setStarterDone(bool done);

  /// Sample recipes are seeded once, on first launch only.
  Future<bool> isSeeded();

  Future<void> setSeeded();

  /// The Welcome / first-run flow finished or was skipped.
  Stream<bool> get firstRunDone;

  Future<void> setFirstRunDone(bool done);

  /// Where the person shops. Default KROGER.
  Stream<GroceryStorePreference> get storePreference;

  Future<void> setStorePreference(GroceryStorePreference store);

  /// Epoch millis of the last successful sync, or null if never.
  Stream<int?> get lastSyncAt;

  Future<void> setLastSyncAt(int? epochMillis);

  /// The account the synced local data belongs to; null = nothing synced on this phone yet.
  Future<String?> syncOwnerUid();

  Future<void> setSyncOwnerUid(String? uid);

  /// Photo backup (0.2.12): on unless switched off; waits for an unmetered network unless [photoBackupAnyNetwork].
  Stream<bool> get photoBackupOn;

  Future<void> setPhotoBackupOn(bool on);

  Stream<bool> get photoBackupAnyNetwork;

  Future<void> setPhotoBackupAnyNetwork(bool any);

  /// The person has been told about photo backup (or used its switch): nothing is uploaded before that.
  Stream<bool> get photoBackupTold;

  Future<void> setPhotoBackupTold(bool told);

  /// Todd's change (1.0.2): how the recipe box is sorted. Default [LibrarySort.recent] (Kotlin's only order).
  Stream<LibrarySort> get librarySort;

  Future<void> setLibrarySort(LibrarySort sort);

  /// Todd's change (1.0.7): where the Fill my week slider was left, 0 (all new) .. 100 (all favorites). Default 50.
  Stream<int> get fillFavoritePercent;

  Future<void> setFillFavoritePercent(int percent);

  /// Todd's change (1.0.12): the meal slots Fill my week fills. Default: dinner only.
  Stream<Set<MealSlot>> get fillSlots;

  Future<void> setFillSlots(Set<MealSlot> slots);

  /// Todd's change (1.0.20): Fill my week's "Mixed" switch (spread cuisines and main proteins). Default off.
  Stream<bool> get fillMixed;

  Future<void> setFillMixed(bool on);

  /// Todd's change (1.0.15): the Settings switch "Advanced features". Default on. Off: no AI button, prompt or count
  /// anywhere and nothing is sent (services/ai/advanced_features_gate.dart). Per phone: settings never sync.
  Stream<bool> get advancedFeaturesEnabled;

  Future<void> setAdvancedFeaturesEnabled(bool on);

  /// Todd's change (1.0.39): the advanced features switched off one by one (AdvancedFeature names, comma separated).
  /// Empty = every feature on (while the switch above is on).
  Stream<String> get advancedOff;

  Future<void> setAdvancedOff(String names);

  /// Todd's change (1.0.16): the "Also add to grocery list" box in Add to a day, as it was last left. Default off.
  Stream<bool> get addToDayAlsoList;

  Future<void> setAddToDayAlsoList(bool on);

  /// Todd's change (1.0.19): the recipe box's Filters panel picks, as last left. Default none.
  Stream<Set<RecipeFilter>> get libraryFilters;

  Future<void> setLibraryFilters(Set<RecipeFilter> filters);

  /// Todd's change (1.0.25): "Pinch and zoom font size". The recipe page's and Cook mode's text size, as a percent
  /// of normal ([readingTextMin]..[readingTextMax], default 100). One value for both screens, kept on this phone.
  Stream<int> get readingTextPercent;

  Future<void> setReadingTextPercent(int percent);

  /// Todd's change (1.0.27, "Cloud sync needs a pack"): the last account the server confirmed may sync (ever bought a
  /// pack, or on the family allowlist), so an offline start keeps syncing for it. Null = none confirmed.
  Future<String?> cloudSyncEntitledUid();

  Future<void> setCloudSyncEntitledUid(String? uid);

  /// Delta sync (1.0.36): the per-collection read cursors as one JSON string (SyncCursors), or null.
  Future<String?> syncCursors();

  Future<void> setSyncCursors(String? json);

  /// Family shopping notify (1.0.37): the Settings switch, default on.
  Future<bool> familyNotifyOn();

  Future<void> setFamilyNotifyOn(bool on);

  /// The last device document written ("uid|id|on"), so it is written only when it changes.
  Future<String?> familyNotifyRegistered();

  Future<void> setFamilyNotifyRegistered(String? key);

  /// Todd's change (1.0.39): the Cook mode reading voice, a natural voice id; null = the phone's own voice.
  Future<String?> cookVoice();

  Future<void> setCookVoice(String? voice);

  /// Account deletion / "Delete data on this phone": every setting back to a fresh install.
  Future<void> clearAll();
}

/// Todd's change (1.0.25): the pinch-zoom text size range, in percent of normal.
const int readingTextMin = 80;
const int readingTextMax = 200;

/// The DataStore keys (`stringPreferencesKey("units")` and so on), with their protobuf kinds.
abstract final class SettingsKeys {
  static const String units = 'units';
  static const String starterDone = 'starter_done';
  static const String seeded = 'seeded';
  static const String firstRunDone = 'first_run_done';
  static const String storePreference = 'store_preference';
  static const String lastSyncAt = 'last_sync_at';
  static const String syncOwnerUid = 'sync_owner_uid';
  static const String photoBackupOn = 'photo_backup_on';
  static const String photoBackupAnyNetwork = 'photo_backup_any_network';
  static const String photoBackupTold = 'photo_backup_told';

  /// Todd's change (1.0.2): not a Kotlin key (Kotlin never reads it, so an older app ignores it).
  static const String librarySort = 'library_sort';

  /// Todd's change (1.0.7): not a Kotlin key.
  static const String fillFavoritePercent = 'fill_favorite_percent';

  /// Todd's change (1.0.12): comma-separated MealSlot wires. Not a Kotlin key.
  static const String fillSlots = 'fill_slots';

  /// Todd's change (1.0.20): bool, default false. Not a Kotlin key.
  static const String fillMixed = 'fill_mixed';

  /// Todd's change (1.0.15): bool, default true. Not a Kotlin key.
  static const String advancedFeaturesEnabled = 'advanced_features_enabled';

  /// 1.0.39: string, comma-separated AdvancedFeature names. Not a Kotlin key.
  static const String advancedOff = 'advanced_off';

  /// Todd's change (1.0.16): bool, default false. Not a Kotlin key.
  static const String addToDayAlsoList = 'add_to_day_also_list';

  /// Todd's change (1.0.19): a JSON list of filter wires (RecipeFilter.encodeAll). Not a Kotlin key.
  static const String libraryFilters = 'library_filters';

  /// Todd's change (1.0.25): int percent, default 100. Not a Kotlin key.
  static const String readingTextPercent = 'reading_text_percent';

  /// Todd's change (1.0.27): string uid. Not a Kotlin key.
  static const String cloudSyncEntitledUid = 'cloud_sync_entitled_uid';

  /// Delta sync (1.0.36): JSON string (SyncCursors). Not a Kotlin key.
  static const String syncCursors = 'sync_cursors';

  /// Family shopping notify (1.0.37): bool, default true; and the last device doc written. Not Kotlin keys.
  static const String familyNotifyOn = 'family_notify_on';
  static const String familyNotifyRegistered = 'family_notify_registered';

  /// Natural voice for Cook mode (1.0.39): string voice id, absent = phone voice. Not a Kotlin key.
  static const String cookVoice = 'cook_voice';
}

/// Typed reads, as DataStore's `prefs[key]`: a value of another kind than the key's reads as absent (Kotlin would
/// hand it on unchecked and fail where it is used; it never writes one).
extension PreferencesRead on Map<String, PreferenceValue> {
  bool? boolean(String key) => switch (this[key]) { BoolPreference(:final bool value) => value, _ => null };

  String? string(String key) => switch (this[key]) { StringPreference(:final String value) => value, _ => null };

  int? long(String key) => switch (this[key]) { LongPreference(:final int value) => value, _ => null };

  int? integer(String key) => switch (this[key]) { IntPreference(:final int value) => value, _ => null };
}

class DataStoreSettings implements SettingsStore {
  /// [store] is `<filesDir>/datastore/settings.preferences_pb` ([PreferencesFile]).
  DataStoreSettings(this.store);

  final PreferencesFile store;

  Stream<T> _map<T>(T Function(Map<String, PreferenceValue>) f) => store.data.map(f);

  Future<void> _put(String key, PreferenceValue? value) =>
      store.edit((Map<String, PreferenceValue> p) => value == null ? p.remove(key) : p[key] = value);

  @override
  Stream<UnitSystem> get unitSystem => _map((Map<String, PreferenceValue> p) {
        final String? s = p.string(SettingsKeys.units);
        return (s == null ? null : UnitSystem.fromWire(s)) ?? UnitSystem.us;
      });

  @override
  Stream<bool> get starterDone => _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.starterDone) ?? false);

  /// Never written before milestone 2: a milestone-1 install already went through its own first launch (samples
  /// seeded, or the herb & spice starter done), so it skips the new Welcome flow.
  @override
  Stream<bool> get firstRunDone => _map((Map<String, PreferenceValue> p) =>
      p.boolean(SettingsKeys.firstRunDone) ??
      ((p.boolean(SettingsKeys.seeded) ?? false) || (p.boolean(SettingsKeys.starterDone) ?? false)));

  @override
  Stream<GroceryStorePreference> get storePreference => _map((Map<String, PreferenceValue> p) {
        final String? s = p.string(SettingsKeys.storePreference);
        return (s == null ? null : GroceryStorePreference.fromWire(s)) ?? GroceryStorePreference.kroger;
      });

  @override
  Stream<int?> get lastSyncAt => _map((Map<String, PreferenceValue> p) => p.long(SettingsKeys.lastSyncAt));

  @override
  Future<void> setUnitSystem(UnitSystem system) => _put(SettingsKeys.units, StringPreference(system.wire));

  @override
  Future<void> setStarterDone(bool done) => _put(SettingsKeys.starterDone, BoolPreference(done));

  @override
  Future<bool> isSeeded() async => (await store.current()).boolean(SettingsKeys.seeded) ?? false;

  @override
  Future<void> setSeeded() => _put(SettingsKeys.seeded, const BoolPreference(true));

  @override
  Future<void> setFirstRunDone(bool done) => _put(SettingsKeys.firstRunDone, BoolPreference(done));

  @override
  Future<void> setStorePreference(GroceryStorePreference store) =>
      _put(SettingsKeys.storePreference, StringPreference(store.wire));

  @override
  Future<void> setLastSyncAt(int? epochMillis) =>
      _put(SettingsKeys.lastSyncAt, epochMillis == null ? null : LongPreference(epochMillis));

  @override
  Future<String?> syncOwnerUid() async => (await store.current()).string(SettingsKeys.syncOwnerUid);

  @override
  Future<String?> cloudSyncEntitledUid() async => (await store.current()).string(SettingsKeys.cloudSyncEntitledUid);

  @override
  Future<void> setCloudSyncEntitledUid(String? uid) =>
      _put(SettingsKeys.cloudSyncEntitledUid, uid == null ? null : StringPreference(uid));

  @override
  Future<void> setSyncOwnerUid(String? uid) =>
      _put(SettingsKeys.syncOwnerUid, uid == null ? null : StringPreference(uid));

  @override
  Future<String?> syncCursors() async => (await store.current()).string(SettingsKeys.syncCursors);

  @override
  Future<void> setSyncCursors(String? json) =>
      _put(SettingsKeys.syncCursors, json == null ? null : StringPreference(json));

  @override
  Future<bool> familyNotifyOn() async => (await store.current()).boolean(SettingsKeys.familyNotifyOn) ?? true;

  @override
  Future<void> setFamilyNotifyOn(bool on) => _put(SettingsKeys.familyNotifyOn, BoolPreference(on));

  @override
  Future<String?> familyNotifyRegistered() async => (await store.current()).string(SettingsKeys.familyNotifyRegistered);

  @override
  Future<void> setFamilyNotifyRegistered(String? key) =>
      _put(SettingsKeys.familyNotifyRegistered, key == null ? null : StringPreference(key));

  @override
  Future<String?> cookVoice() async => (await store.current()).string(SettingsKeys.cookVoice);

  @override
  Future<void> setCookVoice(String? voice) => _put(SettingsKeys.cookVoice, voice == null ? null : StringPreference(voice));

  @override
  Stream<bool> get photoBackupOn => _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.photoBackupOn) ?? true);

  @override
  Future<void> setPhotoBackupOn(bool on) => _put(SettingsKeys.photoBackupOn, BoolPreference(on));

  @override
  Stream<bool> get photoBackupAnyNetwork =>
      _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.photoBackupAnyNetwork) ?? false);

  @override
  Future<void> setPhotoBackupAnyNetwork(bool any) => _put(SettingsKeys.photoBackupAnyNetwork, BoolPreference(any));

  @override
  Stream<bool> get photoBackupTold =>
      _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.photoBackupTold) ?? false);

  @override
  Future<void> setPhotoBackupTold(bool told) => _put(SettingsKeys.photoBackupTold, BoolPreference(told));

  @override
  Stream<LibrarySort> get librarySort =>
      _map((Map<String, PreferenceValue> p) => LibrarySort.fromWire(p.string(SettingsKeys.librarySort)));

  @override
  Future<void> setLibrarySort(LibrarySort sort) => _put(SettingsKeys.librarySort, StringPreference(sort.wire));

  @override
  Stream<int> get fillFavoritePercent =>
      _map((Map<String, PreferenceValue> p) => (p.integer(SettingsKeys.fillFavoritePercent) ?? 50).clamp(0, 100));

  @override
  Future<void> setFillFavoritePercent(int percent) =>
      _put(SettingsKeys.fillFavoritePercent, IntPreference(percent.clamp(0, 100)));

  @override
  Stream<Set<MealSlot>> get fillSlots => _map((Map<String, PreferenceValue> p) => fillSlotsOf(p.string(SettingsKeys.fillSlots)));

  @override
  Future<void> setFillSlots(Set<MealSlot> slots) =>
      _put(SettingsKeys.fillSlots, StringPreference(<String>[for (final MealSlot s in MealSlot.values) if (slots.contains(s)) s.wire].join(',')));

  @override
  Stream<bool> get fillMixed => _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.fillMixed) ?? false);

  @override
  Stream<int> get readingTextPercent => _map((Map<String, PreferenceValue> p) =>
      (p.integer(SettingsKeys.readingTextPercent) ?? 100).clamp(readingTextMin, readingTextMax));

  @override
  Future<void> setReadingTextPercent(int percent) =>
      _put(SettingsKeys.readingTextPercent, IntPreference(percent.clamp(readingTextMin, readingTextMax)));

  @override
  Future<void> setFillMixed(bool on) => _put(SettingsKeys.fillMixed, BoolPreference(on));

  @override
  Stream<bool> get advancedFeaturesEnabled =>
      _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.advancedFeaturesEnabled) ?? true);

  @override
  Future<void> setAdvancedFeaturesEnabled(bool on) => _put(SettingsKeys.advancedFeaturesEnabled, BoolPreference(on));

  @override
  Stream<String> get advancedOff => _map((Map<String, PreferenceValue> p) => p.string(SettingsKeys.advancedOff) ?? '');

  @override
  Future<void> setAdvancedOff(String names) =>
      _put(SettingsKeys.advancedOff, names.isEmpty ? null : StringPreference(names));

  @override
  Stream<bool> get addToDayAlsoList =>
      _map((Map<String, PreferenceValue> p) => p.boolean(SettingsKeys.addToDayAlsoList) ?? false);

  @override
  Future<void> setAddToDayAlsoList(bool on) => _put(SettingsKeys.addToDayAlsoList, BoolPreference(on));

  @override
  Stream<Set<RecipeFilter>> get libraryFilters =>
      _map((Map<String, PreferenceValue> p) => RecipeFilter.decodeAll(p.string(SettingsKeys.libraryFilters)));

  @override
  Future<void> setLibraryFilters(Set<RecipeFilter> filters) => _put(
      SettingsKeys.libraryFilters, filters.isEmpty ? null : StringPreference(RecipeFilter.encodeAll(filters)));

  @override
  Future<void> clearAll() => store.edit((Map<String, PreferenceValue> p) => p.clear());
}

class InMemorySettings implements SettingsStore {
  InMemorySettings({
    UnitSystem units = UnitSystem.us,
    bool starterDone = false,
    this._seeded = false,
    bool firstRunDone = false,
    GroceryStorePreference storePreference = GroceryStorePreference.kroger,
    int? lastSyncAt,
    this._syncOwner,
  })  : _units = MutableStateFlow<UnitSystem>(units),
        _starter = MutableStateFlow<bool>(starterDone),
        _firstRun = MutableStateFlow<bool>(firstRunDone),
        _storePref = MutableStateFlow<GroceryStorePreference>(storePreference),
        _lastSync = MutableStateFlow<int?>(lastSyncAt);

  final MutableStateFlow<UnitSystem> _units;
  final MutableStateFlow<bool> _starter;
  bool _seeded;
  final MutableStateFlow<bool> _firstRun;
  final MutableStateFlow<GroceryStorePreference> _storePref;
  final MutableStateFlow<int?> _lastSync;
  String? _syncOwner;
  final MutableStateFlow<bool> _photoBackup = MutableStateFlow<bool>(true);
  final MutableStateFlow<bool> _photoNetwork = MutableStateFlow<bool>(false);
  final MutableStateFlow<bool> _photoTold = MutableStateFlow<bool>(false);
  final MutableStateFlow<LibrarySort> _sort = MutableStateFlow<LibrarySort>(LibrarySort.recent);

  @override
  Stream<UnitSystem> get unitSystem => _units.stream;

  @override
  Stream<bool> get starterDone => _starter.stream;

  @override
  Stream<bool> get firstRunDone => _firstRun.stream;

  @override
  Stream<GroceryStorePreference> get storePreference => _storePref.stream;

  @override
  Stream<int?> get lastSyncAt => _lastSync.stream;

  @override
  Future<void> setUnitSystem(UnitSystem system) async => _units.value = system;

  @override
  Future<void> setStarterDone(bool done) async => _starter.value = done;

  @override
  Future<bool> isSeeded() async => _seeded;

  @override
  Future<void> setSeeded() async => _seeded = true;

  @override
  Future<void> setFirstRunDone(bool done) async => _firstRun.value = done;

  @override
  Future<void> setStorePreference(GroceryStorePreference store) async => _storePref.value = store;

  @override
  Future<void> setLastSyncAt(int? epochMillis) async => _lastSync.value = epochMillis;

  @override
  Future<String?> syncOwnerUid() async => _syncOwner;

  String? _cloudSyncEntitled;

  @override
  Future<String?> cloudSyncEntitledUid() async => _cloudSyncEntitled;

  @override
  Future<void> setCloudSyncEntitledUid(String? uid) async => _cloudSyncEntitled = uid;

  @override
  Future<void> setSyncOwnerUid(String? uid) async => _syncOwner = uid;

  String? _syncCursors;

  @override
  Future<String?> syncCursors() async => _syncCursors;

  @override
  Future<void> setSyncCursors(String? json) async => _syncCursors = json;

  bool _familyNotifyOn = true;
  String? _familyNotifyRegistered;

  @override
  Future<bool> familyNotifyOn() async => _familyNotifyOn;

  @override
  Future<void> setFamilyNotifyOn(bool on) async => _familyNotifyOn = on;

  @override
  Future<String?> familyNotifyRegistered() async => _familyNotifyRegistered;

  @override
  Future<void> setFamilyNotifyRegistered(String? key) async => _familyNotifyRegistered = key;

  String? _cookVoice;

  @override
  Future<String?> cookVoice() async => _cookVoice;

  @override
  Future<void> setCookVoice(String? voice) async => _cookVoice = voice;

  @override
  Stream<bool> get photoBackupOn => _photoBackup.stream;

  @override
  Future<void> setPhotoBackupOn(bool on) async => _photoBackup.value = on;

  @override
  Stream<bool> get photoBackupAnyNetwork => _photoNetwork.stream;

  @override
  Future<void> setPhotoBackupAnyNetwork(bool any) async => _photoNetwork.value = any;

  @override
  Stream<bool> get photoBackupTold => _photoTold.stream;

  @override
  Future<void> setPhotoBackupTold(bool told) async => _photoTold.value = told;

  @override
  Stream<LibrarySort> get librarySort => _sort.stream;

  @override
  Future<void> setLibrarySort(LibrarySort sort) async => _sort.value = sort;

  final MutableStateFlow<int> _fillPercent = MutableStateFlow<int>(50);
  final MutableStateFlow<Set<MealSlot>> _fillSlots = MutableStateFlow<Set<MealSlot>>(const <MealSlot>{MealSlot.dinner});

  @override
  Stream<Set<MealSlot>> get fillSlots => _fillSlots.stream;

  @override
  Future<void> setFillSlots(Set<MealSlot> slots) async => _fillSlots.value = slots.isEmpty ? const <MealSlot>{MealSlot.dinner} : slots;

  @override
  Stream<int> get fillFavoritePercent => _fillPercent.stream;

  @override
  Future<void> setFillFavoritePercent(int percent) async => _fillPercent.value = percent.clamp(0, 100);

  // Todd's change (1.0.20): Fill my week's "Mixed", default off.
  final MutableStateFlow<bool> _fillMixed = MutableStateFlow<bool>(false);
  final MutableStateFlow<int> _readingText = MutableStateFlow<int>(100);

  @override
  Stream<int> get readingTextPercent => _readingText.stream;

  @override
  Future<void> setReadingTextPercent(int percent) async =>
      _readingText.value = percent.clamp(readingTextMin, readingTextMax);

  @override
  Stream<bool> get fillMixed => _fillMixed.stream;

  @override
  Future<void> setFillMixed(bool on) async => _fillMixed.value = on;

  // Todd's change (1.0.15): the Advanced features switch, default on.
  final MutableStateFlow<bool> _advanced = MutableStateFlow<bool>(true);

  @override
  Stream<bool> get advancedFeaturesEnabled => _advanced.stream;

  @override
  Future<void> setAdvancedFeaturesEnabled(bool on) async => _advanced.value = on;

  final MutableStateFlow<String> _advancedOff = MutableStateFlow<String>('');

  @override
  Stream<String> get advancedOff => _advancedOff.stream;

  @override
  Future<void> setAdvancedOff(String names) async => _advancedOff.value = names;

  // Todd's change (1.0.16): Add to a day's "Also add to grocery list", default off.
  final MutableStateFlow<bool> _alsoList = MutableStateFlow<bool>(false);

  @override
  Stream<bool> get addToDayAlsoList => _alsoList.stream;

  @override
  Future<void> setAddToDayAlsoList(bool on) async => _alsoList.value = on;

  // Todd's change (1.0.19): the recipe box's filters, default none. Kept as their wires, as the real store does.
  final MutableStateFlow<String?> _filters = MutableStateFlow<String?>(null);

  @override
  Stream<Set<RecipeFilter>> get libraryFilters => _filters.stream.map(RecipeFilter.decodeAll);

  @override
  Future<void> setLibraryFilters(Set<RecipeFilter> filters) async =>
      _filters.value = filters.isEmpty ? null : RecipeFilter.encodeAll(filters);

  @override
  Future<void> clearAll() async {
    _advanced.value = true;
    _advancedOff.value = '';
    _alsoList.value = false;
    _filters.value = null;
    _sort.value = LibrarySort.recent;
    _fillPercent.value = 50;
    _fillSlots.value = const <MealSlot>{MealSlot.dinner};
    _fillMixed.value = false;
    _readingText.value = 100;
    _photoBackup.value = true;
    _photoNetwork.value = false;
    _photoTold.value = false;
    _syncOwner = null;
    _syncCursors = null;
    _familyNotifyOn = true;
    _familyNotifyRegistered = null;
    _cloudSyncEntitled = null;
    _cookVoice = null;
    _units.value = UnitSystem.us;
    _starter.value = false;
    _seeded = false;
    _firstRun.value = false;
    _storePref.value = GroceryStorePreference.kroger;
    _lastSync.value = null;
  }
}

/// The saved Fill my week slots ("BREAKFAST,DINNER"); nothing valid = dinner only.
Set<MealSlot> fillSlotsOf(String? saved) {
  final Set<MealSlot> out = <MealSlot>{
    for (final String w in (saved ?? '').split(','))
      for (final MealSlot s in MealSlot.values)
        if (s.wire == w.trim()) s,
  };
  return out.isEmpty ? const <MealSlot>{MealSlot.dinner} : out;
}
