// Port of domain/CloudContracts.kt: milestone-2 contracts (sign-in, sync, server AI, Plus entitlement, Play Billing).
// Pure Dart. Real implementations come later; fakes (fakes/) keep tests and the signed-out, offline app working.
// Full notes, owners and file paths: Claude/android/docs/m2-contracts.md.
//
// Mapping: Kotlin interfaces -> abstract classes (`abstract mixin class` where Kotlin has default members, so an
// implementation can `extends` or `with` it and keep them), `suspend fun` -> `Future`, `StateFlow` -> the compat
// [StateFlow], `java.time.LocalDate` -> the compat [LocalDate]. A nested type of a sealed interface is named
// Outer + Inner (`AuthResult.Success` -> [AuthResultSuccess]); data objects have const constructors, compare by type
// and print their simple name as Kotlin does. Companion constants are lowerCamelCase
// (`AuthService.NOT_CONFIGURED_MESSAGE` -> [AuthService.notConfiguredMessage], `Entitlement.NONE` ->
// [Entitlement.none], `BillingGateway.PLUS_PRODUCT_ID` -> [BillingGateway.plusProductId]).
import 'package:meta/meta.dart';

import 'kotlin_compat.dart';

/// Opaque handle to whatever the platform needs to show system UI (Credential Manager sheet, Play purchase sheet).
/// Domain code never looks inside.
abstract interface class UiHost {}

// ---------------------------------------------------------------------------------------------- Auth

@immutable
final class AuthUser {
  const AuthUser(this.uid, this.email, this.displayName, this.photoUrl);

  final String uid;
  final String? email;
  final String? displayName;
  final String? photoUrl;

  AuthUser copyWith({String? uid, Object? email = unset, Object? displayName = unset, Object? photoUrl = unset}) =>
      AuthUser(
        uid ?? this.uid,
        copyArg<String?>(email, this.email),
        copyArg<String?>(displayName, this.displayName),
        copyArg<String?>(photoUrl, this.photoUrl),
      );

  @override
  bool operator ==(Object other) =>
      other is AuthUser &&
      other.uid == uid &&
      other.email == email &&
      other.displayName == displayName &&
      other.photoUrl == photoUrl;

  @override
  int get hashCode => Object.hash(uid, email, displayName, photoUrl);

  @override
  String toString() => 'AuthUser(uid=$uid, email=$email, displayName=$displayName, photoUrl=$photoUrl)';
}

sealed class AuthResult {
  const AuthResult();
}

@immutable
final class AuthResultSuccess extends AuthResult {
  const AuthResultSuccess(this.user);

  final AuthUser user;

  AuthResultSuccess copyWith({AuthUser? user}) => AuthResultSuccess(user ?? this.user);

  @override
  bool operator ==(Object other) => other is AuthResultSuccess && other.user == user;

  @override
  int get hashCode => user.hashCode;

  @override
  String toString() => 'Success(user=$user)';
}

/// The person closed the sheet. Say nothing.
@immutable
final class AuthResultCancelled extends AuthResult {
  const AuthResultCancelled();

  @override
  bool operator ==(Object other) => other is AuthResultCancelled;

  @override
  int get hashCode => 0x43616E;

  @override
  String toString() => 'Cancelled';
}

/// No web client id yet (local.properties coquina.webClientId) or no Firebase: "Google sign-in is being set up".
@immutable
final class AuthResultNotConfigured extends AuthResult {
  const AuthResultNotConfigured({this.message = AuthService.notConfiguredMessage});

  final String message;

  AuthResultNotConfigured copyWith({String? message}) => AuthResultNotConfigured(message: message ?? this.message);

  @override
  bool operator ==(Object other) => other is AuthResultNotConfigured && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'NotConfigured(message=$message)';
}

/// Plain-English message, safe to show. Never contains a token.
@immutable
final class AuthResultError extends AuthResult {
  const AuthResultError(this.message);

  final String message;

  AuthResultError copyWith({String? message}) => AuthResultError(message ?? this.message);

  @override
  bool operator ==(Object other) => other is AuthResultError && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Error(message=$message)';
}

