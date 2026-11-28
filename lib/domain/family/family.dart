// Family (Todd, 2026-11-27 15:45Z "Invite to family"): each person keeps their own account and recipe box; the family
// shares ONE meal plan, ONE grocery list and a meal wishes list, under families/{fid}/ on Firestore (the same per-field
// _ts / isDeleted format as personal sync). Flat on purpose: no roles, any member invites, edits and removes; anyone
// leaves. Membership changes only through the callables in Claude/firebase/functions/families.js.
//
// Data model for the web app: coquina_flutter/.claude/handover.md "Family data model for web".
import '../groups/groups.dart' show InviteCodes;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../parse/parsing.dart';

/// The Family switch. Parked until the rules and functions were deployed (Todd's typed OK, 2026-11-27 17:36Z); on since
/// 1.0.31. False hides every way in, and nothing family-related runs.
const bool kFamilyEnabled = true;

/// "One pack covers the family" (Todd on the card, 2026-11-27 15:47Z). The ONE switch for who makes a family sync;
/// the server's FAMILY_SYNC_POLICY in functions/families.js must say the same.
enum FamilySyncPolicy {
  /// The family's shared data syncs when ANY member has ever bought a pack or is on the family allowlist.
  anyMemberEntitled,

  /// Every family syncs.
  always,
}

abstract final class FamilySync {
  static const FamilySyncPolicy policy = FamilySyncPolicy.anyMemberEntitled;

  /// Does the family sync, given what the server last said ([serverEntitled] = families/{fid}.entitled)?
  static bool syncs(bool serverEntitled) => policy == FamilySyncPolicy.always || serverEntitled;
}

final class FamilyMember {
  const FamilyMember(this.uid, this.name, {this.photoUrl});

  final String uid;
  final String name;
  final String? photoUrl;

  @override
  bool operator ==(Object other) =>
      other is FamilyMember && other.uid == uid && other.name == name && other.photoUrl == photoUrl;

  @override
  int get hashCode => Object.hash(uid, name, photoUrl);
}

final class Family {
  const Family(this.id, this.name, this.members, {this.entitled = false, this.advancedOff = false});

  final String id;
  final String name;

  /// Sorted by name.
  final List<FamilyMember> members;

  /// families/{fid}.entitled, kept by the familyStatus callable.
  final bool entitled;

  /// Todd's change (1.0.39): families/{fid}.advancedOff, "for the whole family": advanced features are off in every
  /// member's app (any member may switch it). Older apps never read or write it.
  final bool advancedOff;

  bool get syncs => FamilySync.syncs(entitled);

  Family copyWith({String? name, List<FamilyMember>? members, bool? entitled, bool? advancedOff}) => Family(
      id, name ?? this.name, members ?? this.members,
      entitled: entitled ?? this.entitled, advancedOff: advancedOff ?? this.advancedOff);

  @override
  bool operator ==(Object other) =>
      other is Family &&
      other.id == id &&
      other.name == name &&
      other.entitled == entitled &&
      other.advancedOff == advancedOff &&
      _listEq(other.members, members);

  @override
  int get hashCode => Object.hash(id, name, entitled, advancedOff, Object.hashAll(members));

