// Port of the Room entities in core/data/Database.kt and core/data/M2Tables.kt (database version 6).
//
// These are drift's row classes (the .drift tables say `WITH RecipeEntity` and so on), so every read hands back the
// same shape Kotlin's DAOs did. Constructors follow the porting rule: Kotlin parameters without a default are
// positional in Kotlin order, defaulted ones are named with the Kotlin default (isDeleted = false, pendingSync = true,
// remoteId = null, PantryEntity.fraction = level.topFraction, SyncOutboxEntity.id = 0 and attempts = 0). drift passes
// every column, so the defaults only matter when Dart code builds a row, exactly as in Kotlin.
//
// Storage (unchanged from Room, see test/data/kotlin_databases_test.dart): booleans INTEGER 0/1 (drift BOOLEAN reads
// `!= 0` as Room's `getInt() != 0`), times INTEGER epoch ms, epochDay INTEGER LocalDate.toEpochDay, enums TEXT holding
// the exact Kotlin name. An unknown enum name in a row throws on read, as Room's generated converters do ("Can't convert
// value to enum, unknown value: ...").
import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';

// ---------------------------------------------------------------------------------------------- enum converters

/// Room's generated `__X_stringToEnum` / `__X_enumToString`: the Kotlin enum name both ways, unknown names throw.
class _WireConverter<E extends Enum> extends TypeConverter<E, String> {
  const _WireConverter(this._values, this._wire, this._type);

  final List<E> Function() _values;
  final String Function(E) _wire;
  final String _type;

  @override
  E fromSql(String fromDb) {
    for (final E e in _values()) {
      if (_wire(e) == fromDb) return e;
    }
    throw ArgumentError("Can't convert value to enum, unknown value: $fromDb ($_type)");
  }

  @override
  String toSql(E value) => _wire(value);
}

List<PantryCategory> _categories() => PantryCategory.values;
List<PantryLevel> _levels() => PantryLevel.values;
List<PlanKind> _kinds() => PlanKind.values;
List<MealSlot> _slots() => MealSlot.values;
String _categoryWire(PantryCategory e) => e.wire;
String _levelWire(PantryLevel e) => e.wire;
String _kindWire(PlanKind e) => e.wire;
String _slotWire(MealSlot e) => e.wire;

/// `pantry.category`.
class PantryCategoryConverter extends _WireConverter<PantryCategory> {
  const PantryCategoryConverter() : super(_categories, _categoryWire, 'PantryCategory');
}

/// `pantry.level`.
class PantryLevelConverter extends _WireConverter<PantryLevel> {
  const PantryLevelConverter() : super(_levels, _levelWire, 'PantryLevel');
}

/// `plan.kind`.
class PlanKindConverter extends _WireConverter<PlanKind> {
  const PlanKindConverter() : super(_kinds, _kindWire, 'PlanKind');
}

/// `plan.course` (nullable column; drift maps NULL itself, so a null never reaches [fromSql]).
class MealSlotConverter extends _WireConverter<MealSlot> {
  const MealSlotConverter() : super(_slots, _slotWire, 'MealSlot');
}

// ---------------------------------------------------------------------------------------------- Database.kt

/// Kotlin `RecipeEntity` (table `recipes`).
@immutable
final class RecipeEntity {
  const RecipeEntity(
    this.id,
    this.boxId,
    this.title,
    this.searchText,
    this.favorite,
    this.json,
    this.createdAt,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
    this.remoteId,
  });

  final String id;
  final String boxId;
  final String title;

  /// Lower-cased title + ingredient names + tags, for LIKE search.
  final String searchText;
  final bool favorite;

  /// Full Recipe as JSON (kotlinx.serialization, encodeDefaults = false).
  final String json;
  final int createdAt;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;
  final String? remoteId;

  RecipeEntity copyWith({bool? isDeleted, bool? pendingSync}) => RecipeEntity(
        id, boxId, title, searchText, favorite, json, createdAt, updatedAt,
        isDeleted: isDeleted ?? this.isDeleted, pendingSync: pendingSync ?? this.pendingSync, remoteId: remoteId);

  @override
  bool operator ==(Object other) =>
      other is RecipeEntity &&
      other.id == id &&
      other.boxId == boxId &&
      other.title == title &&
      other.searchText == searchText &&
      other.favorite == favorite &&
      other.json == json &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync &&
      other.remoteId == remoteId;

  @override
  int get hashCode =>
      Object.hash(id, boxId, title, searchText, favorite, json, createdAt, updatedAt, isDeleted, pendingSync, remoteId);

  @override
  String toString() => 'RecipeEntity(id=$id, boxId=$boxId, title=$title, searchText=$searchText, favorite=$favorite, '
      'json=$json, createdAt=$createdAt, updatedAt=$updatedAt, isDeleted=$isDeleted, pendingSync=$pendingSync, '
      'remoteId=${kotlinToString(remoteId)})';
}