/// Signing in is optional: every milestone-1 feature works with [signedInUser] == null.
abstract mixin class AuthService {
  /// Kotlin `AuthService.NOT_CONFIGURED_MESSAGE`.
  static const String notConfiguredMessage = 'Google sign-in is being set up. Everything else works without an account.';

  static final StateFlow<String?> _noProblem = MutableStateFlow<String?>(null).asStateFlow();

  StateFlow<AuthUser?> get signedInUser;

  /// Kept from milestone 1 (Library avatar). Snapshot, not reactive: listen to [signedInUser] in new code.
  String? get signedInUserName {
    final AuthUser? user = signedInUser.value;
    return user == null ? null : (user.displayName ?? user.email);
  }

  /// True when Google sign-in can actually be attempted (web client id present and Firebase available).
  bool get googleSignInAvailable;

  /// Shows the Credential Manager Google sheet from [host], then signs in to Firebase with the id token.
  Future<AuthResult> signInWithGoogle(UiHost host);

  /// Signs in with a Google id token obtained elsewhere (emulator tests pass a fake unsigned token).
  Future<AuthResult> signInWithGoogleIdToken(String idToken);

  /// Phase 7 (iPhone): shown while Sign in with Apple is not ready in this build (no Firebase, or the Apple provider
  /// is not enabled in the Firebase console yet).
  static const String appleNotConfiguredMessage =
      'Sign in with Apple is being set up. Everything else works without an account.';

  /// Phase 7 (iPhone): true when "Continue with Apple" should be offered (iOS builds with Firebase). Apple requires it
  /// beside Google sign-in on iOS. Default false: Android, tests and fakes never show the button.
  bool get appleSignInAvailable => false;

  /// Phase 7 (iPhone): Sign in with Apple (the system sheet), then Firebase Auth with the Apple credential. Never
  /// throws to the UI. Default: not set up.
  Future<AuthResult> signInWithApple(UiHost host) async =>
      const AuthResultNotConfigured(message: appleNotConfiguredMessage);

  /// Todd's change (1.0.23): "Reviewer sign-in" for app store reviewers. Firebase email + password sign-in only (no
  /// sign-up, no password reset). Never throws to the UI; errors are the fixed [EmailSignInMessages]. Default: not set
  /// up (fakes and builds without Firebase).
  Future<AuthResult> signInWithEmailAndPassword(String email, String password) async =>
      const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp);

  Future<void> signOut();

  /// Short, sanitised text of the last sign-in failure (Credential Manager or Firebase), or null after a success /
  /// when nothing has failed. Shown as a small muted line under "Continue with Google" so it can be screenshotted.
  /// Never contains a token or an email address. Default: always null (one shared flow, as in Kotlin).
  StateFlow<String?> get lastSignInProblem => _noProblem;
}

/// Todd's change (1.0.23): the fixed messages "Reviewer sign-in" shows. Never the raw error, the email or the password.
abstract final class EmailSignInMessages {
  static const String noMatch = "That email and password don't match.";
  static const String badEmail = 'Check the email address.';
  static const String tooManyTries = 'Too many tries. Wait a minute and try again.';
  static const String offline = "No connection. Try again when you're online.";
  static const String disabled = 'This account is turned off.';
  static const String generic = "Sign-in didn't work. Try again in a moment.";
  static const String notSetUp = "Reviewer sign-in isn't set up in this version of the app.";
}

// ---------------------------------------------------------------------------------------------- Sync

sealed class SyncStatus {
  const SyncStatus();
}

/// Nobody signed in: Room is the whole truth, nothing to sync.
@immutable
final class SyncStatusSignedOut extends SyncStatus {
  const SyncStatusSignedOut();

  @override
  bool operator ==(Object other) => other is SyncStatusSignedOut;

  @override
  int get hashCode => 0x53674F;

  @override
  String toString() => 'SignedOut';
}

@immutable
final class SyncStatusIdle extends SyncStatus {
  const SyncStatusIdle();

  @override
  bool operator ==(Object other) => other is SyncStatusIdle;

  @override
  int get hashCode => 0x49646C;

  @override
  String toString() => 'Idle';
}

/// [count] local changes waiting in the outbox.
@immutable
final class SyncStatusPending extends SyncStatus {
  const SyncStatusPending(this.count);

  final int count;

  SyncStatusPending copyWith({int? count}) => SyncStatusPending(count ?? this.count);

  @override
  bool operator ==(Object other) => other is SyncStatusPending && other.count == count;

  @override
  int get hashCode => count.hashCode;

  @override
  String toString() => 'Pending(count=$count)';
}

@immutable
final class SyncStatusSyncing extends SyncStatus {
  const SyncStatusSyncing();

  @override
  bool operator ==(Object other) => other is SyncStatusSyncing;

  @override
  int get hashCode => 0x53796E;

  @override
  String toString() => 'Syncing';
}

