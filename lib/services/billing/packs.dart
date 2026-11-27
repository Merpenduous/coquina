// Phase 8 billing (app 1.0.13; Todd 2026-11-26: "Free with feature packs. Billing from day 1", then "No free
// actions. Do a demo of a recipe"). The app is free; advanced features run on actions, sold as consumable packs on
// Google Play and the App Store through RevenueCat (revenuecat_pack_store.dart). The balance lives on the server
// (users/{uid}/entitlements/actions, written only by the RevenueCat webhook and aiRequest); the app never writes it.
//
// [PackStore] is the seam: [UnavailablePackStore] while RevenueCat keys or store products are not set up (tests,
// builds without the dart-defines), so the screen shows a calm "not available yet" and nothing can be bought.
import 'package:meta/meta.dart';

/// The three packs (the same product ids on both stores; functions/config.js ACTION_PACKS).
enum ActionPack {
  small('coquina_pack_75', 75, 'Small pack'),
  medium('coquina_pack_175', 175, 'Medium pack'),
  large('coquina_pack_400', 400, 'Large pack');

  const ActionPack(this.productId, this.actions, this.label);

  final String productId;
  final int actions;
  final String label;

  bool get bestValue => this == large;

  static ActionPack? ofProduct(String id) {
    for (final ActionPack p in values) {
      if (p.productId == id) return p;
    }
    return null;
  }
}

@immutable
final class PackOffer {
  const PackOffer(this.pack, this.priceText);

  final ActionPack pack;

  /// The store's own localised price ("$4.99", "4,99 €").
  final String priceText;

  @override
  bool operator ==(Object other) => other is PackOffer && other.pack == pack && other.priceText == priceText;

  @override
  int get hashCode => Object.hash(pack, priceText);
}

sealed class PackBuyResult {
  const PackBuyResult();
}

final class PackBought extends PackBuyResult {
  const PackBought(this.pack);

  final ActionPack pack;
}

final class PackCancelled extends PackBuyResult {
  const PackCancelled();
}

/// The store says the payment is waiting (a parent's approval, a slow card): the actions come when it clears.
final class PackPending extends PackBuyResult {
  const PackPending();
}

final class PackFailed extends PackBuyResult {
  const PackFailed(this.message);

  final String message;
}

abstract class PackStore {
  /// Whether this build can sell at all (keys set, store reachable). False = "not available yet".
  bool get configured;

  /// The packs on sale with their store prices, or null when the store could not be asked or has none set up.
  Future<List<PackOffer>?> offers();

  /// Buys [pack] for the signed-in person (the store sheet shows). The server credits the actions when the store
  /// tells RevenueCat; the app then reads the balance again.
  Future<PackBuyResult> buy(ActionPack pack);

  /// Sign-in changed: purchases from now on belong to [uid] (the RevenueCat app user id = the Firebase uid).
  Future<void> identify(String? uid);
}

abstract final class PackWords {
  static const String notAvailable = "Packs aren't on sale yet. Advanced features will be available to buy soon.";
  static const String signIn = 'Sign in (Settings) to buy actions. They stay with your account on every phone.';
  static const String failed = "The purchase didn't finish. Nothing was charged.";
  static const String pending = 'Your payment is waiting to go through. The actions arrive when it does.';
  static const String offline = "Couldn't check your actions just now. Check your connection and try again.";
  static const String thanks ='Thank you! Your actions will show here in a moment.';

  static String added(int n) => 'Added $n actions. Thank you!';
}

/// Nothing to sell (no RevenueCat keys in this build, or a test).
class UnavailablePackStore implements PackStore {
  const UnavailablePackStore();

  @override
  bool get configured => false;

  @override
  Future<List<PackOffer>?> offers() async => null;

  @override
  Future<PackBuyResult> buy(ActionPack pack) async => const PackFailed(PackWords.notAvailable);

  @override
  Future<void> identify(String? uid) async {}
}

/// Tests: sells what it is given, records what was bought.
class FakePackStore implements PackStore {
  FakePackStore({List<PackOffer>? offers, this.result})
      : _offers = offers ??
            const <PackOffer>[
              PackOffer(ActionPack.small, r'$4.99'),
              PackOffer(ActionPack.medium, r'$9.99'),
              PackOffer(ActionPack.large, r'$19.99'),
            ];

  final List<PackOffer>? _offers;
  PackBuyResult? result;
  final List<ActionPack> bought = <ActionPack>[];
  String? uid;

  @override
  bool get configured => true;

  @override
  Future<List<PackOffer>?> offers() async => _offers;

  @override
  Future<PackBuyResult> buy(ActionPack pack) async {
    bought.add(pack);
    return result ?? PackBought(pack);
  }

  @override
  Future<void> identify(String? uid) async => this.uid = uid;
}


/// Todd's change (1.0.27): "Mention advanced features are only for things that cost us money and that we don't charge a
/// subscription". The same line on the packs screen, the example and the consent sheet.
const String packsWhy = 'Coquina is free. Advanced features are only the things that cost us money to run each time '
    'you use them, so we sell them in packs that never expire. No subscription, ever.';

/// Todd's change (1.0.27): cloud backup comes with any pack.
const String packsBackup = 'Packs also turn on cloud backup.';
