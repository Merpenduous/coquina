// The pure half of core/billing/PlayBillingGateway.kt: what Play Billing's response codes mean to the Plus screen.
// The real Google Play Billing client is Phase 8 (pricing first); until then the app uses the BillingGateway interface
// with FakeBillingGateway (Play unavailable: no product, a purchase answers Unavailable), exactly as a Kotlin build
// whose product was never set up in Play Console behaves.
import '../../domain/cloud_contracts.dart';

/// com.android.billingclient.api.BillingClient.BillingResponseCode (Play Billing Library 8).
abstract final class BillingResponseCode {
  static const int serviceTimeout = -3;
  static const int featureNotSupported = -2;
  static const int serviceDisconnected = -1;
  static const int ok = 0;
  static const int userCanceled = 1;
  static const int serviceUnavailable = 2;
  static const int billingUnavailable = 3;
  static const int itemUnavailable = 4;
  static const int developerError = 5;
  static const int error = 6;
  static const int itemAlreadyOwned = 7;
  static const int itemNotOwned = 8;
  static const int networkError = 12;
}

abstract final class PlayBillingGateway {
  static const String basePlanId = 'monthly';
  static const String notOnSale = "Plus isn't on sale yet.";
  static const String notAvailable = "Google Play billing isn't available on this phone.";
  static const String _genericError = "Google Play couldn't finish the purchase. Nothing was charged.";
  static const String cantReachPlay = "Couldn't reach Google Play. Check your connection and try again.";

  /// What a product-details answer means. Null = found (on sale). OK with no product = not set up in Play Console
  /// ("not on sale yet"); ITEM_UNAVAILABLE says the same. No billing on this phone is its own message; every other code
  /// is "couldn't reach Google Play".
  static OfferCheck? offerCheckFor(int responseCode, {required bool productFound}) => switch (responseCode) {
        BillingResponseCode.ok => productFound ? null : const OfferCheckNotOnSale(),
        BillingResponseCode.itemUnavailable => const OfferCheckNotOnSale(),
        BillingResponseCode.billingUnavailable || BillingResponseCode.featureNotSupported =>
          const OfferCheckUnreachable(notAvailable),
        _ => const OfferCheckUnreachable(cantReachPlay),
      };

  /// Maps a non-OK Play response (launch or update) to what the Plus screen shows.
  static PurchaseResult launchFailure(int code) => switch (code) {
        BillingResponseCode.userCanceled => const PurchaseResultCancelled(),
        BillingResponseCode.itemAlreadyOwned => const PurchaseResultAlreadyOwned(),
        BillingResponseCode.itemUnavailable => const PurchaseResultUnavailable(notOnSale),
        BillingResponseCode.billingUnavailable || BillingResponseCode.featureNotSupported =>
          const PurchaseResultUnavailable(notAvailable),
        BillingResponseCode.serviceUnavailable ||
        BillingResponseCode.serviceDisconnected ||
        BillingResponseCode.serviceTimeout ||
        BillingResponseCode.networkError =>
          const PurchaseResultError(cantReachPlay),
        _ => const PurchaseResultError(_genericError),
      };
}