@immutable
final class SyncStatusOffline extends SyncStatus {
  const SyncStatusOffline();

  @override
  bool operator ==(Object other) => other is SyncStatusOffline;

  @override
  int get hashCode => 0x4F666C;

  @override
  String toString() => 'Offline';
}

@immutable
final class SyncStatusError extends SyncStatus {
  const SyncStatusError(this.message);

  final String message;

  SyncStatusError copyWith({String? message}) => SyncStatusError(message ?? this.message);

  @override
  bool operator ==(Object other) => other is SyncStatusError && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Error(message=$message)';
}

abstract class SyncService {
  StateFlow<SyncStatus> get status;

  /// Push the outbox and pull remote changes once. True when everything got through (or there was nothing to do).
  Future<bool> syncNow();

  /// Begin listening (called when a user signs in, or at app start if one already is). Idempotent.
  void start();

  /// Stop listening (sign-out, or tests). Idempotent.
  void stop();
}

// ---------------------------------------------------------------------------------------------- AI

/// What the server-side AI is asked to do. The Functions agent maps each to a callable.
enum AiKind {
  cleanUp('CLEAN_UP'),
  simplify('SIMPLIFY'),
  suggestTags('SUGGEST_TAGS'),
  substitute('SUBSTITUTE'),
  fillWeek('FILL_WEEK'),
  mealTrainIdeas('MEAL_TRAIN_IDEAS'),
  ask('ASK'),
  organize('ORGANIZE'),
  tidy('TIDY'),

  /// Todd's change (1.0.10): read photos of a handwritten card or a cookbook page (counts as 2 uses on the server).
  scan('SCAN'),

  /// Todd's change (1.0.11): work out an unknown import file format once, as a mapping the phone keeps.
  learnFormat('LEARN_FORMAT'),

  /// Todd's change (1.0.21): "Adapt to my preferences": swaps per the cook's wishes, saved as a new copy (1 use).
  adapt('ADAPT'),

  /// Todd's change (1.0.22): Save of a "partly" Adapt answer: pays 1 use on the server, no model call.
  adaptSave('ADAPT_SAVE'),

  /// Todd's change (1.0.38): batch Clean up, up to 6 recipes per call (1 use per recipe it changed). Last, so the
  /// older kinds keep their places.
  tidyBatch('TIDY_BATCH');

  const AiKind(this.wire);

  /// The Kotlin enum name (`kind.name`).
  final String wire;

  static AiKind? fromWire(String wire) {
    for (final AiKind k in values) {
      if (k.wire == wire) return k;
    }
    return null;
  }

  @override
  String toString() => wire;
}

@immutable
final class AiQuota {
  const AiQuota(this.used, this.limit, this.resetsOn, this.plus,
      {this.plusSource, this.usedToday, this.dailyLimit, this.balance});

  final int used;
  final int limit;
  final LocalDate? resetsOn;
  final bool plus;

  /// Why the server counts this person as Plus (getQuota's `source`): FAMILY = on the family allowlist, PLAY = a
  /// verified Play subscription. Null when the server didn't say (or [plus] is false).
  final EntitlementSource? plusSource;

  /// getQuota's soft daily cap (UTC day): helps used today and today's cap. Null when the server didn't say.
  final int? usedToday;
  final int? dailyLimit;

  /// 1.0.13 (Phase 8 billing): the person's advanced feature actions (bought packs; the server's ledger). Null = a
  /// server from before the ledger (then [used]/[limit] are the old monthly allowance).
  final int? balance;

  /// The server keeps an action ledger (getQuota sent `balance`).
  bool get ledger => balance != null;

  /// On the family allowlist (unlimited; never spends actions).
  bool get family => plus && plusSource == EntitlementSource.family;

  /// `(limit - used).coerceAtLeast(0)` in 32-bit Int arithmetic, as Kotlin does it.
  int get remaining => toInt32(limit - used).coerceAtLeast(0);

  /// Helps left today, or null when the daily numbers are unknown.
  int? get remainingToday =>
      (usedToday != null && dailyLimit != null) ? toInt32(dailyLimit! - usedToday!).coerceAtLeast(0) : null;

