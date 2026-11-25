import 'package:flutter/painting.dart';

// Spacing, corner radii and the shape scale, ported from the Kotlin app's designsystem/Theme.kt.
// Screens use these, not raw numbers. Values are logical pixels (Compose dp).

abstract final class Spacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;

  /// Screen side padding in the mockup.
  static const double lg = 14;
  static const double xl = 20;
  static const double xxl = 28;

  /// Room left under content for a FAB / extended FAB.
  static const double fabClearance = 88;
}

abstract final class Radii {
  static const BorderRadius card = BorderRadius.all(Radius.circular(14));
  static const BorderRadius note = BorderRadius.all(Radius.circular(14));
  static const BorderRadius chip = BorderRadius.all(Radius.circular(8));

  /// Compose RoundedCornerShape(50) is 50% of the height: a stadium. Use StadiumBorder() for pills.
  static const StadiumBorder pill = StadiumBorder();
  static const BorderRadius sheet = BorderRadius.vertical(top: Radius.circular(26));
  static const BorderRadius field = BorderRadius.all(Radius.circular(10));
  static const BorderRadius fab = BorderRadius.all(Radius.circular(16));
  static const BorderRadius thumb = BorderRadius.all(Radius.circular(9));
}

/// The Material shape scale the Kotlin app set (Compose Shapes): corner radius per size.
abstract final class ShapeScale {
  static const double extraSmall = 6;
  static const double small = 8;
  static const double medium = 14;
  static const double large = 16;
  static const double extraLarge = 26;
}