  static bool _listEq(List<FamilyMember> a, List<FamilyMember> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A fresh invite from the familyInvite callable.
final class FamilyInvite {
  const FamilyInvite(this.code, this.expiresAt, this.link);

  final String code;
  final int expiresAt;
  final String link;

  String shareText(String familyName) => 'Join our family "$familyName" on Coquina: one meal plan and one grocery list '
      'for all of us. Open $link on your phone, or enter the code ${InviteCodes.display(code)} in Coquina '
      '(Settings > Family). Get Coquina: ${InviteCodes.playUrl}';
}

/// Links that open a family invite: https://recipe-14bb2.web.app/family/CODE or coquina://family/CODE.
abstract final class FamilyLinks {
  /// Todd's change (1.0.33): what familyInvite hands out now; [oldLinkBase] links keep working.
  static const String linkBase = 'https://coquina.classical.coffee/family/';
  static const String oldLinkBase = 'https://recipe-14bb2.web.app/family/';
  static const String appLinkBase = 'coquina://family/';

  /// The code inside a family invite link, or null when [link] is not one.
  static String? codeFrom(String? link) {
    if (link == null) return null;
    final String t = link.trim();
    for (final String base in <String>[linkBase, oldLinkBase, appLinkBase]) {
      if (t.toLowerCase().startsWith(base)) {
        String rest = t.substring(base.length);
        for (final String stop in <String>['?', '#', '/']) {
          final int i = rest.indexOf(stop);
          if (i >= 0) rest = rest.substring(0, i);
        }
        return InviteCodes.normalize(rest);
      }
    }
    return null;
  }
}

/// A recipe as the family sees it: families/{fid}/recipes/{recipeId}, written when a plan entry or a wish uses one, so
/// members who don't have the recipe in their own box can open it, cook it, or save it to their box.
final class FamilyRecipe {
  const FamilyRecipe({
    required this.id,
    required this.title,
    this.ingredients = const <String>[],
    this.steps = const <String>[],
    this.photoUrl,
    this.servings,
    this.sourceUrl,
    this.prepMinutes,
    this.cookMinutes,
    this.totalMinutes,
    this.sharedBy,
    this.sharedAt = 0,
  });

  /// From the adder's own recipe. A photo goes along only when it is a web address (a phone's file can't be shared).
  factory FamilyRecipe.of(Recipe r, {required String sharedBy, required int at}) => FamilyRecipe(
        id: r.id,
        title: r.title,
        ingredients: <String>[for (final Ingredient i in r.ingredients) i.raw],
        steps: <String>[for (final Step s in r.steps) s.text],
        photoUrl: _webPhoto(r.photo),
        servings: r.servings,
        sourceUrl: r.sourceUrl,
        prepMinutes: r.prepMinutes,
        cookMinutes: r.cookMinutes,
        totalMinutes: r.totalMinutes,
        sharedBy: sharedBy,
        sharedAt: at,
      );

  final String id;
  final String title;
  final List<String> ingredients;
  final List<String> steps;
  final String? photoUrl;
  final int? servings;
  final String? sourceUrl;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;
  final String? sharedBy;
  final int sharedAt;

  static String? _webPhoto(String? photo) =>
      photo != null && (photo.startsWith('https://') || photo.startsWith('http://')) ? photo : null;

  /// The Firestore doc (absent fields left out).
  Map<String, Object?> toDoc() => <String, Object?>{
        'id': id,
        'title': title,
        'ingredients': ingredients,
        'steps': steps,
        if (photoUrl != null) 'photoUrl': photoUrl,
        if (servings != null) 'servings': servings,
        if (sourceUrl != null) 'sourceUrl': sourceUrl,
        if (prepMinutes != null) 'prepMinutes': prepMinutes,
        if (cookMinutes != null) 'cookMinutes': cookMinutes,
        if (totalMinutes != null) 'totalMinutes': totalMinutes,
        if (sharedBy != null) 'sharedBy': sharedBy,
        'sharedAt': sharedAt,
      };

  /// Null when it is not a usable snapshot.
  static FamilyRecipe? fromDoc(String id, Map<String, Object?> d) {
    final Object? title = d['title'];
    if (title is! String || title.kotlinIsBlank) return null;
    List<String> strings(Object? v) => v is List ? <String>[for (final Object? e in v) if (e is String) e] : const <String>[];
    int? n(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    return FamilyRecipe(
      id: id,
      title: title,
      ingredients: strings(d['ingredients']),
      steps: strings(d['steps']),
      photoUrl: s(d['photoUrl']),
      servings: n(d['servings']),
      sourceUrl: s(d['sourceUrl']),
      prepMinutes: n(d['prepMinutes']),
      cookMinutes: n(d['cookMinutes']),
      totalMinutes: n(d['totalMinutes']),
      sharedBy: s(d['sharedBy']),
      sharedAt: n(d['sharedAt']) ?? 0,
    );
  }

  /// A recipe to show or cook (id kept, so the plan entry still points at it). "Save to my box" gives it a new id.
  Recipe toRecipe() => Recipe(
        id,
        title,
        photo: photoUrl,
        servings: servings,
        sourceUrl: sourceUrl,
        prepMinutes: prepMinutes,
        cookMinutes: cookMinutes,
        totalMinutes: totalMinutes,
        ingredients: <Ingredient>[for (final String t in ingredients) IngredientParser.parse(t)],
        steps: <Step>[for (final String t in steps) Step(t)],
      );
}

/// "Sounds good": families/{fid}/mealWishes/{id}. [plannedFor] is the epoch day it was put on (null = still a wish).
final class MealWish {
  const MealWish({
    required this.id,
    required this.recipeId,
    required this.title,
    required this.wishedBy,
    this.wishedByName = '',
    this.wishedAt = 0,
    this.plannedFor,
    this.planEntryId,
  });

  final String id;
  final String recipeId;
  final String title;
  final String wishedBy;
  final String wishedByName;
  final int wishedAt;
  final int? plannedFor;
  final String? planEntryId;

  bool get planned => plannedFor != null;

  /// Every field (the per-field _ts and isDeleted are added by the remote).
  Map<String, Object?> fields() => <String, Object?>{
        'id': id,
        'recipeId': recipeId,
        'title': title,
        'wishedBy': wishedBy,
        'wishedByName': wishedByName,
        'wishedAt': wishedAt,
        'plannedFor': plannedFor,
        'planEntryId': planEntryId,
      };

  static MealWish? fromDoc(String id, Map<String, Object?> d) {
    if (d['isDeleted'] == true) return null;
    final Object? recipeId = d['recipeId'];
    final Object? title = d['title'];
    final Object? by = d['wishedBy'];
    if (recipeId is! String || title is! String || by is! String) return null;
    int? n(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
    final Object? entry = d['planEntryId'];
    final Object? name = d['wishedByName'];
    return MealWish(
      id: id,
      recipeId: recipeId,
      title: title,
      wishedBy: by,
      wishedByName: name is String ? name : '',
      wishedAt: n(d['wishedAt']) ?? 0,
      plannedFor: n(d['plannedFor']),
      planEntryId: entry is String ? entry : null,
    );
  }
}

/// Errors from the family callables, with the wording to show.
final class FamilyException implements Exception {
  const FamilyException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Firestore + the callables (FirestoreFamilyRemote), or FakeFamilyRemote in tests.
/// Todd's change (1.0.41, family switcher): one of the families a person is in, for the picker.
final class FamilyChoice {
  const FamilyChoice(this.id, this.name);

  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is FamilyChoice && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'FamilyChoice($id, $name)';
}

abstract interface class FamilyRemote {
  /// [uid]'s family (null = in none), called again on every change. Close to stop.
  AutoCloseable listenFamily(String uid, void Function(Family?) onFamily, void Function(Exception) onError);

  /// The family's recipe snapshots, by recipe id.
  AutoCloseable listenRecipes(String familyId, void Function(Map<String, FamilyRecipe>) onRecipes);

  /// The family's wishes (deleted ones left out), newest first.
  AutoCloseable listenWishes(String familyId, void Function(List<MealWish>) onWishes);

  Future<String> create(String name);
  Future<FamilyInvite> invite();

  /// Returns the family's name.
  Future<String> join(String code);

  /// [uid] null = leave yourself. Todd's change (1.0.41): [familyId] = which family (default the current one).
  Future<void> leave({String? uid, String? familyId});

  /// Todd's change (1.0.41): every family [uid] is in (familyMembers/{uid}.familyIds), with names, on every change.
  AutoCloseable listenChoices(String uid, void Function(List<FamilyChoice>) onChoices);

  /// Todd's change (1.0.41): which family is current on this account (null = "Just me"). Only the caller's own record
  /// changes, so only their own phones follow.
  Future<void> switchTo(String? familyId);

  /// Recomputes and returns whether the family syncs (families/{fid}.entitled).
  Future<bool> refreshEntitlement();

  Future<void> rename(String familyId, String name);

  /// Todd's change (1.0.39): the family-wide Advanced features switch (families/{fid}.advancedOff).
  Future<void> setAdvancedOff(String familyId, bool off);
  Future<void> putRecipe(String familyId, FamilyRecipe recipe);

  /// Writes the changed wish fields with their per-field stamps ([deleted] = soft delete).
  Future<void> putWish(String familyId, MealWish wish, {bool deleted = false});
}