  AiQuota copyWith({
    int? used,
    int? limit,
    Object? resetsOn = unset,
    bool? plus,
    Object? plusSource = unset,
    Object? usedToday = unset,
    Object? dailyLimit = unset,
    Object? balance = unset,
  }) =>
      AiQuota(
        used ?? this.used,
        limit ?? this.limit,
        copyArg<LocalDate?>(resetsOn, this.resetsOn),
        plus ?? this.plus,
        plusSource: copyArg<EntitlementSource?>(plusSource, this.plusSource),
        usedToday: copyArg<int?>(usedToday, this.usedToday),
        dailyLimit: copyArg<int?>(dailyLimit, this.dailyLimit),
        balance: copyArg<int?>(balance, this.balance),
      );

  @override
  bool operator ==(Object other) =>
      other is AiQuota &&
      other.used == used &&
      other.limit == limit &&
      other.resetsOn == resetsOn &&
      other.plus == plus &&
      other.plusSource == plusSource &&
      other.usedToday == usedToday &&
      other.dailyLimit == dailyLimit &&
      other.balance == balance;

  @override
  int get hashCode => Object.hash(used, limit, resetsOn, plus, plusSource, usedToday, dailyLimit, balance);

  @override
  String toString() => 'AiQuota(used=$used, limit=$limit, resetsOn=$resetsOn, plus=$plus, plusSource=$plusSource, '
      'usedToday=$usedToday, dailyLimit=$dailyLimit${balance == null ? '' : ', balance=$balance'})';
}

sealed class AiResult {
  const AiResult();
}

/// [text] is the model's answer (often JSON for structured kinds); [remaining] asks left this period, if known.
@immutable
final class AiResultOk extends AiResult {
  const AiResultOk(this.text, this.remaining, {this.counted = true, this.givenBack = 0});

  final String text;
  final int? remaining;

  /// 1.0.36: false when the server gave the use back (`counted: false`: a Clean up that changed nothing, a "partly"
  /// Adapt, a Go further pass that couldn't go further). Older servers never say, so it reads as counted.
  final bool counted;

  /// 1.0.38: a batch Clean up (`tidybatch`) costs one use per recipe; the server gives back the recipes it left
  /// unchanged and says how many here (`givenBack`). 0 for every other kind.
  final int givenBack;

  AiResultOk copyWith({String? text, Object? remaining = unset, bool? counted, int? givenBack}) =>
      AiResultOk(text ?? this.text, copyArg<int?>(remaining, this.remaining),
          counted: counted ?? this.counted, givenBack: givenBack ?? this.givenBack);

  @override
  bool operator ==(Object other) =>
      other is AiResultOk && other.text == text && other.remaining == remaining && other.counted == counted &&
      other.givenBack == givenBack;

  @override
  int get hashCode => Object.hash(text, remaining);

  @override
  String toString() => 'Ok(text=$text, remaining=$remaining)';
}

@immutable
final class AiResultLimitReached extends AiResult {
  const AiResultLimitReached(this.message, this.resetsOn, {this.outOfActions = false});

  final String message;
  final LocalDate? resetsOn;

  /// 1.0.13: the server's `balance` refusal: no advanced feature actions left (buy a pack; see the demo).
  final bool outOfActions;

  AiResultLimitReached copyWith({String? message, Object? resetsOn = unset}) =>
      AiResultLimitReached(message ?? this.message, copyArg<LocalDate?>(resetsOn, this.resetsOn),
          outOfActions: outOfActions);

  @override
  bool operator ==(Object other) =>
      other is AiResultLimitReached &&
      other.message == message &&
      other.resetsOn == resetsOn &&
      other.outOfActions == outOfActions;

  @override
  int get hashCode => Object.hash(message, resetsOn, outOfActions);

  @override
  String toString() => 'LimitReached(message=$message, resetsOn=$resetsOn)';
}

@immutable
final class AiResultError extends AiResult {
  const AiResultError(this.message, {this.reason, this.detail});

  final String message;

  /// Todd's change (1.0.22): the server's `reason` for a refusal it answered with ok:false (e.g. 'notAdaptable',
  /// 'consent', 'expired'), and its one-line `why` for 'notAdaptable'. Null for everything else.
  final String? reason;
  final String? detail;

  AiResultError copyWith({String? message}) => AiResultError(message ?? this.message, reason: reason, detail: detail);

  @override
  bool operator ==(Object other) =>
      other is AiResultError && other.message == message && other.reason == reason && other.detail == detail;

  @override
  int get hashCode => Object.hash(message, reason, detail);

  @override
  String toString() => 'Error(message=$message)';
}

/// Server AI (Cloud Functions callables, counted per user). Offline/signed-out callers fall back to RecipeAi.
abstract class AiGateway {
  /// [payload] is the kind-specific JSON request body.
  Future<AiResult> ask(AiKind kind, String payload);

