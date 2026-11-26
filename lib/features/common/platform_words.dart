// Store-readiness (1.0.13, App Store guideline 2.3.10): words that name a platform follow the phone the app runs on,
// so an iPhone never shows "Google Play", "Play Store" or "Android". Read from [defaultTargetPlatform], so tests switch
// it with `debugDefaultTargetPlatformOverride` (test/features/common/ios_wording_test.dart renders the main screens
// as an iPhone and fails on any of those words).
import 'package:flutter/foundation.dart';

abstract final class PlatformWords {
  static bool get ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// "the App Store" / "Google Play".
  static String get store => ios ? 'the App Store' : 'Google Play';

  /// "iOS" / "Android" (feedback's "we also send ... version").
  static String get os => ios ? 'iOS' : 'Android';

  /// What a person signs in with: "Apple or Google account" on iPhone (both offered there), "Google account" else.
  static String get account => ios ? 'Apple or Google account' : 'Google account';

  /// "sign-in with Apple or Google" / "Google sign-in".
  static String get signIn => ios ? 'Apple or Google sign-in' : 'Google sign-in';
}