/// Kotlin `PantryEntity` (table `pantry`). [fraction] defaults to `level.topFraction` (version 4).
@immutable
final class PantryEntity {
  PantryEntity(
    this.id,
    this.name,
    this.category,
    this.level,
    this.note,
    this.usesSinceRestock,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
    double? fraction,
  }) : fraction = fraction ?? level.topFraction;

  final String id;
  final String name;
  final PantryCategory category;
  final PantryLevel level;
  final String? note;
  final int usesSinceRestock;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;

  /// Version 4 (0.2.4): amount left, 0.0..1.0; [level] is its bucket and stays for older phones (MIGRATION_3_4).
  final double fraction;

  @override
  bool operator ==(Object other) =>
      other is PantryEntity &&
      other.id == id &&
      other.name == name &&
      other.category == category &&
      other.level == level &&
      other.note == note &&
      other.usesSinceRestock == usesSinceRestock &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync &&
      kotlinDoubleEquals(other.fraction, fraction);

  @override
  int get hashCode =>
      Object.hash(id, name, category, level, note, usesSinceRestock, updatedAt, isDeleted, pendingSync, fraction);

  @override
  String toString() => 'PantryEntity(id=$id, name=$name, category=$category, level=$level, note=${kotlinToString(note)}, '
      'usesSinceRestock=$usesSinceRestock, updatedAt=$updatedAt, isDeleted=$isDeleted, pendingSync=$pendingSync, '
      'fraction=${kotlinDoubleToString(fraction)})';
}

/// Kotlin `PlanEntity` (table `plan`). [course] null = not set (a 0.2.4 phone wrote it); resolved on read.
@immutable
final class PlanEntity {
  const PlanEntity(
    this.id,
    this.epochDay,
    this.kind,
    this.title,
    this.recipeId,
    this.servings,
    this.note,
    this.makesExtra,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
    this.course,
  });

  final String id;
  final int epochDay;
  final PlanKind kind;
  final String title;
  final String? recipeId;
  final int? servings;
  final String? note;
  final bool makesExtra;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;
  final MealSlot? course;

  @override
  bool operator ==(Object other) =>
      other is PlanEntity &&
      other.id == id &&
      other.epochDay == epochDay &&
      other.kind == kind &&
      other.title == title &&
      other.recipeId == recipeId &&
      other.servings == servings &&
      other.note == note &&
      other.makesExtra == makesExtra &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync &&
      other.course == course;

  @override
  int get hashCode => Object.hash(
      id, epochDay, kind, title, recipeId, servings, note, makesExtra, updatedAt, isDeleted, pendingSync, course);

  @override
  String toString() => 'PlanEntity(id=$id, epochDay=$epochDay, kind=$kind, title=$title, '
      'recipeId=${kotlinToString(recipeId)}, servings=${kotlinToString(servings)}, note=${kotlinToString(note)}, '
      'makesExtra=$makesExtra, updatedAt=$updatedAt, isDeleted=$isDeleted, pendingSync=$pendingSync, '
      'course=${kotlinToString(course)})';
}