  /// Current quota, or null when unknown (signed out / offline).
  Future<AiQuota?> remaining();
}

// ---------------------------------------------------------------------------------------------- Plus

enum EntitlementSource {
  none('NONE'),
  play('PLAY'),
  family('FAMILY');

  const EntitlementSource(this.wire);

  /// The Kotlin enum name (Kotlin reads stored values with `EntitlementSource.valueOf`).
  final String wire;

  static EntitlementSource? fromWire(String wire) {
    for (final EntitlementSource s in values) {
      if (s.wire == wire) return s;
    }
    return null;
  }

  @override
  String toString() => wire;
}

@immutable
final class Entitlement {
  const Entitlement({this.source = EntitlementSource.none, this.expiresAt});

  /// Kotlin `Entitlement.NONE`.
  static const Entitlement none = Entitlement();

  final EntitlementSource source;

  /// Epoch millis, when known.
  final int? expiresAt;

  bool get active => source != EntitlementSource.none;

  Entitlement copyWith({EntitlementSource? source, Object? expiresAt = unset}) =>
      Entitlement(source: source ?? this.source, expiresAt: copyArg<int?>(expiresAt, this.expiresAt));

  @override
  bool operator ==(Object other) => other is Entitlement && other.source == source && other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(source, expiresAt);

  @override
  String toString() => 'Entitlement(source=$source, expiresAt=$expiresAt)';
}

/// Is this person on Coquina Plus, through their own Play subscription or a family member's?
abstract class EntitlementService {
  StateFlow<Entitlement> get plus;

  /// Re-read from Play / the server.
  Future<void> refresh();
}

@immutable
final class PlusOffer {
  const PlusOffer(this.productId, this.priceText, this.billingPeriod);

  final String productId;

  /// Localised, e.g. "$2.99".
  final String priceText;

  /// ISO-8601 period, e.g. "P1M".
  final String billingPeriod;

  PlusOffer copyWith({String? productId, String? priceText, String? billingPeriod}) =>
      PlusOffer(productId ?? this.productId, priceText ?? this.priceText, billingPeriod ?? this.billingPeriod);

  @override
  bool operator ==(Object other) =>
      other is PlusOffer && other.productId == productId && other.priceText == priceText && other.billingPeriod == billingPeriod;

  @override
  int get hashCode => Object.hash(productId, priceText, billingPeriod);

  @override
  String toString() => 'PlusOffer(productId=$productId, priceText=$priceText, billingPeriod=$billingPeriod)';
}

@immutable
final class PlaySubscription {
  const PlaySubscription(this.productId, this.purchaseToken, this.autoRenewing, this.acknowledged);

  final String productId;

  /// Never logged or shown; server verifies it. (Kotlin's data-class toString prints it all the same, and so does
  /// this one.)
  final String purchaseToken;
  final bool autoRenewing;
  final bool acknowledged;

  PlaySubscription copyWith({String? productId, String? purchaseToken, bool? autoRenewing, bool? acknowledged}) =>
      PlaySubscription(
        productId ?? this.productId,
        purchaseToken ?? this.purchaseToken,
        autoRenewing ?? this.autoRenewing,
        acknowledged ?? this.acknowledged,
      );

  @override
  bool operator ==(Object other) =>
      other is PlaySubscription &&
      other.productId == productId &&
      other.purchaseToken == purchaseToken &&
      other.autoRenewing == autoRenewing &&
      other.acknowledged == acknowledged;

  @override
  int get hashCode => Object.hash(productId, purchaseToken, autoRenewing, acknowledged);

  @override
  String toString() => 'PlaySubscription(productId=$productId, purchaseToken=$purchaseToken, '
      'autoRenewing=$autoRenewing, acknowledged=$acknowledged)';
}

sealed class PurchaseResult {
  const PurchaseResult();
}

@immutable
final class PurchaseResultPurchased extends PurchaseResult {
  const PurchaseResultPurchased(this.subscription);

  final PlaySubscription subscription;

  PurchaseResultPurchased copyWith({PlaySubscription? subscription}) =>
      PurchaseResultPurchased(subscription ?? this.subscription);

  @override
  bool operator ==(Object other) => other is PurchaseResultPurchased && other.subscription == subscription;

  @override
  int get hashCode => subscription.hashCode;

  @override
  String toString() => 'Purchased(subscription=$subscription)';
}

@immutable
final class PurchaseResultCancelled extends PurchaseResult {
  const PurchaseResultCancelled();

