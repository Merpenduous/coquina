// Phase 8 billing (app 1.0.13): the packs through RevenueCat (purchases_flutter 11), which runs Google Play Billing on
// Android and StoreKit on iPhone. The RevenueCat app user id is the Firebase uid ([identify]), so the purchase
// webhook (functions/index.js revenueCatWebhook) knows whose ledger to credit. The app never credits anything itself.
//
// Keys: RevenueCat's PUBLIC SDK keys (not secrets) come from the dart-defines REVENUECAT_ANDROID_KEY and
// REVENUECAT_IOS_KEY (android-dart-defines.json; Codemagic for iPhone). Without the key for this phone
// [RevenueCatPackStore.fromEnvironment] answers null and the app uses UnavailablePackStore ("not on sale yet").
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import 'packs.dart';

class RevenueCatPackStore implements PackStore {
  RevenueCatPackStore._(this._apiKey);

  static const String _androidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const String _iosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');

  /// The store for this phone, or null when this build has no key for it.
  static RevenueCatPackStore? fromEnvironment() {
    final String key = Platform.isAndroid ? _androidKey : (Platform.isIOS ? _iosKey : '');
    return key.trim().isEmpty ? null : RevenueCatPackStore._(key.trim());
  }

  final String _apiKey;
  Future<void>? _setup;
  String? _uid;
  List<StoreProduct> _products = const <StoreProduct>[];

  @override
  bool get configured => true;

  Future<void> _ready() => _setup ??= () async {
        await Purchases.setLogLevel(LogLevel.warn);
        await Purchases.configure(PurchasesConfiguration(_apiKey)..appUserID = _uid);
      }();

  @override
  Future<void> identify(String? uid) async {
    try {
      if (_setup == null) {
        _uid = uid;
        await _ready();
        return;
      }
      await _setup;
      if (uid == _uid) return;
      _uid = uid;
      if (uid != null) {
        await Purchases.logIn(uid);
      } else if (!await Purchases.isAnonymous) {
        await Purchases.logOut();
      }
    } on Object {
      // The next identify (or a purchase) tries again.
    }
  }

  @override
  Future<List<PackOffer>?> offers() async {
    try {
      await _ready();
      final List<StoreProduct> got = await Purchases.getProducts(
        <String>[for (final ActionPack p in ActionPack.values) p.productId],
        productCategory: ProductCategory.nonSubscription,
      );
      _products = got;
      final List<PackOffer> out = <PackOffer>[
        for (final ActionPack p in ActionPack.values)
          for (final StoreProduct s in got)
            if (s.identifier == p.productId) PackOffer(p, s.priceString),
      ];
      return out.isEmpty ? null : out;
    } on Object {
      return null;
    }
  }

  @override
  Future<PackBuyResult> buy(ActionPack pack) async {
    try {
      await _ready();
      if (_uid == null) return const PackFailed(PackWords.signIn);
      StoreProduct? product;
      for (final StoreProduct s in _products) {
        if (s.identifier == pack.productId) product = s;
      }
      if (product == null) {
        await offers();
        for (final StoreProduct s in _products) {
          if (s.identifier == pack.productId) product = s;
        }
      }
      if (product == null) return const PackFailed(PackWords.notAvailable);
      await Purchases.purchase(PurchaseParams.storeProduct(product));
      return PackBought(pack);
    } on PlatformException catch (e) {
      final PurchasesErrorCode code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) return const PackCancelled();
      if (code.name == 'paymentPendingError') return const PackPending();
      if (code == PurchasesErrorCode.networkError) {
        return const PackFailed("Couldn't reach the store. Check your connection and try again. Nothing was charged.");
      }
      if (code == PurchasesErrorCode.purchaseNotAllowedError) {
        return const PackFailed('Purchases are turned off on this phone (Screen Time or parental controls).');
      }
      return const PackFailed(PackWords.failed);
    } on Object {
      return const PackFailed(PackWords.failed);
    }
  }
}