/// Kotlin `GroceryEntity` (table `grocery`).
@immutable
final class GroceryEntity {
  const GroceryEntity(
    this.id,
    this.checked,
    this.sortOrder,
    this.json,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
  });

  final String id;
  final bool checked;
  final int sortOrder;

  /// Full GroceryItem as JSON.
  final String json;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;

  @override
  bool operator ==(Object other) =>
      other is GroceryEntity &&
      other.id == id &&
      other.checked == checked &&
      other.sortOrder == sortOrder &&
      other.json == json &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync;

  @override
  int get hashCode => Object.hash(id, checked, sortOrder, json, updatedAt, isDeleted, pendingSync);

  @override
  String toString() => 'GroceryEntity(id=$id, checked=$checked, sortOrder=$sortOrder, json=$json, '
      'updatedAt=$updatedAt, isDeleted=$isDeleted, pendingSync=$pendingSync)';
}

/// Kotlin `CookLogEntity` (table `cook_log`). [ownerUid]: null = made signed out, not claimed yet; "" = from an older
/// version and can't be told: never backed up (version 6).
@immutable
final class CookLogEntity {
  const CookLogEntity(
    this.id,
    this.recipeId,
    this.cookedAt,
    this.rating,
    this.note,
    this.photo, {
    this.photoRef,
    this.ownerUid,
  });

  final String id;
  final String recipeId;
  final int cookedAt;
  final int? rating;
  final String? note;
  final String? photo;

  /// Version 6 (0.2.12): where the backed-up copy of [photo] is (PhotoRefs), or null.
  final String? photoRef;
  final String? ownerUid;

  @override
  bool operator ==(Object other) =>
      other is CookLogEntity &&
      other.id == id &&
      other.recipeId == recipeId &&
      other.cookedAt == cookedAt &&
      other.rating == rating &&
      other.note == note &&
      other.photo == photo &&
      other.photoRef == photoRef &&
      other.ownerUid == ownerUid;

  @override
  int get hashCode => Object.hash(id, recipeId, cookedAt, rating, note, photo, photoRef, ownerUid);

  @override
  String toString() => 'CookLogEntity(id=$id, recipeId=$recipeId, cookedAt=$cookedAt, rating=${kotlinToString(rating)}, '
      'note=${kotlinToString(note)}, photo=${kotlinToString(photo)}, photoRef=${kotlinToString(photoRef)}, '
      'ownerUid=${kotlinToString(ownerUid)})';
}

/// Kotlin `PhotoNoteEntity` (table `photo_notes`, version 6). Never synced.
@immutable
final class PhotoNoteEntity {
  const PhotoNoteEntity(this.key, this.uid, this.kind, this.at);

  final String key;
  final String uid;
  final String kind;
  final int at;

  /// Replaced or removed at [at]: its object goes after the grace time, if nothing points at it then.
  static const String delete = 'DELETE';

  /// Its object was deleted (by this phone): a reference to it is not a backup.
  static const String gone = 'GONE';

  /// The file is not a picture that can be read.
  static const String unreadable = 'UNREADABLE';

  /// Storage is not set up or refuses: no calls at all until [at].
  static const String hold = 'HOLD';

  /// The account's cook docs were read at [at].
  static const String cooksRead = 'COOKS_READ';

  PhotoNoteEntity copyWith({String? key, String? uid, String? kind, int? at}) =>
      PhotoNoteEntity(key ?? this.key, uid ?? this.uid, kind ?? this.kind, at ?? this.at);

  @override
  bool operator ==(Object other) =>
      other is PhotoNoteEntity && other.key == key && other.uid == uid && other.kind == kind && other.at == at;

  @override
  int get hashCode => Object.hash(key, uid, kind, at);

  @override
  String toString() => 'PhotoNoteEntity(key=$key, uid=$uid, kind=$kind, at=$at)';
}

/// Kotlin `LastCooked`: when a recipe was last cooked on this phone.
@immutable
final class LastCooked {
  const LastCooked(this.recipeId, this.cookedAt);

  final String recipeId;
  final int cookedAt;

  @override
  bool operator ==(Object other) => other is LastCooked && other.recipeId == recipeId && other.cookedAt == cookedAt;

  @override
  int get hashCode => Object.hash(recipeId, cookedAt);

  @override
  String toString() => 'LastCooked(recipeId=$recipeId, cookedAt=$cookedAt)';
}