  @override
  bool operator ==(Object other) => other is PurchaseResultCancelled;

  @override
  int get hashCode => 0x50436E;

  @override
  String toString() => 'Cancelled';
}

@immutable
final class PurchaseResultAlreadyOwned extends PurchaseResult {
  const PurchaseResultAlreadyOwned();

  @override
  bool operator ==(Object other) => other is PurchaseResultAlreadyOwned;

  @override
  int get hashCode => 0x50416F;

  @override
  String toString() => 'AlreadyOwned';
}

/// Billing not available (no Play Store, not signed in to Play, product not set up yet).
@immutable
final class PurchaseResultUnavailable extends PurchaseResult {
  const PurchaseResultUnavailable(this.message);

  final String message;

  PurchaseResultUnavailable copyWith({String? message}) => PurchaseResultUnavailable(message ?? this.message);

  @override
  bool operator ==(Object other) => other is PurchaseResultUnavailable && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Unavailable(message=$message)';
}

@immutable
final class PurchaseResultError extends PurchaseResult {
  const PurchaseResultError(this.message);

  final String message;

  PurchaseResultError copyWith({String? message}) => PurchaseResultError(message ?? this.message);

  @override
  bool operator ==(Object other) => other is PurchaseResultError && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Error(message=$message)';
}

/// What Google Play said about the Plus product.
sealed class OfferCheck {
  const OfferCheck();
}

@immutable
final class OfferCheckOnSale extends OfferCheck {
  const OfferCheckOnSale(this.offer);

  final PlusOffer offer;

  OfferCheckOnSale copyWith({PlusOffer? offer}) => OfferCheckOnSale(offer ?? this.offer);

  @override
  bool operator ==(Object other) => other is OfferCheckOnSale && other.offer == offer;

  @override
  int get hashCode => offer.hashCode;

  @override
  String toString() => 'OnSale(offer=$offer)';
}

/// Play answered: the product isn't set up / active in Play Console.
@immutable
final class OfferCheckNotOnSale extends OfferCheck {
  const OfferCheckNotOnSale();

  @override
  bool operator ==(Object other) => other is OfferCheckNotOnSale;

  @override
  int get hashCode => 0x4E6F53;

  @override
  String toString() => 'NotOnSale';
}

/// Play couldn't be asked (offline, service error, no billing on this phone). [message] is safe to show.
@immutable
final class OfferCheckUnreachable extends OfferCheck {
  const OfferCheckUnreachable(this.message);

  final String message;

  OfferCheckUnreachable copyWith({String? message}) => OfferCheckUnreachable(message ?? this.message);

  @override
  bool operator ==(Object other) => other is OfferCheckUnreachable && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Unreachable(message=$message)';
}

abstract mixin class BillingGateway {
  /// Kotlin `BillingGateway.PLUS_PRODUCT_ID`.
  static const String plusProductId = 'coquina_plus';

  /// The current active "coquina_plus" subscription on this device's Play account, or null.
  StateFlow<PlaySubscription?> get activeSubscription;

  /// Price for the Plus screen, or null when Play is unavailable / the product isn't published.
  Future<PlusOffer?> plusOffer();

  /// Like [plusOffer] but tells "not on sale yet" (Play answered, no product) from "couldn't reach Google Play"
  /// (offline, Play error), so the Plus screen can offer a retry. Default: null offer = not on sale.
  Future<OfferCheck> checkOffer() async {
    final PlusOffer? offer = await plusOffer();
    return offer != null ? OfferCheckOnSale(offer) : const OfferCheckNotOnSale();
  }

  /// Shows the Play purchase sheet from [host].
  Future<PurchaseResult> launchPurchase(UiHost host);

  /// Re-query purchases (app start, return from Play).
  Future<void> refresh();
}

// ---------------------------------------------------------------------------------------------- Grocery store

/// Where the person shops; picked in first run, changeable in Account. Default [kroger]. Stored by its Kotlin name
/// ([wire]; Kotlin reads it back with `valueOf`).
enum GroceryStorePreference {
  kroger('KROGER', 'Kroger'),
  meijer('MEIJER', 'Meijer'),
  instacart('INSTACART', 'Instacart');

  const GroceryStorePreference(this.wire, this.label);

  /// The Kotlin enum name.
  final String wire;
  final String label;

  static GroceryStorePreference? fromWire(String wire) {
    for (final GroceryStorePreference p in values) {
      if (p.wire == wire) return p;
    }
    return null;
  }

  @override
  String toString() => wire;
}