// ---------------------------------------------------------------------------------------------- M2Tables.kt

/// Kotlin `MealTrainEntity` (table `meal_trains`). [daysNeededMask]: bit 0 = Monday ... bit 6 = Sunday.
@immutable
final class MealTrainEntity {
  const MealTrainEntity(
    this.id,
    this.groupId,
    this.organizerUid,
    this.recipientName,
    this.address,
    this.dropoffWindow,
    this.householdSize,
    this.allergies,
    this.notes,
    this.startEpochDay,
    this.endEpochDay,
    this.daysNeededMask,
    this.giftCardOk,
    this.createdAt,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
    this.remoteId,
  });

  final String id;
  final String groupId;
  final String organizerUid;
  final String recipientName;
  final String? address;

  /// Free text, e.g. "5-6 pm, cooler on the porch".
  final String? dropoffWindow;
  final int? householdSize;
  final String? allergies;
  final String? notes;
  final int startEpochDay;
  final int endEpochDay;
  final int daysNeededMask;
  final bool giftCardOk;
  final int createdAt;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;
  final String? remoteId;

  @override
  bool operator ==(Object other) =>
      other is MealTrainEntity &&
      other.id == id &&
      other.groupId == groupId &&
      other.organizerUid == organizerUid &&
      other.recipientName == recipientName &&
      other.address == address &&
      other.dropoffWindow == dropoffWindow &&
      other.householdSize == householdSize &&
      other.allergies == allergies &&
      other.notes == notes &&
      other.startEpochDay == startEpochDay &&
      other.endEpochDay == endEpochDay &&
      other.daysNeededMask == daysNeededMask &&
      other.giftCardOk == giftCardOk &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync &&
      other.remoteId == remoteId;

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id, groupId, organizerUid, recipientName, address, dropoffWindow, householdSize, allergies, notes,
        startEpochDay, endEpochDay, daysNeededMask, giftCardOk, createdAt, updatedAt, isDeleted, pendingSync, remoteId,
      ]);

  @override
  String toString() => 'MealTrainEntity(id=$id, groupId=$groupId, organizerUid=$organizerUid, '
      'recipientName=$recipientName, address=${kotlinToString(address)}, dropoffWindow=${kotlinToString(dropoffWindow)}, '
      'householdSize=${kotlinToString(householdSize)}, allergies=${kotlinToString(allergies)}, '
      'notes=${kotlinToString(notes)}, startEpochDay=$startEpochDay, endEpochDay=$endEpochDay, '
      'daysNeededMask=$daysNeededMask, giftCardOk=$giftCardOk, createdAt=$createdAt, updatedAt=$updatedAt, '
      'isDeleted=$isDeleted, pendingSync=$pendingSync, remoteId=${kotlinToString(remoteId)})';
}

/// Kotlin `MealTrainSlotEntity` (table `meal_train_slots`). Unclaimed while [volunteerUid] is null.
@immutable
final class MealTrainSlotEntity {
  const MealTrainSlotEntity(
    this.id,
    this.trainId,
    this.epochDay,
    this.volunteerUid,
    this.volunteerName,
    this.dishTitle,
    this.recipeId,
    this.takeout,
    this.note,
    this.updatedAt, {
    this.isDeleted = false,
    this.pendingSync = true,
  });

  final String id;
  final String trainId;
  final int epochDay;
  final String? volunteerUid;
  final String? volunteerName;
  final String? dishTitle;
  final String? recipeId;
  final bool takeout;
  final String? note;
  final int updatedAt;
  final bool isDeleted;
  final bool pendingSync;

  @override
  bool operator ==(Object other) =>
      other is MealTrainSlotEntity &&
      other.id == id &&
      other.trainId == trainId &&
      other.epochDay == epochDay &&
      other.volunteerUid == volunteerUid &&
      other.volunteerName == volunteerName &&
      other.dishTitle == dishTitle &&
      other.recipeId == recipeId &&
      other.takeout == takeout &&
      other.note == note &&
      other.updatedAt == updatedAt &&
      other.isDeleted == isDeleted &&
      other.pendingSync == pendingSync;

  @override
  int get hashCode => Object.hash(id, trainId, epochDay, volunteerUid, volunteerName, dishTitle, recipeId, takeout, note,
      updatedAt, isDeleted, pendingSync);

  @override
  String toString() => 'MealTrainSlotEntity(id=$id, trainId=$trainId, epochDay=$epochDay, '
      'volunteerUid=${kotlinToString(volunteerUid)}, volunteerName=${kotlinToString(volunteerName)}, '
      'dishTitle=${kotlinToString(dishTitle)}, recipeId=${kotlinToString(recipeId)}, takeout=$takeout, '
      'note=${kotlinToString(note)}, updatedAt=$updatedAt, isDeleted=$isDeleted, pendingSync=$pendingSync)';
}

/// Kotlin `SyncOutboxEntity` (table `sync_outbox`, AUTOINCREMENT id). [id] 0 = not assigned yet: Room's @Insert binds
/// it as NULL so SQLite picks the next id, and [SyncOutboxDao.enqueue] does the same.
@immutable
final class SyncOutboxEntity {
  const SyncOutboxEntity({
    this.id = 0,
    required this.collection,
    required this.docId,
    required this.fieldsJson,
    required this.createdAt,
    this.attempts = 0,
    this.writerUid,
  });

  final int id;

  /// The Firestore collection path, e.g. "users/{uid}/recipes".
  final String collection;
  final String docId;

  /// The fields to merge (JSON object; `{"isDeleted":true}` for deletes).
  final String fieldsJson;
  final int createdAt;
  final int attempts;

  /// Version 3: the uid that queued this write; null = queued before version 3 or by a writer that doesn't tag.
  final String? writerUid;

  @override
  bool operator ==(Object other) =>
      other is SyncOutboxEntity &&
      other.id == id &&
      other.collection == collection &&
      other.docId == docId &&
      other.fieldsJson == fieldsJson &&
      other.createdAt == createdAt &&
      other.attempts == attempts &&
      other.writerUid == writerUid;

  @override
  int get hashCode => Object.hash(id, collection, docId, fieldsJson, createdAt, attempts, writerUid);

  @override
  String toString() => 'SyncOutboxEntity(id=$id, collection=$collection, docId=$docId, fieldsJson=$fieldsJson, '
      'createdAt=$createdAt, attempts=$attempts, writerUid=${kotlinToString(writerUid)})';
}

/// Kotlin `SyncOwnedEntity` (table `sync_owned`, version 3): which account a synced row came from or went to.
@immutable
final class SyncOwnedEntity {
  const SyncOwnedEntity(this.tableName, this.docId, this.uid);

  /// drift's row constructor: drift names the `tableName` column's Dart getter `tableName$` (`tableName` is taken
  /// by its table classes), so its rows are built through here.
  // ignore: non_constant_identifier_names
  const SyncOwnedEntity.fromRow(String tableName$, this.docId, this.uid) : tableName = tableName$;

  final String tableName;
  final String docId;
  final String uid;

  /// Kotlin `NEVER_SENT` (0.2.12): `<table>!` = made while that account was signed in but never reached its cloud.
  static const String neverSent = '!';

  @override
  bool operator ==(Object other) =>
      other is SyncOwnedEntity && other.tableName == tableName && other.docId == docId && other.uid == uid;

  @override
  int get hashCode => Object.hash(tableName, docId, uid);

  @override
  String toString() => 'SyncOwnedEntity(tableName=$tableName, docId=$docId, uid=$uid)';
}

/// Kotlin `OutboxDoc`.
@immutable
final class OutboxDoc {
  const OutboxDoc(this.collection, this.docId);

  final String collection;
  final String docId;

  @override
  bool operator ==(Object other) => other is OutboxDoc && other.collection == collection && other.docId == docId;

  @override
  int get hashCode => Object.hash(collection, docId);

  @override
  String toString() => 'OutboxDoc(collection=$collection, docId=$docId)';
}

/// Deep list equality for tests and repositories (Kotlin `List ==`).
bool sameList<T>(List<T> a, List<T> b) => const ListEquality<Object?>().equals(a, b);
